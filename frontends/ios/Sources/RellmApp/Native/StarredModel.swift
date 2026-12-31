import SwiftUI

/// The reader's stars and saves: which of their accounts have marked what, how many stars everything on screen has, and the lists the
/// Starred page shows -- what is starred *on this device*, and every connected account's own stars and saves (a Rellm account's posts and
/// media, a Mastodon account's favourites and bookmarks, a Bluesky account's likes and saved posts).
///
/// Where a mark goes, and what the servers say, is decided in RellmCore (`AccountBook.markPlace`, `StarsState`); this sends it.
@MainActor
final class StarredModel: ObservableObject {
    private let session: NativeSession

    init(session: NativeSession) { self.session = session }

    // MARK: Marks and counts

    /// (Not `@Published`: it also notes what is on screen, which changes nothing that shows.)
    private var stars = StarsState()
    private var asking: Task<Void, Never>?
    /// The marks being sent, as `mark|item`: another tap on one waits for its answer.
    @Published private(set) var inFlight: Set<String> = []

    struct MarkFailure {
        let mark: Mark
        let itemId: String
        let message: String
        let retry: () -> Void
    }

    /// Why the last mark couldn't be made; the item's own button shows it.
    @Published var failure: MarkFailure?

    private var markingAccounts: [RellmAccount] { session.book.markingAccounts(main: session.mainHost, unsupported: stars.unsupported) }

    func isMarked(_ mark: Mark, _ item: Markable, post: FeedPost?) -> Bool { !places(mark, item, post: post).isEmpty }

    /// Whether the reader can put this mark on the item: a star on a post always, anything else with an account that keeps it.
    func canMark(_ mark: Mark, _ item: Markable) -> Bool { target(mark, item) != nil }

    private func target(_ mark: Mark, _ item: Markable) -> MarkPlace? {
        session.book.markPlace(mark, item, main: session.mainHost, unsupported: stars.unsupported)
    }

    /// The item's own stars, and those on every other server that is switched on.
    func starCount(_ item: Markable, post: FeedPost?) -> Int {
        if let post, item.source.kind != .rellm {
            return networkStarCount(post, accountId: session.book.serverStarAccountId(for: item.source)) + stars.countElsewhere(item)
        }
        return stars.count(item)
    }

    /// How many people starred it with an account on some Rellm server, as far as is known.
    func starsByAccounts(_ item: Markable) -> Int { item.source.kind == .rellm ? stars.count(item) : stars.countElsewhere(item) }

    /// Everywhere the reader's mark is.
    private func places(_ mark: Mark, _ item: Markable, post: FeedPost?) -> [MarkPlace] {
        var places: [MarkPlace] = []
        if mark == .star, !item.isMedia, session.isStarred(source: item.source, postId: item.sourceId, address: post?.permalink?.absoluteString) { places.append(.device) }
        if let post, let account = session.book.serverStarAccountId(for: item.source), isOnNetwork(mark, post, accountId: account) {
            places.append(.network(accountId: account))
        }
        let accounts = markingAccounts
        places += stars.places(mark, item, accounts: accounts)
        for account in accounts where !places.contains(where: { $0.accountId == account.id }) {
            guard lists.first(where: { $0.id == AccountList.id(mark, account.id) })?.names(item.id) ?? false else { continue }
            let isOwn = !item.isMedia && item.source.kind == .rellm && item.source.host.lowercased() == account.host.lowercased()
            places.append(isOwn ? .ownServer(accountId: account.id) : .otherServer(accountId: account.id, host: account.host))
        }
        return places
    }

    /// Puts the mark on, or takes it off everywhere it is.
    func toggle(_ mark: Mark, _ item: Markable, post: FeedPost?) {
        let key = "\(mark)|\(item.id)"
        guard !session.isDemo, !inFlight.contains(key) else { return }
        failure = nil
        inFlight.insert(key)
        Task {
            defer { inFlight.remove(key) }
            let places = self.places(mark, item, post: post)
            if places.isEmpty {
                await put(mark, item, post: post)
            } else {
                // (The device first: the account's answer then has the last word on the count.)
                for place in places {
                    do { try await set(mark, false, item, post: post, at: place) } catch { await fail(mark, on: false, item, post: post, at: place, error) }
                }
            }
        }
    }

