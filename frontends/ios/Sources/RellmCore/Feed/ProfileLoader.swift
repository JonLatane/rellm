import Foundation

/// Who a profile page is about, in the common shape, and how to read just their posts and events.
struct ProfileSummary: Equatable, Sendable {
    var author: FeedAuthor
    var bio: [RichBlock]
    /// Narrows `FeedLoader` / events to this person.
    var filter: FeedAuthorFilter
    /// Their page on the web, for "Open in browser".
    var webURL: URL?
    var isRellm: Bool { author.source.kind == .rellm }
}

enum ProfileError: Error, Equatable { case notFound, unsupported }

/// Looks a `ProfileRef` (from an @mention, a tab, a tapped name) up on the network it belongs to.
struct ProfileLoader: Sendable {
    let accounts: AccountService
    let rpc: RellmRPC
    let mainHost: String

    func load(_ ref: ProfileRef) async throws -> ProfileSummary {
        switch ref {
        case .rellm(let username, let host): return try await rellm(username: username, id: nil, host: host ?? mainHost)
        case .rellmUser(let id, let host, let accountId): return try await rellm(username: nil, id: id, host: host, accountId: accountId)
        case .mastodon(let username, let instance): return try await mastodon(username: username, instance: instance)
        case .bluesky(let handle): return try await bluesky(handle: handle)
        }
    }

    private func rellm(username: String?, id: String?, host: String, accountId: String? = nil) async throws -> ProfileSummary {
        guard let endpoint = ServerEndpoint(host) else { throw ProfileError.notFound }
        // Read as the pinned account only while it can act: one that has since been switched off or signed out would make the
        // data source refuse before asking, though the profile is readable without it.
        var pinned = accountId
        if let id = accountId {
            let book = await accounts.book
            if !book.rellm.contains(where: { $0.id == id && $0.host == endpoint.host && $0.enabled && !$0.needsPassword }) { pinned = nil }
        }
        func lookup(as account: String?) async throws -> FeedUser? {
            let source = RellmDataSource(endpoint: endpoint, rpc: rpc, accounts: accounts, accountId: account)
            if let id { return try await source.user(id: id) }
            if let username { return try await source.user(username: username) }
            return nil
        }
        let found: FeedUser?
        do {
            found = try await lookup(as: pinned)
        } catch AccountError.sessionEnded where pinned != nil {
            // The book said the account could act, but refreshing its token found the session over (revoked, or expired since):
            // the profile is still readable without it. (Only this read falls back; writes and private reads never do.)
            found = try await lookup(as: nil)
        }
        guard let user = found else { throw ProfileError.notFound }
        return ProfileSummary(
            author: user.author,
            bio: MarkdownParser(base: endpoint.url(path: "/"), emoji: [:]).parse(user.bio).map { $0.resolvingLocalHost(endpoint.host) },
            filter: FeedAuthorFilter(rellmHost: endpoint.host, rellmUserId: user.id),
            // By ID: a username the web app reserves for a page of its own would open that page instead.
            webURL: endpoint.url(path: "/user/\(user.id)"))
    }

    private func mastodon(username: String, instance: String) async throws -> ProfileSummary {
        guard let endpoint = ServerEndpoint(instance) else { throw ProfileError.notFound }
        let host = endpoint.host
        let api = accounts.mastodonAPI
        let book = await accounts.book
        let json: JSON
        if let account = book.enabledMastodon.first(where: { $0.instanceHost == host }) {
            json = try await accounts.performMastodon(accountId: account.id) { account in
                try await api.lookupAccount(acct: username, instance: host, token: account.accessToken)
            }
        } else {
            json = try await api.lookupAccount(acct: username, instance: host, token: nil)
        }
        guard let id = json["id"]?.text else { throw ProfileError.notFound }
        let adapter = MastodonAdapter(instance: host)
        var author = adapter.author(json)
        author.profile = .mastodon(username: username, instance: host)
        let bio = HTMLContentParser(emoji: author.emoji, base: endpoint.url(path: "/")).parse(json["note"]?.text ?? "")
        return ProfileSummary(
            author: author, bio: bio, filter: FeedAuthorFilter(mastodonInstance: host, mastodonAccountId: id),
            webURL: json["url"]?.text.flatMap { LinkSafety.safeURL($0) }.flatMap { URL(string: $0) })
    }

    private func bluesky(handle: String) async throws -> ProfileSummary {
        // A mention carries the account's DID; a typed or linked name is a handle.
        let isDID = handle.hasPrefix("did:") && handle.dropFirst(4).allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ":._%-".contains($0)) }
        guard let normalized = isDID ? handle : BlueskyAPI.normalizeHandle(handle) else { throw ProfileError.notFound }
        let api = accounts.blueskyAPI
        let book = await accounts.book
        let json: JSON
        if let account = book.enabledBluesky.first {
            json = try await accounts.performBluesky(accountId: account.id) { account in
                try await api.profile(actor: normalized, host: account.pdsHost, accessJwt: account.accessJwt)
            }
        } else {
            json = try await api.profile(actor: normalized, host: nil, accessJwt: nil)
        }
        let adapter = BlueskyAdapter()
        let author = adapter.author(json)
        let description = json["description"]?.text ?? ""
        let bio = description.isEmpty ? [] : BlueskyAdapter.content(text: description, facets: [])
        return ProfileSummary(
            author: author, bio: bio, filter: FeedAuthorFilter(blueskyActor: json["did"]?.text ?? normalized),
            webURL: URL(string: "https://bsky.app/profile/\(json["handle"]?.text ?? normalized)"))
    }
}
