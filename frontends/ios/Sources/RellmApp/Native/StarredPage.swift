import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// What the Starred page shows, as the web app's Starred panel does: the posts starred *on this device* (Rellm keeps no star per
/// person on the server; they are looked up on the posts' servers as they are shown) and the ones *kept on a server* -- a
/// connected Mastodon account's favourites and a Bluesky account's likes -- grouped under the account they belong to.
@MainActor
final class StarredModel: ObservableObject {
    @Published private(set) var posts: [String: FeedPost] = [:]
    /// Starred posts a server says are gone (or not visible any more).
    @Published private(set) var missing: Set<String> = []
    /// Starred posts whose server didn't answer: not gone, left to try again.
    @Published private(set) var failed: Set<String> = []
    @Published private(set) var loading = false
    /// Each connected Mastodon / Bluesky account's stars on its own server.
    @Published private(set) var groups: [ServerGroup] = []
    private let session: NativeSession

    init(session: NativeSession) { self.session = session }

    /// A Rellm post is "host/id" (as it has always been); the other networks' are told apart by a prefix.
    nonisolated static func key(_ entry: StarredPosts.Entry) -> String {
        entry.source.kind == .rellm ? "\(entry.host)/\(entry.postId)" : "\(entry.source.kind.rawValue):\(entry.host)/\(entry.postId)"
    }

    // MARK: Stars on this device

    /// Fetches the starred posts not shown yet; `refreshAll` (pull to refresh) asks for every one again, so an edited post
    /// updates and one that was deleted or is no longer visible says so.
    func load(refreshAll: Bool = false) async {
        let entries = session.starred.entries.filter { refreshAll || posts[Self.key($0)] == nil }
        guard !entries.isEmpty else { return }
        loading = true
        defer { loading = false }
        let session = self.session
        await withTaskGroup(of: (String, FeedPost?, Bool).self) { group in
            for entry in entries {
                group.addTask {
                    do {
                        if entry.source.kind != .rellm {
                            // A Mastodon / Bluesky post is read from its own network (as the card's page does).
                            // (The post alone: a saved post shows no conversation, and a failing one mustn't hide it.)
                            let post = try await session.federatedPosts.post(source: entry.source, id: entry.postId)
                            return (Self.key(entry), post, post == nil)
                        }
                        guard let data = await session.dataSource(host: entry.host) else { return (Self.key(entry), nil, true) }
                        let post = try await data.post(id: entry.postId)
                        return (Self.key(entry), post, post == nil)
                    } catch {
                        // A deleted status is answered 404 / 410 by its instance: gone, as a Rellm server's "not found". Anything else
                        // (a server that didn't answer) isn't a post that is gone: it is left to try again.
                        if case MastodonError.http(let status) = error, status == 404 || status == 410 { return (Self.key(entry), nil, true) }
                        return (Self.key(entry), nil, false)
                    }
                }
            }
            for await (key, post, gone) in group {
                if let post {
                    posts[key] = post
                    missing.remove(key)
                    failed.remove(key)
                } else if gone {
                    posts[key] = nil
                    missing.insert(key)
                    failed.remove(key)
                } else if posts[key] == nil {
                    failed.insert(key)
                }
            }
        }
    }

    // MARK: Stars kept on a server

    struct ServerGroup: Identifiable, Equatable {
        enum Kind: Equatable { case mastodon, bluesky }
        /// The account's own ID (`AccountBook` ones: "mastodon:host:name", "bluesky:did").
        var id: String
        var kind: Kind
        /// "@name" or the Bluesky display name, with the account's server / handle under it.
        var title: String
        var badge: String
        var avatarURL: URL?
        var posts: [FeedPost] = []
        /// Where the next (older) page continues; nil when the account's list has been read to its end.
        var next: String?
        var loading = false
        var failed = false
        /// Whether what failed was a read from the start (the first read, or a refresh) rather than a later page, which is what
        /// "Retry" has to repeat.
        var failedFromStart = false
        var loaded = false
        /// Which incarnation of the account's group this is: a read that began for an earlier one (the account was switched off
        /// and on again meanwhile) must not write into this one.
        var epoch = UUID()
    }

