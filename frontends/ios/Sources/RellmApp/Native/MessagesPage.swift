import Combine
import SwiftUI

/// The reader's messages and tag approvals, for every account they have signed in -- kept live by one `StreamInbox` stream per
/// account, as the web app's `Shared.InboxStreams` does (`InboxStream.swift`: a snapshot, then an event per change, resumed from
/// the last cursor after a reconnect). An account whose stream isn't delivering -- still connecting, between reconnects, or on a
/// server too old to have `StreamInbox` -- is read with `GetInbox` instead: every half minute while the app is in use, when the
/// page opens, and after anything the reader does here.
@MainActor
final class InboxModel: ObservableObject {
    @Published var snapshots: [String: InboxSnapshot] = [:]
    @Published private(set) var failed: Set<String> = []
    @Published private(set) var loading = false
    @Published private(set) var hasLoaded = false
    /// The app is in front of the reader: only then is the inbox asked for on a timer, and the streams are closed a minute after it
    /// stops being (a glance at the app switcher costs no reconnect).
    var isActive = true {
        didSet {
            guard isActive != oldValue else { return }
            pauseTask?.cancel()
            pauseTask = nil
            if isActive {
                syncStreams()
            } else {
                pauseTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(60))
                    guard !Task.isCancelled, let self else { return }
                    self.pauseTask = nil
                    self.syncStreams()
                }
            }
        }
    }
    private var pauseTask: Task<Void, Never>?
    private weak var session: NativeSession?
    private var poller: Task<Void, Never>?
    private static let interval: Duration = .seconds(30)
    /// Which refresh is the latest, and how many local changes (read marks, resolved tags) each account has had: an answer
    /// that was asked for before either moved on is out of date and is dropped, so a slow poll can't bring back what the
    /// reader just read or resolved.
    private var generation = 0
    private var localChanges: [String: Int] = [:]

    /// Every read/unread the reader makes, for the other views of the same conversation (the popover's thread and the page it
    /// was maximized into each hold a `ThreadModel`; a write in one must show in the other).
    struct ReadChange { let ids: Set<String>; let unread: Bool; let accountId: String; let source: ObjectIdentifier? }
    let readChanges = PassthroughSubject<ReadChange, Never>()

    // MARK: Read state shared by every view of a conversation
    //
    // The popover's thread and the page it was maximized into each hold a `ThreadModel`; what the reader does to a message's read
    // state is kept here, per account, so the two agree: a ledger of the last read/unread written for a message (a history read
    // that began before it mustn't put its older state over it, even for a message that wasn't loaded yet when it was written),
    // the messages the reader has chosen to keep unread, and one queue for the writes, so a "mark unread" in one view can't be
    // overtaken by an automatic read from the other.
    private(set) var ledgerRevision = 0
    private var ledger: [String: [String: (read: Bool, revision: Int)]] = [:]
    private static let ledgerLimit = 4000
    private var keptUnread: [String: [String: Int]] = [:]
    private var lastWrite: [String: Task<Void, Never>] = [:]

    /// What was last written for a message after `revision` (nil: nothing since).
    func writtenRead(_ id: String, accountId: String, after revision: Int) -> Bool? {
        guard let entry = ledger[accountId]?[id], entry.revision > revision else { return nil }
        return entry.read
    }

    private func recordWrite(_ ids: Set<String>, read: Bool, accountId: String) {
        ledgerRevision += 1
        var entries = ledger[accountId] ?? [:]
        for id in ids { entries[id] = (read, ledgerRevision) }
        if entries.count > Self.ledgerLimit {
            // Bounded: what only a very old history read could still need goes first.
            let keep = entries.sorted { $0.value.revision > $1.value.revision }.prefix(Self.ledgerLimit / 2)
            entries = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        ledger[accountId] = entries
    }

    /// The reader chose to keep this message unread: no view marks it read until every view that chose that lets go.
    func keepUnread(_ id: String, accountId: String) { keptUnread[accountId, default: [:]][id, default: 0] += 1 }
    func releaseUnread(_ id: String, accountId: String) {
        guard let count = keptUnread[accountId]?[id] else { return }
        if count <= 1 { keptUnread[accountId]?[id] = nil } else { keptUnread[accountId]?[id] = count - 1 }
    }
    func isKeptUnread(_ id: String, accountId: String) -> Bool { keptUnread[accountId]?[id] != nil }

    /// Runs a read-state write after the ones before it for the account, in whichever view they were made.
    func serializedWrite(accountId: String, _ work: @escaping @MainActor () async -> Bool) async -> Bool {
        let previous = lastWrite[accountId]
        let result = Task { @MainActor () -> Bool in
            await previous?.value
            return await work()
        }
        lastWrite[accountId] = Task { _ = await result.value }
        return await result.value
    }

    func attach(_ session: NativeSession) { self.session = session }

    // MARK: Live streams

    private struct LiveStream {
        let task: Task<Void, Never>
        let host: String
        let generation: Int
    }
    private var streams: [String: LiveStream] = [:]
    /// Each account's inbox as its stream told it, and where to resume from -- kept while a stream is paused or reconnecting.
    private var streamStates: [String: InboxState] = [:]
    private var cursors: [String: Date] = [:]
    /// Accounts whose current connection has delivered: their inbox comes from the stream, not from `refresh()`.
    private(set) var live: Set<String> = []
    /// Accounts on a server without `StreamInbox` (until they sign in again).
    private var unsupported: Set<String> = []
    private var streamGeneration = 0
    /// The generation whose showing is waiting out its 150 ms, per account (a replacement stream's own showing never reads as the old one's).
    private var publishing: [String: Int] = [:]
    private var publishSequence: [String: Int] = [:]
    private var appliedSequence: [String: Int] = [:]

    /// Opens a stream for each signed-in, enabled account (while the app is in use, or less than a minute after it stopped being),
    /// and closes those of accounts that are gone. Called when the accounts change and when the app comes and goes.
    func syncStreams() {
        guard let session else { return }
        let accounts = session.rellmAccounts
        let paused = !isActive && pauseTask == nil
        let wanted = paused ? [] : accounts
        for (id, stream) in streams where !wanted.contains(where: { $0.id == id && $0.host == stream.host }) {
            stream.task.cancel()
            streams[id] = nil
            live.remove(id)
        }
        for id in Set(streamStates.keys).union(cursors.keys).union(unsupported) where !accounts.contains(where: { $0.id == id }) {
            streamStates[id] = nil
            cursors[id] = nil
            unsupported.remove(id)
        }
        for account in wanted where streams[account.id] == nil && !unsupported.contains(account.id) {
            guard let endpoint = ServerEndpoint(account.host) else { continue }
            streamGeneration += 1
            let generation = streamGeneration
            let connection = InboxStreamConnection(accounts: session.accounts, rpc: session.rpc, accountId: account.id, endpoint: endpoint)
            let task = Task { [weak self] in
                guard let self else { return }
                await self.runStream(connection, generation: generation)
            }
            streams[account.id] = LiveStream(task: task, host: account.host, generation: generation)
        }
    }

    private func isCurrent(_ accountId: String, _ generation: Int) -> Bool { streams[accountId]?.generation == generation }

    /// One account's stream, reconnecting by the web app's rules (`InboxStreamPolicy`) until it is closed.
    private func runStream(_ connection: InboxStreamConnection, generation: Int) async {
        let accountId = connection.accountId
        var failures = 0
        while !Task.isCancelled, isCurrent(accountId, generation) {
            let resume = streamStates[accountId] != nil ? cursors[accountId] : nil
            let end = await connection.run(resumeFrom: resume) { [weak self] frame in
                await self?.receive(frame, accountId: accountId, generation: generation)
            }
            guard !Task.isCancelled, isCurrent(accountId, generation) else { return }
            live.remove(accountId)
            failures = end.delivered ? 0 : failures + 1
            switch InboxStreamPolicy.next(after: end, failures: failures) {
            case .reconnect:
                continue
            case .wait(let seconds):
                try? await Task.sleep(for: .seconds(seconds))
            case .unsupported:
                unsupported.insert(accountId)
                streams[accountId] = nil
                return
            case .sessionEnded:
                streams[accountId] = nil
                await session?.reload()
                return
            }
        }
    }

    private func receive(_ frame: Rellm_InboxFrame, accountId: String, generation: Int) {
        guard isCurrent(accountId, generation) else { return }
        if frame.hasCursor { cursors[accountId] = frame.cursor.date }
        var changed = !live.contains(accountId)
        live.insert(accountId)
        if frame.hasSnapshot {
            streamStates[accountId] = InboxState(frame.snapshot)
            changed = true
        }
        if frame.hasEvent, var state = streamStates[accountId] {
            state.apply(frame.event)
            streamStates[accountId] = state
            changed = true
        }
        if changed, streamStates[accountId] != nil { schedulePublish(accountId, generation: generation) }
    }

    /// Shows the stream's state, at most every 150 ms however fast its frames come (a resumed stream replays a burst of events,
    /// and each showing re-reads every message's Markdown).
    private func schedulePublish(_ accountId: String, generation: Int) {
        guard publishing[accountId] != generation else { return }
        publishing[accountId] = generation
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            await self?.publish(accountId, generation: generation)
        }
    }

    private func publish(_ accountId: String, generation: Int) async {
        // (An older stream's showing, finding a newer one waiting, leaves that one's flag alone.)
        if publishing[accountId] == generation { publishing[accountId] = nil }
        guard isCurrent(accountId, generation), let state = streamStates[accountId], let session,
              let account = session.rellmAccounts.first(where: { $0.id == accountId }),
              let data = session.dataSource(host: account.host, account: accountId)
        else { return }
        publishSequence[accountId, default: 0] += 1
        let sequence = publishSequence[accountId]!
        let checkAdmin = state.inbox.fulfillmentSubscriptions.isEmpty && needsAdminCheck(accountId)
        var snapshot = await data.snapshot(of: state.inbox, checkAdmin: checkAdmin)
        // A slower showing of an older state never lands over a newer one, nor over a closed stream.
        guard isCurrent(accountId, generation), sequence > appliedSequence[accountId, default: 0],
              session.rellmAccounts.contains(where: { $0.id == accountId })
        else { return }
        appliedSequence[accountId] = sequence
        if snapshot.isAdmin == nil {
            snapshot.isAdmin = snapshots[accountId]?.isAdmin
        } else if checkAdmin {
            adminCheckedAt[accountId] = Date()
        }
        snapshots[accountId] = withRecentWrites(snapshot, accountId: accountId)
        failed.remove(accountId)
        hasLoaded = true
    }

    private func needsAdminCheck(_ accountId: String) -> Bool {
        snapshots[accountId]?.isAdmin == nil || Date().timeIntervalSince(adminCheckedAt[accountId] ?? .distantPast) > Self.adminRecheck
    }

    // What the reader just did, laid over what a stream shows until the server's own event for it has had time to arrive: a frame
    // already on its way when the reader read a message or resolved a tag would otherwise show the old state for a moment.
    private var recentReads: [String: [String: (read: Bool, at: Date)]] = [:]
    private var recentTagRemovals: [String: [String: Date]] = [:]
    private static let recentWriteWindow: TimeInterval = 5

    private func withRecentWrites(_ snapshot: InboxSnapshot, accountId: String) -> InboxSnapshot {
        let cutoff = Date().addingTimeInterval(-Self.recentWriteWindow)
        recentReads[accountId] = recentReads[accountId]?.filter { $0.value.at > cutoff }
        recentTagRemovals[accountId] = recentTagRemovals[accountId]?.filter { $0.value > cutoff }
        var snapshot = snapshot
        if let reads = recentReads[accountId], !reads.isEmpty {
            snapshot.threads = snapshot.threads.map { thread in
                var thread = thread
                thread.messages = thread.messages.map { message in
                    var message = message
                    if let write = reads[message.id] { message.read = write.read }
                    return message
                }
                return thread
            }
        }
        if let removed = recentTagRemovals[accountId], !removed.isEmpty {
            snapshot.tags.removeAll { removed[$0.id] != nil }
        }
        return snapshot
    }

    /// What the reader just did is laid over the stream's state only for `recentWriteWindow`; the stream is shown again once it is
    /// over, so a change another device made meanwhile (reversing that read, say) isn't hidden until the next frame happens by.
    private func showStreamAfterRecentWrites(_ accountId: String) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.recentWriteWindow + 0.25))
            // (Only while the stream is what the account is shown from: once it has dropped and polling answers for it, an older
            // stream state must not replace the newer poll.)
            guard let self, let generation = self.streams[accountId]?.generation, self.streamStates[accountId] != nil,
                self.live.contains(accountId)
            else { return }
            self.schedulePublish(accountId, generation: generation)
        }
    }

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
        let signedIn = session.rellmAccounts
        snapshots = snapshots.filter { id, _ in signedIn.contains { $0.id == id } }
        failed = failed.filter { id in signedIn.contains { $0.id == id } }
        // An account whose stream is delivering is already up to date.
        let accounts = signedIn.filter { !live.contains($0.id) }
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
                // An account removed while this was in flight stays removed, and one whose stream began delivering meanwhile
                // keeps what the stream says.
                guard session.rellmAccounts.contains(where: { $0.id == id }), !live.contains(id) else { continue }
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
    func mark(_ ids: Set<String>, unread: Bool, accountId: String, source: ObjectIdentifier? = nil) {
        recordWrite(ids, read: !unread, accountId: accountId)
        let now = Date()
        for id in ids { recentReads[accountId, default: [:]][id] = (!unread, now) }
        showStreamAfterRecentWrites(accountId)
        readChanges.send(ReadChange(ids: ids, unread: unread, accountId: accountId, source: source))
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
        recentTagRemovals[accountId, default: [:]][tag.id] = Date()
        showStreamAfterRecentWrites(accountId)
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
            .hidesMessagesButton()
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
                Button("Open Accounts") { withAnimation(Motion.panel) { session.accountsOpen = true } }
            }
        } else {
            List {
                Section {
                    TabChipRow(tabs: shownTabs, selected: shownTab, count: count) { candidate in
                        withAnimation(.smooth) { tab = candidate }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                }
                ForEach(accounts.filter(onShownTab)) { account in
                    // (No header at all with one account: an empty one still leaves a wide gap above the rows.)
                    Section {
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
                    } header: {
                        if accounts.count > 1 { Text("\(account.shownName) · \(account.host)") }
                    }
                }
            }
            .listSectionSpacing(.compact)
            .environment(\.defaultMinListHeaderHeight, 0)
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

/// Where the chip row's content is inside its scroll view (for the edge fades).
private struct ChipRowMetrics: PreferenceKey, Equatable {
    var width: CGFloat = 0
    var minX: CGFloat = 0
    static var defaultValue: ChipRowMetrics { ChipRowMetrics() }
    static func reduce(value: inout ChipRowMetrics, nextValue: () -> ChipRowMetrics) { value = nextValue() }
}

/// The tabs as chips in a row that scrolls sideways when they don't all fit. The edge with more behind it fades out -- so a
/// tab cut off at the right (Fulfillment, for an admin) reads as "scroll for more" -- and the selected chip is scrolled into view.
private struct TabChipRow: View {
    let tabs: [MessagesTab]
    let selected: MessagesTab
    let count: (MessagesTab) -> Int
    let select: (MessagesTab) -> Void
    @State private var viewport: CGFloat = 0
    @State private var metrics = ChipRowMetrics()
    private static let space = "messages-chip-row"
    private static let fade: CGFloat = 36

    var body: some View {
        let hiddenLeft = metrics.minX < -4
        // (Not until the row's own width is known, or it reads as overflowing on its first pass.)
        let hiddenRight = viewport > 0 && metrics.width + metrics.minX > viewport + 4
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tabs) { candidate in
                        MessagesTabChip(tab: candidate, selected: selected == candidate, count: count(candidate)) { select(candidate) }
                            .id(candidate)
                    }
                }
                .padding(.horizontal, 16)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: ChipRowMetrics.self,
                            value: ChipRowMetrics(width: proxy.size.width, minX: proxy.frame(in: .named(Self.space)).minX))
                    })
            }
            .coordinateSpace(name: Self.space)
            // measurement-ok: only fades the row's edges; sizes nothing.
            .onPreferenceChange(ChipRowMetrics.self) { metrics = $0 }
            .onChange(of: selected) { _, new in withAnimation(.smooth) { reader.scrollTo(new, anchor: .center) } }
        }
        .background(
            GeometryReader { proxy in
                // measurement-ok: only fades the row's edges; sizes nothing.
                Color.clear.onChange(of: proxy.size.width, initial: true) { _, width in viewport = width }
            })
        .mask(
            HStack(spacing: 0) {
                LinearGradient(colors: [hiddenLeft ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Self.fade)
                Color.black
                LinearGradient(colors: [.black, hiddenRight ? .clear : .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Self.fade)
            }
            // (On the fades alone: around the whole row they animated the chips' layout too.)
            .animation(.smooth(duration: 0.2), value: hiddenLeft)
            .animation(.smooth(duration: 0.2), value: hiddenRight)
        )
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
                        .background(selected ? theme.onBar.opacity(0.25) : theme.anchor.opacity(0.2), in: Capsule())
                }
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 11).padding(.vertical, 6)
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
                    Text(others.map(\.name).joined(separator: ", ")).font(thread.unreadCount > 0 ? .headline.weight(.bold) : .headline).lineLimit(1)
                    Spacer()
                    if let latest = thread.latest { Text(latest.createdAt, style: .relative).font(.caption).foregroundStyle(.secondary) }
                }
                if let subject = thread.subject { Text(subject).font(.subheadline.weight(.semibold)).lineLimit(1) }
                if let latest = thread.latest {
                    Text(latest.rawBody).font(.subheadline).foregroundStyle(thread.unreadCount > 0 ? Color.primary : Color.secondary).lineLimit(2)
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
    @Environment(\.tabIsFront) private var tabIsFront
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var holder = Holder()
    @State private var reply = ""
    @State private var sending = false
    @State private var error: String?
    /// What the messages measure (see `ThreadExtent`).
    @State private var extent = ThreadExtent()
    @State private var pushed = false
    @State private var few = !Repro.keeps("all")
    @State private var off = Repro.off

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
                        ForEach(few && !pushed ? Array(model.messages.suffix(8)) : model.messages) { message in
                            let mine = message.sender?.id == account.userId
                            MessageBubble(message: message, mine: mine, unread: !message.read) {
                                Task {
                                    if message.read { await model.markUnread(message.id) } else { await model.markReadNow(message.id) }
                                }
                            }
                            .id(message.id)
                            // A message counts as read once it has been on screen for a few seconds (as in the web app), not
                            // the moment the conversation opens.
                            .onAppear { model.appeared(message.id) }
                            .onDisappear { model.disappeared(message.id) }
                        }
                    }
                    .padding(12)
                    .background(GeometryReader { Color.clear.preference(key: ThreadContentHeightKey.self, value: $0.size.height) })
                }
                .reproIf("scroll", off) { $0.reportsScroll() }
                .background(GeometryReader { Color.clear.preference(key: ThreadViewportHeightKey.self, value: $0.size.height) })
                // measurement-ok: kept in a plain object, not state.
                .onPreferenceChange(ThreadContentHeightKey.self) { [extent] in extent.content = $0 }
                // measurement-ok: kept in a plain object, not state.
                .onPreferenceChange(ThreadViewportHeightKey.self) { [extent] in extent.viewport = $0 }
                // A conversation sits at the bottom, as in any chat: a short one hugs the reply box instead of hanging from the top, and
                // a long one opens at its newest message -- also when the history lands above the preview the inbox already showed (the
                // newest id doesn't change then) or older messages are loaded. The anchor holds the bottom edge through size changes.
                .reproIf("anchor", off) { $0.defaultScrollAnchor(.bottom) }
                // Follows a new newest message (not the count, which older messages loaded above would change too) -- but only when
                // there is something to scroll: on a conversation that fits, scrolling its last message "to the bottom" moved the
                // content away from its anchor until the first touch put it back (the glitch on first scroll).
                .onChange(of: model.messages.last?.id) { _, lastId in
                    if extent.canScroll, let lastId { withAnimation { proxy.scrollTo(lastId, anchor: .bottom) } }
                }
            }
            // The reply box sits above the bottom bar and the mini player (the page runs under them), and above the keyboard.
            VStack(spacing: 0) {
                Divider()
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Message", text: $reply, axis: off.contains("field") ? .horizontal : .vertical)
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
                // (A failed reply and a failed "Mark as unread" are each shown: one doesn't hide the other.)
                if let error { ErrorLine(message: error).padding(.horizontal, 12).padding(.bottom, 8) }
                if let markError = model.markError { ErrorLine(message: markError).padding(.horizontal, 12).padding(.bottom, 8) }
            }
            .clearingBarAndKeyboard()
            // (On the popover's glass the reply box is a blur of it instead of a solid page color.)
            .background(inGlassPanel ? AnyShapeStyle(Material.ultraThinMaterial) : AnyShapeStyle(theme.background))
        }
        .barTitle(thread.others(excluding: account.userId).map(\.name).joined(separator: ", "))
        .navigationBarTitleDisplayMode(.inline)
        .hidesMessagesButton()
        .panelMaximize(.messageThread(accountId: account.id, threadId: thread.id))
        .task { await model.load() }
        .task { try? await Task.sleep(for: .milliseconds(2500)); pushed = true }
        // The inbox has a message this page doesn't (one arrived while it was open, or behind a tapped notification).
        .onChange(of: thread.latest?.id) { _, latest in
            if let latest, !model.messages.contains(where: { $0.id == latest }) { Task { await model.load(force: true) } }
        }
        // Nothing is read while the app isn't in front of the reader; messages still on screen start their time again.
        // (Nor while its tab isn't the one showing, something is laid over it, or its popover is closed: a thread stays built
        // there -- `tabIsFront`.)
        .onChange(of: scenePhase) { _, phase in model.setActive(phase == .active && tabIsFront) }
        .onChange(of: tabIsFront) { _, front in model.setActive(scenePhase == .active && front) }
        .onDisappear { model.setActive(false) }
        .onAppear { model.setActive(scenePhase == .active && tabIsFront) }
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
        /// Why the last "Mark as unread" didn't go through (nil: it did, or none was tried).
        @Published private(set) var markError: String?
        /// Where the conversation's older messages continue (nil: what is shown reaches its start, or the history isn't loaded yet).
        @Published private(set) var older: RellmDataSource.MessageHistoryCursor?
        var hasOlder: Bool { older != nil }
        private let session: NativeSession
        private let account: RellmAccount
        private let groupId: String
        private var started = false
        private var readChangeSubscription: AnyCancellable?
        /// Whether `messages` is the conversation's loaded history rather than only the inbox's preview of it.
        @Published private(set) var loadedHistory = false
        private var loadGeneration = 0
        private var appliedGeneration = 0
        private var inFlight = 0
        private let opened = ContinuousClock.now

        init(session: NativeSession, account: RellmAccount, thread: MessageThread) {
            self.session = session
            self.account = account
            self.groupId = thread.id
            messages = thread.messages
            // A read or unread made in another view of this conversation: shown here too, and newer than any history read still
            // on its way (the inbox's ledger). Ours already applied itself.
            readChangeSubscription = session.inbox.readChanges.sink { [weak self] change in
                guard let self, change.accountId == self.account.id, change.source != ObjectIdentifier(self) else { return }
                // (A message not loaded yet is covered by the inbox's ledger when its history lands, `overlayWrites`.)
                let mine = change.ids.filter { id in self.messages.contains { $0.id == id } }
                guard !mine.isEmpty else { return }
                // Left unread in another view while it is on screen here: it stays unread here too, as it would have there.
                // (Only a thread that is showing: a hidden one holds nothing.)
                if change.unread && self.isActive { for id in mine where self.onScreen.contains(id) { self.hold(id) } }
                withAnimation(.smooth) {
                    self.messages = self.messages.map { message in
                        var message = message
                        // A read of a message this view keeps unread waits for that choice's own write (which follows it in the queue).
                        if mine.contains(message.id), change.unread || !self.heldUnread.contains(message.id) { message.read = !change.unread }
                        return message
                    }
                }
            }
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
            let revisionAtStart = session.inbox.ledgerRevision
            var result = try? await data.messageHistory(groupId: groupId)
            if Repro.off.contains("nohistory") {
                let holds = Repro.off.contains("nohold")
                let made = Repro.history(host: account.host, userId: account.userId)
                try? await Task.sleep(until: opened + .milliseconds(2500), clock: .continuous)
                if holds { try? await Task.sleep(until: opened + .milliseconds(600), clock: .continuous) }
                result = .init(messages: made, older: nil)
            }
            guard generation > appliedGeneration else { return }
            if var loaded = result, !loaded.messages.isEmpty {
                // What the reader did to a message's read state since this was asked for is newer than what it says.
                overlayWrites(on: &loaded.messages, since: revisionAtStart)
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
                // (Messages that loaded under rows already on screen start their time now.)
                for id in onScreen { startTimer(id) }
            }
        }

        /// The next stretch of older messages, put above what is shown.
        func loadOlder() async {
            guard let cursor = older, !loadingOlder,
                let data = session.dataSource(host: account.host, account: account.id)
            else { return }
            loadingOlder = true
            defer { loadingOlder = false }
            let revisionAtStart = session.inbox.ledgerRevision
            guard var loaded = try? await data.messageHistory(groupId: groupId, from: cursor) else { return }
            overlayWrites(on: &loaded.messages, since: revisionAtStart)
            // Already in the server's order (oldest first): put what's new above what is shown, no re-sorting on whole seconds.
            let known = Set(messages.map(\.id))
            messages = loaded.messages.filter { !known.contains($0.id) } + messages
            older = loaded.older
        }

        /// What the reader did to a message's read state since a history read was asked for is newer than what it says.
        private func overlayWrites(on loaded: inout [MessageItem], since revision: Int) {
            for index in loaded.indices {
                if let read = session.inbox.writtenRead(loaded[index].id, accountId: account.id, after: revision) {
                    loaded[index].read = read
                }
            }
        }

        // MARK: Reading

        /// How long a message has to stay on screen before it is marked read (the web app waits 5 s after opening a thread).
        static let readDelay: Duration = .seconds(3)
        /// The messages on screen now (their rows are in the visible part of the list), whether or not they are unread.
        private var onScreen: Set<String> = []
        /// A message the reader marked unread while it was on screen stays unread until it has left the screen and come back.
        /// (Also kept in the inbox, so the reader's other view of this conversation doesn't mark it read either.)
        private var heldUnread: Set<String> = []
        private func hold(_ id: String) {
            if heldUnread.insert(id).inserted { session.inbox.keepUnread(id, accountId: account.id) }
        }
        private func unhold(_ id: String) {
            if heldUnread.remove(id) != nil { session.inbox.releaseUnread(id, accountId: account.id) }
        }
        private var timers: [String: Task<Void, Never>] = [:]
        /// How many times marking a message read has failed while it stayed on screen (a brief outage is tried again, a few times).
        private var failures: [String: Int] = [:]
        private var isActive = true

        func appeared(_ id: String) {
            onScreen.insert(id)
            startTimer(id)
        }

        func disappeared(_ id: String) {
            onScreen.remove(id)
            unhold(id)
            failures.removeValue(forKey: id)
            timers.removeValue(forKey: id)?.cancel()
        }

        func setActive(_ active: Bool) {
            isActive = active
            if active {
                for id in onScreen { startTimer(id) }
            } else {
                // Hidden (covered by a popover, say): what this view keeps unread is not on screen, so it holds nothing for the
                // view that is.
                for id in heldUnread { unhold(id) }
                for task in timers.values { task.cancel() }
                timers.removeAll()
            }
        }

        private func isUnread(_ id: String) -> Bool {
            guard let message = messages.first(where: { $0.id == id }) else { return false }
            // As the web app's `Messages.isUnread`: no read by the viewer. (The server leaves a sent message unread for its sender
            // too, and counts it in the badge, so it must be markable -- and show it -- like any other; in a conversation with
            // oneself every message is one's own.)
            return !message.read
        }

        private func startTimer(_ id: String) {
            guard isActive, timers[id] == nil, !heldUnread.contains(id), isUnread(id) else { return }
            timers[id] = Task { [weak self] in
                try? await Task.sleep(for: Self.readDelay)
                guard !Task.isCancelled, let self else { return }
                self.timers.removeValue(forKey: id)
                // Still there, still unread (a refresh or the reader may have changed it meanwhile).
                guard self.onScreen.contains(id), self.isUnread(id) else { return }
                if await self.markRead([id]) {
                    self.failures.removeValue(forKey: id)
                } else if self.failures[id, default: 0] < 3 {
                    // A dropped connection shouldn't leave the message unread for good while the reader is still looking at it.
                    self.failures[id, default: 0] += 1
                    self.startTimer(id)
                }
            }
        }

        /// Writes to the server run one after another -- across every view of the account's conversations -- so a "mark unread"
        /// can never be overtaken by a read that was already on its way.
        private func serialized(_ work: @escaping @MainActor () async -> Bool) async -> Bool {
            await session.inbox.serializedWrite(accountId: account.id, work)
        }

        /// Whether the messages were marked read (false: nothing to do, or the write failed).
        @discardableResult
        private func markRead(_ requested: Set<String>) async -> Bool {
            guard !requested.isEmpty else { return false }
            return await serialized { [self] in
                // Dropped if the reader marked one unread while this waited its turn -- here or in another view of the same
                // conversation, whose own write lands first or after: only what is still on screen in a showing thread is read, so
                // a view that has since closed (a popover that was maximized) never sends a read of its own. (A skip, not a failure.)
                guard isActive else { return true }
                let accountId = account.id
                let ids = requested.filter { onScreen.contains($0) && !heldUnread.contains($0) && !session.inbox.isKeptUnread($0, accountId: accountId) }
                guard !ids.isEmpty, let data = session.dataSource(host: account.host, account: account.id),
                    (try? await data.markMessages(Array(ids), unread: false)) != nil
                else { return false }
                // The server has them read, whatever was chosen meanwhile: the ledger and the other views are told so. A message the
                // reader chose to keep unread meanwhile keeps its dot here until that choice's own write (queued behind this one)
                // lands, or fails and reconciles to what the server has.
                session.inbox.mark(ids, unread: false, accountId: account.id, source: ObjectIdentifier(self))
                markError = nil
                let shown = ids.filter { !heldUnread.contains($0) && !session.inbox.isKeptUnread($0, accountId: accountId) }
                withAnimation(.smooth) {
                    messages = messages.map { message in
                        var message = message
                        if shown.contains(message.id) { message.read = true }
                        return message
                    }
                }
                return true
            }
        }

        /// The reader's own "mark read" (a swipe), without waiting out the time on screen.
        func markReadNow(_ id: String) async {
            guard let data = session.dataSource(host: account.host, account: account.id) else { return }
            unhold(id)
            timers.removeValue(forKey: id)?.cancel()
            _ = await serialized { [self] in
                markError = nil
                do {
                    try await data.markMessages([id], unread: false)
                } catch {
                    markError = WriteFailure.message(for: error)
                    return false
                }
                session.inbox.mark([id], unread: false, accountId: account.id, source: ObjectIdentifier(self))
                withAnimation(.smooth) {
                    messages = messages.map { message in
                        var message = message
                        if message.id == id { message.read = true }
                        return message
                    }
                }
                return true
            }
        }

        /// "Mark unread": the message shows its dot again and stays unread while it stays on screen.
        func markUnread(_ id: String) async {
            guard let data = session.dataSource(host: account.host, account: account.id) else { return }
            // Before the write, so a read timer about to fire (or one waiting its turn) stands down; it only holds while the
            // message is on screen -- one that isn't gets its time when it next appears.
            let onScreenNow = onScreen.contains(id)
            if onScreenNow { hold(id) }
            timers.removeValue(forKey: id)?.cancel()
            let done = await serialized { [self] in
                // (Cleared when this write's turn comes, not when it was asked for: one queued behind a write that fails must
                // not wipe that failure before it is shown, and a success leaves no stale one.)
                markError = nil
                do {
                    try await data.markMessages([id], unread: true)
                } catch {
                    markError = WriteFailure.message(for: error)
                    return false
                }
                session.inbox.mark([id], unread: true, accountId: account.id, source: ObjectIdentifier(self))
                withAnimation(.smooth) {
                    messages = messages.map { message in
                        var message = message
                        if message.id == id { message.read = false }
                        return message
                    }
                }
                return true
            }
            if !done {
                unhold(id)
                // It didn't go through: what the server has -- a read that landed meanwhile -- is what shows.
                if let read = session.inbox.writtenRead(id, accountId: account.id, after: 0) {
                    messages = messages.map { message in
                        var message = message
                        if message.id == id { message.read = read }
                        return message
                    }
                }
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

/// One message. A message the reader hasn't read carries the accent-colored dot (it goes once the message has been on screen a
/// few seconds, `ThreadModel.readDelay`); swiping a message to the left -- or a long press, or VoiceOver's action -- marks it
/// read or unread. The message follows the finger a short way and eases back.
private struct MessageBubble: View {
    let message: MessageItem
    let mine: Bool
    /// Not read yet by the reader (the reader's own messages included, as the server counts them).
    let unread: Bool
    let toggleRead: () -> Void
    @Environment(\.appTheme) private var theme
    /// Whether a finger has the message: also goes false when the system takes the touch (no `onEnded` then).
    @GestureState private var touching = false
    /// How far the message has been dragged to the left (a reference only `SwipeReveal` and the offset observe, so a touch
    /// sample doesn't rebuild the bubble).
    @State private var drag = FollowingOffset()
    private static let trigger: CGFloat = 56
    private static let limit: CGFloat = 80

    var body: some View {
        ZStack(alignment: .trailing) {
            // What the swipe is for, revealed behind the message.
            SwipeReveal(offset: drag, unread: unread, trigger: Self.trigger)
            bubble
                .modifier(FollowingShift(offset: drag))
                // (The whole row swipes, the room beside the bubble too.)
                .contentShape(Rectangle())
                .simultaneousGesture(swipe)
        }
        .onChange(of: touching) { _, down in
            if !down { withAnimation(.snappy(duration: 0.3)) { drag.value = 0 } }
        }
        .animation(.smooth(duration: 0.2), value: unread)
        .contextMenu {
            Button(action: toggleRead) { Label(actionName, systemImage: unread ? "envelope.open" : "envelope.badge") }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(unread ? "Unread" : "")
        .accessibilityAction(named: actionName) { toggleRead() }
    }

    private var actionName: String { unread ? "Mark as read" : "Mark as unread" }

    private var bubble: some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                if !mine, let sender = message.sender {
                    HStack(spacing: 6) {
                        if unread {
                            Circle().fill(theme.accentAnchor).frame(width: 8, height: 8)
                                .transition(.scale.combined(with: .opacity))
                                .accessibilityHidden(true)
                        }
                        Text(sender.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    if let subject = message.subject { Text(subject).font(.subheadline.weight(.semibold)) }
                    RichBlocksView(blocks: message.body).environment(\.loadsRemoteImages, false)
                }
                .padding(10)
                .background(mine ? theme.anchor.opacity(0.18) : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                // The unread message's bubble has an outline in the accent color as well, so it reads at a glance.
                .overlay {
                    if unread { RoundedRectangle(cornerRadius: 14).strokeBorder(theme.anchor.opacity(0.7), lineWidth: 1.5) }
                }
                HStack(spacing: 5) {
                    // (The sender's own name isn't shown on their bubble, so their unread dot sits by the time instead.)
                    if mine && unread {
                        Circle().fill(theme.accentAnchor).frame(width: 8, height: 8)
                            .transition(.scale.combined(with: .opacity))
                            .accessibilityHidden(true)
                    }
                    Text(message.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute()).font(.caption2).foregroundStyle(.secondary)
                }
            }
            if !mine { Spacer(minLength: 40) }
        }
    }

    /// A clearly sideways drag to the left. (Vertical drags are the list's scrolling, which this leaves alone, as it does a
    /// drag from the screen's left edge, the back gesture's.)
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .local)
            .updating($touching) { _, down, _ in down = true }
            .onChanged { drag in
                guard abs(drag.translation.width) > abs(drag.translation.height) * 1.6 else { return }
                // With the finger up to the trigger, then with more and more give up to the short limit.
                let pulled = max(0, -drag.translation.width)
                let follow = min(pulled, Self.trigger) + max(0, pulled - Self.trigger) * 0.35
                self.drag.value = -min(follow, Self.limit)
            }
            .onEnded { drag in
                let triggered = drag.translation.width <= -Self.trigger
                    && abs(drag.translation.width) > abs(drag.translation.height) * 1.6
                withAnimation(.snappy(duration: 0.3)) { self.drag.value = 0 }
                if triggered { toggleRead() }
            }
    }
}

/// The height of a conversation's messages, and of the scroll view they are in (whether there is anything to scroll).
/// The messages' height and the room they have (measured with layout preferences, so it is the same on every iOS version): only when
/// the first is taller is there anything to scroll.
///
/// A plain object in `@State`, on purpose not state itself: a lazy stack re-estimates its height as it is laid out, and a height that
/// redrew the page would feed back into its own measurement. (Only touched on the main thread, by layout and the page.)
private final class ThreadExtent: @unchecked Sendable {
    var content: CGFloat = 0
    var viewport: CGFloat = 0
    var canScroll: Bool { viewport > 0 && content > viewport + 1 }
}

private struct ThreadContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct ThreadViewportHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// What a message's swipe is for, revealed behind the message as it is dragged left.
private struct SwipeReveal: View {
    @ObservedObject var offset: FollowingOffset
    let unread: Bool
    let trigger: CGFloat
    @Environment(\.appTheme) private var theme

    var body: some View {
        let dragX = offset.value
        if dragX < -8 {
            Label(unread ? "Mark read" : "Mark unread", systemImage: unread ? "envelope.open" : "envelope.badge")
                .font(.caption.weight(.semibold))
                .foregroundStyle(dragX <= -trigger ? theme.anchor : Color.secondary)
                .opacity(min(1, Double(-dragX) / Double(trigger)))
                .padding(.trailing, 4)
        }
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
                    Button { Task { await answer(true) } } label: { Label("Approve", systemImage: "checkmark") }.brandProminent()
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