    private func put(_ mark: Mark, _ item: Markable, post: FeedPost?) async {
        while let place = target(mark, item) {
            do {
                try await set(mark, true, item, post: post, at: place)
                return
            } catch let error as RPCError where error.code == RPCError.unimplemented {
                // A server from before accounts could star or save: the next best place takes it.
                guard let host = self.host(of: place) else { return }
                stars.markUnsupported(host)
            } catch {
                await fail(mark, on: true, item, post: post, at: place, error)
                return
            }
        }
        failure = MarkFailure(mark: mark, itemId: item.id, message: "Your server is too old to keep stars and saves.") { [weak self] in self?.toggle(mark, item, post: post) }
    }

    private func host(of place: MarkPlace) -> String? {
        place.accountId.flatMap { id in session.book.rellm.first { $0.id == id }?.host }
    }

    private func fail(_ mark: Mark, on: Bool, _ item: Markable, post: FeedPost?, at place: MarkPlace, _ error: Error) async {
        let verb = switch (mark, on) {
        case (.star, true): "star"
        case (.star, false): "unstar"
        case (.save, true): "save"
        case (.save, false): "unsave"
        }
        failure = MarkFailure(mark: mark, itemId: item.id, message: "Couldn't \(verb) this. \(reason(error, mark, place))") { [weak self] in
            self?.toggle(mark, item, post: post)
        }
        if case AccountError.sessionEnded = error { await session.reload() }
    }

    private func reason(_ error: Error, _ mark: Mark, _ place: MarkPlace) -> String {
        switch error {
        case AccountError.sessionEnded, AccountError.notSignedIn, MastodonError.unauthorized, BlueskyError.expiredToken:
            return "Sign in to that account again."
        case MastodonError.http(403) where mark == .save:
            let name = session.book.mastodon.first { $0.id == place.accountId }.map { "@\($0.username)@\($0.instanceHost)" } ?? "the account"
            return "Mastodon needs your permission for bookmarks: reconnect \(name) in the Accounts panel."
        case MastodonError.http(404): return "That server couldn't find it."
        case let error as RPCError where error.code == RPCError.notFound: return "That server couldn't find it."
        default: return "Check your connection and try again."
        }
    }

    /// Sends one change, showing it at once and taking it back if it is refused.
    private func set(_ mark: Mark, _ on: Bool, _ item: Markable, post: FeedPost?, at place: MarkPlace) async throws {
        switch place {
        case .device:
            session.setDeviceStar(on, source: item.source, postId: item.sourceId, address: post?.permalink?.absoluteString)
            guard item.source.kind == .rellm else { return }
            change { $0.apply(.star, on, item, at: .device) }
            // (Best effort: a server that can't count it doesn't undo the reader's own star.)
            if let say = try? await session.dataSource(host: item.source.host, anonymous: true)?.setMark(.star, on, item, federated: false) {
                change { $0.answer(say, item, at: .device) }
            }
        case .network(let accountId):
            guard let post else { return }
            try await setOnNetwork(mark, on, post, accountId: accountId)
        case .ownServer(let accountId), .otherServer(let accountId, _):
            guard let host = self.host(of: place), let data = session.dataSource(host: host, account: accountId) else { throw AccountError.unknownAccount }
            let listed = MarkedItem(marking: item, post: post)
            change { $0.apply(mark, on, item, at: place) }
            noteInList(mark, on, listed, accountId: accountId)
            do {
                let isOwn = if case .ownServer = place { true } else { false }
                let say = try await data.setMark(mark, on, item, federated: !isOwn)
                if isOwn, mark == .star, on, !say.starred {
                    // A server from before accounts could star: it counted an unauthenticated one, which only this device can remember.
                    noteInList(mark, false, listed, accountId: accountId)
                    session.setDeviceStar(true, source: item.source, postId: item.sourceId)
                    change {
                        $0.markUnsupported(host)
                        $0.answer(say, item, at: place)
                        $0.answer(say, item, at: .device)
                    }
                } else {
                    change { $0.answer(say, item, at: place) }
                }
            } catch {
                change { $0.apply(mark, !on, item, at: place) }
                noteInList(mark, !on, listed, accountId: accountId)
                throw error
            }
        }
    }

    private func change(_ body: (inout StarsState) -> Void) {
        let before = stars
        body(&stars)
        if stars != before { objectWillChange.send() }
    }

