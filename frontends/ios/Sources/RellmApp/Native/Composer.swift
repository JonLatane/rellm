import PhotosUI
import SwiftUI

/// What the composer sheet is open for.
enum ComposerRequest: Identifiable, Equatable {
    case post(host: String?, replyTo: String?)
    case event(host: String?)
    case message(host: String?, to: [FeedAuthor])

    var id: String {
        switch self {
        case .post(let host, let replyTo): return "post/\(host ?? "")/\(replyTo ?? "")"
        case .event(let host): return "event/\(host ?? "")"
        case .message(let host, let to): return "message/\(host ?? "")/\(to.map(\.id).joined(separator: ","))"
        }
    }
}

/// The create sheet: a post (or a reply), an event or a message, posted as one of the reader's Rellm accounts -- or a new post
/// to a connected Mastodon or Bluesky account.
struct ComposerView: View {
    let request: ComposerRequest
    @EnvironmentObject private var session: NativeSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if session.rellmAccounts.isEmpty, !canPostToNetworks {
                    ContentUnavailableView {
                        Label("Sign in first", systemImage: "person.crop.circle.badge.questionmark")
                    } description: {
                        Text("Posting, events and messages need an account on a Rellm server.")
                    } actions: {
                        Button("Open Accounts") {
                            dismiss()
                            withAnimation(Motion.panel) { session.accountsOpen = true }
                        }
                    }
                } else {
                    switch request {
                    case .post(let host, let replyTo): PostComposerForm(host: host, replyTo: replyTo)
                    case .event(let host): EventComposerForm(host: host)
                    case .message(let host, let to): MessageComposerForm(host: host, recipients: to)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private var canPostToNetworks: Bool {
        guard case .post(_, nil) = request else { return false }
        return !session.book.enabledMastodon.isEmpty || !session.book.enabledBluesky.isEmpty
    }

    private var title: String {
        switch request {
        case .post(_, let replyTo): return replyTo == nil ? "New Post" : "Reply"
        case .event: return "New Event"
        case .message: return "New Message"
        }
    }
}

/// Which of the reader's accounts is acting (when there is more than one).
struct ActingAsSection: View {
    @Binding var accountId: String
    /// A reply has to be made on the server the post is on, so it can't change accounts for another server.
    var locked = false
    /// Called when the account moves to a *different server*: the draft's server-local IDs (recipients, tagged people,
    /// attached media) mean someone or something else there, so the draft has to let go of them.
    var onServerChange: () -> Void = {}
    @EnvironmentObject private var session: NativeSession

    var body: some View {
        let accounts = session.rellmAccounts
        if accounts.count > 1, !locked {
            Section {
                Picker("Posting as", selection: $accountId) {
                    ForEach(accounts) { Text("\($0.shownName) · \($0.host)").tag($0.id) }
                }
            } footer: {
                Text("Switching to another server clears the people and media you picked: they belong to the server they were picked on.")
            }
            .onChange(of: accountId) { old, new in
                let oldHost = accounts.first { $0.id == old }?.host
                let newHost = accounts.first { $0.id == new }?.host
                if oldHost != nil, newHost != nil, oldHost != newHost { onServerChange() }
            }
        } else if let only = accounts.first(where: { $0.id == accountId }) ?? accounts.first {
            Section { Label("\(only.shownName) · \(only.host)", systemImage: "person.crop.circle") }
        }
    }

    /// The account to start with: the active one on `host`, else on the app's own server, else the first.
    /// With `requireHost`, only an account on `host` will do (a reply, or a message to people picked there): none means "".
    static func defaultAccountId(session: NativeSession, host: String?, requireHost: Bool = false) -> String {
        let accounts = session.rellmAccounts
        if requireHost, let host {
            if let account = session.book.activeRellmAccount(on: host), accounts.contains(where: { $0.id == account.id }) { return account.id }
            return accounts.first { $0.host == host }?.id ?? ""
        }
        for candidate in [host, session.mainHost].compactMap({ $0 }) {
            if let account = session.book.activeRellmAccount(on: candidate), accounts.contains(where: { $0.id == account.id }) { return account.id }
        }
        return accounts.first?.id ?? ""
    }
}

// MARK: - Post

@MainActor
final class PostComposerModel: ObservableObject {
    @Published var draft = PostDraft()
    @Published var accountId = ""
    @Published var attached: [MediaItem] = []
    @Published var tagged: [FeedAuthor] = []
    @Published private(set) var busy = false
    @Published var error: String?
    private weak var session: NativeSession?
    /// A reply names a post on one server, so only an account there can send it.
    private(set) var requiredHost: String?

    func configure(session: NativeSession, host: String?, replyTo: String?) {
        self.session = session
        requiredHost = replyTo != nil ? host : nil
        if accountId.isEmpty || !session.rellmAccounts.contains(where: { $0.id == accountId }) {
            accountId = ActingAsSection.defaultAccountId(session: session, host: host, requireHost: requiredHost != nil)
        }
        if let replyTo { draft.replyToPostId = replyTo }
    }

    /// The account, unless this is a reply and it isn't on the post's server.
    var account: RellmAccount? {
        guard let found = session?.rellmAccounts.first(where: { $0.id == accountId }) else { return nil }
        if let requiredHost, found.host != requiredHost { return nil }
        return found
    }

    /// Set when the reader has no account on the server a reply has to go to.
    var missingHost: String? { account == nil ? requiredHost : nil }

    /// The draft's text as a Mastodon or Bluesky post.
    func submit(toNetwork accountId: String) async -> Bool {
        guard let session else { return false }
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await session.accounts.createNetworkPost(draft.content.trimmingCharacters(in: .whitespacesAndNewlines), accountId: accountId)
            session.contentChanged()
            return true
        } catch {
            self.error = WriteFailure.message(for: error)
            return false
        }
    }

    func submit() async -> Bool {
        guard let session, let account, let data = session.dataSource(host: account.host, account: account.id) else { return false }
        busy = true
        error = nil
        defer { busy = false }
        var draft = self.draft
        draft.mediaIds = attached.map(\.mediaId)
        draft.taggedUserIds = tagged.map(\.id)
        do {
            try await data.createPost(draft, authorId: account.userId)
            session.contentChanged()
            return true
        } catch {
            self.error = WriteFailure.message(for: error)
            return false
        }
    }
}

private struct PostComposerForm: View {
    let host: String?
    let replyTo: String?
    @EnvironmentObject private var session: NativeSession
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = PostComposerModel()
    @State private var attaching = false
    @State private var tagging = false
    /// The Mastodon or Bluesky account a new post goes to; nil for a Rellm one.
    @State private var pickedNetworkId: String?
    @State private var postingToNetwork = false

