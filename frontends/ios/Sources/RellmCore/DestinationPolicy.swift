import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Where the app may reach out to *on its own*: a host that arrives in someone else's data -- a profile's linked profiles, the
/// backend a server names for itself, a redirect -- is only contacted when it is a public internet name, never because a profile
/// asked for a service on the reader's own network (a router, a printer, a development machine, a cloud metadata address).
/// A server the reader configured themselves (their own server, one they added or signed in to) is always allowed: that is
/// the explicit local configuration which lets a development server on a private address work.
///
/// This is a check on the *name*: it refuses IP literals, single-label and reserved names (`localhost`, `*.local`, `*.internal`, ...).
/// A public-looking name that *resolves* to a private address is refused separately, where the connection is made
/// (`PrivateAddressGuard`, applied by the `AddressCheckingRelay` the app's sessions connect through, or before each request and
/// redirect where the relay can't run).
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

    /// Whether an address (4 bytes of IPv4 or 16 of IPv6, network order) is on the public internet: not loopback, link-local,
    /// private (10/8, 172.16/12, 192.168/16, fc00::/7), carrier-grade NAT (100.64/10), unspecified, multicast, reserved (0/8, 240/4,
    /// benchmarking 198.18/15, IPv6 documentation) -- nor an IPv4 address like those carried in IPv6 (mapped, compatible, 6to4, NAT64).
    static func isPublicAddress(_ bytes: [UInt8]) -> Bool {
        if bytes.count == 4 { return isPublicV4(bytes) }
        guard bytes.count == 16 else { return false }
        let b = bytes
        if b.allSatisfy({ $0 == 0 }) || (b[0..<15].allSatisfy { $0 == 0 } && b[15] == 1) { return false }  // :: and ::1
        if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return false }  // link-local
        if (b[0] & 0xfe) == 0xfc { return false }  // unique local
        if b[0] == 0xff { return false }  // multicast
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff { return isPublicV4(Array(b[12..<16])) }  // mapped
        if b[0..<12].allSatisfy({ $0 == 0 }) { return isPublicV4(Array(b[12..<16])) }  // compatible
        if b[0] == 0x20 && b[1] == 0x02 { return isPublicV4(Array(b[2..<6])) }  // 6to4
        if b[0] == 0x00 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && b[4..<12].allSatisfy({ $0 == 0 }) { return isPublicV4(Array(b[12..<16])) }  // NAT64
        if b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8 { return false }  // documentation
        return true
    }

    private static func isPublicV4(_ b: [UInt8]) -> Bool {
        switch (b[0], b[1], b[2]) {
        case (0, _, _), (10, _, _), (127, _, _): return false
        case (let a, _, _) where a >= 224: return false
        case (100, let x, _) where (x & 0xc0) == 64: return false
        case (169, 254, _), (192, 168, _), (192, 0, 0): return false
        case (172, let x, _) where (x & 0xf0) == 16: return false
        case (198, 18, _), (198, 19, _): return false
        default: return true
        }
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
    /// Whether a redirect to another host has its addresses checked here (a session that doesn't go through the relay).
    let checksAddresses: Bool

    init(checksAddresses: Bool) {
        self.checksAddresses = checksAddresses
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // From the URL that issued this redirect (not the request's first URL); unknown = only a public name may follow.
        func address(_ url: URL?) -> String? {
            guard let url, let host = url.host else { return nil }
            return "\(host):\(url.port ?? (url.scheme == "http" ? 80 : 443))"
        }
        guard let to = address(request.url), DestinationPolicy.allowsRedirect(from: address(response.url) ?? "", to: to),
            let host = request.url?.host
        else {
            completionHandler(nil)  // not followed: the redirect response itself is the answer
            return
        }
        // A public-looking name that resolves to a private address isn't followed either.
        let sameAddress = address(response.url).map { DestinationPolicy.authority($0) == DestinationPolicy.authority(to) } ?? false
        if sameAddress || !checksAddresses { completionHandler(request); return }
        // URLSession calls the handler once, from any thread; the box only carries it to the task (not every SDK marks it Sendable).
        let reply = RedirectReply(completionHandler)
        Task { reply.send(await PrivateAddressGuard.shared.permits(host: host) ? request : nil) }
    }
}

private final class RedirectReply: @unchecked Sendable {
    private let handler: (URLRequest?) -> Void
    init(_ handler: @escaping (URLRequest?) -> Void) { self.handler = handler }
    func send(_ request: URLRequest?) { handler(request) }
}

/// Applies the address rule to what a name resolves to: a host the reader hasn't approved (`DestinationTrust.allowsPrivateAddresses`)
/// is contacted only when every address it resolves to is public, so a public-looking name from someone else's data (a linked
/// profile, a backend a server names, a redirect, a Bluesky PDS) can't point the app at the reader's own network. The
/// `AddressCheckingRelay` applies it to the one lookup each connection is made from (`addresses(for:)`), so a name that changes
/// its answer (DNS rebinding) can't slip past; `permits` is the same rule checked before a request, for a session that can't
/// go through the relay (where a lookup made afterwards by `URLSession` itself isn't covered).
struct PrivateAddressGuard: Sendable {
    static let shared = PrivateAddressGuard()

