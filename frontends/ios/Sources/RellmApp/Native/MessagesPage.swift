import Combine
import SwiftUI

/// The reader's messages and tag approvals, for every account they have signed in. Asked for again every half minute
/// while the app is in use, when the page opens, and after anything the reader does here. (The web app holds a stream
/// open instead; the same `GetInbox` snapshot is what the stream starts with.)
@MainActor
final class InboxModel: ObservableObject {
    @Published private(set) var snapshots: [String: InboxSnapshot] = [:]
    @Published private(set) var failed: Set<String> = []
    @Published private(set) var loading = false
    @Published private(set) var hasLoaded = false
    /// The app is in front of the reader: only then is the inbox asked for on a timer.
    var isActive = true
    private weak var session: NativeSession?
    private var poller: Task<Void, Never>?
    private static let interval: Duration = .seconds(30)
    /// Which refresh is the latest, and how many local changes (read marks, resolved tags) each account has had: an answer
    /// that was asked for before either moved on is out of date and is dropped, so a slow poll can't bring back what the
    /// reader just read or resolved.
    private var generation = 0
    private var localChanges: [String: Int] = [:]

    func attach(_ session: NativeSession) { self.session = session }

    func startPolling() {
        poller?.cancel()
        poller = Task { [weak self] in
            while !Task.isCancelled {
                if self?.isActive == true { await self?.refresh() }
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    func stopPolling() {
        poller?.cancel()
        poller = nil
    }

    var unreadMessages: Int { snapshots.values.reduce(0) { $0 + $1.unreadMessages } }
    var pendingTags: Int { snapshots.values.reduce(0) { $0 + $1.pendingTags } }
    /// Unread notes on the reader's own subscriptions (their marker), and, for admins, on any subscription (their own marker).
    var unreadSubscriptionNotes: Int { snapshots.values.reduce(0) { $0 + $1.unreadSubscriptionNotes } }
    var unreadFulfillmentNotes: Int { snapshots.values.reduce(0) { $0 + $1.unreadFulfillmentNotes } }
    var badge: Int { unreadMessages + pendingTags + unreadSubscriptionNotes + unreadFulfillmentNotes }
    /// As in the web app, the Subscriptions and Fulfillment tabs only exist for readers who have any.
    var hasSubscriptions: Bool { snapshots.values.contains { !$0.subscriptions.isEmpty } }
    /// Any signed-in account that is an admin (even with no orders yet).
    var hasFulfillment: Bool { snapshots.values.contains { $0.isAdmin == true || !$0.fulfillment.isEmpty } }

    /// A subscription chat as it is now (it changes under an open page: a note arrives, a marker moves).
    func thread(_ id: String, accountId: String, admin: Bool) -> FulfillmentThread? {
        guard let snapshot = snapshots[accountId] else { return nil }
        return (admin ? snapshot.fulfillment : snapshot.subscriptions).first { $0.id == id }
    }

    /// Shows what the server answered for a subscription's chat at once, in both lists it may be in (an admin who is also
    /// the buyer sees it twice, each with its own read marker, so only the changed side's marker is taken).
    func replace(_ thread: FulfillmentThread, accountId: String, admin: Bool) {
        guard var snapshot = snapshots[accountId] else { return }
        localChanges[accountId, default: 0] += 1
        func merged(_ old: FulfillmentThread, isAdminList: Bool) -> FulfillmentThread {
            // A poll may already hold notes newer than this answer (which was asked for before they were written): those
            // stay, and only the answer's markers are taken.
            let pollIsNewer = thread.notes.count < old.notes.count
            var updated = pollIsNewer ? old : thread
            if isAdminList != admin {
                // The marker of the list not being changed stays what that list had.
                updated.notesLastRead = old.notesLastRead
                updated.adminNotesLastRead = old.adminNotesLastRead
            } else if pollIsNewer {
                updated.notesLastRead = thread.notesLastRead
                updated.adminNotesLastRead = thread.adminNotesLastRead
            }
            return updated
        }
        snapshot.subscriptions = snapshot.subscriptions.map { $0.id == thread.id ? merged($0, isAdminList: false) : $0 }
        snapshot.fulfillment = snapshot.fulfillment.map { $0.id == thread.id ? merged($0, isAdminList: true) : $0 }
        snapshots[accountId] = snapshot
    }

    private var adminCheckedAt: [String: Date] = [:]
    private static let adminRecheck: TimeInterval = 600

    func refresh() async {
        guard let session else { return }
        let accounts = session.rellmAccounts
        snapshots = snapshots.filter { id, _ in accounts.contains { $0.id == id } }
        failed = failed.filter { id in accounts.contains { $0.id == id } }
        guard !accounts.isEmpty else {
            hasLoaded = true
            return
        }
        generation += 1
        let mine = generation
        let changesAtStart = localChanges
        loading = true
        defer {
            if mine == generation { loading = false }
            hasLoaded = true
        }
        // Whether an account is an admin is asked again only now and then (it costs a request on every poll otherwise).
        var checking: Set<String> = []
        for account in accounts {
            let known = snapshots[account.id]?.isAdmin != nil
            if !known || Date().timeIntervalSince(adminCheckedAt[account.id] ?? .distantPast) > Self.adminRecheck {
                checking.insert(account.id)
            }
        }
        let checkingNow = checking
        await withTaskGroup(of: (String, InboxSnapshot?).self) { group in
            for account in accounts {
                group.addTask {
                    guard let data = await session.dataSource(host: account.host, account: account.id) else { return (account.id, nil) }
                    return (account.id, try? await data.inbox(checkAdmin: checkingNow.contains(account.id)))
                }
            }
            for await (id, snapshot) in group {
                // An account removed while this was in flight stays removed.
                guard session.rellmAccounts.contains(where: { $0.id == id }) else { continue }
                guard mine == generation, localChanges[id, default: 0] == changesAtStart[id, default: 0] else { continue }
                if var snapshot {
                    if snapshot.isAdmin == nil {
                        snapshot.isAdmin = snapshots[id]?.isAdmin  // not asked, or the lookup failed: keep what was learned
                    } else if checkingNow.contains(id) {
                        adminCheckedAt[id] = Date()
                    }
                    snapshots[id] = snapshot
                    failed.remove(id)
                } else {
                    failed.insert(id)
                }
            }
        }
    }

    /// Shows messages as read (or unread) at once; the server is told by the caller.
    func mark(_ ids: Set<String>, unread: Bool, accountId: String) {
        guard var snapshot = snapshots[accountId] else { return }
        localChanges[accountId, default: 0] += 1
        snapshot.threads = snapshot.threads.map { thread in
            var thread = thread
            thread.messages = thread.messages.map { message in
                var message = message
                if ids.contains(message.id) { message.read = !unread }
                return message
            }
            return thread
        }
        snapshots[accountId] = snapshot
    }

    func removeTag(_ tag: TagItem, accountId: String) {
        guard var snapshot = snapshots[accountId] else { return }
        localChanges[accountId, default: 0] += 1
        snapshot.tags.removeAll { $0.id == tag.id }
        snapshots[accountId] = snapshot
    }
}

enum MessagesTab: String, CaseIterable, Identifiable {
    case messages = "Messages", tags = "Tags", subscriptions = "Subscriptions", fulfillment = "Fulfillment"
    var id: String { rawValue }
}

/// The Messages page: conversations, and tags waiting for approval.
struct MessagesPage: View {
    @EnvironmentObject private var session: NativeSession
    @Environment(\.barInset) private var barInset
    @Environment(\.appTheme) private var theme
    @State private var tab: MessagesTab = .messages

    var body: some View {
        let inbox = session.inbox
        MessagesContent(inbox: inbox, tab: $tab)
            .environment(\.loadsRemoteImages, false)
            .contentMargins(.bottom, barInset, for: .scrollContent)
            .contentMargins(.bottom, barInset, for: .scrollIndicators)
            .barTitle("Messages")
            .navigationBarTitleDisplayMode(.inline)
            .barActions(session.rellmAccounts.isEmpty) {
                Button { session.composer = .message(host: nil, to: []) } label: { BarGlyph(systemName: "square.and.pencil") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("New message")
                    .disabled(session.rellmAccounts.isEmpty)
            }
            .task { await inbox.refresh() }
    }
}

struct MessagesContent: View {
    @ObservedObject var inbox: InboxModel
    @Binding var tab: MessagesTab
    @EnvironmentObject private var session: NativeSession
    @Environment(\.appTheme) private var theme

    var body: some View {
        let accounts = session.rellmAccounts
        if accounts.isEmpty {
            ContentUnavailableView {
                Label("Sign in to see your messages", systemImage: "envelope")
            } actions: {
                Button("Open Accounts") { withAnimation(.smooth) { session.accountsOpen = true } }
            }
        } else {
            List {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(shownTabs) { candidate in
                                MessagesTabChip(tab: candidate, selected: tab == candidate, count: count(candidate)) {
                                    withAnimation(.smooth) { tab = candidate }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .blocksTabSwipe()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                ForEach(accounts.filter(onShownTab)) { account in
                    Section(accounts.count > 1 ? "\(account.shownName) · \(account.host)" : "") {
                        if inbox.failed.contains(account.id) && inbox.snapshots[account.id] == nil {
                            Label("Couldn't load. Pull down to try again.", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
                        } else if let snapshot = inbox.snapshots[account.id] {
                            switch shownTab {
                            case .messages: messages(snapshot, account: account)
                            case .tags: tags(snapshot, account: account)
                            case .subscriptions: threads(snapshot.subscriptions, account: account, admin: false, empty: "No subscriptions")
                            case .fulfillment: threads(snapshot.fulfillment, account: account, admin: true, empty: "No subscriptions to fulfill")
                            }
                        } else {
                            ProgressView().frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .reportsScroll()
            .refreshable { await inbox.refresh() }
        }
    }

    /// The tabs there is something behind, as in the web app (Subscriptions and Fulfillment appear with a subscription / an order).
    private var shownTabs: [MessagesTab] {
        MessagesTab.allCases.filter { tab in
            switch tab {
            case .subscriptions: return inbox.hasSubscriptions
            case .fulfillment: return inbox.hasFulfillment
            default: return true
            }
        }
    }

    /// Fulfillment is the admin accounts' tab: another account's orders don't make a plain account's section an (empty) queue.
    private func onShownTab(_ account: RellmAccount) -> Bool {
        guard shownTab == .fulfillment, let snapshot = inbox.snapshots[account.id] else { return true }
        return snapshot.isAdmin == true || !snapshot.fulfillment.isEmpty
    }

    /// The selected tab, or Messages if its tab has gone (the last subscription ended).
    private var shownTab: MessagesTab { shownTabs.contains(tab) ? tab : .messages }

    private func count(_ tab: MessagesTab) -> Int {
        switch tab {
        case .messages: return inbox.unreadMessages
        case .tags: return inbox.pendingTags
        case .subscriptions: return inbox.unreadSubscriptionNotes
        case .fulfillment: return inbox.unreadFulfillmentNotes
        }
    }

    @ViewBuilder
    private func threads(_ threads: [FulfillmentThread], account: RellmAccount, admin: Bool, empty: String) -> some View {
        if threads.isEmpty {
            Text(empty).foregroundStyle(.secondary)
        } else {
            ForEach(threads) { thread in
                NavigationLink(value: AppRoute.fulfillmentThread(accountId: account.id, threadId: thread.id, admin: admin)) {
                    FulfillmentRow(thread: thread, readerId: account.userId, admin: admin)
                }
            }
        }
    }

    @ViewBuilder
    private func messages(_ snapshot: InboxSnapshot, account: RellmAccount) -> some View {
        if snapshot.threads.isEmpty {
            Text("No messages yet").foregroundStyle(.secondary)
        } else {
            ForEach(snapshot.threads) { thread in
                NavigationLink(value: AppRoute.messageThread(accountId: account.id, threadId: thread.id)) {
                    ThreadRow(thread: thread, viewerId: account.userId)
                }
            }
        }
    }

    @ViewBuilder
    private func tags(_ snapshot: InboxSnapshot, account: RellmAccount) -> some View {
        FriendTagSetting(account: account, current: snapshot.friendTagModeration)
        if snapshot.tags.isEmpty {
            Text("No tags").foregroundStyle(.secondary)
        } else {
            ForEach(snapshot.tags) { tag in TagRow(tag: tag, account: account) }
        }
    }
}

/// One tab of the Messages page: its name and what is waiting in it.
private struct MessagesTabChip: View {
    let tab: MessagesTab
    let selected: Bool
    let count: Int
    let action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(tab.rawValue)
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(selected ? theme.onBar.opacity(0.25) : theme.accent.opacity(0.2), in: Capsule())
                }
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(selected ? theme.onBar : theme.text)
            .background(selected ? theme.bar : Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(count > 0 ? "\(count) waiting" : "")
    }
}

private struct ThreadRow: View {
    let thread: MessageThread
    let viewerId: String

    var body: some View {
        let others = thread.others(excluding: viewerId)
        HStack(spacing: 12) {
            AvatarView(url: others.first?.avatarURL, name: others.first?.name ?? "?", size: 42)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(others.map(\.name).joined(separator: ", ")).font(.headline).lineLimit(1)
                    Spacer()
                    if let latest = thread.latest { Text(latest.createdAt, style: .relative).font(.caption).foregroundStyle(.secondary) }
                }
                if let subject = thread.subject { Text(subject).font(.subheadline.weight(.semibold)).lineLimit(1) }
                if let latest = thread.latest {
                    Text(latest.rawBody).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            if thread.unreadCount > 0 {
                Text("\(thread.unreadCount)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.accentColor, in: Capsule())
                    .accessibilityLabel("\(thread.unreadCount) unread")
            }
        }
    }
}

/// A conversation: its messages, newest at the bottom, and a box to reply.
struct MessageThreadPage: View {
    @Environment(\.inGlassPanel) private var inGlassPanel
    let account: RellmAccount
    let thread: MessageThread
    @EnvironmentObject private var session: NativeSession
    @Environment(\.appTheme) private var theme
    @StateObject private var holder = Holder()
    @State private var reply = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        let model = holder.model(session: session, account: account, thread: thread)
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if model.loading && model.messages.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                        // The history is read in pages and may be longer than the first ones: say so and offer the rest.
                        if model.hasOlder {
                            Button {
                                Task { await model.loadOlder() }
                            } label: {
                                if model.loadingOlder { ProgressView() } else { Text("Load older messages") }
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.loadingOlder)
                            .frame(maxWidth: .infinity)
                        }
                        ForEach(model.messages) { message in
                            MessageBubble(message: message, mine: message.sender?.id == account.userId).id(message.id)
                        }
                    }
                    .padding(12)
                }
                .reportsScroll()
                // Follows the newest message -- not the count, which older messages loaded above would change too.
                .onChange(of: model.messages.last?.id) { _, lastId in
                    if let lastId { withAnimation { proxy.scrollTo(lastId, anchor: .bottom) } }
                }
                // The history usually ends in the very message the inbox preview already showed, so the newest id doesn't change when
                // it lands above it: land on the newest message once it first loads (not on a later refresh that may have failed).
                .onChange(of: model.loadedHistory) { _, loaded in
                    if loaded, let lastId = model.messages.last?.id { proxy.scrollTo(lastId, anchor: .bottom) }
                }
            }
            // The reply box sits above the bottom bar and the mini player (the page runs under them), and above the keyboard.
            VStack(spacing: 0) {
                Divider()
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Message", text: $reply, axis: .vertical)
                        .lineLimit(1...5)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        Task { await send(model) }
                    } label: {
                        if sending { ProgressView() } else { Image(systemName: "paperplane.fill") }
                    }
                    .disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
                    .accessibilityLabel("Send")
                }
                .padding(10)
                if let error { ErrorLine(message: error).padding(.horizontal, 12).padding(.bottom, 8) }
            }
            .clearingBarAndKeyboard()
            // (On the popover's glass the reply box is a blur of it instead of a solid page color.)
            .background(inGlassPanel ? AnyShapeStyle(Material.ultraThinMaterial) : AnyShapeStyle(theme.background))
        }
        .barTitle(thread.others(excluding: account.userId).map(\.name).joined(separator: ", "))
        .navigationBarTitleDisplayMode(.inline)
        .barActions {
            Button { Task { await model.markLastUnread() } } label: { BarGlyph(systemName: "envelope.badge") }
                .buttonStyle(.plain)
                .accessibilityLabel("Mark as unread")
        }
        .panelMaximize(.messageThread(accountId: account.id, threadId: thread.id))
        .task { await model.load() }
    }

    private func send(_ model: ThreadModel) async {
        let others = thread.others(excluding: account.userId).map(\.id)
        guard let data = session.dataSource(host: account.host, account: account.id), !others.isEmpty else { return }
        sending = true
        error = nil
        defer { sending = false }
        do {
            try await data.sendMessage(to: others, subject: nil, body: reply)
            reply = ""
            await model.load(force: true)
            await session.inbox.refresh()
        } catch {
            self.error = WriteFailure.message(for: error)
        }
    }

    @MainActor
    final class ThreadModel: ObservableObject {
        @Published private(set) var messages: [MessageItem]
        @Published private(set) var loading = false
        @Published private(set) var loadingOlder = false
        /// Where the conversation's older messages continue (nil: what is shown reaches its start, or the history isn't loaded yet).
        @Published private(set) var older: RellmDataSource.MessageHistoryCursor?
        var hasOlder: Bool { older != nil }
        private let session: NativeSession
        private let account: RellmAccount
        private let groupId: String
        private var started = false
        /// Whether `messages` is the conversation's loaded history rather than only the inbox's preview of it.
        @Published private(set) var loadedHistory = false
        private var loadGeneration = 0
        private var appliedGeneration = 0
        private var inFlight = 0

        init(session: NativeSession, account: RellmAccount, thread: MessageThread) {
            self.session = session
            self.account = account
            self.groupId = thread.id
            messages = thread.messages
        }

        func load(force: Bool = false) async {
            if started && !force { return }
            started = true
            guard let data = session.dataSource(host: account.host, account: account.id) else { return }
            // Loads can overlap (the first one, and the refresh after a reply). A load applies its answer unless a *later-started*
            // load has already applied one (that one saw the conversation more recently): so a slow, older answer can't put its
            // stale view over a newer one, but isn't thrown away either when the newer load failed.
            loadGeneration += 1
            let generation = loadGeneration
            inFlight += 1
            loading = true
            defer {
                inFlight -= 1
                loading = inFlight > 0
            }
            let result = try? await data.messageHistory(groupId: groupId)
            guard generation > appliedGeneration else { return }
            if let loaded = result, !loaded.messages.isEmpty {
                let fresh = Set(loaded.messages.map(\.id))
                let heldOlder = messages.filter { !fresh.contains($0.id) }
                if loadedHistory, heldOlder.count < messages.count {
                    // A refresh (after a reply, say) brings the newest messages: keep the older ones already loaded above them, and
                    // where the history continues from them, rather than starting over from the newest 2,000. (Only when the two
                    // overlap -- with no overlap, more than a refresh's worth arrived in between and what is held no longer joins
                    // up with what was fetched, so the fetched history stands alone.)
                    messages = heldOlder + loaded.messages
                    if heldOlder.isEmpty { older = loaded.older }
                } else {
                    messages = loaded.messages
                    older = loaded.older
                }
                loadedHistory = true
                appliedGeneration = generation
            }
            await markRead()
        }

        /// The next stretch of older messages, put above what is shown.
        func loadOlder() async {
            guard let cursor = older, !loadingOlder,
                let data = session.dataSource(host: account.host, account: account.id)
            else { return }
            loadingOlder = true
            defer { loadingOlder = false }
            guard let loaded = try? await data.messageHistory(groupId: groupId, from: cursor) else { return }
            // Already in the server's order (oldest first): put what's new above what is shown, no re-sorting on whole seconds.
            let known = Set(messages.map(\.id))
            messages = loaded.messages.filter { !known.contains($0.id) } + messages
            older = loaded.older
            await markRead()
        }

        /// Opening a conversation reads what is in it.
        private func markRead() async {
            let unread = Set(messages.filter { !$0.read && $0.sender?.id != account.userId }.map(\.id))
            guard !unread.isEmpty, let data = session.dataSource(host: account.host, account: account.id) else { return }
            if (try? await data.markMessages(Array(unread), unread: false)) != nil {
                session.inbox.mark(unread, unread: false, accountId: account.id)
                messages = messages.map { message in
                    var message = message
                    if unread.contains(message.id) { message.read = true }
                    return message
                }
            }
        }

        func markLastUnread() async {
            guard let last = messages.last(where: { $0.sender?.id != account.userId }),
                let data = session.dataSource(host: account.host, account: account.id)
            else { return }
            if (try? await data.markMessages([last.id], unread: true)) != nil {
                session.inbox.mark([last.id], unread: true, accountId: account.id)
            }
        }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: ThreadModel?
        private var forwarding: AnyCancellable?
        func model(session: NativeSession, account: RellmAccount, thread: MessageThread) -> ThreadModel {
            if let created { return created }
            let model = ThreadModel(session: session, account: account, thread: thread)
            created = model
            // The page observes this holder, not the model: pass the model's changes (loaded history, the "older" button, its
            // spinner) on, so the page redraws for them even when no inbox update does.
            forwarding = model.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
            return model
        }
    }
}

private struct MessageBubble: View {
    let message: MessageItem
    let mine: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                if !mine, let sender = message.sender { Text(sender.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                VStack(alignment: .leading, spacing: 4) {
                    if let subject = message.subject { Text(subject).font(.subheadline.weight(.semibold)) }
                    RichBlocksView(blocks: message.body).environment(\.loadsRemoteImages, false)
                }
                .padding(10)
                .background(mine ? theme.accent.opacity(0.18) : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                Text(message.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute()).font(.caption2).foregroundStyle(.secondary)
            }
            if !mine { Spacer(minLength: 40) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A person tagged someone (maybe the reader) in a post: the reader approves or turns it away.
private struct TagRow: View {
    let tag: TagItem
    let account: RellmAccount
    @EnvironmentObject private var session: NativeSession
    @Environment(\.openRoute) private var openRoute
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let by = tag.taggedBy {
                Text("\(by.name) tagged \(tag.taggedUser.id == account.userId ? "you" : tag.taggedUser.name)").font(.subheadline.weight(.semibold))
            }
            if let post = tag.post {
                VStack(alignment: .leading, spacing: 4) {
                    if let title = post.title { Text(title).font(.headline) }
                    if !post.content.isEmpty { RichBlocksView(blocks: post.content).lineLimit(4).environment(\.loadsRemoteImages, false) }
                }
                .contentShape(Rectangle())
                .onTapGesture { openRoute(.post(host: account.host, id: tag.postId)) }
            } else {
                Button("View post") { openRoute(.post(host: account.host, id: tag.postId)) }.font(.subheadline)
            }
            if tag.isPending && tag.taggedUser.id == account.userId {
                HStack {
                    Button { Task { await answer(true) } } label: { Label("Approve", systemImage: "checkmark") }.buttonStyle(.borderedProminent)
                    Button(role: .destructive) { Task { await answer(false) } } label: { Label("Reject", systemImage: "xmark") }.buttonStyle(.bordered)
                    if busy { ProgressView() }
                }
                .font(.subheadline)
            } else {
                Text(tag.moderation.label).font(.caption).foregroundStyle(.secondary)
            }
            if let error { ErrorLine(message: error) }
        }
        .padding(.vertical, 4)
    }

    private func answer(_ approve: Bool) async {
        guard let data = session.dataSource(host: account.host, account: account.id) else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await data.answerTag(tag, approve: approve)
            session.inbox.removeTag(tag, accountId: account.id)
            await session.inbox.refresh()
        } catch {
            self.error = WriteFailure.message(for: error)
        }
    }
}

/// Whether friends (people the reader follows and who follow back) can tag them without asking.
private struct FriendTagSetting: View {
    let account: RellmAccount
    let current: Rellm_Moderation
    @EnvironmentObject private var session: NativeSession
    @State private var allowsFriends = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Let friends tag me without asking", isOn: $allowsFriends)
                .onChange(of: allowsFriends) { _, on in
                    guard on != (current == .unmoderated) else { return }
                    Task { await save(on) }
                }
            if let error { ErrorLine(message: error) }
        }
        .onAppear { allowsFriends = current == .unmoderated }
    }

    private func save(_ allows: Bool) async {
        guard let data = session.dataSource(host: account.host, account: account.id) else { return }
        var change = ProfileChange()
        change.friendTagModeration = allows ? .unmoderated : .pending
        error = nil
        do {
            _ = try await data.updateProfile(change)
            await session.inbox.refresh()
        } catch {
            self.error = WriteFailure.message(for: error)
            allowsFriends = !allows
        }
    }
}