    // MARK: What the switched-on servers say

    /// An item is on screen: every switched-on server is asked about it (once, together with the others shown about now).
    func shown(_ item: Markable) {
        guard !session.isDemo, stars.show(item) else { return }
        ask()
    }

    private func ask() {
        guard asking == nil else { return }
        asking = Task {
            try? await Task.sleep(for: .milliseconds(150))
            asking = nil
            for request in stars.takeRequests() { Task { await send(request) } }
        }
    }

    private func send(_ request: (host: String, account: String?, ids: [String])) async {
        guard let data = session.dataSource(host: request.host, account: request.account, anonymous: request.account == nil) else { return }
        do {
            let says = try await data.stars(on: request.ids)
            change { $0.record(says, from: request.host, as: request.account) }
        } catch {
            let isUnsupported = (error as? RPCError)?.code == RPCError.unimplemented
            change { $0.fail(request.ids, from: request.host, as: request.account, unsupported: isUnsupported) }
        }
    }

    /// Accounts were signed in, out or switched, or servers switched on or off: their stars come and go with them.
    func accountsChanged() async {
        guard !session.isDemo else { return }
        change { $0.sync(book: session.book, main: session.mainHost) }
        ask()
        rereadStarredBy()
        forgetStaleDetails()
        await loadLists()
    }

    // MARK: Who starred it

    struct StarredByServer: Identifiable, Equatable {
        var host: String
        /// As whom the server was asked (`AccountBook.context(for:)`): it names only people that reader may see.
        var context: [String]
        /// The account of `context` that asks; nil: nobody.
        var account: String?
        var people: [StarredBy] = []
        var page = 0
        var hasMore = false
        var loading = true
        var failed = false
        var id: String { host }
    }

    /// The people who starred an item, by server, for the items whose list was opened.
    @Published private(set) var starredBy: [String: [StarredByServer]] = [:]

    func toggleStarredBy(_ item: Markable) {
        if starredBy[item.id] != nil { starredBy[item.id] = nil; return }
        let servers = unreadStarredBy()
        starredBy[item.id] = servers
        for server in servers { loadStarredBy(item.id, server) }
    }

    private func unreadStarredBy() -> [StarredByServer] {
        session.book.shownRellmServers(main: session.mainHost).filter { !stars.unsupported.contains($0) }
            .map { StarredByServer(host: $0, context: starredByContext($0), account: session.book.activeRellmAccount(on: $0)?.id) }
    }

    private func starredByContext(_ host: String) -> [String] { session.book.context(for: FeedSource(kind: .rellm, host: host)) }

    /// The open lists follow the accounts: a server that is now asked as someone else is read again, one that was switched off goes.
    private func rereadStarredBy() {
        guard !starredBy.isEmpty else { return }
        let current = unreadStarredBy()
        for (id, known) in starredBy {
            let servers = current.map { server in known.first { $0.host == server.host && $0.context == server.context } ?? server }
            guard servers != known else { continue }
            starredBy[id] = servers
            for server in servers where !known.contains(where: { $0.host == server.host && $0.context == server.context }) { loadStarredBy(id, server) }
        }
    }

    func moreStarredBy(_ item: Markable, host: String) {
        guard let known = starredBy[item.id]?.first(where: { $0.host == host }), !known.loading else { return }
        updateStarredBy(item.id, known) { $0.loading = true; $0.failed = false }
        loadStarredBy(item.id, known)
    }

    /// Changes a server's list, if it is still as far along as `known`, and read by the same reader.
    private func updateStarredBy(_ id: String, _ known: StarredByServer, _ change: (inout StarredByServer) -> Void) {
        guard let index = starredBy[id]?.firstIndex(where: { $0.host == known.host && $0.context == known.context && $0.page == known.page }) else { return }
        change(&starredBy[id]![index])
    }

    /// Reads the page after what `known` has, as its reader and nobody else. An answer that comes once that reader has changed isn't shown.
    private func loadStarredBy(_ id: String, _ known: StarredByServer) {
        Task {
            do {
                guard let data = session.dataSource(host: known.host, account: known.account, anonymous: known.account == nil) else { throw AccountError.unknownAccount }
                let (people, hasMore) = try await data.starredBy(id, page: known.page)
                guard starredByContext(known.host) == known.context else { throw AccountError.unknownAccount }
                updateStarredBy(id, known) { list in
                    // (Someone who starred it meanwhile moves the pages along: nobody is listed twice.)
                    let listed = Set(list.people.map(\.id))
                    list.people += people.filter { !listed.contains($0.id) }
                    list.page += 1
                    list.hasMore = hasMore
                    list.loading = false
                }
            } catch {
                updateStarredBy(id, known) { $0.loading = false; $0.failed = true }
            }
        }
    }

