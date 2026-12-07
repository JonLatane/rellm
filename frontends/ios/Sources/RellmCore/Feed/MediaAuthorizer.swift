import Foundation

/// Adds the viewer's access token to Rellm media URLs *when they are drawn*, never when they are stored.
///
/// Media that isn't public loads only with `?authorization=<access token>` (exactly as the web app does). A token baked
/// into a model URL would expire with the posts still on screen (access tokens last 15 minutes), would be copied
/// into anything built from the URL (a "open in browser" link, a share sheet), and would travel in the saved/cached
/// model. So models carry plain URLs and the image views ask this to authorize the one they are about to fetch.
struct MediaAuthorizer: Equatable, Sendable {
    /// Access token per Rellm server, keyed by `key(host:)` (host plus any non-default port).
    private(set) var tokens: [String: String] = [:]

    /// `tokens` may be keyed by a `ServerEndpoint.host` (`rellm.org`, `localhost:8443`); keys are normalized here.
    init(tokens: [String: String] = [:]) {
        self.tokens = Dictionary(tokens.map { (Self.key(host: $0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    /// Lower-cased `host[:port]` with the default HTTPS port dropped, so `rellm.org` and `rellm.org:443` are one server and
    /// `rellm.org:8443` is another.
    static func key(host: String) -> String {
        let lowered = host.lowercased()
        return lowered.hasSuffix(":443") ? String(lowered.dropLast(4)) : lowered
    }

    /// `url` with the token for its server added, if it is one of the servers' media URLs (`/media/...`) and has none yet.
    /// Anything else -- another host, a federated image -- is returned unchanged: a foreign host never sees a Rellm token.
    func authorize(_ url: URL) -> URL {
        // Rellm servers are HTTPS only, and a token belongs to one origin: host *and* port.
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
            let token = tokens[Self.key(host: url.port.map { "\(host):\($0)" } ?? host)], !token.isEmpty,
            url.path.hasPrefix("/media/"),
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            !(parts.queryItems ?? []).contains(where: { $0.name == "authorization" })
        else { return url }
        let encoded = Self.queryEncode(token)
        let existing = parts.percentEncodedQuery.map { $0 + "&" } ?? ""
        parts.percentEncodedQuery = existing + "authorization=" + encoded
        return parts.url ?? url
    }

    private static func queryEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? value
    }
}
