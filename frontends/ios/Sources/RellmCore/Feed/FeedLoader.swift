import Foundation

/// What a feed is a feed *of*.
enum FeedMode: String, CaseIterable, Sendable, Identifiable {
    case recent, popular, following
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: return "Recent"
        case .popular: return "Popular"
        case .following: return "Following"
        }
    }
    /// What the web app's sort `<select>` calls it ("Recent Posts", "Recently Popular Posts", "Following Posts"): the heading of a
    /// posts section, as Elm's `sortLabel`.
    var postsTitle: String {
        switch self {
        case .recent: return "Recent Posts"
        case .popular: return "Recently Popular Posts"
        case .following: return "Following Posts"
        }
    }
    var order: FeedOrder { self == .popular ? .rank : .recency }

    /// What a feed really asks for. A text search wins over the sort (everyone's posts, the best matches first) and so does a
    /// "Posts Before" cutoff over Popular (newest first, before the date); "Following" keeps its meaning with a cutoff but
    /// falls back to everyone's posts while searching -- as the web app's.
    func effective(search: String?, before: Date?) -> FeedMode {
        if search?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false { return .recent }
        if before != nil && self == .popular { return .recent }
        return self
    }

    /// How a feed under `search` is ordered: a search's results are ranked by the sources (best match first).
    func order(search: String?, before: Date? = nil) -> FeedOrder {
        search?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? .rank : effective(search: nil, before: before).order
    }
}

/// Narrows a feed to one person (a profile page), by the id each network knows them by.
struct FeedAuthorFilter: Equatable, Sendable {
    var rellmHost: String?
    var rellmUserId: String?
    var mastodonInstance: String?
    var mastodonAccountId: String?
    var blueskyActor: String?
    /// Other Rellm profiles the person has linked (`User.federated_profiles`) whose posts and events are read along with theirs
    /// -- on other servers, or other accounts on the same one. Each is `verified` only when it links back (`FederatedProfiles`).
    var federated: [FederatedRellmAuthor] = []

    /// Every Rellm user id this profile reads on `host`: the person's own first, then the linked ones there (once each).
    func rellmUserIds(on host: String) -> [String] {
        var ids: [String] = []
        if let rellmHost, let rellmUserId, FederatedProfiles.sameHost(rellmHost, host) { ids.append(rellmUserId) }
        for author in federated where FederatedProfiles.sameHost(author.host, host) && !ids.contains(author.userId) { ids.append(author.userId) }
        return ids
    }

    /// The Rellm servers this profile is read from: the person's own, then the linked ones (once each).
    var rellmHosts: [String] {
        var hosts: [String] = []
        func add(_ host: String) { if !hosts.contains(where: { FederatedProfiles.sameHost($0, host) }) { hosts.append(host) } }
        if let rellmHost, rellmUserId != nil { add(rellmHost) }
        for author in federated { add(author.host) }
        return hosts
    }

    /// Whether `host` is the server the person's own profile is on (not one only a linked profile named).
    func isOwnHost(_ host: String) -> Bool {
        rellmUserId != nil && rellmHost.map { FederatedProfiles.sameHost($0, host) } == true
    }

    /// Whether something by `userId` on `host` comes from a linked profile that doesn't link back (never the person's own).
    func isUnverified(host: String, userId: String) -> Bool {
        federated.contains { !$0.verified && $0.userId == userId && FederatedProfiles.sameHost($0.host, host) }
            && !(rellmUserId == userId && rellmHost.map { FederatedProfiles.sameHost($0, host) } == true)
    }
}

/// One extra Rellm profile a profile page also reads (`FeedAuthorFilter.federated`).
struct FederatedRellmAuthor: Equatable, Hashable, Sendable {
    var host: String
    var userId: String
    var verified: Bool
}

/// Decides which sources a feed reads, and loads one page of one source. All the network rules (which timeline,
/// signed-in or anonymous, what the cursor is) live here, not in views, so they are tested.
struct FeedLoader: Sendable {
    let accounts: AccountService
    let rpc: RellmRPC
    let mainHost: String