    // MARK: What the lists only name

    /// An item of a list as it is drawn: one of another server, or one starred on this device, is read when its row is shown.
    enum Detail: Equatable {
        case post(FeedPost)
        case event(FeedEvent)
        case media(MediaItem)
        case gone
        case failed
    }

    @Published private var details: [String: Detail] = [:]
    private var detailsRead: [String: Int] = [:]
    /// As whom each was read (`AccountBook.context(for:)`): an account that is gone leaves nothing behind that only it could see.
    private var detailContexts: [String: (source: FeedSource, context: [String])] = [:]
    /// Moves on with every pull to refresh, and when an account that something was read as changes: what is shown is read again.
    @Published private(set) var revision = 0

    /// What to draw for it; nil while it is being read.
    func detail(_ item: MarkedItem) -> Detail? {
        switch item.content {
        // (A date of an event is a post without a title: its event is read.)
        case .post(let post) where !post.isOccasion: return .post(post)
        case .media(let media): return .media(media)
        default: return details[item.id]
        }
    }

    func read(_ item: MarkedItem, again: Bool = false) async {
        switch item.content {
        case .post(let post) where !post.isOccasion: return
        case .media: return
        default: break
        }
        guard again || detailsRead[item.id] != revision, !session.isDemo else { return }
        detailsRead[item.id] = revision
        let context = session.book.context(for: item.source)
        detailContexts[item.id] = (item.source, context)
        if again { details[item.id] = nil }
        do {
            let detail = try await fetch(item)
            if detailContexts[item.id]?.context == context { details[item.id] = detail }
        } catch {
            guard detailContexts[item.id]?.context == context else { return }
            if Task.isCancelled { detailsRead[item.id] = nil; return }
            // Gone, or not theirs to see: that is an answer. Anything else (a server that didn't) is left to try again.
            let isGone = switch error {
            case MastodonError.http(let status): status == 404 || status == 410
            case let error as RPCError: error.code == RPCError.notFound || error.code == RPCError.permissionDenied
            default: false
            }
            if isGone { details[item.id] = .gone } else if details[item.id] == nil { details[item.id] = .failed }
        }
    }

    private func forgetStaleDetails() {
        let stale = detailContexts.filter { session.book.context(for: $0.value.source) != $0.value.context }.map(\.key)
        guard !stale.isEmpty else { return }
        for id in stale {
            details[id] = nil
            detailsRead[id] = nil
            detailContexts[id] = nil
        }
        revision += 1
    }

    private func fetch(_ item: MarkedItem) async throws -> Detail {
        if item.source.kind != .rellm {
            // (The post alone: a listed post shows no conversation, and a failing one mustn't hide it.)
            return try await session.federatedPosts.post(source: item.source, id: item.sourceId).map { .post($0) } ?? .gone
        }
        // (A host somebody else's data named is only asked if it may be.)
        guard let data = session.strictDataSource(host: item.source.host) else { return .gone }
        if item.isMedia { return try await data.mediaToEdit(id: item.sourceId).map { .media(MediaAdapter(endpoint: data.endpoint).item($0)) } ?? .gone }
        var post = item.post
        if post == nil { post = try await data.post(id: item.sourceId) }
        guard let post else { return .gone }
        guard post.isOccasion else { return .post(post) }
        return try await data.occasions(postIds: [item.sourceId]).first { $0.occasionId == item.sourceId }.map { .event($0) } ?? .gone
    }

    // MARK: The accounts' lists

