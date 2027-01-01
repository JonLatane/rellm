import SwiftUI

// A Rellm person's profile beyond the header: how the reader is connected to them, and (for the reader's own account) the
// editor for everything about it.

@MainActor
final class RellmProfileModel: ObservableObject {
    @Published private(set) var detail: ProfileDetail?
    @Published private(set) var viewer: Viewer?
    @Published private(set) var busy = false
    @Published var error: String?
    /// Why the details (counts, follow state) couldn't be read, while there are none to show.
    @Published private(set) var loadError: String?
    let host: String
    let username: String
    /// The person's user ID, when the header had it.
    let userId: String?
    private let session: NativeSession
    private var started = false

    init(session: NativeSession, host: String, username: String, userId: String? = nil) {
        self.session = session
        self.host = host
        self.username = username
        self.userId = userId
    }

    var account: RellmAccount? { session.book.activeRellmAccount(on: host) }

    /// The reader's own account when this is their profile. Known from the account book, so "Edit Profile" shows at once and
    /// whichever of several accounts on a server this is (the first one on it isn't necessarily the one being looked at).
    var ownAccount: RellmAccount? { userId.flatMap { session.book.ownRellmAccount(host: host, userId: $0) } }

    /// The account the details were read as -- whose relationship to this person they show, and so the one a follow, unfollow or
    /// "Edit Profile" tap acts as, even if the server's active account has changed since.
    private var readAccountId: String?

    /// That account, while it can still act.
    var detailAccount: RellmAccount? {
        guard let id = readAccountId else { return nil }
        return session.book.rellm.first { $0.id == id && $0.host.caseInsensitiveCompare(host) == .orderedSame && $0.enabled && !$0.needsPassword }
    }

    /// Whose profile editor "Edit Profile" opens: the reader's own account for this person, never another account of the server.
    var editAccount: RellmAccount? { ownAccount ?? detailAccount.flatMap { $0.userId == detail?.id ? $0 : nil } }

    func load(force: Bool = false) async {
        if started && !force { return }
        started = true
        loadError = nil
        viewer = await session.viewer(host: host)
        // One account for this whole attempt -- the reader's own when it is their profile (asked as another account, or none, the
        // profile isn't necessarily readable, nor is it "yours"), else the server's active one -- used for both lookups, and
        // remembered with the details only once they have been read, so what is shown and what a tap does are one account.
        let candidate = ownAccount ?? account
        do {
            var found: ProfileDetail?
            var readAs = candidate
            do {
                found = try await read(as: candidate?.id, viewerId: candidate?.userId)
            } catch AccountError.sessionEnded where candidate != nil {
                // The account's session turned out to be over (the book now says so): carry on as whoever is the server's active
                // account now -- their viewer, their relationship.
                viewer = await session.viewer(host: host, refresh: true)
                readAs = account
                found = try await read(as: readAs?.id, viewerId: readAs?.userId)
            }
            if let found {
                detail = found
                readAccountId = readAs?.id
            }
            if detail == nil { loadError = "Couldn't load this profile's details." }
        } catch {
            // The header (from the lighter lookup) stays; only the extras are missing -- and the reader is told, not left guessing.
            if detail == nil { loadError = WriteFailure.message(for: error) }
        }
    }

    private func read(as accountId: String?, viewerId: String?) async throws -> ProfileDetail? {
        guard let data = session.dataSource(host: host, account: accountId) else { return nil }
        // A username that now belongs to someone else (it was reassigned since the header was read) is not this person.
        if let found = try await data.profile(username: username, viewerId: viewerId), userId == nil || found.id == userId { return found }
        // A username the reader's request can't see (or one that was changed): the ID the header was read by.
        if let userId { return try await data.profile(id: userId, viewerId: viewerId) }
        return nil
    }

    func follow() async {
        guard let detail, let account = detailAccount, let data = session.dataSource(host: host, account: account.id) else {
            error = "Sign in to follow people."
            return
        }
        busy = true
        error = nil
        defer { busy = false }
        do {
            _ = try await data.follow(userId: detail.id, viewerId: account.userId)
            await load(force: true)
        } catch {
            self.error = WriteFailure.message(for: error)
        }
    }

    func unfollow() async {
        guard let detail, let account = detailAccount, let data = session.dataSource(host: host, account: account.id) else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await data.unfollow(userId: detail.id, viewerId: account.userId)
            await load(force: true)
        } catch {
            self.error = WriteFailure.message(for: error)
        }
    }
}

/// Under a Rellm person's header: follow, message, their counts and contact details.
struct RellmProfileSection: View {
    let summary: ProfileSummary
    @EnvironmentObject private var session: NativeSession
    @Environment(\.openRoute) private var openRoute
    @Environment(\.appTheme) private var theme
    @StateObject private var holder = Holder()

    var body: some View {
        if case .rellm(let username, let host)? = summary.author.profile {
            let model = holder.model(session: session, host: host ?? summary.author.source.host, username: username, userId: summary.filter.rellmUserId)
            RellmProfileContent(model: model, summary: summary)
                .task { await model.load() }
        }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: RellmProfileModel?
        func model(session: NativeSession, host: String, username: String, userId: String?) -> RellmProfileModel {
            if let created { return created }
            let model = RellmProfileModel(session: session, host: host, username: username, userId: userId)
            created = model
            return model
        }
    }
}

