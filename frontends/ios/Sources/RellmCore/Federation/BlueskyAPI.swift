import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum BlueskyError: Error, Equatable {
    case invalidHandle
    /// The handle or DID points at a PDS the app won't send an App Password to (not HTTPS, or an internal address).
    case unsafePDS
    case couldNotFindAccount
    /// Wrong handle or App Password.
    case invalidCredentials
    /// The access token expired (`ExpiredToken`): refresh and retry.
    case expiredToken
    /// The refresh token itself is dead: the account must be connected again.
    case sessionEnded
    case rateLimited
    case http(Int)
    /// The PDS says the record asked for isn't there (`RecordNotFound`).
    case recordNotFound
    /// A conditional write named a record version (`swapRecord`) that is no longer the current one (`InvalidSwap`).
    case invalidSwap
    case malformed
}

/// The slice of AT Protocol / Bluesky the app uses: sign-in with a handle and an **App Password** (never the account
/// password -- Bluesky's own recommendation for third-party apps), session refresh, and feeds.
struct BlueskyAPI: Sendable {
    /// Bluesky's public AppView: reads that need no account.
    static let publicHost = "public.api.bsky.app"
    /// Bluesky's own "What's Hot" feed generator.
    static let whatsHotFeed = "at://did:plc:z72i7hdynmk6r22z27h6tvur/app.bsky.feed.generator/whats-hot"
    static let defaultPDS = "bsky.social"

    let transport: any HTTPTransport
    var timeout: TimeInterval = 20

    init(transport: any HTTPTransport = URLSessionTransport(), timeout: TimeInterval = 20) {
        self.transport = transport
        self.timeout = timeout
    }

    // MARK: Finding the PDS