    /// One account's stars or saves.
    struct AccountList: Identifiable, Equatable {
        let mark: Mark
        let accountId: String
        var kind: SourceKind
        /// Its name, with the account's server / handle under it.
        var title: String
        var badge: String
        var avatarURL: URL?
        var items: [MarkedItem] = []
        /// The media that isn't in `items` as there are unread posts to come before it (`MarkedItem.merge`). Only My Media, which lists
        /// media alone, shows these.
        var olderMedia: [MarkedItem] = []
        /// Where the next (older) page continues; nil when the list has been read to its end (and always for a Rellm account, whose
        /// list is read up to `maxListed` at once).
        var next: String?
        /// There is more than was read.
        var hasMore = false
        var loading = false
        var failed = false
        /// Whether what failed was a read from the start (the first read, or a refresh) rather than a later page, which is what
        /// "Retry" has to repeat.
        var failedFromStart = false
        var loaded = false
        /// Which incarnation of the account's list this is: a read that began for an earlier one (the account was switched off
        /// and on again meanwhile) must not write into this one.
        var epoch = UUID()

        func names(_ itemId: String) -> Bool { items.contains { $0.id == itemId } || olderMedia.contains { $0.id == itemId } }

        var id: String { Self.id(mark, accountId) }
        static func id(_ mark: Mark, _ accountId: String) -> String { "\(mark)|\(accountId)" }
    }

    @Published private(set) var lists: [AccountList] = []

    func accountLists(_ mark: Mark) -> [AccountList] { lists.filter { $0.mark == mark } }

    /// Every account that can star and save, in the Accounts panel's order, with an empty list of each.
    private func currentLists() -> [AccountList] {
        let book = session.book
        let marking = Set(markingAccounts.map(\.id))
        let mastodon = Dictionary(uniqueKeysWithValues: book.enabledMastodon.map { ($0.id, $0) })
        let bluesky = Dictionary(uniqueKeysWithValues: book.enabledBluesky.map { ($0.id, $0) })
        func list(_ mark: Mark, _ row: AccountRowKind) -> AccountList? {
            switch row {
            case .rellm(let id):
                guard marking.contains(id), let account = book.rellm.first(where: { $0.id == id }) else { return nil }
                return AccountList(mark: mark, accountId: id, kind: .rellm, title: account.shownName, badge: account.host, avatarURL: account.avatarURL)
            case .mastodon(let id):
                guard let account = mastodon[id] else { return nil }
                return AccountList(
                    mark: mark, accountId: id, kind: .mastodon, title: "@\(account.username)", badge: account.instanceHost,
                    avatarURL: account.avatarURL.flatMap(URL.init(string:)))
            case .bluesky(let id):
                guard let account = bluesky[id] else { return nil }
                return AccountList(
                    mark: mark, accountId: id, kind: .bluesky, title: account.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? "@\(account.handle)",
                    badge: "@\(account.handle)", avatarURL: account.avatarURL.flatMap(URL.init(string:)))
            }
        }
        return Mark.allCases.flatMap { mark in book.accountRows.compactMap { list(mark, $0) } }
    }

    /// Reads the start of every account's lists (all of them again with `refreshAll`). Accounts that were switched off or signed out
    /// drop out; the others keep what they show while it is read again.
    func loadLists(refreshAll: Bool = false) async {
        guard !session.isDemo else { return }
        if refreshAll {
            overrides = [:]
            countDeltas = [:]
            networkCounts = [:]
            change { $0.forget() }
            ask()
        }
        let old = Dictionary(uniqueKeysWithValues: lists.map { ($0.id, $0) })
        lists = currentLists().map { list in
            guard var kept = old[list.id] else { return list }
            // (The account's name and picture may have changed.)
            kept.title = list.title
            kept.badge = list.badge
            kept.avatarURL = list.avatarURL
            return kept
        }
        let toLoad = lists.filter { refreshAll || !$0.loaded }.map(\.id)
        await withTaskGroup(of: Void.self) { group in
            for id in toLoad { group.addTask { await self.loadPage(of: id, fromStart: true) } }
        }
    }

    /// Everything the Starred page shows is read again.
    func refresh() async {
        revision += 1
        await loadLists(refreshAll: true)
    }

    /// The most read per list up front, and the most pages followed to get them -- the web app's `maxServerStars` /
    /// `maxServerStarPages`. No service says how many there are in all, so counting means following the pages; this is where it stops
    /// (the tab then says "300+"). A page can come back short or empty while still handing out a cursor, so the page count bounds the
    /// loop on its own.
    nonisolated static let maxListed = 300
    nonisolated static let maxListPages = 10

    /// The next page of a list (its end scrolled into view).
    func loadMore(_ id: String) async { await loadPage(of: id, fromStart: false) }

