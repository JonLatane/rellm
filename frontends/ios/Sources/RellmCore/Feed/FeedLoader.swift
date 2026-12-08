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
    var order: FeedOrder { self == .popular ? .rank : .recency }
}

/// Narrows a feed to one person (a profile page), by the id each network knows them by.
struct FeedAuthorFilter: Equatable, Sendable {
    var rellmHost: String?
    var rellmUserId: String?
    var mastodonInstance: String?
    var mastodonAccountId: String?
    var blueskyActor: String?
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
            if let host = filter.rellmHost, filter.rellmUserId != nil { result.append(FeedSource(kind: .rellm, host: host)) }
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
    }

    func page(
        source: FeedSource, mode: FeedMode, cursor: String?, excludedAuthorIds: [String] = [], filter: FeedAuthorFilter? = nil, search: String? = nil
    ) async throws -> Page {
        switch source.kind {
        case .rellm: return try await rellmPage(source, mode, cursor, excludedAuthorIds, filter, search)
        case .mastodon: return try await mastodonPage(source, mode, cursor, filter)
        case .bluesky: return try await blueskyPage(mode, cursor, filter)
        }
    }

    private func rellmPage(_ source: FeedSource, _ mode: FeedMode, _ cursor: String?, _ excluded: [String], _ filter: FeedAuthorFilter?, _ search: String?) async throws -> Page {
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
        }
        request.page = page
        request.excludedAuthorUserIds = excluded
        request.searchText = search
        if let filter, filter.rellmHost == source.host { request.authorUserId = filter.rellmUserId }
        let result = try await RellmDataSource(endpoint: endpoint, rpc: rpc, accounts: accounts).posts(request)
        let next = pin.map { "\(page + 1)@\(Int($0.timeIntervalSince1970))" } ?? String(page + 1)
        return Page(posts: result.posts, next: result.hasMore ? next : nil)
    }

    private func mastodonPage(_ source: FeedSource, _ mode: FeedMode, _ cursor: String?, _ filter: FeedAuthorFilter?) async throws -> Page {
        let book = await accounts.book
        let adapter = MastodonAdapter(instance: source.host)
        let account = book.enabledMastodon.first { $0.instanceHost == source.host }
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
        let result: MastodonAPI.Page
        if let account {
            result = try await accounts.performMastodon(accountId: account.id) { account in
                try await api.timeline(timeline, instance: source.host, token: account.accessToken, cursor: cursor)
            }
        } else {
            result = try await api.timeline(timeline, instance: source.host, token: nil, cursor: cursor)
        }
        return Page(posts: result.statuses.compactMap { adapter.post($0) }, next: result.next)
    }

    private func blueskyPage(_ mode: FeedMode, _ cursor: String?, _ filter: FeedAuthorFilter?) async throws -> Page {
        let book = await accounts.book
        let adapter = BlueskyAdapter()
        let account = book.enabledBluesky.first
        let feed: BlueskyAPI.Feed
        if let actor = filter?.blueskyActor {
            feed = .author(actor: actor)
        } else {
            switch mode {
            case .popular: feed = .whatsHot
            case .recent, .following: feed = account != nil ? .timeline : .whatsHot
            }
        }
        let api = accounts.blueskyAPI
        let result: BlueskyAPI.FeedPage
        if let account {
            result = try await accounts.performBluesky(accountId: account.id) { account in
                try await api.feed(feed, host: account.pdsHost, accessJwt: account.accessJwt, cursor: cursor)
            }
        } else {
            // Anonymous reads go to the recommended AppView when the admin named one (else Bluesky's own).
            result = try await api.feed(feed, host: nil, accessJwt: nil, cursor: cursor, appView: book.browsedBluesky)
        }
        return Page(posts: result.items.compactMap { adapter.post($0) }, next: result.cursor)
    }
}

/// A short, PII-free message for a failed source's chip.
enum FeedFailure {
    static func message(for error: Error) -> String {
        if let error = error as? RPCError { return error.isInvalidAuthToken || error.isSessionEnded ? "Sign in again" : "Server error" }
        if let error = error as? AccountError, error == .sessionEnded { return "Sign in again" }
        if let error = error as? MastodonError, error == .unauthorized { return "Sign in again" }
        if let error = error as? BlueskyError, error == .expiredToken { return "Sign in again" }
        if error is URLError { return "Offline" }
        return "Couldn't load"
    }
}
