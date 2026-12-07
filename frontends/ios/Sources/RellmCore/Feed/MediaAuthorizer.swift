import Foundation

/// Adds the viewer's access token to Rellm media URLs *when they are drawn*, never when they are stored.
///
/// Media that isn't public loads only with `?authorization=<access token>` (exactly as the web app does). A token baked
/// into a model URL would expire with the posts still on screen (access tokens last 15 minutes), would be copied
/// into anything built from the URL (a "open in browser" link, a share sheet), and would travel in the saved/cached
/// model. So models carry plain URLs and the image views ask this to authorize the one they are about to fetch.
struct MediaAuthorizer: Equatable, Sendable {
    /// Access token per Rellm server host.
    private(set) var tokens: [String: String] = [:]

    init(tokens: [String: String] = [:]) { self.tokens = tokens }

    /// `url` with the token for its server added, if it is one of the servers' media URLs (`/media/...`) and has none yet.
    /// Anything else -- another host, a federated image -- is returned unchanged: a foreign host never sees a Rellm token.
    func authorize(_ url: URL) -> URL {
        guard let host = url.host?.lowercased(), let token = tokens[host], !token.isEmpty,
            url.scheme == "https" || url.scheme == "http", url.path.hasPrefix("/media/"),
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