    /// Tries again what failed: the first read of the list, else its next page.
    func retry(_ id: String) async {
        guard let list = lists.first(where: { $0.id == id }) else { return }
        await loadPage(of: id, fromStart: !list.loaded || list.failedFromStart)
    }

    private struct Page {
        var items: [MarkedItem]
        var olderMedia: [MarkedItem] = []
        var next: String?
        var hasMore: Bool
    }

    private func page(_ list: AccountList, cursor: String?) async throws -> Page {
        let (book, loader) = (session.book, session.loader)
        let posts: FeedLoader.Page
        switch list.kind {
        case .rellm:
            guard let account = book.rellm.first(where: { $0.id == list.accountId }), let data = session.dataSource(host: account.host, account: account.id)
            else { throw CancellationError() }
            do {
                let (items, olderMedia, hasMore) = try await data.marked(list.mark, limit: Self.maxListed)
                return Page(items: items, olderMedia: olderMedia, next: nil, hasMore: hasMore)
            } catch let error as RPCError where error.code == RPCError.unimplemented {
                // A server from before accounts could star or save has no list to fail to read.
                change { $0.markUnsupported(account.host) }
                return Page(items: [], next: nil, hasMore: false)
            }
        case .mastodon:
            guard let account = book.mastodon.first(where: { $0.id == list.accountId }) else { throw CancellationError() }
            posts = list.mark == .star ? try await loader.favourites(of: account, cursor: cursor) : try await loader.bookmarks(of: account, cursor: cursor)
        case .bluesky:
            guard let account = book.bluesky.first(where: { $0.id == list.accountId }) else { throw CancellationError() }
            posts = list.mark == .star ? try await loader.likes(of: account, cursor: cursor) : try await loader.savedPosts(of: account, cursor: cursor)
        }
        return Page(items: posts.posts.map { MarkedItem(post: $0) }, next: posts.next, hasMore: posts.next != nil)
    }

    private func loadPage(of id: String, fromStart: Bool) async {
        guard let list = lists.first(where: { $0.id == id }), !list.loading else { return }
        let epoch = list.epoch
        let started = Date()
        // (A read for a list that has since been replaced changes nothing.)
        func update(_ change: (inout AccountList) -> Void) {
            guard let index = lists.firstIndex(where: { $0.id == id && $0.epoch == epoch }) else { return }
            change(&lists[index])
        }
        func current() -> AccountList? { lists.first { $0.id == id && $0.epoch == epoch } }
        var cursor = fromStart ? nil : list.next
        if !fromStart && (cursor == nil || !list.loaded) { return }
        update {
            $0.loading = true
            $0.failed = false
        }
        var pagesRead = 0
        do {
            var replacing = fromStart
            // A read from the start follows the pages (as the web app's) until a good number are in hand, so the count on the star
            // button and the tab means something before anything is scrolled. A later page (scrolling) reads on a few pages only until
            // something is added: a page that adds nothing to show (all of it already listed, or filtered out) says nothing about
            // whether more follows, and no row would be left to read on from.
            for _ in 0..<(fromStart ? Self.maxListPages : 6) {
                let page = try await self.page(list, cursor: cursor)
                var added = 0
                update { list in
                    // Without what the reader has taken back here since the read began.
                    let incoming = page.items.filter { overrides[key(list, $0)] != false }
                    if replacing {
                        // (The list counts as read from this moment only once its first page is in -- a failed or unfinished read
                        // leaves the earlier evidence as it was.)
                        listReadStarted[id] = started
                        // A mark made here while this read was under way may not be in the page yet (the instance or AppView lags,
                        // or the read began first): it stays, at the top, until the server's own list shows it.
                        let fresh = list.items.filter { item in
                            overrides[key(list, item)] == true && !incoming.contains { Self.isSame($0, item) }
                        }
                        list.items = fresh + incoming
                        list.olderMedia = page.olderMedia.filter { overrides[key(list, $0)] == nil }
                        added = list.items.count
                    } else {
                        // (A status can arrive under the account's own instance's id while a copy seen through another instance is
                        // already listed -- the one a like made here added: the server's copy takes its place.)
                        var new: [MarkedItem] = []
                        for item in incoming {
                            if let index = list.items.firstIndex(where: { Self.isSame($0, item) }) { list.items[index] = item } else { new.append(item) }
                        }
                        list.items += new
                        added = new.count
                    }
                    list.next = page.next
                    list.hasMore = page.hasMore
                    list.loaded = true
                    list.failed = false
                    list.failedFromStart = false
                }
                guard current() != nil else { return }
                replacing = false
                pagesRead += 1
                guard let next = page.next, next != cursor else { break }
                if fromStart {
                    if (current()?.items.count ?? 0) >= Self.maxListed { break }
                } else if added > 0 {
                    break
                }
                cursor = next
            }
            update { $0.loading = false }
        } catch {
            // A later page failing keeps what is already loaded (and says there is more) rather than failing the whole list;
            // only the first page's failure is a failure -- except an account that needs signing in again, which is said.
            let keeps = fromStart && pagesRead > 0 && current()?.items.isEmpty == false && FeedFailure.message(for: error) != "Sign in again"
            update {
                $0.loading = false
                // A Mastodon account connected before the app asked for bookmarks can't list them: saving says so when it is tried.
                if case MastodonError.http(403) = error, $0.mark == .save { $0.loaded = true; return }
                // (What came in stays, with the cursor of the last good page: "Retry" continues from there.)
                $0.failed = true
                $0.failedFromStart = fromStart && !keeps
            }
        }
    }