    /// The enabled Mastodon and Bluesky accounts, each as an empty group (keeping what is already loaded for accounts that stay).
    private func currentAccounts() -> [ServerGroup] {
        let book = session.book
        let mastodon = book.enabledMastodon.map { account in
            ServerGroup(
                id: account.id, kind: .mastodon, title: "@\(account.username)", badge: account.instanceHost,
                avatarURL: account.avatarURL.flatMap(URL.init(string:)))
        }
        let bluesky = book.enabledBluesky.map { account in
            ServerGroup(
                id: account.id, kind: .bluesky, title: account.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? "@\(account.handle)",
                badge: "@\(account.handle)", avatarURL: account.avatarURL.flatMap(URL.init(string:)))
        }
        return mastodon + bluesky
    }

    /// Reads the first page of every connected account's server-side stars (all of them again with `refreshAll`). Accounts that
    /// were switched off or signed out drop out; the others keep what they show while it is read again.
    func loadServer(refreshAll: Bool = false) async {
        if refreshAll { serverStarOverrides = [:]; serverStarDeltas = [:]; serverStarCounts = [:] }
        let wanted = currentAccounts()
        let old = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
        groups = wanted.map { account in
            var kept = old[account.id] ?? account
            // (The account's name and picture may have changed.)
            kept.title = account.title
            kept.badge = account.badge
            kept.avatarURL = account.avatarURL
            return kept
        }
        let toLoad = groups.filter { refreshAll || !$0.loaded }.map(\.id)
        await withTaskGroup(of: Void.self) { group in
            for id in toLoad { group.addTask { await self.loadPage(of: id, fromStart: true) } }
        }
    }

    /// The most server stars read per account up front, and the most pages followed to get them -- the web app's
    /// `maxServerStars` / `maxServerStarPages`. Neither service says how many there are in all, so counting means following the
    /// pages; this is where it stops (the tab then says "300+"). A page can come back short or empty while still handing out a
    /// cursor, so the page count bounds the loop on its own.
    nonisolated static let maxServerStars = 300
    nonisolated static let maxServerStarPages = 10

    /// The next page of one account's stars (the end of its list scrolled into view).
    func loadMore(_ id: String) async { await loadPage(of: id, fromStart: false) }

    /// Tries again what failed: the first read of the account's list, else its next page.
    func retry(_ id: String) async {
        guard let group = groups.first(where: { $0.id == id }) else { return }
        await loadPage(of: id, fromStart: !group.loaded || group.failedFromStart)
    }

