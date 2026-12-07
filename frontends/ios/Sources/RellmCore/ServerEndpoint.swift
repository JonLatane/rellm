import Foundation

/// A Rellm server the app talks to, identified by the host its web app is served from (`rellm.org`,
/// `jon.bullcity.social`, `localhost:8080`).
struct ServerEndpoint: Equatable, Sendable {
    /// The frontend host (with port, if any): where `/`, `/media/<id>` and `/backend_host` live.
    let host: String

    /// Cleans up what a person or a config file might hand us -- `https://Rellm.org/about`, ` rellm.org `,
    /// `rellm.org:8443` -- into a bare lower-cased `host[:port]`, or `nil` if it isn't a plausible hostname.
    /// Credentials, paths, queries and fragments are never kept.
    init?(_ input: String) {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let schemeEnd = text.range(of: "://") { text = String(text[schemeEnd.upperBound...]) }
        if let pathStart = text.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            text = String(text[text.startIndex..<pathStart])
        }
        if text.contains("@") { return nil }
        guard !text.isEmpty, Self.isPlausibleHost(text) else { return nil }
        self.host = text
    }

    private static func isPlausibleHost(_ text: String) -> Bool {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2, let name = parts.first, !name.isEmpty else { return false }
        if parts.count == 2 {
            guard let port = Int(parts[1]), (1...65535).contains(port) else { return false }
        }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-.")
        guard name.allSatisfy({ allowed.contains($0) }) else { return false }
        return !name.hasPrefix(".") && !name.hasSuffix(".") && !name.contains("..")
    }

    /// The one spelling accounts, saved servers and media tokens use for this server: `rellm.org:443` and `rellm.org` are the
    /// same place. (`host` itself stays as given, since an explicit `:443` on a *backend* address is a routing choice -- it
    /// means "don't probe the dedicated gRPC port".)
    var identity: String { host.hasSuffix(":443") ? String(host.dropLast(4)) : host }

    /// `https://host` -- the web app's origin.
    var origin: URL { URL(string: "https://\(host)")! }

    func url(path: String) -> URL? {
        URL(string: "https://\(host)\(path.hasPrefix("/") ? path : "/" + path)")
    }

    /// Where a media item (`/media/<id>`) is served from; `size` is `small`/`medium`/`large`/`original`.
    func mediaURL(id: String, size: String? = nil) -> URL? {
        guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
        var components = URLComponents(url: origin, resolvingAgainstBaseURL: false)
        components?.path = "/media/\(id)"
        if let size { components?.queryItems = [URLQuery.size(size)] }
        return components?.url
    }
}

private enum URLQuery {
    static func size(_ value: String) -> URLQueryItem { URLQueryItem(name: "size", value: value) }
}
