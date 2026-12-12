import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where the app may reach out to *on its own*: a host that arrives in someone else's data -- a profile's linked profiles, the
/// backend a server names for itself, a redirect -- is only contacted when it is a public internet name, never because a profile
/// asked for a service on the reader's own network (a router, a printer, a development machine, a cloud metadata address).
/// A server the reader configured themselves (their own server, one they added or signed in to) is always allowed: that is
/// the explicit local configuration which lets a development server on a private address work.
///
/// This is a check on the *name*: it refuses IP literals, single-label and reserved names (`localhost`, `*.local`, `*.internal`, ...),
/// and does not resolve DNS, so a public name that resolves to a private address is not caught here.
enum DestinationPolicy {
    /// Name suffixes that never mean a public host.
    private static let reservedSuffixes: Set<String> = [
        "localhost", "local", "internal", "lan", "home", "corp", "intranet", "private", "localdomain", "home.arpa", "arpa",
    ]

    /// `host[:port]` as a lower-cased bare name (no port, no brackets, no trailing dot).
    static func hostname(_ host: String) -> String {
        var text = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("[") { return text }  // an IPv6 literal: kept whole, refused by `isPublic`
        if let colon = text.firstIndex(of: ":"), text.firstIndex(of: ":") == text.lastIndex(of: ":") { text = String(text[text.startIndex..<colon]) }
        while text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// Whether `host` looks like a public internet name.
    static func isPublic(_ host: String) -> Bool {
        let name = hostname(host)
        guard !name.isEmpty, !name.contains(":"), !name.hasPrefix("[") else { return false }  // IPv6 literals
        let labels = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return false }  // `localhost`, a bare machine name
        // An IPv4 literal -- decimal, or the hex/octal spellings URL parsers also accept -- ends in a number, which no real TLD does.
        guard let tld = labels.last, tld.contains(where: \.isLetter), !tld.hasPrefix("0x") else { return false }
        if labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) { return false }
        for count in 1...min(2, labels.count) where reservedSuffixes.contains(labels.suffix(count).joined(separator: ".")) { return false }
        return true
    }

    /// `name:port` -- what a server is reached at, so that approving one port of a machine doesn't approve its other ports.
    /// A host with no port is on HTTPS's 443.
    static func authority(_ host: String, defaultPort: Int = 443) -> String {
        let name = hostname(host)
        let parts = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().split(separator: ":", omittingEmptySubsequences: false)
        let port = parts.count == 2 ? Int(parts[1]) ?? defaultPort : defaultPort
        return "\(name):\(port)"
    }

    /// The port `host` is reached at: its own, else HTTPS's 443.
    static func port(_ host: String) -> Int {
        Int(authority(host).split(separator: ":").last ?? "") ?? 443
    }

    /// Whether the app may contact `host` by itself: a public name, or one of the servers the reader trusts (their own and the
    /// ones they have switched on -- a recommendation they never enabled doesn't count), at that port.
    static func allows<S: Sequence>(_ host: String, trusted: S) -> Bool where S.Element == String {
        // Judged as the address that would actually be contacted: what `ServerEndpoint` makes of it (it drops a path, query or
        // fragment, so `192.168.1.5#.example.com` is the private host, not a public name).
        guard let endpoint = ServerEndpoint(host) else { return false }
        let host = endpoint.host
        if isPublic(host) { return true }
        let wanted = authority(host)
        return trusted.contains { authority($0) == wanted }
    }

    /// Whether a request to `from` may be redirected to `to` (both `host:port`): to a public name, or to the very same host and
    /// port again (a development server that sends `/x` to `/y`, or `http` to `https`, stays where it is). `from` is the address
    /// that issued *this* redirect, so a public hop in between can't hand the app back to a private host.
    static func allowsRedirect(from: String, to: String) -> Bool {
        isPublic(to) || (!from.isEmpty && authority(from) == authority(to))
    }

    /// Whether a server at `frontend` may name `backend` as where its gRPC lives (`/backend_host`): a public name, the same
    /// address, or -- only when the reader approved the frontend (`DestinationTrust`) -- another private one (a development or
    /// LAN server whose backend is another port or machine on the same network).
    /// `answeredFrom` is the address that actually sent the answer: a private frontend whose lookup was redirected to someone
    /// else gets no say over private backends.
    static func allowsBackend(frontend: String, named backend: String, answeredFrom: String? = nil, frontendTrusted: Bool) -> Bool {
        if isPublic(backend) || authority(frontend) == authority(backend) { return true }
        if let answeredFrom, authority(answeredFrom) != authority(frontend) { return false }
        // Only an approved *private* frontend (the reader's own dev/LAN server) may name another private address: a public server,
        // even one the reader trusts (the app's own), never points the app inside their network.
        return frontendTrusted && !isPublic(frontend)
    }
}

/// A session whose redirects follow `DestinationPolicy.allowsRedirect`: a public server can't send the app on to an address on
/// the reader's own network.
final class PublicRedirectsDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared: URLSession = URLSession(configuration: .default, delegate: PublicRedirectsDelegate(), delegateQueue: nil)

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // From the URL that issued this redirect (not the request's first URL); unknown = only a public name may follow.
        func address(_ url: URL?) -> String? {
            guard let url, let host = url.host else { return nil }
            return "\(host):\(url.port ?? (url.scheme == "http" ? 80 : 443))"
        }
        guard let to = address(request.url), DestinationPolicy.allowsRedirect(from: address(response.url) ?? "", to: to) else {
            completionHandler(nil)  // not followed: the redirect response itself is the answer
            return
        }
        completionHandler(request)
    }
}

/// The private servers the reader has approved (`AccountBook.approvedRellmServers`), as the network layer needs to know them:
/// a private frontend may name a sibling backend, and the usual gRPC ports are probed on a private address, only for these.
/// The app keeps it current as the accounts change; a public server never needs it.
final class DestinationTrust: @unchecked Sendable {
    static let shared = DestinationTrust()

    private let lock = NSLock()
    private var servers: [String] = []
    private var changes = 0

    init(_ servers: [String] = []) { self.servers = servers }

    /// Replaces the approved servers. `generation` goes up only when the set really changed, so what was learned under the old
    /// approval (`RellmRPC`'s backend and port caches) can be dropped.
    func set(_ servers: [String]) {
        lock.withLock {
            let old = Set(self.servers.map { DestinationPolicy.authority($0) })
            self.servers = servers
            if Set(servers.map { DestinationPolicy.authority($0) }) != old { changes += 1 }
        }
    }

    /// How many times the approved set has changed.
    var generation: Int { lock.withLock { changes } }

    /// The same approvals plus `host`: what one explicit action by the reader (signing in to a server) is allowed to reach.
    func including(_ host: String) -> DestinationTrust {
        DestinationTrust(lock.withLock { servers } + [host])
    }

    /// Whether `host` (at its port, 443 when none) is one of them.
    func contains(_ host: String) -> Bool {
        let wanted = DestinationPolicy.authority(host)
        return lock.withLock { servers.contains { DestinationPolicy.authority($0) == wanted } }
    }
}