    let trust: DestinationTrust
    /// Every address `host` resolves to (`nil`: it doesn't resolve).
    let resolve: @Sendable (String) -> [[UInt8]]?

    init(trust: DestinationTrust = .shared, resolve: @escaping @Sendable (String) -> [[UInt8]]? = PrivateAddressGuard.systemResolve) {
        self.trust = trust
        self.resolve = resolve
    }

    /// Whether `host` (a bare name or address, as a URL's `host` gives it) may be contacted. An IP literal is the name rule's
    /// business (`DestinationPolicy.allows`), so only names are looked up here; one that doesn't resolve is refused (the request would
    /// fail anyway).
    func permits(host: String) async -> Bool {
        let name = DestinationPolicy.hostname(host)
        if Self.isLiteral(name) || trust.allowsPrivateAddresses(name) { return true }
        let resolve = self.resolve
        let addresses = await Task.detached { resolve(name) }.value
        return Self.allowed(addresses)
    }

    /// The addresses to connect to for `host` (a bare name or address; an IPv6 literal with or without brackets), from one lookup,
    /// or nil when the rule refuses it or it doesn't resolve. Blocking: the relay calls it on its own thread.
    func addresses(for host: String) -> [[UInt8]]? {
        var name = DestinationPolicy.hostname(host)
        if name.hasPrefix("["), name.hasSuffix("]") { name = String(name.dropFirst().dropLast()) }
        guard !name.isEmpty, let addresses = resolve(name), !addresses.isEmpty else { return nil }
        if Self.isLiteral(name) || trust.allowsPrivateAddresses(name) { return addresses }
        return Self.allowed(addresses) ? addresses : nil
    }

    private static func isLiteral(_ name: String) -> Bool {
        name.isEmpty || name.hasPrefix("[") || name.contains(":") || name.split(separator: ".").allSatisfy({ $0.allSatisfy(\.isNumber) })
    }

    private static func allowed(_ addresses: [[UInt8]]?) -> Bool {
        guard let addresses, !addresses.isEmpty else { return false }
        return addresses.allSatisfy(DestinationPolicy.isPublicAddress)
    }

    /// `getaddrinfo`: the addresses the system resolves `host` to, in network byte order.
    @Sendable static func systemResolve(_ host: String) -> [[UInt8]]? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        #if canImport(Glibc)
        hints.ai_socktype = Int32(SOCK_STREAM.rawValue)
        #else
        hints.ai_socktype = SOCK_STREAM
        #endif
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return nil }
        defer { freeaddrinfo(first) }
        var addresses: [[UInt8]] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let info = cursor {
            if let address = info.pointee.ai_addr {
                if info.pointee.ai_family == AF_INET {
                    address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                        var raw = pointer.pointee.sin_addr
                        addresses.append(withUnsafeBytes(of: &raw) { Array($0) })
                    }
                } else if info.pointee.ai_family == AF_INET6 {
                    address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer in
                        var raw = pointer.pointee.sin6_addr
                        addresses.append(withUnsafeBytes(of: &raw) { Array($0) })
                    }
                }
            }
            cursor = info.pointee.ai_next
        }
        return addresses
    }
}

/// The private servers the reader has approved (`AccountBook.approvedRellmServers`), as the network layer needs to know them:
/// a private frontend may name a sibling backend, and the usual gRPC ports are probed on a private address, only for these.
/// The app keeps it current as the accounts change; a public server never needs it.
final class DestinationTrust: @unchecked Sendable {
    static let shared = DestinationTrust()

    private let lock = NSLock()
    private var servers: [String] = []
    private var networkHosts: Set<String> = []
    private var changes = 0

    init(_ servers: [String] = [], networkHosts: [String] = []) {
        self.servers = servers
        self.networkHosts = Set(networkHosts.map { DestinationPolicy.hostname($0) })
    }

    /// Other hosts the reader configured themselves -- their Mastodon accounts' instances, their Bluesky accounts' PDS -- which may
    /// resolve to private addresses (a self-hosted instance on the reader's network) like the approved servers.
    func setNetworkHosts(_ hosts: [String]) {
        lock.withLock { networkHosts = Set(hosts.map { DestinationPolicy.hostname($0) }) }
    }

    /// Whether `hostname` (a bare name, as a lookup sees it) is one the reader approved, so its private addresses may be used.
    func allowsPrivateAddresses(_ hostname: String) -> Bool {
        let name = DestinationPolicy.hostname(hostname)
        return lock.withLock { networkHosts.contains(name) || servers.contains { DestinationPolicy.hostname($0) == name } }
    }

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
        lock.withLock { DestinationTrust(servers + [host], networkHosts: Array(networkHosts)) }
    }

    /// Whether `host` (at its port, 443 when none) is one of them.
    func contains(_ host: String) -> Bool {
        let wanted = DestinationPolicy.authority(host)
        return lock.withLock { servers.contains { DestinationPolicy.authority($0) == wanted } }
    }
}