    private var networkAccounts: [NetworkTarget] { replyTo == nil ? NetworkTarget.all(session.book) : [] }

    /// With no Rellm account there is only a network one to post as.
    private var networkId: String? {
        if let pickedNetworkId { return pickedNetworkId }
        return session.rellmAccounts.isEmpty ? networkAccounts.first?.id : nil
    }

    /// The network account this draft was for has gone (signed out, or to be signed in again): nothing else stands in for it.
    private var lostAccount: Bool { networkId.map { id in !networkAccounts.contains { $0.id == id } } ?? false }

    /// Keeps a draft for the account it started on once it is a network one, picked or not.
    private func pinNetworkAccount() {
        if pickedNetworkId == nil, session.rellmAccounts.isEmpty { pickedNetworkId = networkAccounts.first?.id }
    }

    private var cannotPost: Bool {
        if model.busy || lostAccount { return true }
        if networkId != nil { return model.draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return model.draft.isEmpty || model.account == nil
    }

    var body: some View {
        Form {
            if !networkAccounts.isEmpty || lostAccount {
                Section {
                    Picker("Posting as", selection: Binding(
                        get: { networkId ?? model.accountId },
                        set: { id in
                            if networkAccounts.contains(where: { $0.id == id }) {
                                pickedNetworkId = id
                            } else {
                                // Another Rellm server's people and media mean something else there.
                                let old = model.account?.host
                                pickedNetworkId = nil
                                model.accountId = id
                                if old != model.account?.host { model.attached = []; model.tagged = [] }
                            }
                        }
                    )) {
                        ForEach(session.rellmAccounts) { Text("\($0.shownName) · \($0.host)").tag($0.id) }
                        ForEach(networkAccounts) { Text($0.label).tag($0.id) }
                        if let networkId, lostAccount { Text("Unavailable account").tag(networkId) }
                    }
                } footer: {
                    if lostAccount { Text("That account isn't available any more. Choose another to post this.") }
                }
            }
            if let networkId {
                Section {
                    TextField("What's happening?", text: $model.draft.content, axis: .vertical).lineLimit(4...14)
                } footer: {
                    Text(networkId.hasPrefix("bluesky:") ? "Plain text, up to \(BlueskyRules.maxLength) characters." : "Plain text, posted publicly.")
                }
                if let error = model.error { Section { ErrorLine(message: error) } }
            } else {
            if let missing = model.missingHost {
                Section { Label("Sign in to \(missing) to reply to this post.", systemImage: "person.crop.circle.badge.exclamationmark") }
            } else if networkAccounts.isEmpty {
                ActingAsSection(accountId: $model.accountId, locked: replyTo != nil) { model.attached = []; model.tagged = [] }
            }
            Section {
                if replyTo == nil { TextField("Title (optional)", text: $model.draft.title) }
                TextField(replyTo == nil ? "What's on your mind?" : "Write a reply", text: $model.draft.content, axis: .vertical)
                    .lineLimit(4...14)
                TextField("Link (optional)", text: $model.draft.link)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text("Posts are Markdown. Mention people with @username.")
            }
            VisibilitySection(visibility: $model.draft.visibility)
            Section("Attachments") {
                ForEach(model.attached) { item in
                    HStack {
                        MediaThumbnail(item: item).frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 6))
                        Text(item.title).lineLimit(1)
                        Spacer()
                        Button(role: .destructive) { model.attached.removeAll { $0.id == item.id } } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(item.title)")
                    }
                }
                Button { attaching = true } label: { Label("Add media", systemImage: "paperclip") }
                    .disabled(model.account == nil)
            }
            if replyTo == nil {
                Section("Tag people") {
                    ForEach(model.tagged, id: \.id) { person in
                        HStack {
                            AvatarView(url: person.avatarURL, name: person.name, size: 28)
                            Text(person.name)
                            Spacer()
                            Button(role: .destructive) { model.tagged.removeAll { $0.id == person.id } } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(person.name)")
                        }
                    }
                    Button { tagging = true } label: { Label("Tag someone", systemImage: "tag") }
                        .disabled(model.account == nil)
                }
            }
            if let error = model.error { Section { ErrorLine(message: error) } }
            }
        }
        .onAppear { pinNetworkAccount() }
        .onChange(of: networkAccounts.map(\.id)) { _, _ in pinNetworkAccount() }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(replyTo == nil ? "Post" : "Reply") {
                    Task {
                        if let networkId {
                            if await model.submit(toNetwork: networkId) { dismiss() }
                        } else if await model.submit() {
                            dismiss()
                        }
                    }
                }
                .disabled(cannotPost)
            }
        }
        .task { model.configure(session: session, host: host, replyTo: replyTo) }
        .sheet(isPresented: $attaching) {
            if let account = model.account { MediaAttachSheet(account: account, selected: $model.attached, isStillCurrent: { model.account?.id == account.id }) }
        }
        .sheet(isPresented: $tagging) {
            if let account = model.account {
                UserPickerSheet(account: account, excluding: [account.userId], selected: $model.tagged, title: "Tag people")
            }
        }
        .disabled(model.busy)
    }
}