private struct RellmProfileContent: View {
    @ObservedObject var model: RellmProfileModel
    let summary: ProfileSummary
    @EnvironmentObject private var session: NativeSession
    @Environment(\.openRoute) private var openRoute
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let detail = model.detail {
                counts(detail)
                actions(detail)
                contacts(detail)
                if let actor = marketActor {
                    ProfileMarketSection(host: model.host, userId: detail.id, actor: actor, isSelf: actor.userId == detail.id, isAdmin: session.isAdmin(accountId: actor.id))
                }
            } else {
                // Not read yet (or it couldn't be): the reader's own profile still has its Edit button, and a failure says so.
                if let account = model.ownAccount {
                    HStack { editButton(account); Spacer(minLength: 0) }.font(.subheadline)
                }
                if let message = model.loadError {
                    HStack(spacing: 10) {
                        ErrorLine(message: message)
                        Button("Try Again") { Task { await model.load(force: true) } }.buttonStyle(.bordered).font(.subheadline)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .reportsError(model.error)
    }

    /// Who may see what this person holds on the Market: they themself, or an admin of their server.
    private var marketActor: RellmAccount? {
        model.editAccount ?? model.detailAccount.flatMap { session.isAdmin(accountId: $0.id) ? $0 : nil }
    }

    private func editButton(_ account: RellmAccount) -> some View {
        Button { openRoute(.editProfile(accountId: account.id)) } label: { Label("Edit Profile", systemImage: "pencil") }
            .brandProminent()
    }

    private func counts(_ detail: ProfileDetail) -> some View {
        HStack(spacing: 8) {
            countButton("Followers", detail.followerCount, .followers, detail)
            countButton("Following", detail.followingCount, .following, detail)
            countButton("Friends", detail.friendCount, .friends, detail)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func countButton(_ title: String, _ count: Int?, _ kind: UserListKind, _ detail: ProfileDetail) -> some View {
        Button {
            openRoute(.userList(host: model.host, userId: detail.id, kind: kind))
        } label: {
            VStack(spacing: 0) {
                Text(count.map(String.init) ?? "–").font(.headline)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(theme.wash, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title): \(count.map(String.init) ?? "unknown")")
    }

    @ViewBuilder
    private func actions(_ detail: ProfileDetail) -> some View {
        HStack(spacing: 8) {
            switch detail.follow {
            case .itself:
                if let account = model.editAccount { editButton(account) }
                if detail.approvesFollowers {
                    Button { openRoute(.userList(host: model.host, userId: detail.id, kind: .followRequests)) } label: {
                        Label("Follow Requests", systemImage: "person.badge.clock")
                    }
                    .buttonStyle(.bordered)
                }
            case .none, .followedBy:
                Button { Task { await model.follow() } } label: { BusyLabel(title: detail.follow == .followedBy ? "Follow Back" : "Follow", systemImage: "person.badge.plus", busy: model.busy) }
                    .brandProminent()
                    .disabled(model.busy)
                messageButton(detail)
            case .requested:
                Button { Task { await model.unfollow() } } label: { BusyLabel(title: "Requested", systemImage: "hourglass", busy: model.busy) }
                    .buttonStyle(.bordered)
                    .disabled(model.busy)
                    .accessibilityHint("Cancels your request to follow")
                messageButton(detail)
            case .following, .friends:
                Menu {
                    Button(role: .destructive) { Task { await model.unfollow() } } label: { Label("Unfollow", systemImage: "person.badge.minus") }
                } label: {
                    Label(detail.follow == .friends ? "Friends" : "Following", systemImage: "checkmark")
                }
                .buttonStyle(.bordered)
                messageButton(detail)
            }
            Spacer(minLength: 0)
        }
        .font(.subheadline)
    }

    private func messageButton(_ detail: ProfileDetail) -> some View {
        Button { session.composer = .message(host: model.host, to: [detail.author]) } label: { Label("Message", systemImage: "envelope") }
            .buttonStyle(.bordered)
            .disabled(model.account == nil)
    }

    @ViewBuilder
    private func contacts(_ detail: ProfileDetail) -> some View {
        if detail.email != nil || detail.phone != nil {
            VStack(alignment: .leading, spacing: 4) {
                if let email = detail.email, let url = URL(string: "mailto:\(email.value)") {
                    Link(destination: url) { Label(email.value, systemImage: "envelope") }
                }
                if let phone = detail.phone, let url = URL(string: "tel:\(phone.value.filter { $0.isNumber || $0 == "+" })") {
                    Link(destination: url) { Label(phone.value, systemImage: "phone") }
                }
            }
            .font(.subheadline)
        }
    }
}

// MARK: - Followers, following, friends

@MainActor
final class UserListModel: ObservableObject {
    @Published private(set) var users: [FeedUser] = []
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    @Published private(set) var hasMore = false
    @Published var search = ""
    let host: String
    let userId: String
    let kind: UserListKind
    private let session: NativeSession
    private var page = 0
    private var generation = 0

    init(session: NativeSession, host: String, userId: String, kind: UserListKind) {
        self.session = session
        self.host = host
        self.userId = userId
        self.kind = kind
    }

    /// The account whose queue this is: the reader's own account with this user ID on this server (nil if it can't act any more).
    private var actingAccount: RellmAccount? { session.book.ownRellmAccount(host: host, userId: userId) }

    func reload() async {
        generation += 1
        page = 0
        users = []
        hasMore = false
        await loadPage()
    }

    func loadMoreIfNeeded(after user: FeedUser) async {
        guard hasMore, !loading, users.suffix(5).contains(where: { $0.id == user.id }) else { return }
        await loadPage()
    }

    private func loadPage() async {
        let gen = generation
        loading = true
        failed = false
        defer { if gen == generation { loading = false } }
        // Follow requests are the owner's own queue: read as that account (never the server's active one, which may be another).
        let data: RellmDataSource?
        if kind == .followRequests {
            data = actingAccount.flatMap { session.dataSource(host: host, account: $0.id) }
        } else {
            data = session.dataSource(host: host)
        }
        guard let data else {
            if gen == generation { failed = true }
            return
        }
        let text = search.trimmingCharacters(in: .whitespaces)
        do {
            let result = try await data.relatedUsers(text.isEmpty ? kind.listing : kind.searchListing, of: userId, search: text, page: page)
            guard gen == generation else { return }
            users += result.users
            hasMore = result.hasMore
            page += 1
        } catch {
            if gen == generation { failed = true }
        }
    }

    /// Approves or turns away a request to follow the reader.
    func answer(_ user: FeedUser, approve: Bool) async -> String? {
        guard let account = actingAccount, let data = session.dataSource(host: host, account: account.id) else {
            return "Sign in to do that."
        }
        do {
            try await data.answerFollowRequest(followerId: user.id, viewerId: account.userId, approve: approve)
            users.removeAll { $0.id == user.id }
            return nil
        } catch {
            return WriteFailure.message(for: error)
        }
    }
}

struct UserListPage: View {
    let host: String
    let userId: String
    let kind: UserListKind
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()

    var body: some View {
        UserListContent(model: holder.model(session: session, host: host, userId: userId, kind: kind))
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: UserListModel?
        func model(session: NativeSession, host: String, userId: String, kind: UserListKind) -> UserListModel {
            if let created { return created }
            let model = UserListModel(session: session, host: host, userId: userId, kind: kind)
            created = model
            return model
        }
    }
}

/// The list itself, in a view of its own so it is redrawn as the model changes (`Holder` doesn't pass the changes on).
private struct UserListContent: View {
    @ObservedObject var model: UserListModel
    @Environment(\.barInset) private var barInset
    @State private var error: String?

    private func answer(_ user: FeedUser, _ approve: Bool) {
        error = nil
        Task { error = await model.answer(user, approve: approve) }
    }

    var body: some View {
        VStack(spacing: 0) {
        PageSearchField(text: $model.search, prompt: "Search")
            .onSubmit { Task { await model.reload() } }
            .onChange(of: model.search) { _, text in if text.isEmpty { Task { await model.reload() } } }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        List {
            ForEach(model.users) { user in
                VStack(alignment: .leading, spacing: 6) {
                    if let url = user.author.profile?.url {
                        Link(destination: url) { UserRow(user: user) }.buttonStyle(.plain)
                    } else {
                        UserRow(user: user)
                    }
                    if model.kind == .followRequests {
                        HStack {
                            Button { answer(user, true) } label: { Label("Approve", systemImage: "checkmark") }
                                .brandProminent()
                            Button(role: .destructive) { answer(user, false) } label: { Label("Reject", systemImage: "xmark") }
                                .buttonStyle(.bordered)
                        }
                        .font(.subheadline)
                    }
                }
                .task { await model.loadMoreIfNeeded(after: user) }
            }
            if model.loading {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } else if model.failed {
                Button("Couldn't load. Try again.") { Task { await model.reload() } }
            } else if model.users.isEmpty {
                ContentUnavailableView("No one here yet", systemImage: "person.2").listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .task { if model.users.isEmpty && !model.loading { await model.reload() } }
        .refreshable { await model.reload() }
        }
        .reportsError(error)
        .barTitle(model.kind.title)
    }
}

// MARK: - Editing the reader's own profile

/// One contact method (email or phone) as the editor holds it.
struct ContactFields: Equatable {
    var value = ""
    var visibility: VisibilityChoice = .privateOnly
    var useForSignIn = false
    /// Agrees to be sent verification codes and notices at this address.
    var consent = false

    init(_ detail: ContactDetail?) {
        value = detail?.value ?? ""
        visibility = detail?.visibility ?? .privateOnly
        useForSignIn = detail?.useForSignIn ?? false
        consent = detail?.consent == .contactConsentGranted
    }

    /// The change that turns `original` into this, if there is one.
    func change(from original: ContactDetail?) -> ProfileChange.ContactChange? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return original == nil ? nil : .remove }
        let valueChanged = trimmed != original?.value
        if !valueChanged && visibility == (original?.visibility ?? .privateOnly) && useForSignIn == (original?.useForSignIn ?? false)
            && consent == (original?.consent == .contactConsentGranted) { return nil }
        // Turning sign-in on or off is only sent for a contact that is already saved (a new value always starts switched off).
        return .set(value: trimmed, visibility: visibility, useForSignIn: valueChanged ? nil : useForSignIn, consent: consent)
    }
}

@MainActor
final class EditProfileModel: ObservableObject {
    enum Avatar: Equatable {
        case unchanged
        case removed
        case picked(MediaItem)
    }

    @Published private(set) var original: ProfileDetail?
    @Published private(set) var loadFailed = false
    @Published var realName = ""
    @Published var username = ""
    @Published var bio = ""
    @Published var visibility: VisibilityChoice = .serverPublic
    @Published var approvesFollowers = false
    @Published var friendsTagFreely = false
    @Published var avatar: Avatar = .unchanged
    @Published var email = ContactFields(nil)
    @Published var phone = ContactFields(nil)
    @Published private(set) var saving = false
    @Published var error: String?
    @Published var notice: String?
    let account: RellmAccount
    private let session: NativeSession

    init(session: NativeSession, account: RellmAccount) {
        self.session = session
        self.account = account
    }

    private var data: RellmDataSource? { session.dataSource(host: account.host, account: account.id) }

    func load() async {
        guard let data else { return }
        do {
            let loaded = try await data.ownProfile()
            apply(loaded)
        } catch {
            loadFailed = original == nil
        }
    }

    private func apply(_ profile: ProfileDetail) {
        original = profile
        loadFailed = false
        realName = profile.realName
        username = profile.username
        bio = profile.raw.bio
        visibility = profile.visibility ?? .serverPublic
        approvesFollowers = profile.approvesFollowers
        friendsTagFreely = profile.friendTagModeration == .unmoderated
        avatar = .unchanged
        email = ContactFields(profile.email)
        phone = ContactFields(profile.phone)
    }

    /// The picture the editor currently shows (what the chooser highlights): the picked one, none once removed, else the saved one.
    var currentAvatarMediaId: String? {
        switch avatar {
        case .picked(let item): item.mediaId
        case .removed: nil
        case .unchanged: original?.avatarMediaId
        }
    }

    /// What differs from what was loaded.
    var change: ProfileChange {
        var change = ProfileChange()
        guard let original else { return change }
        if realName != original.realName { change.realName = realName }
        if username != original.username { change.username = username }
        if bio != original.raw.bio { change.bio = bio }
        if visibility != original.visibility { change.visibility = visibility }
        if approvesFollowers != original.approvesFollowers { change.approvesFollowers = approvesFollowers }
        if friendsTagFreely != (original.friendTagModeration == .unmoderated) { change.friendTagModeration = friendsTagFreely ? .unmoderated : .pending }
        switch avatar {
        case .unchanged: break
        case .removed: if original.avatarMediaId != nil { change.avatarMediaId = .some(nil) }
        case .picked(let item): if item.mediaId != original.avatarMediaId { change.avatarMediaId = .some(item.mediaId) }
        }
        change.email = email.change(from: original.email)
        change.phone = phone.change(from: original.phone)
        return change
    }

    var hasChanges: Bool { change != ProfileChange() }

    func save() async -> Bool {
        guard let data, hasChanges else { return true }
        saving = true
        error = nil
        defer { saving = false }
        // The session this save is made under: a sign-in that replaces it meanwhile keeps its own stored name and picture.
        let startedUnder = await session.accounts.refreshToken(for: account.id)
        do {
            let saved = try await data.updateProfile(change)
            apply(saved)
            // The Accounts button and panel draw the stored account: its name and picture follow the saved profile at once.
            await session.accounts.updateIdentity(
                accountId: account.id, session: startedUnder, username: saved.username, displayName: saved.realName,
                avatarMediaId: saved.avatarMediaId)
            await session.reload()
            _ = await session.viewer(host: account.host, refresh: true)
            return true
        } catch {
            self.error = WriteFailure.message(for: error)
            return false
        }
    }

    func startVerification(scheme: String, value: String) async {
        guard let data else { return }
        error = nil
        notice = nil
        do {
            try await data.startVerification(of: scheme + value)
            notice = "We sent a code to \(value)."
        } catch {
            self.error = WriteFailure.message(for: error)
        }
    }

    func verify(scheme: String, value: String, code: String) async -> Bool {
        guard let data else { return false }
        error = nil
        notice = nil
        do {
            try await data.verify(value: scheme + value, code: code)
            await load()
            return true
        } catch {
            self.error = WriteFailure.message(for: error)
            return false
        }
    }
}

struct EditProfilePage: View {
    let accountId: String
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()

    var body: some View {
        if let account = session.rellmAccounts.first(where: { $0.id == accountId }) {
            EditProfileForm(model: holder.model(session: session, account: account))
        } else {
            ContentUnavailableView("Sign in to edit your profile", systemImage: "person.crop.circle")
        }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: EditProfileModel?
        func model(session: NativeSession, account: RellmAccount) -> EditProfileModel {
            if let created { return created }
            let model = EditProfileModel(session: session, account: account)
            created = model
            return model
        }
    }
}

private struct EditProfileForm: View {
    @ObservedObject var model: EditProfileModel
    @EnvironmentObject private var session: NativeSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.barInset) private var barInset
    @State private var pickingAvatar = false
    @State private var changingPassword = false
    @State private var confirmingDelete = false
    @State private var emailCode = ""
    @State private var phoneCode = ""
    @State private var verifyingEmail = false
    @State private var verifyingPhone = false

    var body: some View {
        Group {
            if model.original == nil {
                if model.loadFailed {
                    ContentUnavailableView {
                        Label("Couldn't load your profile", systemImage: "exclamationmark.triangle")
                    } actions: {
                        Button("Try Again") { Task { await model.load() } }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                form
            }
        }
        .barTitle("Edit Profile")
        .navigationBarTitleDisplayMode(.inline)
        .barActions([model.hasChanges, model.saving]) {
            Button("Save") { Task { if await model.save() { dismiss() } } }
                .fontWeight(.semibold)
                .disabled(!model.hasChanges || model.saving)
        }
        .reportsError(model.error)
        .task { await model.load() }
    }

    private var form: some View {
        Form {
            Section("Picture") {
                HStack(spacing: 14) {
                    avatarView
                    VStack(alignment: .leading, spacing: 8) {
                        Button("Choose from My Media") { pickingAvatar = true }
                        if model.avatar != .removed && (model.original?.avatarMediaId != nil || model.avatar != .unchanged) {
                            Button("Remove", role: .destructive) { model.avatar = .removed }
                        }
                    }
                    .buttonStyle(.bordered)
                    .font(.subheadline)
                }
            }
            Section("About you") {
                TextField("Name", text: $model.realName)
                TextField("Username", text: $model.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Bio", text: $model.bio, axis: .vertical).lineLimit(3...10)
            }
            Section {
                Picker("Who can see your profile", selection: $model.visibility) {
                    ForEach(VisibilityChoice.allCases.filter { $0 != .direct }) { Text($0.label).tag($0) }
                }
                Toggle("Approve people who follow me", isOn: $model.approvesFollowers)
                Toggle("Friends can tag me without asking", isOn: $model.friendsTagFreely)
            } footer: {
                Text(model.visibility.summary)
            }
            contactSection(
                title: "Email", scheme: "mailto:", fields: $model.email, saved: model.original?.email, code: $emailCode, verifying: $verifyingEmail,
                keyboard: .emailAddress)
            contactSection(
                title: "Phone", scheme: "tel:", fields: $model.phone, saved: model.original?.phone, code: $phoneCode, verifying: $verifyingPhone,
                keyboard: .phonePad)
            if let notice = model.notice { Section { Label(notice, systemImage: "checkmark.circle").font(.footnote) } }
            Section("Security") {
                Button { changingPassword = true } label: { Label("Change Password", systemImage: "key") }
                NavigationLink { SessionsPage(account: model.account).pageBar() } label: { Label("Signed-In Devices", systemImage: "iphone.and.arrow.forward") }
            }
            Section {
                Button(role: .destructive) { confirmingDelete = true } label: {
                    // A form gives a label's icon the page's tint, whatever the button's role, so the icon says red itself.
                    Label { Text("Delete Account") } icon: { Image(systemName: "trash").foregroundStyle(.red) }
                }
                // On the button, not the form: the system points the confirmation at the view it is attached to.
                .confirmationDialog("Delete your account?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                    Button("Delete Account", role: .destructive) {
                        model.error = nil
                        Task {
                            guard let data = session.dataSource(host: model.account.host, account: model.account.id) else { return }
                            do {
                                try await data.deleteAccount(userId: model.account.userId)
                                // Back past the profile, which is gone too (`TabPage` closes this page with it), before the account goes.
                                session.deletedAccount = model.account
                                await session.accounts.forgetDeleted(accountId: model.account.id)
                                await session.reload()
                            } catch {
                                model.error = WriteFailure.message(for: error)
                            }
                        }
                    }
                } message: {
                    Text("This can't be undone.")
                }
            } footer: {
                Text("Deleting your account removes your posts, events and media from \(model.account.host). This can't be undone.")
            }
        }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .sheet(isPresented: $pickingAvatar) {
            // The same chooser a logo or a tab icon uses: tapping an image (or uploading a new one) picks it and closes the sheet.
            MediaChooserSheet(account: model.account, choice: .avatar, currentMediaId: model.currentAvatarMediaId) { model.avatar = .picked($0) }
        }
        .sheet(isPresented: $changingPassword) { PasswordSheet(account: model.account, hasPassword: model.original?.hasPassword ?? true) }
    }

    @ViewBuilder
    private var avatarView: some View {
        switch model.avatar {
        case .picked(let item):
            MediaThumbnail(item: item).frame(width: 72, height: 72).clipShape(Circle())
        case .removed:
            AvatarView(url: nil, name: model.realName.isEmpty ? model.username : model.realName, size: 72)
        case .unchanged:
            AvatarView(url: model.original?.author.avatarURL, name: model.realName.isEmpty ? model.username : model.realName, size: 72)
        }
    }

    @ViewBuilder
    private func contactSection(
        title: String, scheme: String, fields: Binding<ContactFields>, saved: ContactDetail?, code: Binding<String>, verifying: Binding<Bool>,
        keyboard: UIKeyboardType
    ) -> some View {
        Section(title) {
            TextField(title, text: fields.value)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !fields.wrappedValue.value.isEmpty {
                Picker("Who can see it", selection: fields.visibility) {
                    ForEach(VisibilityChoice.allCases.filter { $0 != .direct }) { Text($0.label).tag($0) }
                }
                Toggle("OK to send me codes and notices here", isOn: fields.consent)
                if let saved, saved.value == fields.wrappedValue.value.trimmingCharacters(in: .whitespacesAndNewlines) {
                    if saved.verified {
                        Label("Verified", systemImage: "checkmark.seal.fill").foregroundStyle(.green).font(.subheadline)
                        Toggle("Use to sign in", isOn: fields.useForSignIn)
                    } else {
                        Button {
                            verifying.wrappedValue = true
                            Task { await model.startVerification(scheme: scheme, value: saved.value) }
                        } label: {
                            Label("Send verification code", systemImage: "paperplane")
                        }
                        // The server only sends to an address that has agreed (saved with the switch above on).
                        .disabled(saved.consent != .contactConsentGranted)
                        if saved.consent != .contactConsentGranted {
                            Text("Turn on “OK to send me codes and notices here” and save first.").font(.footnote).foregroundStyle(.secondary)
                        }
                        if verifying.wrappedValue {
                            TextField("Code", text: code).keyboardType(.numberPad)
                            Button("Verify") {
                                Task {
                                    if await model.verify(scheme: scheme, value: saved.value, code: code.wrappedValue) {
                                        code.wrappedValue = ""
                                        verifying.wrappedValue = false
                                    }
                                }
                            }
                            .disabled(code.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                } else {
                    Text("Save to verify it.").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Sets a new password. An account that has one proves it with the current one; an account that doesn't confirms a code
/// sent to a verified phone or email.
private struct PasswordSheet: View {
    let account: RellmAccount
    let hasPassword: Bool
    @EnvironmentObject private var session: NativeSession
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var confirm = ""
    @State private var code = ""
    @State private var needsCode = false
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if hasPassword { SecureField("Current password", text: $current).textContentType(.password) }
                    SecureField("New password", text: $new).textContentType(.newPassword)
                    SecureField("New password again", text: $confirm).textContentType(.newPassword)
                    if needsCode { TextField("Code we sent you", text: $code).keyboardType(.numberPad) }
                } footer: {
                    if needsCode {
                        Text("To set a first password, enter the code we sent to your verified phone or email.")
                    } else if !hasPassword {
                        Text("This account has no password yet. We'll send a code to your verified phone or email to confirm it's you.")
                    }
                }
                Section {
                    Text("Changing your password signs out your other devices.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .errorPopover(message)
            .navigationTitle("Change Password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(needsCode ? "Confirm" : "Save") { Task { await save() } }
                        .disabled(busy || new.count < 8 || new != confirm || (hasPassword && current.isEmpty) || (needsCode && code.isEmpty))
                }
            }
        }
    }

    private func save() async {
        guard let data = session.dataSource(host: account.host, account: account.id) else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            switch try await data.changePassword(userId: account.userId, current: hasPassword ? current : nil, new: new, code: needsCode ? code : nil) {
            case .changed: dismiss()
            case .needsCode: needsCode = true
            case .codeCouldNotBeSent: message = "We couldn't send a code. Add and verify a phone or email on your profile first."
            }
        } catch {
            message = WriteFailure.message(for: error)
        }
    }
}

// MARK: - Signed-in devices

@MainActor
final class SessionsModel: ObservableObject {
    @Published private(set) var items: [SessionItem] = []
    @Published private(set) var loading = false
    /// Why the list couldn't be read (the page reads it again and again, so this stays a line in the list).
    @Published var error: String?
    /// What a rename or sign-out is about.
    enum Target: Equatable { case device(SessionItem.ID), others, inactive }
    /// What the last rename or sign-out was refused for, and what it was about.
    @Published private(set) var refused: (target: Target, message: String)?
    /// The inactive devices are being signed out, one after another: the button waits.
    @Published private(set) var signingOutInactive = false
    private let session: NativeSession
    let account: RellmAccount

    init(session: NativeSession, account: RellmAccount) {
        self.session = session
        self.account = account
    }

    /// Acts as exactly this account -- switched off or not: its devices stay signed in either way, and are the reader's to manage.
    private var data: RellmDataSource? {
        var data = session.dataSource(host: account.host, account: account.id)
        data?.includesSwitchedOff = true
        return data
    }

    /// Counts reads, so only the newest one's answer (or failure) is shown: a slower, older poll never lands over a refresh.
    private var loadSequence = 0

    func load() async {
        guard let data else { return }
        loadSequence += 1
        let sequence = loadSequence
        loading = true
        defer { if sequence == loadSequence { loading = false } }
        do {
            let latest = try await data.sessions()
            // A read whose task was cancelled (paused, another tab) after the reply arrived must not publish it.
            guard sequence == loadSequence, !Task.isCancelled else { return }
            if latest != items { withAnimation(Motion.smooth) { items = latest } }
            error = nil
        } catch {
            // A read cancelled because the page was left surfaces as a URLError, not a CancellationError: neither is a failure.
            guard !Task.isCancelled, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            guard sequence == loadSequence else { return }
            self.error = WriteFailure.message(for: error)
            // The account's session turned out to be over (the service has marked it): bring the page's copy of the book up to date.
            if case AccountError.sessionEnded = error { await session.reload() }
        }
    }

    private func run(_ target: Target, _ work: (RellmDataSource) async throws -> Void) async {
        guard let data else { return }
        refused = nil
        do {
            try await work(data)
        } catch {
            refused = (target, WriteFailure.message(for: error))
        }
        // After a failure too: some of several devices may have been signed out before it.
        await load()
    }

    /// `refused`, if it was about this.
    func refusal(of target: Target) -> String? { refused.flatMap { $0.target == target ? $0.message : nil } }

    func rename(_ item: SessionItem, to name: String) async { await run(.device(item.id)) { try await $0.renameSession(id: item.isThisDevice ? nil : item.id, to: name) } }
    func signOut(_ item: SessionItem) async { await run(.device(item.id)) { try await $0.signOutSession(id: item.id) } }
    func signOutOthers() async { await run(.others) { try await $0.signOutOtherSessions() } }
    func signOutInactive() async {
        guard !signingOutInactive else { return }
        signingOutInactive = true
        defer { signingOutInactive = false }
        await run(.inactive) { try await $0.signOutInactiveSessions() }
    }
}

/// An admin's view of every account's sessions on their server (`GetAccountSessions`, read-only): the web app's `/sessions` Admin
/// tab. Read again every 10 seconds while it is shown, as the web app polls.
@MainActor
final class AdminSessionsModel: ObservableObject {
    @Published private(set) var listing: AccountSessionsListing?
    @Published private(set) var loading = false
    @Published var error: String?
    private let session: NativeSession
    let account: RellmAccount

    init(session: NativeSession, account: RellmAccount) {
        self.session = session
        self.account = account
    }

    /// Counts reads, so only the newest one's answer (or failure) is shown: a slower, older poll never lands over a refresh.
    private var loadSequence = 0

    func load() async {
        guard let data = session.dataSource(host: account.host, account: account.id) else { return }
        loadSequence += 1
        let sequence = loadSequence
        loading = true
        defer { if sequence == loadSequence { loading = false } }
        do {
            let latest = try await data.accountSessions()
            guard sequence == loadSequence else { return }
            if latest != listing { withAnimation(Motion.smooth) { listing = latest } }
            error = nil
        } catch {
            // A read cancelled because the page or tab was left surfaces as a URLError, not a CancellationError: neither is a failure.
            guard !Task.isCancelled, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            guard sequence == loadSequence else { return }
            self.error = WriteFailure.message(for: error)
            // Access taken away (not a hiccup): what was privileged is no longer shown. An ended session also updates the book.
            if let rpc = error as? RPCError, rpc.isPermissionDenial {
                listing = nil
                await session.forgetAdminStatus(of: account)
            }
            if case AccountError.sessionEnded = error { listing = nil; await session.reload() }
        }
    }

    /// Reads the listing now and every 10 seconds until cancelled (the page leaves, or another tab is picked).
    func poll() async {
        while !Task.isCancelled {
            await load()
            try? await Task.sleep(for: .seconds(10))
        }
    }
}

struct SessionsPage: View {
    enum Tab: String, CaseIterable, Identifiable {
        case mine = "My Sessions", admin = "Admin"
        var id: String { rawValue }
    }

    let account: RellmAccount
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()
    @State private var renaming: SessionItem?
    @State private var newName = ""
    @State private var tab: Tab = .mine
    /// The admin listing's accounts that are unfolded (all start folded, as on the web).
    @State private var expanded: Set<String> = []

    var body: some View {
        let model = holder.model(session: session, account: account)
        let isAdmin = session.isAdmin(accountId: account.id)
        List {
            if isAdmin {
                Picker("Sessions", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
            if isAdmin && tab == .admin {
                adminRows(holder.adminModel(session: session, account: account))
            } else {
                mine(model)
            }
        }
        .barTitle(isAdmin ? tab.rawValue : "Signed-In Devices")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .task(id: isAdmin && tab == .admin) {
            guard isAdmin && tab == .admin else { return }
            await holder.adminModel(session: session, account: account).poll()
        }
        .refreshable {
            if isAdmin && tab == .admin {
                await holder.adminModel(session: session, account: account).load()
            } else {
                await model.load()
            }
        }
        .alert("Rename device", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") {
                if let item = renaming { Task { await model.rename(item, to: newName) } }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    /// Every account with sessions on the server, most recently active first, each folding open to its devices.
    @ViewBuilder
    private func adminRows(_ admin: AdminSessionsModel) -> some View {
        AdminSessionsRows(model: admin, expanded: $expanded)
    }

    private func mine(_ model: SessionsModel) -> some View {
        MySessionsRows(model: model, renaming: $renaming, newName: $newName)
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: SessionsModel?
        private var createdAdmin: AdminSessionsModel?
        func model(session: NativeSession, account: RellmAccount) -> SessionsModel {
            if let created { return created }
            let model = SessionsModel(session: session, account: account)
            created = model
            return model
        }

        func adminModel(session: NativeSession, account: RellmAccount) -> AdminSessionsModel {
            if let createdAdmin { return createdAdmin }
            let model = AdminSessionsModel(session: session, account: account)
            createdAdmin = model
            return model
        }
    }
}

/// A button that signs something out once the reader has said so: it asks `question` first.
struct SignOutButton: View {
    let title: String
    let question: SignOutQuestion
    let signOut: () async -> Void
    @State private var asking = false

    var body: some View {
        Button(title, role: .destructive) { asking = true }
            // (On the button, not the page: the system points the confirmation at the view it is attached to.)
            .confirmsSignOut(question, isPresented: $asking) { Task { await signOut() } }
    }
}

extension View {
    /// Asks before signing out (or disconnecting an account), in the words every client uses.
    func confirmsSignOut(_ question: SignOutQuestion, isPresented: Binding<Bool>, _ proceed: @escaping () -> Void) -> some View {
        confirmationDialog(question.heading, isPresented: isPresented, titleVisibility: .visible) {
            Button(question.action, role: .destructive, action: proceed)
        } message: {
            Text(question.message)
        }
    }
}

/// The reader's own devices (observing the model, so a load redraws them).
struct MySessionsRows: View {
    @ObservedObject var model: SessionsModel
    @Binding var renaming: SessionItem?
    @Binding var newName: String

    var body: some View {
        if let error = model.error { ErrorLine(message: error) }
        // One list for the devices and the buttons between them (which come and go with what they sign out), so that every change to it
        // animates: a row that is gone collapses and fades out.
        ForEach(SessionListRow.rows(model.items, now: Date())) { listed in
            switch listed {
            case .session(let item): row(item)
            case .signOutEverywhereElse:
                SignOutButton(title: SignOutQuestion.everywhereElse, question: question(listed)) { await model.signOutOthers() }
                    .reportsError(model.refusal(of: .others))
            case .signOutInactive:
                SignOutButton(title: SignOutQuestion.inactive, question: question(listed)) { await model.signOutInactive() }
                    .disabled(model.signingOutInactive)
                    .reportsError(model.refusal(of: .inactive))
            }
        }
        if model.loading && model.items.isEmpty { ProgressView().frame(maxWidth: .infinity) }
    }

    private func question(_ listed: SessionListRow) -> SignOutQuestion {
        SignOutQuestion(listed, account: "\(model.account.username)@\(model.account.host)")
    }

    private func row(_ item: SessionItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(item.shownName).font(.headline)
                if item.isThisDevice { Text("This device").font(.caption).padding(.horizontal, 6).padding(.vertical, 2).background(.green.opacity(0.2), in: Capsule()) }
                if item.thirdParty { Text("Another app").font(.caption).foregroundStyle(.secondary) }
            }
            if let active = item.lastActiveAt {
                Text("Last active \(active.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
            }
            if let push = SessionPush.summary(item.push) { Text(push).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button("Rename") {
                    newName = item.deviceName
                    renaming = item
                }
                if !item.isThisDevice {
                    SignOutButton(title: SignOutQuestion.action, question: question(.session(item))) { await model.signOut(item) }
                }
            }
            .font(.subheadline)
            .buttonStyle(.bordered)
        }
        .reportsError(model.refusal(of: .device(item.id)))
    }
}

/// The admin listing's rows (observing the model, so each poll redraws them).
struct AdminSessionsRows: View {
    @ObservedObject var model: AdminSessionsModel
    @Binding var expanded: Set<String>

    var body: some View {
        if let error = model.error { ErrorLine(message: error) }
        if let listing = model.listing {
            if listing.accounts.isEmpty {
                Text("No one is signed in.").foregroundStyle(.secondary)
            }
            ForEach(listing.accounts) { entry in
                DisclosureGroup(isExpanded: Binding(
                    get: { expanded.contains(entry.id) },
                    set: { open in if open { expanded.insert(entry.id) } else { expanded.remove(entry.id) } }
                )) {
                    ForEach(SessionItem.ordered(entry.sessions)) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(item.shownName).font(.subheadline.weight(.semibold))
                                if item.isThisDevice {
                                    Text("This device").font(.caption).padding(.horizontal, 6).padding(.vertical, 2).background(.green.opacity(0.2), in: Capsule())
                                }
                                if item.thirdParty { Text("Another app").font(.caption).foregroundStyle(.secondary) }
                            }
                            if let active = item.lastActiveAt {
                                Text("Last active \(active.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                            }
                            if let push = SessionPush.summary(item.push) { Text(push).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        AvatarView(url: entry.author.avatarURL, name: entry.author.name, size: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.author.handle.isEmpty ? entry.author.name : entry.author.handle).font(.subheadline.weight(.semibold)).lineLimit(1)
                            HStack(spacing: 4) {
                                Text(entry.sessions.count == 1 ? "1 session" : "\(entry.sessions.count) sessions")
                                if let active = entry.lastActiveAt { Text("· \(active.formatted(.relative(presentation: .named)))") }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if listing.hasMore {
                Text("Only the 100 most recently active accounts are shown.").font(.footnote).foregroundStyle(.secondary)
            }
        } else if model.loading {
            ProgressView().frame(maxWidth: .infinity)
        }
    }
}