    private func update(_ id: String, _ change: (inout ServerGroup) -> Void) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        change(&groups[index])
    }

    private func loadPage(of id: String, fromStart: Bool) async {
        guard let group = groups.first(where: { $0.id == id }), !group.loading else { return }
        let epoch = group.epoch
        let started = Date()
        // (A read for a group that has since been replaced changes nothing.)
        func update(_ id: String, _ change: (inout ServerGroup) -> Void) {
            guard let index = groups.firstIndex(where: { $0.id == id && $0.epoch == epoch }) else { return }
            change(&groups[index])
        }
        func current() -> ServerGroup? { groups.first { $0.id == id && $0.epoch == epoch } }
        let cursor = fromStart ? nil : group.next
        if !fromStart && (cursor == nil || !group.loaded) { return }
        update(id) {
            $0.loading = true
            $0.failed = false
        }
        let book = session.book
        let loader = session.loader
        var pagesRead = 0
        do {
            var cursor = cursor
            var replacing = fromStart
            // A read from the start follows the pages (as the web app's) until a good number of stars are in hand, so the count
            // on the star button and the tab means something before anything is scrolled. A later page (scrolling) reads on a few
            // pages only until something is added: a page that adds nothing to show (all of it already listed, or filtered out)
            // says nothing about whether more follows, and no row would be left to read on from.
            for _ in 0..<(fromStart ? Self.maxServerStarPages : 6) {
                let page: FeedLoader.Page
                switch group.kind {
                case .mastodon:
                    guard let account = book.mastodon.first(where: { $0.id == id }) else { throw CancellationError() }
                    page = try await loader.favourites(of: account, cursor: cursor)
                case .bluesky:
                    guard let account = book.bluesky.first(where: { $0.id == id }) else { throw CancellationError() }
                    page = try await loader.likes(of: account, cursor: cursor)
                }
                var added = 0
                update(id) { group in
                    if replacing {
                        // (The list counts as read from this moment only once its first page is in -- a failed or unfinished read
                        // leaves the earlier evidence as it was.)
                        listReadStarted[id] = started
                        let shown = withoutRemovedStars(page.posts, accountId: id)
                        // A like made here while this read was under way may not be in the page yet (the instance or AppView lags,
                        // or the read began first): it stays, at the top, until the server's own list shows it.
                        let listed = Set(shown.map(\.id))
                        let fresh = group.posts.filter { post in
                            serverStarOverrides[starKey(id, post)] == true && !listed.contains(post.id)
                                && !shown.contains { Self.sameStatus($0, post) }
                        }
                        group.posts = fresh + shown
                        added = group.posts.count
                    } else {
                        let known = Set(group.posts.map(\.id))
                        // (A status can arrive under the account's own instance's id while a copy seen through another instance is
                        // already listed -- the one a like made here added: the server's copy takes its place.)
                        let incoming = withoutRemovedStars(page.posts, accountId: id)
                        let canonical = incoming.filter { post in !known.contains(post.id) }
                        for post in canonical {
                            if let index = group.posts.firstIndex(where: { Self.sameStatus($0, post) }) { group.posts[index] = post }
                        }
                        let new = canonical.filter { post in !group.posts.contains { $0.id == post.id } }
                        group.posts += new
                        added = new.count
                    }
                    group.next = page.next
                    group.loaded = true
                    group.failed = false
                    group.failedFromStart = false
                }
                guard current() != nil else { return }
                replacing = false
                pagesRead += 1
                guard let next = page.next, next != cursor else { break }
                if fromStart {
                    if (current()?.posts.count ?? 0) >= Self.maxServerStars { break }
                } else if added > 0 {
                    break
                }
                cursor = next
            }
            update(id) { $0.loading = false }
        } catch {
            // A later page failing keeps what is already loaded (and says there is more) rather than failing the whole list;
            // only the first page's failure is a failure -- except an account that needs signing in again, which is said.
            if fromStart, pagesRead > 0, current()?.posts.isEmpty == false, !Self.needsSignIn(error) {
                // What came in stays, and the cursor of the last good page stays with it: the failure is noted under the list
                // as a failed *later* page, so "Retry" (and scrolling to the end) continues from there.
                update(id) {
                    $0.loading = false
                    $0.failed = true
                    $0.failedFromStart = false
                }
                return
            }
            update(id) {
                $0.loading = false
                // (A list that was read before keeps showing; the failure is noted beside it.)
                $0.failed = true
                $0.failedFromStart = fromStart
            }
        }
    }

    private nonisolated static func needsSignIn(_ error: Error) -> Bool { FeedFailure.message(for: error) == "Sign in again" }

    // MARK: Starring a Mastodon / Bluesky post from a card

    /// What the reader has just starred or unstarred through an account (`accountId|post.id`), which the account's list (read
    /// earlier, and lagging behind a write on Bluesky) doesn't know yet. Dropped when the lists are read again from the start.
    @Published private var serverStarOverrides: [String: Bool] = [:]
    /// The net change to a post's like count from what the reader did here, for a post whose server didn't say a new count.
    @Published private var serverStarDeltas: [String: Int] = [:]
    /// The like count an account's instance reported after a favourite (Mastodon).
    @Published private var serverStarCounts: [String: Int] = [:]
    /// Bluesky like records made here (`accountId|post.id`), kept so an unlike straight after still finds its record.
    private var knownLikes: [String: String] = [:]
    /// The last star or unstar the network accepted from here (`accountId|post`) and when. Unlike the overrides it survives a list
    /// refresh, so a card read before the write (its `viewerStar` older than this) can't bring the old state back.
    private var lastWrites: [String: (liked: Bool, at: Date)] = [:]
    private static let writeMemory: TimeInterval = 600
    /// How long after a write a read of an account's list can still miss it (Bluesky's lag): a list read that began later than this
    /// is newer than the write and is believed over it.
    private static let listLag: TimeInterval = 5
    /// When each account's list was last begun being read from the start.
    private var listReadStarted: [String: Date] = [:]
    @Published private(set) var starsInFlight: Set<String> = []
    /// The state a network write was asked for and the network refused, per star: the error's "Try Again" sends it again (an ordinary
    /// tap goes by what the heart shows, and forgets it).
    private var failedStarWrites: [String: Bool] = [:]
    /// Why the last star couldn't be saved, and for which post; that post's button shows it and clears it (so only one alert
    /// is up however many cards are on screen).
    @Published var serverStarError: (postId: String, message: String)?

    /// One post, however it was reached: a Mastodon status is named by its address (its ID means something only to the instance that
    /// served it, so two copies of one post have two IDs), a Bluesky post by its `at://` URI.
    private func starKey(_ accountId: String, _ post: FeedPost) -> String {
        let identity = post.source.kind == .mastodon ? (post.permalink?.absoluteString ?? "\(post.source.host)/\(post.sourceId)") : post.sourceId
        return "\(accountId)|\(identity)"
    }

    /// A page of an account's list without the posts the reader has taken back here since the read began (a read that started
    /// before the write would otherwise bring them back).
    private func withoutRemovedStars(_ posts: [FeedPost], accountId: String) -> [FeedPost] {
        posts.filter { serverStarOverrides[starKey(accountId, $0)] != false }
    }

    /// The connected account a Mastodon/Bluesky post's star would go through; nil when there is none (or for a Rellm post), in
    /// which case the card shows the plain count.
    func serverStarAccount(for post: FeedPost) -> String? { session.book.serverStarAccountId(for: post.source) }

    func isServerStarred(_ post: FeedPost, accountId: String) -> Bool {
        if let chosen = serverStarOverrides[starKey(accountId, post)] { return chosen }
        let key = starKey(accountId, post)
        if let viewer = post.viewerStar, viewer.accountId == accountId {
            // The reading account's own say, liked or not, unless the reader has written since that read.
            if let write = lastWrites[key], write.at >= viewer.readAt { return write.liked }
            return viewer.liked
        }
        let group = groups.first(where: { $0.id == accountId })
        let listed = group?.posts.contains { Self.sameStatus($0, post) } ?? false
        // No say from the network with this post: a write made here a moment ago beats the account's list unless that list is
        // newer than the write (Bluesky's lags a few seconds behind it). A newer list proves a like by having the post; it proves
        // an unlike by lacking it only if every page was read (a post may be on one not read yet).
        if let write = lastWrites[key], Date().timeIntervalSince(write.at) < Self.writeMemory {
            let listIsNewer = (listReadStarted[accountId] ?? .distantPast) >= write.at.addingTimeInterval(Self.listLag)
            if !listIsNewer { return write.liked }
            if listed { return true }
            guard let group, group.loaded, !group.loading, group.next == nil else { return write.liked }
            return false
        }
        return listed
    }

    /// The like record the network reported for the reading account (Bluesky), so an unlike of a like made elsewhere knows what to remove.
    private nonisolated static func viewerLikeURI(_ post: FeedPost, accountId: String) -> String? {
        guard let viewer = post.viewerStar, viewer.accountId == accountId, viewer.liked else { return nil }
        return viewer.likeURI
    }

    /// The count to show: what the instance last said, else the post's own count moved by what was done here.
    func serverStarCount(_ post: FeedPost, accountId: String?) -> Int {
        // (With no account the star is a bookmark on this device: it isn't a star on the network, so its count stays as it was.)
        guard let accountId else { return post.likeCount }
        let key = starKey(accountId, post)
        return serverStarCounts[key] ?? max(0, post.likeCount + (serverStarDeltas[key] ?? 0))
    }

    private nonisolated static func sameStatus(_ a: FeedPost, _ b: FeedPost) -> Bool {
        if a.source == b.source && a.sourceId == b.sourceId { return true }
        // (A status seen through another instance has another ID there, but the same address.)
        if a.source.kind == .mastodon, let x = a.permalink, let y = b.permalink { return x == y }
        return false
    }

    /// Whether the reader has starred a Mastodon / Bluesky post: bookmarked on this device (needs no account), or favourited /
    /// liked through a connected account (a like made elsewhere shows too).
    func isFederatedStarred(_ post: FeedPost) -> Bool {
        if session.isStarred(source: post.source, postId: post.sourceId, address: post.permalink?.absoluteString) { return true }
        guard let accountId = serverStarAccount(for: post) else { return false }
        return isServerStarred(post, accountId: accountId)
    }

    /// Stars or unstars a Mastodon / Bluesky post from a card, as the web app's `ToggleFederatedStar`: it is always kept on this
    /// device, and when an account of that network is connected it is also favourited / liked there (or taken back).
    ///
    /// A tap goes by what the heart shows (`isFederatedStarred`: bookmarked here *or* liked there): filled takes both off, empty puts
    /// both on -- so a bookmark made signed out is taken off, not liked, after signing in, and a heart whose network write keeps being
    /// refused can still be taken off. Trying a refused write again is its own action (`retryFailedStar`, the error's "Try Again"). A tap
    /// while the network is still answering the last one is ignored, so the two never disagree.
    func toggleFederatedStar(_ post: FeedPost) async {
        let address = post.permalink?.absoluteString
        let accountId = serverStarAccount(for: post)
        let starring = !isFederatedStarred(post)
        if let accountId {
            let key = starKey(accountId, post)
            guard !starsInFlight.contains(key) else { return }
            failedStarWrites[key] = nil
        }
        session.setDeviceStar(starring, source: post.source, postId: post.sourceId, address: address)
        guard let accountId, isServerStarred(post, accountId: accountId) != starring else { return }
        await toggleServerStar(post, starring: starring)
    }

    /// Whether the network refused the last star write for this post and it can be sent again.
    func hasFailedStar(_ post: FeedPost) -> Bool {
        guard let accountId = serverStarAccount(for: post) else { return false }
        return failedStarWrites[starKey(accountId, post)] != nil
    }

    /// Sends the write the network refused again (a like that failed leaves the bookmark; this likes it).
    func retryFailedStar(_ post: FeedPost) async {
        guard let accountId = serverStarAccount(for: post) else { return }
        let key = starKey(accountId, post)
        guard !starsInFlight.contains(key), let wanted = failedStarWrites[key] else { return }
        session.setDeviceStar(wanted, source: post.source, postId: post.sourceId, address: post.permalink?.absoluteString)
        await toggleServerStar(post, starring: wanted)
    }

    /// Favourites / likes the post through the account chosen for it, or takes it back. The card shows the change at once and goes
    /// back to what it was (with `serverStarError` set) if the network refuses it.
    func toggleServerStar(_ post: FeedPost, starring desired: Bool? = nil) async {
        guard let accountId = serverStarAccount(for: post) else { return }
        let key = starKey(accountId, post)
        guard !starsInFlight.contains(key) else { return }
        let starring = desired ?? !isServerStarred(post, accountId: accountId)
        failedStarWrites[key] = nil
        if serverStarError?.postId == post.id { serverStarError = nil }
        let before = (override: serverStarOverrides[key], delta: serverStarDeltas[key], count: serverStarCounts[key])
        starsInFlight.insert(key)
        defer { starsInFlight.remove(key) }
        serverStarOverrides[key] = starring
        serverStarDeltas[key] = (before.delta ?? 0) + (starring ? 1 : -1)
        serverStarCounts[key] = nil
        do {
            let result = try await session.accounts.setServerStar(starring, post: post, accountId: accountId, knownLike: knownLikes[key] ?? Self.viewerLikeURI(post, accountId: accountId))
            switch result {
            case .mastodon(let count): serverStarCounts[key] = count
            case .blueskyLiked(let uri): knownLikes[key] = uri
            case .blueskyUnliked: knownLikes[key] = nil
            case .unchanged:
                // Already as asked (a like the list hadn't shown, one already gone): the count didn't move.
                serverStarDeltas[key] = before.delta
            }
            lastWrites[key] = (starring, Date())
            if lastWrites.count > 500, let oldest = lastWrites.min(by: { $0.value.at < $1.value.at })?.key { lastWrites[oldest] = nil }
            // The account's list shows it too, so the Server tab and its count follow.
            update(accountId) { group in
                group.posts.removeAll { Self.sameStatus($0, post) }
                if starring { group.posts.insert(post, at: 0) }
            }
        } catch {
            failedStarWrites[key] = starring
            serverStarOverrides[key] = before.override
            serverStarDeltas[key] = before.delta
            serverStarCounts[key] = before.count
            serverStarError = (post.id, Self.starFailure(error))
            if case AccountError.sessionEnded = error { await session.reload() }
        }
    }

    private static func starFailure(_ error: Error) -> String {
        switch error {
        case AccountError.sessionEnded, AccountError.notSignedIn, MastodonError.unauthorized, BlueskyError.expiredToken:
            return "Sign in to that account again to star posts."
        case MastodonError.http(404): return "That server couldn't find this post."
        default: return "Couldn't save the star. Check your connection and try again."
        }
    }

    /// How many posts the server tab lists, and whether there may be more than that.
    var serverCount: Int { groups.reduce(0) { $0 + $1.posts.count } }
    var serverHasMore: Bool { groups.contains { $0.next != nil } }
    /// Whether any account's stars are being read (the star button shows a spinner meanwhile).
    var serverLoading: Bool { groups.contains { $0.loading } }
    /// Whether anything is starred on a server (what makes the Server tab exist, as in the web app).
    var hasServerStars: Bool { groups.contains { !$0.posts.isEmpty } }
    /// Whether the Server tab has anything to show: stars, or an account that couldn't be read (which says so, with a Retry).
    var hasServerRows: Bool { groups.contains { !$0.posts.isEmpty || $0.failed } }
}