/// A connected Mastodon or Bluesky account, as a place to post.
struct NetworkTarget: Identifiable {
    let id: String
    let label: String

    static func all(_ book: AccountBook) -> [NetworkTarget] {
        book.enabledMastodon.map { NetworkTarget(id: $0.id, label: "@\($0.username)@\($0.instanceHost) · Mastodon") }
            + book.enabledBluesky.map { NetworkTarget(id: $0.id, label: "@\($0.handle) · Bluesky") }
    }
}

/// Who can see a post, event or group.
struct VisibilitySection: View {
    @Binding var visibility: VisibilityChoice

    var body: some View {
        Section {
            Picker("Who can see it", selection: $visibility) {
                ForEach(VisibilityChoice.allCases) { Text($0.label).tag($0) }
            }
        } footer: {
            Text(visibility.summary)
        }
    }
}

// MARK: - Event

@MainActor
final class EventComposerModel: ObservableObject {
    @Published var draft: EventDraft
    @Published var accountId = ""
    @Published var attached: [MediaItem] = []
    @Published private(set) var busy = false
    @Published var error: String?
    private weak var session: NativeSession?

    init() {
        let calendar = Calendar.current
        let nextHour = calendar.nextDate(after: Date(), matching: DateComponents(minute: 0, second: 0), matchingPolicy: .nextTime) ?? Date()
        draft = EventDraft(startsAt: nextHour, endsAt: nextHour.addingTimeInterval(3600), timeZoneId: TimeZone.current.identifier)
    }