    private nonisolated static func isSame(_ a: MarkedItem, _ b: MarkedItem) -> Bool {
        if a.id == b.id { return true }
        guard let x = a.post, let y = b.post else { return false }
        return isSame(x, y)
    }

    private nonisolated static func isSame(_ a: FeedPost, _ b: FeedPost) -> Bool {
        if a.source == b.source && a.sourceId == b.sourceId { return true }
        // (A status seen through another instance has another ID there, but the same address.)
        if a.source.kind == .mastodon, let x = a.permalink, let y = b.permalink { return x == y }
        return false
    }

    /// An account's list follows a mark made here.
    private func noteInList(_ mark: Mark, _ on: Bool, _ item: MarkedItem, accountId: String) {
        guard let index = lists.firstIndex(where: { $0.id == AccountList.id(mark, accountId) }) else { return }
        overrides[key(lists[index], item)] = on
        lists[index].items.removeAll { Self.isSame($0, item) }
        lists[index].olderMedia.removeAll { Self.isSame($0, item) }
        if on { lists[index].items.insert(item, at: 0) }
    }

    // MARK: Marks on Mastodon and Bluesky

    /// What the reader has just marked or unmarked through an account (`mark|account|item`), which the account's list (read earlier, and
    /// lagging behind a write on Bluesky) doesn't know yet. Dropped when the lists are read again from the start.
    @Published private var overrides: [String: Bool] = [:]
    /// The net change to a post's like count from what the reader did here, for a post whose server didn't say a new count.
    @Published private var countDeltas: [String: Int] = [:]
    /// The like count an account's instance reported after a favourite (Mastodon).
    @Published private var networkCounts: [String: Int] = [:]
    /// Bluesky like records made here, kept so an unlike straight after still finds its record.
    private var knownLikes: [String: String] = [:]
    /// The last mark the network accepted from here and when. Unlike the overrides it survives a list refresh, so a card read before
    /// the write (its `viewerStar` older than this) can't bring the old state back.
    private var lastWrites: [String: (on: Bool, at: Date)] = [:]
    private static let writeMemory: TimeInterval = 600
    /// How long after a write a read of an account's list can still miss it (Bluesky's lag): a list read that began later than this
    /// is newer than the write and is believed over it.
    private static let listLag: TimeInterval = 5
    /// When each list was last begun being read from the start.
    private var listReadStarted: [String: Date] = [:]

    /// One post, however it was reached: a Mastodon status is named by its address (its ID means something only to the instance that
    /// served it, so two copies of one post have two IDs), a Bluesky post by its `at://` URI.
    private func key(_ mark: Mark, _ post: FeedPost, accountId: String) -> String {
        let identity = post.source.kind == .mastodon ? (post.permalink?.absoluteString ?? "\(post.source.host)/\(post.sourceId)") : post.sourceId
        return "\(mark)|\(accountId)|\(identity)"
    }

    private func key(_ list: AccountList, _ item: MarkedItem) -> String {
        if list.kind != .rellm, let post = item.post { return key(list.mark, post, accountId: list.accountId) }
        return "\(list.id)|\(item.id)"
    }