enum StarredTab: Hashable { case device, server }

struct StarredPage: View {
    @EnvironmentObject private var session: NativeSession

    var body: some View {
        StarredContent(model: session.starredModel)
    }
}

/// One row of the list: a post starred on this device, a connected account's heading, one of its posts, or a note about its list.
private enum StarredRow: Identifiable, Equatable {
    case device(StarredPosts.Entry)
    case chip(StarredModel.ServerGroup, collapsed: Bool)
    case server(groupId: String, post: FeedPost, isLast: Bool)
    case status(groupId: String, text: String, retry: Bool)
    case loading(groupId: String)

    var id: String {
        switch self {
        case .device(let entry): "device:\(StarredModel.key(entry))"
        case .chip(let group, _): "chip:\(group.id)"
        case .server(let groupId, let post, _): "server:\(groupId):\(post.id)"
        case .status(let groupId, _, _): "status:\(groupId)"
        case .loading(let groupId): "loading:\(groupId)"
        }
    }
}

private struct StarredContent: View {
    /// The page watches the model itself (a page holding it only through a holder never redrew when a load finished, which left
    /// the list on its spinner for good).
    @ObservedObject var model: StarredModel
    @EnvironmentObject private var session: NativeSession
    @Environment(\.barInset) private var barInset
    @Environment(\.appTheme) private var theme
    @State private var picked: StarredTab = .device
    @State private var collapsed: Set<String> = []