    func configure(session: NativeSession, host: String?) {
        self.session = session
        if accountId.isEmpty || !session.rellmAccounts.contains(where: { $0.id == accountId }) {
            accountId = ActingAsSection.defaultAccountId(session: session, host: host)
        }
    }

    var account: RellmAccount? { session?.rellmAccounts.first { $0.id == accountId } }

    /// Moving the start moves the end with it, so the length is kept.
    func setStart(_ start: Date) {
        let length = draft.endsAt.timeIntervalSince(draft.startsAt)
        draft.startsAt = start
        draft.endsAt = start.addingTimeInterval(max(0, length))
    }

    func submit() async -> EventDetail? {
        guard let session, let account, let data = session.dataSource(host: account.host, account: account.id) else { return nil }
        busy = true
        error = nil
        defer { busy = false }
        var draft = self.draft
        draft.post.mediaIds = attached.map(\.mediaId)
        do {
            let created = try await data.createEvent(draft, authorId: account.userId)
            session.contentChanged()
            return created
        } catch {
            self.error = WriteFailure.message(for: error)
            return nil
        }
    }
}

private struct EventComposerForm: View {
    let host: String?
    @EnvironmentObject private var session: NativeSession
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = EventComposerModel()
    @State private var attaching = false

    var body: some View {
        Form {
            ActingAsSection(accountId: $model.accountId) { model.attached = [] }
            Section {
                TextField("Title", text: $model.draft.post.title)
                TextField("Description", text: $model.draft.post.content, axis: .vertical).lineLimit(3...10)
                TextField("Location", text: $model.draft.location)
            }
            Section("When") {
                DatePicker("Starts", selection: Binding(get: { model.draft.startsAt }, set: { model.setStart($0) }))
                DatePicker("Ends", selection: $model.draft.endsAt, in: model.draft.startsAt...)
                Picker("Time zone", selection: $model.draft.timeZoneId) {
                    ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.navigationLink)
            }
            Section {
                Toggle("Allow RSVPs", isOn: $model.draft.allowsRsvps)
            }
            VisibilitySection(visibility: $model.draft.post.visibility)
            Section("Attachments") {
                ForEach(model.attached) { item in
                    HStack {
                        MediaThumbnail(item: item).frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 6))
                        Text(item.title).lineLimit(1)
                        Spacer()
                        Button(role: .destructive) { model.attached.removeAll { $0.id == item.id } } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(item.title)")
                    }
                }
                Button { attaching = true } label: { Label("Add media", systemImage: "paperclip") }
                    .disabled(model.account == nil)
            }
            if let error = model.error { Section { ErrorLine(message: error) } }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Create") {
                    Task { if await model.submit() != nil { dismiss() } }
                }
                .disabled(!model.draft.isValid || model.busy || model.account == nil)
            }
        }
        .task { model.configure(session: session, host: host) }
        .sheet(isPresented: $attaching) {
            if let account = model.account { MediaAttachSheet(account: account, selected: $model.attached, isStillCurrent: { model.account?.id == account.id }) }
        }
        .disabled(model.busy)
    }
}

// MARK: - Message

@MainActor
final class MessageComposerModel: ObservableObject {
    @Published var recipients: [FeedAuthor] = []
    @Published var subject = ""
    @Published var text = ""
    @Published var accountId = ""
    @Published private(set) var busy = false
    @Published var error: String?
    private weak var session: NativeSession?

    /// People already chosen (a message to someone) are known by IDs on one server, so only an account there can send it.
    private(set) var requiredHost: String?

