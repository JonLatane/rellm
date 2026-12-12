import Foundation

/// Where a Mastodon or Bluesky post or profile lives *on a Rellm site*: the web app addresses them through whichever Rellm
/// server it is on (`Components.Posts.postHref`, `Components.Users.withHostSuffix`), and that page links on to the network. "Share"
/// and "Open in browser" use these -- a link that opens in the Rellm web app (with a link preview) rather than on the
/// Mastodon/Bluesky server itself.
///
/// - Bluesky post `at://{did}/app.bsky.feed.post/{rkey}` -> `/post/{did}~{rkey}@bluesky`
/// - Mastodon status `{id}` on `{instance}` -> `/post/{id}@mastodon:{instance}`
/// - Bluesky profile `{handle}` -> `/{handle}@bluesky`; Mastodon `{user}` on `{instance}` -> `/{user}@mastodon:{instance}`
enum RellmWebLinks {
    /// The path (with leading slash) of a federated post, or nil for a Rellm post or an id that isn't in the shape the web app reads.
    static func postPath(source: FeedSource, id: String) -> String? {
        switch source.kind {
        case .rellm: return nil
        case .bluesky:
            let parts = id.components(separatedBy: "/")
            guard parts.count == 5, parts[0] == "at:", parts[1].isEmpty, parts[3] == "app.bsky.feed.post", routeSafe(parts[2], allowing: ":"), routeSafe(parts[4]) else { return nil }
            return "/post/\(parts[2])~\(parts[4])@bluesky"
        case .mastodon:
            guard !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }), instance(source.host) else { return nil }
            return "/post/\(id)@mastodon:\(source.host.lowercased())"
        }
    }

    /// The path of a Mastodon or Bluesky profile (a Rellm user has a page on their own server's site, not here).
    static func profilePath(_ ref: ProfileRef) -> String? {
        switch ref {
        case .rellm, .rellmUser: return nil
        case .bluesky(let handle):
            let handle = handle.hasPrefix("@") ? String(handle.dropFirst()) : handle
            return routeSafe(handle, allowing: ".") ? "/\(handle)@bluesky" : nil
        case .mastodon(let username, let instanceHost):
            guard routeSafe(username, allowing: "."), instance(instanceHost) else { return nil }
            return "/\(username)@mastodon:\(instanceHost.lowercased())"
        }
    }

    private static func instance(_ host: String) -> Bool {
        !host.isEmpty && host.contains(".") && host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
    }

    /// Letters, digits and `_ - ~` (and `allowing`): what goes into a route segment unescaped.
    private static func routeSafe(_ text: String, allowing extra: String = "") -> Bool {
        !text.isEmpty && text.count <= 512 && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_-~".contains($0) || extra.contains($0)) }
    }
}