    /// Which tab shows: with both kinds of star, the reader's pick; with only server-side ones, those; else this device's.
    private var tab: StarredTab {
        let hasDevice = !session.starred.entries.isEmpty
        if hasDevice && model.hasServerRows { return picked }
        // (With nothing starred on the device, the page waits on the server's stars rather than saying "nothing" or staying blank.)
        if model.hasServerRows || (!hasDevice && model.serverLoading) { return .server }
        return .device
    }

    private var deviceName: String {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        "Mac"
        #endif
    }

    private var rows: [StarredRow] {
        switch tab {
        case .device:
            return session.starred.entries.map { .device($0) }
        case .server:
            var rows: [StarredRow] = []
            for group in model.groups {
                // An account with nothing starred, or that couldn't be read, isn't listed by a heading of its own while it is
                // empty -- unless it failed, which says so.
                if group.posts.isEmpty && !group.failed && !group.loading { continue }
                let isCollapsed = collapsed.contains(group.id)
                rows.append(.chip(group, collapsed: isCollapsed))
                guard !isCollapsed else { continue }
                for (index, post) in group.posts.enumerated() {
                    rows.append(.server(groupId: group.id, post: post, isLast: index == group.posts.count - 1 && group.next != nil))
                }
                if group.failed { rows.append(.status(groupId: group.id, text: "Couldn't load these stars.", retry: true)) }
                if group.loading { rows.append(.loading(groupId: group.id)) }
            }
            return rows
        }
    }