    private func isOnNetwork(_ mark: Mark, _ post: FeedPost, accountId: String) -> Bool {
        let key = self.key(mark, post, accountId: accountId)
        if let chosen = overrides[key] { return chosen }
        if let viewer = post.viewerStar, viewer.accountId == accountId, let marked = mark == .star ? viewer.liked : viewer.saved {
            // The reading account's own say, marked or not, unless the reader has written since that read.
            if let write = lastWrites[key], write.at >= viewer.readAt { return write.on }
            return marked
        }
        let list = lists.first { $0.id == AccountList.id(mark, accountId) }
        let listed = list?.items.contains { $0.post.map { Self.isSame($0, post) } ?? false } ?? false
        // No say from the network with this post: a write made here a moment ago beats the account's list unless that list is
        // newer than the write (Bluesky's lags a few seconds behind it). A newer list proves a like by having the post; it proves
        // an unlike by lacking it only if every page was read (a post may be on one not read yet).
        if let write = lastWrites[key], Date().timeIntervalSince(write.at) < Self.writeMemory {
            let listIsNewer = (listReadStarted[AccountList.id(mark, accountId)] ?? .distantPast) >= write.at.addingTimeInterval(Self.listLag)
            if !listIsNewer { return write.on }
            if listed { return true }
            guard let list, list.loaded, !list.loading, !list.hasMore else { return write.on }
            return false
        }
        return listed
    }

    /// The network's own count: what the instance last said, else the post's own count moved by what was done here.
    private func networkStarCount(_ post: FeedPost, accountId: String?) -> Int {
        guard let accountId else { return post.likeCount }
        let key = self.key(.star, post, accountId: accountId)
        return networkCounts[key] ?? max(0, post.likeCount + (countDeltas[key] ?? 0))
    }

    /// Favourites / likes or bookmarks / saves the post through the account, or takes it back.
    private func setOnNetwork(_ mark: Mark, _ on: Bool, _ post: FeedPost, accountId: String) async throws {
        let key = self.key(mark, post, accountId: accountId)
        let before = (override: overrides[key], delta: countDeltas[key], count: networkCounts[key])
        overrides[key] = on
        if mark == .star {
            countDeltas[key] = (before.delta ?? 0) + (on ? 1 : -1)
            networkCounts[key] = nil
        }
        do {
            switch mark {
            case .star:
                // (The like record the network reported for the reading account, so that a like made elsewhere can be removed too.)
                let viewerLike = post.viewerStar.flatMap { $0.accountId == accountId && $0.liked ? $0.likeURI : nil }
                switch try await session.accounts.setServerStar(on, post: post, accountId: accountId, knownLike: knownLikes[key] ?? viewerLike) {
                case .mastodon(let count): networkCounts[key] = count
                case .blueskyLiked(let uri): knownLikes[key] = uri
                case .blueskyUnliked: knownLikes[key] = nil
                case .unchanged:
                    // Already as asked (a like the list hadn't shown, one already gone): the count didn't move.
                    countDeltas[key] = before.delta
                }
            case .save:
                try await session.accounts.setServerSave(on, source: post.source, sourceId: post.sourceId, permalink: post.permalink, accountId: accountId)
            }
            lastWrites[key] = (on, Date())
            if lastWrites.count > 500, let oldest = lastWrites.min(by: { $0.value.at < $1.value.at })?.key { lastWrites[oldest] = nil }
            noteInList(mark, on, MarkedItem(post: post), accountId: accountId)
        } catch {
            overrides[key] = before.override
            countDeltas[key] = before.delta
            networkCounts[key] = before.count
            throw error
        }
    }

    // MARK: Counts for the star button and the tabs

    func count(_ mark: Mark) -> Int { accountLists(mark).reduce(0) { $0 + $1.items.count } }
    func hasMore(_ mark: Mark) -> Bool { accountLists(mark).contains { $0.hasMore } }
    /// Whether any account's stars are being read (the star button shows a spinner meanwhile).
    func isLoading(_ mark: Mark) -> Bool { accountLists(mark).contains { $0.loading } }
    /// Whether the mark's tab has anything to show: items, or an account that couldn't be read (which says so, with a Retry).
    func hasRows(_ mark: Mark) -> Bool { accountLists(mark).contains { !$0.items.isEmpty || $0.failed } }
}