    func configure(session: NativeSession, host: String?, recipients initial: [FeedAuthor]) {
        self.session = session
        if recipients.isEmpty { recipients = initial }
        requiredHost = initial.isEmpty ? nil : host
        if accountId.isEmpty || !session.rellmAccounts.contains(where: { $0.id == accountId }) {
            accountId = ActingAsSection.defaultAccountId(session: session, host: host, requireHost: requiredHost != nil)
        }
    }

    var account: RellmAccount? {
        guard let found = session?.rellmAccounts.first(where: { $0.id == accountId }) else { return nil }
        if let requiredHost, found.host != requiredHost { return nil }
        return found
    }

    var missingHost: String? { account == nil ? requiredHost : nil }

    var canSend: Bool { !recipients.isEmpty && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func send() async -> Bool {
        guard let session, let account, let data = session.dataSource(host: account.host, account: account.id) else { return false }
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await data.sendMessage(to: recipients.map(\.id), subject: subject, body: text)
            await session.inbox.refresh()
            return true
        } catch {
            self.error = WriteFailure.message(for: error)
            return false
        }
    }
}

private struct MessageComposerForm: View {
    let host: String?
    let recipients: [FeedAuthor]
    @EnvironmentObject private var session: NativeSession
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = MessageComposerModel()
    @State private var picking = false

    var body: some View {
        Form {
            if let missing = model.missingHost {
                Section { Label("Sign in to \(missing) to message them.", systemImage: "person.crop.circle.badge.exclamationmark") }
            } else {
                ActingAsSection(accountId: $model.accountId, locked: model.requiredHost != nil) { model.recipients = [] }
            }
            Section("To") {
                ForEach(model.recipients, id: \.id) { person in
                    HStack {
                        AvatarView(url: person.avatarURL, name: person.name, size: 28)
                        Text(person.name)
                        Spacer()
                        Button(role: .destructive) { model.recipients.removeAll { $0.id == person.id } } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(person.name)")
                    }
                }
                Button { picking = true } label: { Label("Add people", systemImage: "person.badge.plus") }
                    .disabled(model.account == nil)
            }
            Section {
                TextField("Subject (optional)", text: $model.subject)
                TextField("Message", text: $model.text, axis: .vertical).lineLimit(4...14)
            }
            if let error = model.error { Section { ErrorLine(message: error) } }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Send") { Task { if await model.send() { dismiss() } } }
                    .disabled(!model.canSend || model.busy || model.account == nil)
            }
        }
        .task { model.configure(session: session, host: host, recipients: recipients) }
        .sheet(isPresented: $picking) {
            if let account = model.account {
                UserPickerSheet(account: account, excluding: [account.userId], selected: $model.recipients, title: "Send to")
            }
        }
        .disabled(model.busy)
    }
}

// MARK: - Pickers

@MainActor
final class UserSearchModel: ObservableObject {
    @Published private(set) var results: [FeedUser] = []
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    @Published var query = ""
    private let session: NativeSession
    private let account: RellmAccount
    private var task: Task<Void, Never>?
    private var generation = 0

    init(session: NativeSession, account: RellmAccount) {
        self.session = session
        self.account = account
    }

    /// Searches shortly after the reader stops typing.
    func queryChanged() {
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await self?.load()
        }
    }

    func load() async {
        generation += 1
        let gen = generation
        loading = true
        failed = false
        defer { if gen == generation { loading = false } }
        guard let data = session.dataSource(host: account.host, account: account.id) else { return }
        let text = query.trimmingCharacters(in: .whitespaces)
        do {
            let result = try await data.users(listing: text.isEmpty ? .everyone : .usersTextSearch, search: text)
            if gen == generation { results = result.users }
        } catch {
            if gen == generation {
                results = []
                failed = true
            }
        }
    }
}

/// The search box and the list of people, to be shown inside a navigation stack.
struct UserPickerList: View {
    let account: RellmAccount
    let excluding: Set<String>
    @Binding var selected: [FeedAuthor]
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()