    init(accounts: AccountService, rpc: RellmRPC, mainHost: String) {
        self.accounts = accounts
        self.rpc = rpc
        self.mainHost = mainHost
    }

    // MARK: Which sources

    /// The sources a feed of `mode` reads, in the order the Countabilibar lists them.
    static func sources(book: AccountBook, mainHost: String, mode: FeedMode, filter: FeedAuthorFilter? = nil) -> [FeedSource] {
        var result: [FeedSource] = []
        if let filter {
            // A profile reads only the networks the person is on.
            // A linked profile's server is somewhere the profile *named*: it is read only if it is a public address or a server the
            // reader has switched on (`DestinationPolicy`) -- the person's own server is where the reader opened them.
            let trusted = book.approvedRellmServers(main: mainHost)
            for host in filter.rellmHosts where filter.isOwnHost(host) || DestinationPolicy.allows(host, trusted: trusted) {
                result.append(FeedSource(kind: .rellm, host: host))
            }
            if let instance = filter.mastodonInstance, filter.mastodonAccountId != nil { result.append(FeedSource(kind: .mastodon, host: instance)) }
            if filter.blueskyActor != nil { result.append(.bluesky) }
            return result
        }
        for host in book.rellmServers(main: mainHost) {
            // "Following" only means something where the reader is signed in.
            if mode == .following && book.activeRellmAccount(on: host) == nil { continue }
            let source = FeedSource(kind: .rellm, host: host)
            // The app's own server is always read; the others can be switched off.
            if host != mainHost && book.isPaused(source) { continue }
            result.append(source)
        }
        var seen = Set<String>()
        for account in book.enabledMastodon where seen.insert(account.instanceHost).inserted {
            let source = FeedSource(kind: .mastodon, host: account.instanceHost)
            // The Servers switch covers an instance the reader is signed in to as well.
            if !book.isPaused(source) { result.append(source) }
        }
        // An instance read anonymously has no "Following": only its public timelines.
        if mode != .following {
            for host in book.browsedMastodon where seen.insert(host).inserted {
                let source = FeedSource(kind: .mastodon, host: host)
                if !book.isPaused(source) { result.append(source) }
            }
        }
        if !book.enabledBluesky.isEmpty {
            if !book.isPaused(.bluesky) { result.append(.bluesky) }
        } else if mode != .following, book.browsedBluesky != nil, !book.isPaused(.bluesky) {
            result.append(.bluesky)
        }
        return result
    }

    // MARK: One page

    struct Page: Sendable {
        var posts: [FeedPost]
        var next: String?
        /// For a page that merges several accounts on one server (each paged on its own): the ids of those with more to give
        /// (`SourceFeed.unfinishedAuthors`); nil for a single stream.
        var unfinishedAuthors: [String]?
    }

    /// One page of `source`. `search` is a text search (Rellm servers and Bluesky search; a Mastodon timeline can't be searched
    /// anonymously, so it has nothing to add) and `before` shows only what was posted before then (Rellm: natively; Mastodon:
    /// a snowflake `max_id`; Bluesky: a search with `until`). `mode` is what the reader chose -- the caller passes `.recent`
    /// while a search or a cutoff is in force (`FeedMode.effective`).
    func page(
        source: FeedSource, mode: FeedMode, cursor: String?, excludedAuthorIds: [String] = [], filter: FeedAuthorFilter? = nil,
        search: String? = nil, before: Date? = nil
    ) async throws -> Page {
        let text = search?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch source.kind {
        case .rellm: return try await rellmPage(source, mode, cursor, excludedAuthorIds, filter, text?.isEmpty == false ? text : nil, before)
        case .mastodon:
            if text?.isEmpty == false { return Page(posts: [], next: nil) }
            return try await mastodonPage(source, mode, cursor, filter, before)
        case .bluesky: return try await blueskyPage(mode, cursor, filter, text?.isEmpty == false ? text : nil, before)
        }
    }