    var body: some View {
        let hasDevice = !session.starred.entries.isEmpty
        let rows = self.rows
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if hasDevice && model.hasServerRows {
                    tabs
                }
                if !hasDevice && !model.hasServerRows && !model.groups.contains(where: { $0.loading }) {
                    ContentUnavailableView(
                        "Nothing starred yet", systemImage: "star",
                        description: Text("Tap the star on a post to keep it here. Stars on this device stay on this device; a connected Mastodon or Bluesky account's favourites and likes are listed here too."))
                }
                ForEach(rows) { row in
                    view(for: row)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                }
            }
            .padding(12)
            // Switching tabs, expanding a heading and new stars landing all slide the rows to where they now are.
            .animatedReorder(rows.map(\.id))
        }
        .reportsScroll()
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .barTitle("Starred")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.load()
            await model.loadServer()
        }
        .refreshable {
            await model.load(refreshAll: true)
            await model.loadServer(refreshAll: true)
        }
        .onChange(of: session.starred) { _, _ in Task { await model.load() } }
        // An account switched on, off or signed out changes what the Server tab lists.
        .onChange(of: accountIds) { _, _ in Task { await model.loadServer() } }
    }

    /// Takes a post off this device's list (a Rellm post is uncounted on its server too).
    private func remove(_ entry: StarredPosts.Entry) {
        if entry.source.kind == .rellm {
            Task { _ = await session.toggleStar(host: entry.host, postId: entry.postId) }
        } else {
            session.setDeviceStar(false, source: entry.source, postId: entry.postId, address: entry.address)
        }
    }

    private var accountIds: [String] { (session.book.enabledMastodon.map(\.id)) + (session.book.enabledBluesky.map(\.id)) }

    // MARK: Tabs

    private var tabs: some View {
        HStack(spacing: 8) {
            tabButton(.device, title: deviceName, count: "\(session.starred.entries.count)")
            tabButton(.server, title: "Server", count: "\(model.serverCount)" + (model.serverHasMore ? "+" : ""))
            Spacer(minLength: 0)
        }
        .transition(.opacity)
    }

    private func tabButton(_ candidate: StarredTab, title: String, count: String) -> some View {
        let selected = tab == candidate
        return Button {
            withAnimation(Motion.smooth) { picked = candidate }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                Text(count)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(selected ? theme.onBar.opacity(0.25) : theme.anchor.opacity(0.2), in: Capsule())
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(selected ? theme.onBar : theme.text)
            .background(selected ? theme.bar : Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue("\(count) starred")
    }

    // MARK: Rows

    @ViewBuilder
    private func view(for row: StarredRow) -> some View {
        switch row {
        case .device(let entry):
            let key = StarredModel.key(entry)
            if let post = model.posts[key] {
                PostCard(post: post).mediaScope("starred-device")
            } else if model.missing.contains(key) {
                HStack {
                    Label("This post isn't available any more", systemImage: "questionmark.folder").foregroundStyle(.secondary)
                    Spacer()
                    Button("Remove") { remove(entry) }
                }
                .padding(14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
            } else if model.failed.contains(key) {
                HStack {
                    Label("Couldn't load this post", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    Spacer()
                    Button("Retry") { Task { await model.load() } }
                    // (A post that can never be read again -- its network gone, say -- mustn't strand its entry.)
                    Button("Remove", role: .destructive) { remove(entry) }
                }
                .padding(14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
            } else {
                ProgressView().frame(maxWidth: .infinity).padding()
            }
        case .chip(let group, let isCollapsed):
            AccountHeading(group: group, collapsed: isCollapsed) {
                withAnimation(Motion.smooth) {
                    if collapsed.contains(group.id) { collapsed.remove(group.id) } else { collapsed.insert(group.id) }
                }
            }
        case .server(let groupId, let post, let isLast):
            PostCard(post: post).mediaScope("starred-server:\(groupId)")
                // The last row of a list with more behind it reads on when it comes into view.
                .onAppear { if isLast { Task { await model.loadMore(groupId) } } }
        case .status(let groupId, let text, let retry):
            HStack {
                Label(text, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                if retry { Button("Retry") { Task { await model.retry(groupId) } } }
            }
            .padding(12)
        case .loading:
            ProgressView().frame(maxWidth: .infinity).padding()
        }
    }
}

/// An account's heading on the Server tab: its picture, name and server, and an arrow that folds its posts away.
private struct AccountHeading: View {
    let group: StarredModel.ServerGroup
    let collapsed: Bool
    let toggle: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 10) {
                AvatarView(url: group.avatarURL, name: group.title, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("⇄ \(group.title)").font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(group.badge).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .rotationEffect(.degrees(collapsed ? -90 : 0))
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(theme.anchor.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.anchor.opacity(0.35)))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(group.title), \(group.badge)")
        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
        .accessibilityHint("Shows or hides its starred posts")
    }
}
