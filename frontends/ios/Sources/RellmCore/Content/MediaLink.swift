import Foundation

/// A link to one media item of a Rellm server: `https://<host>/#video-<id>`, `#track-<id>`, `#image-<id>`, or `#media-<id>` for any other
/// file. The web app makes and opens the same ones (`AudioPlayerPanel.mediaFragment`), and may name another server's item from its own
/// address: `https://rellm.org/#video-<id>@bullcity.social`. The Android app's twin is `MediaLink` in `:core`.
struct MediaLink: Hashable, Sendable {
    /// The server the item is on.
    var host: String
    var id: String

    private static let kinds: Set<String> = ["video", "track", "image", "media"]

    /// The item `url` names, when both the site it is on and the item's own server are among `knownHosts`. (The kind in the link is only a
    /// hint: the item itself says what it is.)
    init?(url: URL, knownHosts: Set<String>) {
        guard url.scheme == "https" || url.scheme == "http", let host = url.host?.lowercased(), (url.query ?? "").isEmpty else { return nil }
        guard url.path.isEmpty || url.path == "/", let fragment = url.fragment else { return nil }
        guard let dash = fragment.firstIndex(of: "-"), Self.kinds.contains(String(fragment[..<dash])) else { return nil }
        let named = fragment[fragment.index(after: dash)...].split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard let id = named.first, Self.isId(id) else { return nil }
        let site = url.port.map { "\(host):\($0)" } ?? host
        let server = named.count > 1 ? named[1].lowercased() : site
        guard knownHosts.contains(site), knownHosts.contains(server) else { return nil }
        self.host = server
        self.id = id
    }

    /// The link to `item` on its own server; nil for a file that isn't in a Rellm server's library (another network's, or one known only by
    /// its address).
    static func url(for item: MediaItem) -> URL? {
        guard item.source.kind == .rellm, isId(item.mediaId) else { return nil }
        let kind: String
        switch item.kind {
        case .video: kind = "video"
        case .audio: kind = "track"
        case .image: kind = "image"
        case .other: kind = "media"
        }
        return ServerEndpoint(item.source.host)?.url(path: "/").flatMap { URL(string: "\($0.absoluteString)#\(kind)-\(item.mediaId)") }
    }

    private static func isId(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}