    /// A host the app will send an App Password to: a public-looking DNS name, never an address or internal name.
    static func isSafePDSHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        guard lower.contains("."), lower.count <= 253, !lower.hasPrefix("."), !lower.hasSuffix("."), !lower.contains("..") else { return false }
        guard lower.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") }) else { return false }
        // Not an IPv4 literal.
        if lower.split(separator: ".").allSatisfy({ $0.allSatisfy(\.isNumber) }) { return false }
        let internalSuffixes = [".local", ".internal", ".localhost", ".lan", ".home", ".corp", ".intranet", ".test", ".invalid", ".example"]
        if internalSuffixes.contains(where: lower.hasSuffix) || lower == "localhost" { return false }
        return true
    }

    /// Normalizes what a person types (`@alice.bsky.social`, `alice.bsky.social`) into a handle.
    static func normalizeHandle(_ input: String) -> String? {
        var handle = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if handle.hasPrefix("@") { handle.removeFirst() }
        if handle.hasPrefix("at://") { handle.removeFirst(5) }
        guard handle.contains("."), handle.count <= 253,
            handle.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") })
        else { return nil }
        return handle
    }

    /// The PDS hosting `handle`: handle -> DID (`resolveHandle`) -> DID document -> its `#atproto_pds` service.
    func resolvePDS(handle: String) async throws -> String {
        guard let handle = Self.normalizeHandle(handle) else { throw BlueskyError.invalidHandle }
        let resolved = try await get(host: Self.publicHost, method: "com.atproto.identity.resolveHandle", query: [("handle", handle)])
        guard let did = resolved["did"]?.text else { throw BlueskyError.couldNotFindAccount }
        return try await pds(for: did)
    }

    func pds(for did: String) async throws -> String {
        let documentURL: URL?
        if did.hasPrefix("did:plc:") {
            documentURL = URL(string: "https://plc.directory/\(did)")
        } else if did.hasPrefix("did:web:") {
            let host = String(did.dropFirst("did:web:".count)).replacingOccurrences(of: "%3A", with: ":")
            guard Self.isSafePDSHost(host) else { throw BlueskyError.unsafePDS }
            documentURL = URL(string: "https://\(host)/.well-known/did.json")
        } else {
            throw BlueskyError.couldNotFindAccount
        }
        guard let documentURL else { throw BlueskyError.couldNotFindAccount }
        var request = URLRequest(url: documentURL, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200, let document = try? JSON.parse(data) else { throw BlueskyError.couldNotFindAccount }
        for service in document["service"]?.array ?? [] {
            guard service["id"]?.text?.hasSuffix("#atproto_pds") == true, let endpoint = service["serviceEndpoint"]?.text,
                let url = URL(string: endpoint), url.scheme == "https", let host = url.host, Self.isSafePDSHost(host)
            else { continue }
            return host
        }
        throw BlueskyError.unsafePDS
    }

    // MARK: Sessions

    struct Session: Equatable, Sendable {
        var did: String
        var handle: String
        var accessJwt: String
        var refreshJwt: String
    }

    /// `com.atproto.server.createSession` on the account's own PDS.
    func createSession(pds: String, identifier: String, appPassword: String) async throws -> Session {
        guard Self.isSafePDSHost(pds) else { throw BlueskyError.unsafePDS }
        let body = try JSONSerialization.data(withJSONObject: ["identifier": identifier, "password": appPassword])
        return try session(from: try await post(host: pds, method: "com.atproto.server.createSession", body: body, bearer: nil))
    }

    /// `com.atproto.server.refreshSession`: the refresh JWT in, a new access/refresh pair out.
    func refreshSession(pds: String, refreshJwt: String) async throws -> Session {
        guard Self.isSafePDSHost(pds) else { throw BlueskyError.unsafePDS }
        do {
            return try session(from: try await post(host: pds, method: "com.atproto.server.refreshSession", body: nil, bearer: refreshJwt))
        } catch BlueskyError.invalidCredentials, BlueskyError.expiredToken {
            throw BlueskyError.sessionEnded
        }
    }

    private func session(from json: JSON) throws -> Session {
        guard let did = json["did"]?.text, let access = json["accessJwt"]?.text, let refresh = json["refreshJwt"]?.text else {
            throw BlueskyError.malformed
        }
        return Session(did: did, handle: json["handle"]?.text ?? did, accessJwt: access, refreshJwt: refresh)
    }

    // MARK: Reads

    struct FeedPage: Equatable, Sendable {
        var items: [JSON]
        var cursor: String?
    }

    enum Feed: Equatable, Sendable {
        /// The signed-in account's following timeline.
        case timeline
        /// Bluesky's "What's Hot" feed.
        case whatsHot
        case author(actor: String)
    }

    /// One page of a feed. With an `accessJwt` the call goes to the account's PDS (which serves it as that account);
    /// without one, to the public AppView.
    func feed(_ feed: Feed, host: String?, accessJwt: String?, cursor: String? = nil, limit: Int = 30, appView: String? = nil) async throws -> FeedPage {
        var query = [("limit", String(limit))]
        let method: String
        switch feed {
        case .timeline:
            method = "app.bsky.feed.getTimeline"
            query.append(("algorithm", "reverse-chronological"))
        case .whatsHot:
            method = "app.bsky.feed.getFeed"
            query.append(("feed", Self.whatsHotFeed))
        case .author(let actor):
            method = "app.bsky.feed.getAuthorFeed"
            query.append(("actor", actor))
            query.append(("filter", "posts_no_replies"))
        }
        if let cursor { query.append(("cursor", cursor)) }
        // An anonymous read goes to the AppView the server recommends (a public-looking name, nothing sent to it but the
        // query), else to Bluesky's own.
        let anonymousHost = appView.flatMap { Self.isSafePDSHost($0) ? $0 : nil } ?? Self.publicHost
        let json = try await get(host: accessJwt == nil ? anonymousHost : (host ?? Self.defaultPDS), method: method, query: query, bearer: accessJwt)
        return FeedPage(items: json["feed"]?.array ?? [], cursor: json["cursor"]?.text)
    }

    /// `app.bsky.feed.searchPosts`: posts matching `query` across the whole network (`latest`: newest first, else the most
    /// relevant), only those before `until` when given. Bluesky answers it for an account through its PDS and, anonymously,
    /// at `api.bsky.app` (the public AppView's other front door -- `public.api.bsky.app` refuses search).
    func searchPosts(query: String, latest: Bool, until: Date?, host: String?, accessJwt: String?, cursor: String? = nil, limit: Int = 20, appView: String? = nil) async throws -> FeedPage {
        var items = [("q", query), ("sort", latest ? "latest" : "top"), ("limit", String(limit))]
        if let until { items.append(("until", Self.timestamp(until))) }
        if let cursor { items.append(("cursor", cursor)) }
        let anonymous = appView.flatMap { Self.isSafePDSHost($0) ? $0 : nil } ?? Self.publicHost
        let anonymousHost = anonymous == Self.publicHost ? "api.bsky.app" : anonymous
        let json = try await get(host: accessJwt == nil ? anonymousHost : (host ?? Self.defaultPDS), method: "app.bsky.feed.searchPosts", query: items, bearer: accessJwt)
        return FeedPage(items: json["posts"]?.array ?? [], cursor: json["cursor"]?.text)
    }

    /// `app.bsky.feed.getActorLikes`: the posts `actor` has liked, newest like first (the account's own likes need its session).
    func likes(actor: String, host: String?, accessJwt: String, cursor: String? = nil, limit: Int = 30) async throws -> FeedPage {
        var query = [("actor", actor), ("limit", String(limit))]
        if let cursor { query.append(("cursor", cursor)) }
        let json = try await get(host: host ?? Self.defaultPDS, method: "app.bsky.feed.getActorLikes", query: query, bearer: accessJwt)
        return FeedPage(items: json["feed"]?.array ?? [], cursor: json["cursor"]?.text)
    }

    /// `app.bsky.bookmark.getBookmarks`: the account's own saved posts, newest first (each item's post is its `item`).
    func bookmarks(host: String, accessJwt: String, cursor: String? = nil, limit: Int = 30) async throws -> FeedPage {
        var query = [("limit", String(limit))]
        if let cursor { query.append(("cursor", cursor)) }
        let json = try await get(host: host, method: "app.bsky.bookmark.getBookmarks", query: query, bearer: accessJwt)
        return FeedPage(items: json["bookmarks"]?.array ?? [], cursor: json["cursor"]?.text)
    }

    /// Saves the post at `uri` for the account, or takes it off its saved posts. Unlike a like this is no record in the account's
    /// repository, just the AppView's own private note, so it shows in `bookmarks` at once and both are fine to repeat.
    func setBookmark(_ save: Bool, uri: String, pds: String, accessJwt: String) async throws {
        var body = ["uri": uri]
        if save { body["cid"] = try await likeTarget(uri: uri, pds: pds, accessJwt: accessJwt).cid }
        // (Neither answers with a body.)
        _ = try await send(
            host: pds, method: "app.bsky.bookmark.\(save ? "createBookmark" : "deleteBookmark")", body: try JSONSerialization.data(withJSONObject: body),
            bearer: accessJwt)
    }

    // MARK: Posts

    /// Creates an `app.bsky.feed.post` (a reply when `reply` names its root and parent): the new record's URI.
    @discardableResult
    func createPost(text: String, facets: [JSON], reply: (root: StrongRef, parent: StrongRef)?, repo: String, pds: String, accessJwt: String, now: Date = Date()) async throws -> String {
        var record: [String: Any] = ["$type": "app.bsky.feed.post", "text": text, "createdAt": Self.timestamp(now)]
        if !facets.isEmpty { record["facets"] = facets.map(\.foundation) }
        if let reply { record["reply"] = ["root": reply.root.json, "parent": reply.parent.json] }
        let body: [String: Any] = ["repo": repo, "collection": "app.bsky.feed.post", "record": record]
        let json = try await post(host: pds, method: "com.atproto.repo.createRecord", body: try JSONSerialization.data(withJSONObject: body), bearer: accessJwt)
        guard let uri = json["uri"]?.text else { throw BlueskyError.malformed }
        return uri
    }

    /// The post as the AppView has it, seen by the account (`app.bsky.feed.getPosts`).
    func postView(uri: String, pds: String, accessJwt: String) async throws -> JSON {
        let json = try await get(host: pds, method: "app.bsky.feed.getPosts", query: [("uris", uri)], bearer: accessJwt)
        guard let post = json["posts"]?.array.first else { throw BlueskyError.recordNotFound }
        return post
    }

    /// The post's record on the account's own PDS, with the `cid` of this version of it.
    func postRecord(uri: String, repo: String, pds: String, accessJwt: String) async throws -> (cid: String, value: [String: JSON]) {
        let rkey = uri.split(separator: "/").last.map(String.init) ?? ""
        let json = try await get(host: pds, method: "com.atproto.repo.getRecord", query: [("repo", repo), ("collection", "app.bsky.feed.post"), ("rkey", rkey)], bearer: accessJwt)
        guard let cid = json["cid"]?.text, let value = json["value"]?.object else { throw BlueskyError.malformed }
        return (cid, value)
    }

    /// Replaces the post's record (`putRecord`), only while `swapRecord` is still its current version.
    func putPostRecord(uri: String, value: [String: JSON], repo: String, pds: String, accessJwt: String, swapRecord: String) async throws {
        guard let rkey = uri.split(separator: "/").last.map(String.init), !rkey.isEmpty else { throw BlueskyError.malformed }
        let body: [String: Any] = ["repo": repo, "collection": "app.bsky.feed.post", "rkey": rkey, "record": value.mapValues(\.foundation), "swapRecord": swapRecord]
        _ = try await post(host: pds, method: "com.atproto.repo.putRecord", body: try JSONSerialization.data(withJSONObject: body), bearer: accessJwt)
    }

    // MARK: Likes

    /// What a post's like needs: its `cid` (a like names the exact version it likes) and the account's own like of it, if any
    /// (`viewer.like`, the like record's `at://` URI). `app.bsky.feed.getPosts` through the account's PDS, which answers for the
    /// AppView with the account's view of the post.
    func likeTarget(uri: String, pds: String, accessJwt: String) async throws -> (cid: String, viewerLike: String?) {
        let json = try await get(host: pds, method: "app.bsky.feed.getPosts", query: [("uris", uri)], bearer: accessJwt)
        guard let post = json["posts"]?.array.first, let cid = post["cid"]?.text else { throw BlueskyError.malformed }
        return (cid, post["viewer"]?["like"]?.text)
    }

    /// Likes the post (`com.atproto.repo.createRecord` of an `app.bsky.feed.like`): the new like record's URI.
    func like(uri: String, cid: String, repo: String, pds: String, accessJwt: String, now: Date = Date()) async throws -> String {
        let body: [String: Any] = [
            "repo": repo,
            "collection": "app.bsky.feed.like",
            "record": ["$type": "app.bsky.feed.like", "subject": ["uri": uri, "cid": cid], "createdAt": Self.timestamp(now)] as [String: Any],
        ]
        let json = try await post(
            host: pds, method: "com.atproto.repo.createRecord", body: try JSONSerialization.data(withJSONObject: body), bearer: accessJwt)
        guard let created = json["uri"]?.text else { throw BlueskyError.malformed }
        return created
    }

    /// Removes a like (`com.atproto.repo.deleteRecord` of the like record, by the last part of its URI), only if `swapRecord`
    /// (the CID of the record version that was checked) is still the current version: the PDS answers `InvalidSwap` --
    /// `BlueskyError.invalidSwap` -- when another client has replaced it since. The CID is required, never optional: a delete
    /// that could drop it would be an unconditional one.
    func unlike(likeURI: String, repo: String, pds: String, accessJwt: String, swapRecord: String) async throws {
        guard let rkey = likeURI.split(separator: "/").last.map(String.init), !rkey.isEmpty else { throw BlueskyError.malformed }
        let body: [String: Any] = ["repo": repo, "collection": "app.bsky.feed.like", "rkey": rkey, "swapRecord": swapRecord]
        _ = try await post(
            host: pds, method: "com.atproto.repo.deleteRecord", body: try JSONSerialization.data(withJSONObject: body), bearer: accessJwt)
    }

    /// A like record as the account's own PDS has it: the post it likes (`value.subject.uri`) and the record's `cid`.
    struct LikeRecord: Equatable, Sendable {
        var subject: String
        var cid: String?
    }

    /// The like record at `likeURI` on the account's own PDS (`com.atproto.repo.getRecord`, which -- unlike the AppView's
    /// `viewer.like` -- knows a deletion at once, and one made by another client), or nil when the PDS says it has no such
    /// record (`RecordNotFound` only; any other failure is thrown, so an outage never reads as "not liked"). A record key says
    /// nothing about which post it likes, so a caller about to delete one checks `subject` first and deletes only that `cid`.
    func likeRecord(likeURI: String, repo: String, pds: String, accessJwt: String) async throws -> LikeRecord? {
        guard let rkey = likeURI.split(separator: "/").last.map(String.init), !rkey.isEmpty else { return nil }
        do {
            let record = try await get(
                host: pds, method: "com.atproto.repo.getRecord",
                query: [("repo", repo), ("collection", "app.bsky.feed.like"), ("rkey", rkey)], bearer: accessJwt)
            return LikeRecord(subject: record["value"]?["subject"]?["uri"]?.text ?? "", cid: record["cid"]?.text)
        } catch BlueskyError.recordNotFound {
            return nil
        }
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// `app.bsky.feed.getPostThread`: the post at `uri` with the posts it replies to (`parent`, upward) and its replies
    /// (`replies`, downward, nested).
    /// `conversation: false` asks for the post alone (depth 0, no parents).
    func postThread(uri: String, host: String?, accessJwt: String?, appView: String? = nil, conversation: Bool = true) async throws -> JSON {
        let anonymousHost = appView.flatMap { Self.isSafePDSHost($0) ? $0 : nil } ?? Self.publicHost
        let query = [("uri", uri), ("depth", conversation ? "6" : "0"), ("parentHeight", conversation ? "20" : "0")]
        return try await get(host: accessJwt == nil ? anonymousHost : (host ?? Self.defaultPDS), method: "app.bsky.feed.getPostThread", query: query, bearer: accessJwt)
    }

    /// `app.bsky.actor.getProfile`.
    func profile(actor: String, host: String?, accessJwt: String?) async throws -> JSON {
        try await get(host: accessJwt == nil ? Self.publicHost : (host ?? Self.defaultPDS), method: "app.bsky.actor.getProfile", query: [("actor", actor)], bearer: accessJwt)
    }

    // MARK: Transport

    private func get(host: String, method: String, query: [(String, String)], bearer: String? = nil) async throws -> JSON {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/xrpc/\(method)"
        components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = components.url else { throw BlueskyError.malformed }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        return try Self.json(await run(request))
    }

    private func post(host: String, method: String, body: Data?, bearer: String?) async throws -> JSON {
        try Self.json(await send(host: host, method: method, body: body, bearer: bearer))
    }

    /// `post` for a method that may answer with nothing.
    private func send(host: String, method: String, body: Data?, bearer: String?) async throws -> Data {
        guard let url = URL(string: "https://\(host)/xrpc/\(method)") else { throw BlueskyError.malformed }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        return try await run(request)
    }

    private static func json(_ data: Data) throws -> JSON {
        do { return try JSON.parse(data) } catch { throw BlueskyError.malformed }
    }

    private func run(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            let error = (try? JSON.parse(data))?["error"]?.text
            switch (response.statusCode, error) {
            case (_, "ExpiredToken"): throw BlueskyError.expiredToken
            case (_, "InvalidToken"), (_, "AuthenticationRequired"): throw BlueskyError.expiredToken
            case (401, _), (400, "AuthFactorTokenRequired"): throw BlueskyError.invalidCredentials
            case (429, _): throw BlueskyError.rateLimited
            case (_, "RecordNotFound"): throw BlueskyError.recordNotFound
            case (_, "InvalidSwap"): throw BlueskyError.invalidSwap
            default: throw BlueskyError.http(response.statusCode)
            }
        }
        return data
    }
}