    var body: some View {
        let model = holder.model(session: session, account: account)
        List {
            if model.failed { ErrorLine(message: "Couldn't search people. Try again.") }
            ForEach(model.results.filter { !excluding.contains($0.id) }) { user in
                let isSelected = selected.contains { $0.id == user.author.id }
                Button {
                    if isSelected { selected.removeAll { $0.id == user.author.id } } else { selected.append(user.author) }
                } label: {
                    HStack(spacing: 10) {
                        AvatarView(url: user.author.avatarURL, name: user.author.name, size: 36)
                        VStack(alignment: .leading) {
                            Text(user.author.name).foregroundStyle(.primary)
                            Text(user.author.handle).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if isSelected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                    }
                }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            if model.loading { ProgressView().frame(maxWidth: .infinity) }
        }
        .searchable(text: Binding(get: { model.query }, set: { model.query = $0; model.queryChanged() }), prompt: "Search people")
        .task { await model.load() }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: UserSearchModel?
        func model(session: NativeSession, account: RellmAccount) -> UserSearchModel {
            if let created { return created }
            let model = UserSearchModel(session: session, account: account)
            created = model
            return model
        }
    }
}

/// Picks people on one server (to tag, to message), in a sheet.
struct UserPickerSheet: View {
    let account: RellmAccount
    let excluding: Set<String>
    @Binding var selected: [FeedAuthor]
    let title: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            UserPickerList(account: account, excluding: excluding, selected: $selected)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Picks (and uploads) media from one account's library: to attach to a post, or -- with `choice` and `onChoose` -- the one
/// image a profile picture, a logo or a navigation tab's icon is (`MediaChooserSheet`, the Elm app's `MyMediaPanel` chooser).
struct MediaAttachSheet: View {
    let account: RellmAccount
    @Binding var selected: [MediaItem]
    var allowsMultiple = true
    /// Whether the draft still belongs to `account` (the writer may have switched servers while an upload was running, which
    /// clears the attachments: what finishes afterwards is for the old server and must not be added back).
    var isStillCurrent: () -> Bool = { true }
    /// Choose mode: what may be picked. Tapping an item (or uploading) hands one to `onChoose` and closes the sheet; there is no
    /// multi-selection and no Done button. Several photos may be picked to upload at once: all are added to My Media and the first
    /// one picked that `choice` accepts is the choice.
    var choice: MediaChoice?
    /// The media the thing being edited has now (the current picture), highlighted in the grid.
    var currentMediaId: String?
    var onChoose: ((MediaItem) -> Void)?
    @EnvironmentObject private var session: NativeSession
    @Environment(\.dismiss) private var dismiss
    @StateObject private var holder = Holder()
    @State private var picks: [PhotosPickerItem] = []
    @State private var staging = false
    /// How many of the photos last picked couldn't be read from the library (they are not uploaded; said under the button).
    @State private var unreadable = 0

    var body: some View {
        let model = holder.model(session: session, account: account, kind: choice?.kind)
        let uploader = holder.uploader(session: session)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PhotosPicker(
                        selection: $picks, maxSelectionCount: 10,
                        matching: choice?.kind == .image ? .images : .any(of: [.images, .videos])
                    ) {
                        Label(isChoosing ? "Upload a New Image" : "Upload from Photos", systemImage: "photo.on.rectangle.angled")
                    }
                    .buttonStyle(.bordered)
                    .disabled(staging || isUploading(uploader.state))
                    if isChoosing {
                        Text("You can pick several: they all go to My Media, then tap the one to use.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    UploadStatusView(uploader: uploader)
                    if unreadable > 0 {
                        Label(unreadable == 1 ? "1 photo couldn't be read and wasn't uploaded." : "\(unreadable) photos couldn't be read and weren't uploaded.", systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.red)
                    }
                    if model.items.isEmpty && model.hasLoaded {
                        Text(choice?.kind == .image ? "No images in your media yet." : "Nothing in your media yet.").foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                        ForEach(model.items) { item in
                            let refusal = choice?.refusal(for: item)
                            let isSelected = isChoosing ? (item.mediaId == currentMediaId) : selected.contains(where: { $0.id == item.id })
                            Button {
                                tap(item)
                            } label: {
                                MediaThumbnail(item: item)
                                    .aspectRatio(1, contentMode: .fill)
                                    .frame(minHeight: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .opacity(refusal == nil ? 1 : 0.35)
                                    .overlay(alignment: .topTrailing) {
                                        if refusal != nil {
                                            Image(systemName: "eye.slash.circle.fill")
                                                .foregroundStyle(.white, .black.opacity(0.6))
                                                .padding(6)
                                        } else if !isChoosing || isSelected {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(isSelected ? Color.accentColor : .white)
                                                .shadow(radius: 2)
                                                .padding(6)
                                        }
                                    }
                                    .overlay {
                                        if isSelected { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 3) }
                                    }
                            }
                            .buttonStyle(.plain)
                            .disabled(refusal != nil || (isChoosing && (staging || isUploading(uploader.state))))
                            .accessibilityLabel(refusal == .notPublic ? "\(item.title), not visible to everyone" : item.title)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .task { await model.loadMoreIfNeeded(after: item) }
                        }
                    }
                    if let footer = choice?.footer {
                        Text(footer).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(12)
            }
            .environment(\.mediaAuthorizer, session.mediaAuthorizer(for: account))
            .navigationTitle(choice?.title ?? "Add media")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isChoosing {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
            .task { await model.loadIfNeeded() }
            .onAppear { holder.closed = false }
            .onDisappear { holder.closed = true }
            .task(id: account.id) {
                // A server's non-active account has no shared media token: this account's own is kept fresh while the chooser is up.
                session.pinMediaAccount(account.id)
                try? await Task.sleep(for: .seconds(60 * 60 * 24 * 365))
                session.unpinMediaAccount(account.id)
            }
            .onChange(of: picks) { _, items in
                guard !items.isEmpty, !staging else { return }
                staging = true
                Task {
                    defer { staging = false }
                    var files: [URL] = []
                    for item in items { if let file = try? await item.loadTransferable(type: PickedFile.self) { files.append(file.url) } }
                    picks = []
                    unreadable = items.count - files.count
                    guard !files.isEmpty else { return }
                    let uploadedIds = await uploader.uploadReturningIds(files, as: account, removeAfter: true)
                    let ids = Set(uploadedIds)
                    if !ids.isEmpty {
                        await model.reload()
                        guard isStillCurrent() else { return }
                        // What was just uploaded (by its IDs, not "whatever is new") is attached straight away.
                        let fresh = model.items.filter { ids.contains($0.mediaId) }
                        if isChoosing {
                            // One photo picked and uploaded is the choice. With several they are all in My Media and the reader taps the one to use:
                            // the order a picker hands them back in is no promise, and a batch that fell partway must not close the only place its
                            // error shows.
                            if items.count == 1, files.count == 1, let item = fresh.first(where: { choice?.accepts($0) ?? true }) { choose(item) }
                            return
                        }
                        for item in fresh where !selected.contains(where: { $0.id == item.id }) { toggle(item) }
                    }
                }
            }
        }
    }

    private var isChoosing: Bool { onChoose != nil }

    private func tap(_ item: MediaItem) {
        if isChoosing { choose(item) } else { toggle(item) }
    }

    private func choose(_ item: MediaItem) {
        // A picture whose upload finished after the sheet was cancelled (or otherwise closed) is not a choice anyone made.
        guard !holder.closed, choice?.accepts(item) ?? true else { return }
        onChoose?(item)
        dismiss()
    }

    private func toggle(_ item: MediaItem) {
        if let index = selected.firstIndex(where: { $0.id == item.id }) {
            selected.remove(at: index)
        } else if allowsMultiple {
            selected.append(item)
        } else {
            selected = [item]
        }
    }

    private func isUploading(_ state: MediaUploader.State) -> Bool {
        if case .uploading = state { return true }
        return false
    }

    @MainActor
    final class Holder: ObservableObject {
        /// The sheet has gone away: an upload still finishing must not call `onChoose` (a logo would be saved, a draft changed).
        var closed = false
        private var media: MediaModel?
        private var uploading: MediaUploader?
        func model(session: NativeSession, account: RellmAccount, kind: MediaKind? = nil) -> MediaModel {
            if let media { return media }
            let made = MediaModel(session: session, kind: kind, owner: .init(host: account.host, userId: account.userId, accountId: account.id))
            media = made
            return made
        }
        func uploader(session: NativeSession) -> MediaUploader {
            if let uploading { return uploading }
            let made = MediaUploader(session: session)
            uploading = made
            return made
        }
    }
}