    /// Mastodon IDs are snowflakes (milliseconds since the epoch, shifted left 16 bits): the first ID of a moment, for
    /// `max_id`, which asks for what came before it.
    static func mastodonMaxId(before date: Date) -> String {
        String(UInt64(max(0, date.timeIntervalSince1970 * 1000)) << 16)
    }

    private func rellmPage(_ source: FeedSource, _ mode: FeedMode, _ cursor: String?, _ excluded: [String], _ filter: FeedAuthorFilter?, _ search: String?, _ before: Date?) async throws -> Page {
        guard let endpoint = ServerEndpoint(source.host) else { throw RPCError(code: RPCError.notFound, message: "invalid_server") }
        var request = RellmDataSource.PostsRequest()
        switch mode {
        case .recent: request.listing = .allAccessiblePosts
        case .popular: request.listing = .recentlyPopularPosts
        case .following: request.listing = .followingPosts
        }
        // The cursor is the next page number, plus -- for Popular, whose ranking moves with the clock -- the moment the
        // first page was asked at ("2@1767800000"), sent as `published_or_created_before` so the pages stay one ranking.
        let parts = (cursor ?? "0").split(separator: "@", maxSplits: 1).map(String.init)
        let page = Int(parts.first ?? "0") ?? 0
        var pin: Date?
        if mode == .popular {
            pin = parts.count > 1 ? Double(parts[1]).map { Date(timeIntervalSince1970: $0) } : nil
            pin = pin ?? Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))  // whole seconds: the cursor keeps them
            request.publishedOrCreatedBefore = pin
        } else if let before {
            request.publishedOrCreatedBefore = before
        }
        request.page = page
        request.excludedAuthorUserIds = excluded
        request.searchText = search
        let data = RellmDataSource(endpoint: endpoint, rpc: rpc, accounts: accounts)
        let next = pin.map { "\(page + 1)@\(Int($0.timeIntervalSince1970))" } ?? String(page + 1)
        let ids = filter?.rellmUserIds(on: source.host) ?? []
        guard ids.count > 1 else {
            request.authorUserId = ids.first
            let result = try await data.posts(request)
            return Page(posts: result.posts, next: result.hasMore ? next : nil)
        }
        // A profile and its linked profiles on this one server: each account is asked for its own page and the answers merged,
        // newest first. Each keeps its own place (`m:2,-,0`: the next page of each, `-` = read to the end), so one that fails
        // for a reason that may pass (a timeout) is asked for the same page again next time instead of being skipped, while
        // one that can't be read at all (a private account, a missing one) is dropped. All of them failing is the failure.
        let suffix = pin.map { "@\(Int($0.timeIntervalSince1970))" } ?? ""
        var pages = Self.authorPages(parts.first, count: ids.count)
        var posts: [FeedPost] = []
        var failure: Error?
        var answered = false
        var seen = Set<String>()
        for (index, id) in ids.enumerated() {
            guard let own = pages[index] else { continue }
            var one = request
            one.authorUserId = id
            one.page = own
            do {
                let result = try await data.posts(one)
                answered = true
                pages[index] = result.hasMore ? own + 1 : nil
                posts += result.posts.filter { seen.insert($0.id).inserted }
            } catch {
                failure = failure ?? error
                if let rpc = error as? RPCError, [RPCError.notFound, RPCError.permissionDenied].contains(rpc.code) { pages[index] = nil }
            }
        }
        if !answered, let failure { throw failure }
        posts.sort { $0.sortDate > $1.sortDate }
        guard pages.contains(where: { $0 != nil }) else { return Page(posts: posts, next: nil) }
        let unfinished = ids.indices.filter { pages[$0] != nil }.map { ids[$0] }
        return Page(posts: posts, next: "m:" + pages.map { $0.map(String.init) ?? "-" }.joined(separator: ",") + suffix, unfinishedAuthors: unfinished)
    }

    /// Where each of `count` accounts on one server is: a plain page number (a feed's first request, or one that read a single
    /// account) applies to all of them; `m:2,-,0` is each one's own next page, `-` meaning it has been read to the end.
    static func authorPages(_ cursor: String?, count: Int) -> [Int?] {
        guard let cursor, cursor.hasPrefix("m:") else { return Array(repeating: Int(cursor ?? "0") ?? 0, count: count) }
        let parts = cursor.dropFirst(2).split(separator: ",", omittingEmptySubsequences: false).map { Int($0) }
        return (0..<count).map { $0 < parts.count ? parts[$0] : nil }
    }

    private func mastodonPage(_ source: FeedSource, _ mode: FeedMode, _ cursor: String?, _ filter: FeedAuthorFilter?, _ before: Date?) async throws -> Page {
        let book = await accounts.book
        let account = book.enabledMastodon.first { $0.instanceHost == source.host }
        let clock = ReadClock()
        let timeline: MastodonAPI.Timeline
        if let filter, filter.mastodonInstance == source.host, let id = filter.mastodonAccountId {
            timeline = .account(id: id)
        } else {
            switch mode {
            case .popular: timeline = .trending
            case .recent, .following: timeline = account != nil ? .home : .local
            }
        }
        let api = accounts.mastodonAPI
        // "Before" starts the first page at the cutoff (trends are ranked, not dated: they have no such thing).
        let start = cursor ?? (timeline == .trending ? nil : before.map(Self.mastodonMaxId(before:)))
        let result: MastodonAPI.Page
        if let account {
            result = try await accounts.performMastodon(accountId: account.id) { account in
                clock.mark()
                return try await api.timeline(timeline, instance: source.host, token: account.accessToken, cursor: start)
            }
        } else {
            result = try await api.timeline(timeline, instance: source.host, token: nil, cursor: start)
        }
        // An instance whose IDs aren't snowflakes (Pleroma, GoToSocial) may ignore the synthetic cursor: check the dates too.
        let adapter = MastodonAdapter(instance: source.host, viewerAccountId: account?.id, viewerReadAt: clock.value)
        var posts = result.statuses.compactMap { adapter.post($0) }
        if let before { posts = posts.filter { $0.sortDate < before } }
        return Page(posts: posts, next: result.next)
    }

    private func blueskyPage(_ mode: FeedMode, _ cursor: String?, _ filter: FeedAuthorFilter?, _ search: String?, _ before: Date?) async throws -> Page {
        let book = await accounts.book
        let account = book.enabledBluesky.first
        // (Each read gets an adapter dated by its own latest attempt.)
        func adapter(_ clock: ReadClock) -> BlueskyAdapter { BlueskyAdapter(viewerAccountId: account?.id, viewerReadAt: clock.value) }
        let api = accounts.blueskyAPI
        // A search -- or a cutoff, which Bluesky only knows as a search's `until` (a common word stands in for "everything",
        // as the web app does: `*` can't be combined with `until`) -- reads the whole network. A person's own posts have no search,
        // and neither does "Following", whose timeline can't be bounded: that one is read page by page and cut by date below.
        if filter == nil, search != nil || (before != nil && mode != .following) {
            let query = search ?? "a"
            let latest = search == nil
            let found: BlueskyAPI.FeedPage
            let clock = ReadClock()
            if let account {
                found = try await accounts.performBluesky(accountId: account.id) { account in
                    clock.mark()
                    return try await api.searchPosts(query: query, latest: latest, until: before, host: account.pdsHost, accessJwt: account.accessJwt, cursor: cursor)
                }
            } else {
                found = try await api.searchPosts(query: query, latest: latest, until: before, host: nil, accessJwt: nil, cursor: cursor, appView: book.browsedBluesky)
            }
            let reader = adapter(clock)
            return Page(posts: found.items.compactMap { reader.post($0) }, next: found.cursor)
        }
        let feed: BlueskyAPI.Feed
        if let actor = filter?.blueskyActor {
            feed = .author(actor: actor)
        } else {
            switch mode {
            case .popular: feed = .whatsHot
            case .recent, .following: feed = account != nil ? .timeline : .whatsHot
            }
        }
        func fetch(_ cursor: String?, _ clock: ReadClock) async throws -> BlueskyAPI.FeedPage {
            if let account {
                return try await accounts.performBluesky(accountId: account.id) { account in
                    clock.mark()
                    return try await api.feed(feed, host: account.pdsHost, accessJwt: account.accessJwt, cursor: cursor)
                }
            }
            // Anonymous reads go to the recommended AppView when the admin named one (else Bluesky's own).
            return try await api.feed(feed, host: nil, accessJwt: nil, cursor: cursor, appView: book.browsedBluesky)
        }
        var clock = ReadClock()
        var result = try await fetch(cursor, clock)
        var reader = adapter(clock)
        var posts = result.items.compactMap { reader.post($0) }
        guard let before else { return Page(posts: posts, next: result.cursor) }
        // "Posts Before": keep what is older than the cutoff, reading on (a few pages at most) while none of a page is.
        posts = posts.filter { $0.sortDate < before }
        var pagesRead = 1
        while posts.isEmpty, let next = result.cursor, pagesRead < Self.maxCutoffPages {
            clock = ReadClock()
            result = try await fetch(next, clock)
            reader = adapter(clock)
            posts = result.items.compactMap { reader.post($0) }.filter { $0.sortDate < before }
            pagesRead += 1
        }
        // Still nothing older than the cutoff after this batch: the cursor stays, so the next batch carries on from here (the feed
        // reads on until it has something to show or the timeline ends, as it does for any sparse source) and nothing older is lost.
        return Page(posts: posts, next: result.cursor)
    }

    /// How many timeline pages a cutoff read may skip through to reach posts older than it.
    static let maxCutoffPages = 5

    // MARK: Stars kept on a server

    /// One page of what a connected Mastodon account has favourited, newest first.
    func favourites(of account: MastodonAccount, cursor: String?) async throws -> Page {
        let api = accounts.mastodonAPI
        let adapter = MastodonAdapter(instance: account.instanceHost)
        let result = try await accounts.performMastodon(accountId: account.id) { account in
            try await api.favourites(instance: account.instanceHost, token: account.accessToken, cursor: cursor)
        }
        return Page(posts: result.statuses.compactMap { adapter.post($0) }, next: result.next)
    }

    /// One page of what a connected Bluesky account has liked, newest first.
    func likes(of account: BlueskyAccount, cursor: String?) async throws -> Page {
        let api = accounts.blueskyAPI
        let adapter = BlueskyAdapter()
        let result = try await accounts.performBluesky(accountId: account.id) { account in
            try await api.likes(actor: account.did, host: account.pdsHost, accessJwt: account.accessJwt, cursor: cursor)
        }
        return Page(posts: result.items.compactMap { adapter.post($0) }, next: result.cursor)
    }
}

/// A short, PII-free message for a failed source's chip.
enum FeedFailure {
    static func message(for error: Error) -> String {
        // A private address only the server's recommendations named: add it (or sign in there) to read it.
        if let error = error as? RellmClientError, error == .destinationRefused { return "Private address: add it to read it" }
        if let error = error as? RPCError { return error.isInvalidAuthToken || error.isSessionEnded ? "Sign in again" : "Server error" }
        if let error = error as? AccountError, error == .sessionEnded { return "Sign in again" }
        if let error = error as? MastodonError, error == .unauthorized { return "Sign in again" }
        if let error = error as? BlueskyError, error == .expiredToken { return "Sign in again" }
        if error is URLError { return "Offline" }
        return "Couldn't load"
    }
}
