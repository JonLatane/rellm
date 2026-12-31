import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum MastodonError: Error, Equatable {
    case invalidInstance
    case http(Int)
    /// 401: the token was revoked or expired.
    case unauthorized
    case malformed
    case registrationFailed
}

/// The slice of Mastodon's REST API the app uses (https://docs.joinmastodon.org/methods/): OAuth sign-in (PKCE, with
/// a throwaway app registered on the instance), `verify_credentials`, and timelines. Plain `HTTPTransport` underneath,
/// so tests answer it from fixtures.
struct MastodonAPI: Sendable {
    /// What the app asks the account for (the same set the web app asks).
    static let scopes = "read write:favourites write:bookmarks write:statuses write:follows write:accounts write:media"

    let transport: any HTTPTransport
    var timeout: TimeInterval = 20

    init(transport: any HTTPTransport = URLSessionTransport(), timeout: TimeInterval = 20) {
        self.transport = transport
        self.timeout = timeout
    }

    // MARK: OAuth

    struct RegisteredApp: Equatable, Sendable {
        var clientId: String
        var clientSecret: String?
    }

    /// Mastodon refuses (422) an app name over 60 characters. It counts code points, not Swift's characters.
    static func appName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Rellm" }
        return String(String.UnicodeScalarView(trimmed.unicodeScalars.prefix(60)))
    }

    /// `POST /api/v1/apps`: registers this app on the instance, for this redirect URI. `approving`: the reader typed this instance in
    /// to sign in to it, which approves it for their network for this call (before an account exists to approve it).
    func registerApp(instance: String, redirectURI: String, clientName: String, website: String?, approving: Bool = false) async throws -> RegisteredApp {
        var fields = [("client_name", Self.appName(clientName)), ("redirect_uris", redirectURI), ("scopes", Self.scopes)]
        if let website { fields.append(("website", website)) }
        let json = try await send(instance: instance, path: "/api/v1/apps", method: "POST", form: fields, approving: approving)
        guard let id = json["client_id"]?.text else { throw MastodonError.registrationFailed }
        return RegisteredApp(clientId: id, clientSecret: json["client_secret"]?.text)
    }

    /// Where to send the person to approve the app.
    static func authorizeURL(instance: String, clientId: String, redirectURI: String, challenge: String, state: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = instance
        components.path = "/oauth/authorize"
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
        ]
        return components.url
    }

    struct Tokens: Equatable, Sendable {
        var accessToken: String
        var refreshToken: String?
    }

    /// `POST /oauth/token` (authorization code + PKCE verifier; no client secret -- a public client).
    func exchangeCode(
        instance: String, clientId: String, clientSecret: String?, code: String, verifier: String, redirectURI: String, approving: Bool = false
    ) async throws -> Tokens {
        var fields = [("grant_type", "authorization_code"), ("client_id", clientId), ("code", code), ("redirect_uri", redirectURI), ("code_verifier", verifier)]
        if let clientSecret { fields.append(("client_secret", clientSecret)) }
        return try tokens(from: try await send(instance: instance, path: "/oauth/token", method: "POST", form: fields, approving: approving))
    }

    /// The refresh grant, for the instances that issue refresh tokens.
    func refresh(instance: String, clientId: String, clientSecret: String?, refreshToken: String) async throws -> Tokens {
        var fields = [("grant_type", "refresh_token"), ("client_id", clientId), ("refresh_token", refreshToken)]
        if let clientSecret { fields.append(("client_secret", clientSecret)) }
        var tokens = try tokens(from: try await send(instance: instance, path: "/oauth/token", method: "POST", form: fields))
        if tokens.refreshToken == nil { tokens.refreshToken = refreshToken }
        return tokens
    }

    func revoke(instance: String, clientId: String, clientSecret: String?, token: String) async {
        var fields = [("client_id", clientId), ("token", token)]
        if let clientSecret { fields.append(("client_secret", clientSecret)) }
        _ = try? await send(instance: instance, path: "/oauth/revoke", method: "POST", form: fields)
    }

    private func tokens(from json: JSON) throws -> Tokens {
        guard let access = json["access_token"]?.text else { throw MastodonError.malformed }
        return Tokens(accessToken: access, refreshToken: json["refresh_token"]?.text)
    }

    // MARK: Account

    /// `GET /api/v1/accounts/verify_credentials`.
    func verifyCredentials(instance: String, token: String, approving: Bool = false) async throws -> JSON {
        try await send(instance: instance, path: "/api/v1/accounts/verify_credentials", token: token, approving: approving)
    }

    // MARK: Timelines

    /// An account by `acct` (`user` or `user@host`), as its own instance knows it.
    func lookupAccount(acct: String, instance: String, token: String?) async throws -> JSON {
        try await send(instance: instance, path: "/api/v1/accounts/lookup", token: token, query: [("acct", acct)])
    }

    /// One status by its ID on `instance` (a public one needs no token; with the account's, its own private ones load too).
    func status(id: String, instance: String, token: String?) async throws -> JSON {
        try await send(instance: instance, path: "/api/v1/statuses/\(Self.pathSegment(id))", token: token)
    }

    /// A status's conversation: the statuses above it (`ancestors`, oldest first) and below it (`descendants`, in thread
    /// order, each naming its parent in `in_reply_to_id`).
    func context(id: String, instance: String, token: String?) async throws -> (ancestors: [JSON], descendants: [JSON]) {
        let json = try await send(instance: instance, path: "/api/v1/statuses/\(Self.pathSegment(id))/context", token: token)
        return (json["ancestors"]?.array ?? [], json["descendants"]?.array ?? [])
    }

    /// What an instance says about itself, for the chip that stands for it: its logo (`thumbnail`) and name (`title`).
    struct InstanceInfo: Equatable, Sendable {
        var logoURL: URL?
        var title: String?
    }

    /// `GET /api/v1/instance` -- public, no token. (Newer servers answer `thumbnail` as an object with a `url`; older ones as a string.)
    func instanceInfo(instance: String) async throws -> InstanceInfo {
        let json = try await send(instance: instance, path: "/api/v1/instance")
        let thumbnail = json["thumbnail"]?.text ?? json["thumbnail"]?["url"]?.text
        let title = json["title"]?.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        return InstanceInfo(logoURL: MastodonAdapter.imageURL(thumbnail), title: title?.isEmpty == false ? title : nil)
    }

    /// `GET /api/v1/favourites`: the statuses the account has favourited, newest favourite first. These pages are cut by the
    /// *favourite's* own ID, not the status's, so the next page's `max_id` is read from the `Link` header (`rel="next"`).
    func favourites(instance: String, token: String, cursor: String? = nil, limit: Int = 20) async throws -> Page {
        try await list("favourites", instance: instance, token: token, cursor: cursor, limit: limit)
    }

    /// The account's bookmarks (`GET /api/v1/bookmarks`), Mastodon's private saves, paged as the favourites are.
    func bookmarks(instance: String, token: String, cursor: String? = nil, limit: Int = 20) async throws -> Page {
        try await list("bookmarks", instance: instance, token: token, cursor: cursor, limit: limit)
    }

    private func list(_ name: String, instance: String, token: String, cursor: String?, limit: Int) async throws -> Page {
        var query = [("limit", String(limit))]
        if let cursor { query.append(("max_id", cursor)) }
        let (json, response) = try await sendKeepingResponse(instance: instance, path: "/api/v1/\(name)", token: token, query: query)
        let statuses = json.array
        return Page(statuses: statuses, next: statuses.isEmpty ? nil : Self.nextCursor(inLinkHeader: response.value(forHTTPHeaderField: "Link")))
    }

    /// The `max_id` of a `Link` header's `rel="next"` entry (`<https://host/api/v1/favourites?max_id=123>; rel="next", <...>; rel="prev"`).
    static func nextCursor(inLinkHeader header: String?) -> String? {
        guard let header else { return nil }
        for entry in header.split(separator: ",") {
            let parts = entry.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 2, parts.dropFirst().contains(where: { $0.replacingOccurrences(of: " ", with: "") == "rel=\"next\"" }),
                parts[0].hasPrefix("<"), parts[0].hasSuffix(">")
            else { continue }
            let url = String(parts[0].dropFirst().dropLast())
            return URLComponents(string: url)?.queryItems?.first { $0.name == "max_id" }?.value
        }
        return nil
    }

    // MARK: Writing

    /// `POST /api/v1/statuses`: a status, or a reply to `inReplyTo` (an ID on this instance). Returns the created status.
    @discardableResult
    func postStatus(text: String, inReplyTo: String?, visibility: String, instance: String, token: String) async throws -> JSON {
        var fields = [("status", text), ("visibility", visibility)]
        if let inReplyTo { fields.append(("in_reply_to_id", inReplyTo)) }
        return try await send(instance: instance, path: "/api/v1/statuses", method: "POST", token: token, form: fields)
    }

    /// `GET /api/v1/statuses/:id/source`: the text as it was typed (the status itself only has HTML).
    func statusSource(id: String, instance: String, token: String) async throws -> String {
        let json = try await send(instance: instance, path: "/api/v1/statuses/\(Self.pathSegment(id))/source", token: token)
        guard let text = json["text"]?.string else { throw MastodonError.malformed }
        return text
    }

    /// `PUT /api/v1/statuses/:id`. Anything left out is removed by the instance, so the content warning, the sensitive flag
    /// and the attachments are sent back as they are.
    func editStatus(id: String, text: String, spoiler: String, sensitive: Bool, mediaIds: [String], instance: String, token: String) async throws {
        var fields = [("status", text), ("spoiler_text", spoiler), ("sensitive", sensitive ? "true" : "false")]
        fields += mediaIds.map { ("media_ids[]", $0) }
        _ = try await send(instance: instance, path: "/api/v1/statuses/\(Self.pathSegment(id))", method: "PUT", token: token, form: fields)
    }

    // MARK: Favourites

    /// `POST /api/v1/statuses/:id/favourite` (or `/unfavourite`) as the account: the status as it is afterwards (with its
    /// `favourites_count`). `id` must be the account's own instance's ID for the status (`resolveStatusId`).
    @discardableResult
    func setFavourite(_ favourite: Bool, id: String, instance: String, token: String) async throws -> JSON {
        try await send(
            instance: instance, path: "/api/v1/statuses/\(Self.pathSegment(id))/\(favourite ? "favourite" : "unfavourite")", method: "POST",
            token: token)
    }

    /// Bookmarks a status, or takes it out. Needs the `write:bookmarks` scope, which an account connected before the app asked for it
    /// doesn't have (a 403): it has to be connected again.
    func setBookmark(_ bookmark: Bool, id: String, instance: String, token: String) async throws -> JSON {
        try await send(
            instance: instance, path: "/api/v1/statuses/\(Self.pathSegment(id))/\(bookmark ? "bookmark" : "unbookmark")", method: "POST",
            token: token)
    }

    /// The account's own instance's ID for a status known by its ActivityPub `uri` (or its web address): `GET /api/v2/search`
    /// with `resolve=true`, which fetches the status into the instance if it hasn't seen it. Nil when the instance finds nothing.
    func resolveStatusId(_ reference: String, instance: String, token: String) async throws -> String? {
        let json = try await send(
            instance: instance, path: "/api/v2/search", token: token,
            query: [("q", reference), ("type", "statuses"), ("resolve", "true"), ("limit", "1")])
        return json["statuses"]?.array.first?["id"]?.text
    }

    private static func pathSegment(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? id
    }

    enum Timeline: Equatable, Sendable {
        case home
        /// This instance's own public posts.
        case local
        /// What is trending on the instance.
        case trending
        case account(id: String)
        /// Posts with media: under a hashtag, or this instance's own.
        case media(tag: String?)
    }

    struct Page: Equatable, Sendable {
        var statuses: [JSON]
        /// What to pass as `cursor` for the next (older) page; nil at the end.
        var next: String?
    }

    /// One page of a timeline. `cursor` is a `max_id` (or, for trending, an offset).
    func timeline(_ timeline: Timeline, instance: String, token: String?, cursor: String? = nil, limit: Int = 20) async throws -> Page {
        var query = [("limit", String(limit))]
        let path: String
        switch timeline {
        case .home: path = "/api/v1/timelines/home"
        case .local:
            path = "/api/v1/timelines/public"
            query.append(("local", "true"))
        case .trending: path = "/api/v1/trends/statuses"
        case .account(let id):
            path = "/api/v1/accounts/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id)/statuses"
            query.append(("exclude_replies", "true"))
            query.append(("exclude_reblogs", "true"))
        case .media(let tag):
            if let tag {
                path = "/api/v1/timelines/tag/\(Self.pathSegment(tag))"
            } else {
                path = "/api/v1/timelines/public"
                query.append(("local", "true"))
            }
            query.append(("only_media", "true"))
        }
        if let cursor {
            query.append((timeline == .trending ? "offset" : "max_id", cursor))
        }
        let json = try await send(instance: instance, path: path, token: token, query: query)
        let statuses = json.array
        let next: String?
        if timeline == .trending {
            next = statuses.isEmpty ? nil : String((Int(cursor ?? "0") ?? 0) + statuses.count)
        } else {
            next = statuses.last?["id"]?.text
        }
        return Page(statuses: statuses, next: next)
    }

    // MARK: Transport

    private func send(
        instance: String, path: String, method: String = "GET", token: String? = nil,
        query: [(String, String)] = [], form: [(String, String)]? = nil, approving: Bool = false
    ) async throws -> JSON {
        try await sendKeepingResponse(instance: instance, path: path, method: method, token: token, query: query, form: form, approving: approving).0
    }

    private func sendKeepingResponse(
        instance: String, path: String, method: String = "GET", token: String? = nil,
        query: [(String, String)] = [], form: [(String, String)]? = nil, approving: Bool = false
    ) async throws -> (JSON, HTTPURLResponse) {
        guard let endpoint = ServerEndpoint(instance) else { throw MastodonError.invalidInstance }
        var components = URLComponents()
        components.scheme = "https"
        components.host = endpoint.host.split(separator: ":").first.map(String.init)
        components.port = endpoint.host.contains(":") ? Int(endpoint.host.split(separator: ":").last ?? "") : nil
        components.path = path
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        guard let url = components.url else { throw MastodonError.invalidInstance }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let form {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(Self.formEncode(form).utf8)
        }
        let (data, response) = try await transport.send(request, privateApproved: approving)
        switch response.statusCode {
        case 200..<300: break
        // Only a 401 says the token is dead: a 403 is the server refusing *this* request (a scope, a private timeline),
        // which says nothing about the account.
        case 401: throw MastodonError.unauthorized
        default: throw MastodonError.http(response.statusCode)
        }
        do { return (try JSON.parse(data), response) } catch { throw MastodonError.malformed }
    }

    static func formEncode(_ fields: [(String, String)]) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        func escape(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text }
        return fields.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&")
    }
}
