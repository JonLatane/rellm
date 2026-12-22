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
        // An IPv6 address with its interface scope (`PrivateAddressGuard.systemResolve`): the address is the first 16 bytes.
        if bytes.count == 20 { return isPublicAddress(Array(bytes[0..<16])) }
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
        // Beyond those, only global unicast (2000::/3) is public -- and not its IETF special-purpose block 2001::/23 (Teredo,
        // benchmarking, ORCHID...). Everything else (64:ff9b:1::/48 local-use translation, 100::/64 discard, the deprecated site-local
        // fec0::/10, unassigned space) isn't somewhere a public server lives.
        if (b[0] & 0xe0) != 0x20 { return false }
        if b[0] == 0x20 && b[1] == 0x01 && b[2] < 0x02 { return false }  // 2001:0000::/23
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
    /// How a redirect to another authority is judged beyond the name rule.
    enum Addresses: Sendable {
        /// Not here: the session's connections go through the `AddressCheckingRelay`, which judges every one.
        case relayed
        /// Looked up before it is followed (a session that can't go through the relay); behind a system proxy, a name that doesn't
        /// resolve here is left to the proxy (`PrivateAddressGuard.proxiedCheck`).
        case checked
        /// Not followed by the session: it carries requests approved for the reader's network by their caller, an approval for that
        /// one authority, and it connects directly -- a check made before following couldn't stop its own later lookup from getting
        /// another answer. `URLSessionTransport` asks the new address again as an ordinary request (relayed or checked) instead.
        case sameAuthorityOnly
    }

    let addresses: Addresses

    init(addresses: Addresses) {
        self.addresses = addresses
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
            let url = request.url, let host = url.host
        else {
            completionHandler(nil)  // not followed: the redirect response itself is the answer
            return
        }
        let sameAddress = address(response.url).map { DestinationPolicy.authority($0) == DestinationPolicy.authority(to) } ?? false
        if sameAddress { completionHandler(request); return }
        let port = url.port ?? (url.scheme == "http" ? 80 : 443)
        switch addresses {
        case .relayed:
            completionHandler(request)
        case .sameAuthorityOnly:
            completionHandler(nil)
        case .checked:
            // A public-looking name that resolves to a private address isn't followed either (behind a system proxy too, which may not
            // carry this hop: `proxiedCheck`). URLSession calls the handler once, from any thread; the box only carries it to the task
            // (not every SDK marks it Sendable).
            let reply = RedirectReply(completionHandler)
            let proxied = GuardedNetwork.systemProxyIsConfigured()
            Task {
                let decision = proxied
                    ? await PrivateAddressGuard.shared.proxiedCheck(host: host, port: port)
                    : await PrivateAddressGuard.shared.check(host: host, port: port)
                reply.send(decision.allows ? request : nil)
            }
        }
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
/// `AddressCheckingRelay` applies it to the one lookup each connection is made from (`decision(host:port:)`), so a name that
/// changes its answer (DNS rebinding) can't slip past; `check` is the same rule before a request, for a session that can't go
/// through the relay (where a lookup made afterwards by `URLSession` itself isn't covered). A request whose authority the caller's
/// own policy already approved for the reader's network (`HTTPTransport.send(_:privateApproved:)`) skips it.
struct PrivateAddressGuard: Sendable {
    static let shared = PrivateAddressGuard()

    let trust: DestinationTrust
    /// Every address `host` resolves to (`nil`: it doesn't resolve).
    let resolve: @Sendable (String) -> [[UInt8]]?

    init(trust: DestinationTrust = .shared, resolve: @escaping @Sendable (String) -> [[UInt8]]? = PrivateAddressGuard.systemResolve) {
        self.trust = trust
        self.resolve = resolve
    }

    /// What the rule says about connecting to `host` (a bare name or an IP literal, an IPv6 one with or without brackets) at `port`.
    enum Decision: Equatable, Sendable {
        /// These addresses, from the one lookup the decision was made on.
        case connect([[UInt8]])
        /// The host resolves into the reader's network and that authority isn't approved: nothing may be sent.
        case refused
        /// It doesn't resolve at all: an outage or a typo, which approving it wouldn't change.
        case unresolved

        var allows: Bool { if case .connect = self { return true } else { return false } }
    }

    /// The decision for `host` at `port`, from one lookup. Approval is by authority (`host:port`), so approving one port of a
    /// machine doesn't approve its others. An IP literal is judged like any name -- a private one only where that authority is
    /// approved -- since not every caller applies the name rule (`DestinationPolicy.allows`) first. Blocking: the relay calls it
    /// on its own threads; `check` is the same from async code.
    func decision(host: String, port: Int) -> Decision {
        var name = DestinationPolicy.hostname(host)
        if name.hasPrefix("["), name.hasSuffix("]") { name = String(name.dropFirst().dropLast()) }
        guard !name.isEmpty, let addresses = resolve(name), !addresses.isEmpty else { return .unresolved }
        let authority = Self.authority(name, port)
        if trust.allowsPrivateAddresses(authority) || addresses.allSatisfy(DestinationPolicy.isPublicAddress) { return .connect(addresses) }
        return .refused
    }

    /// `name:port` as approvals are kept (an IPv6 literal bracketed).
    static func authority(_ host: String, _ port: Int) -> String {
        var name = DestinationPolicy.hostname(host)
        if name.hasPrefix("["), name.hasSuffix("]") { name = String(name.dropFirst().dropLast()) }
        return name.contains(":") ? "[\(name)]:\(port)" : "\(name):\(port)"
    }

    /// The rule for an IP literal, which needs no lookup: `.refused` for a private one whose authority isn't approved, `.connect`
    /// for any other literal, and `nil` for a name (where a system proxy resolves names, a name is its business).
    func literalDecision(host: String, port: Int) -> Decision? {
        var name = DestinationPolicy.hostname(host)
        if name.hasPrefix("["), name.hasSuffix("]") { name = String(name.dropFirst().dropLast()) }
        guard let bytes = Self.literalBytes(name) else { return nil }
        if DestinationPolicy.isPublicAddress(bytes) || trust.allowsPrivateAddresses(Self.authority(name, port)) { return .connect([bytes]) }
        return .refused
    }

    /// The bytes of an IPv4 (dotted quad) or IPv6 literal, parsed without any lookup; nil for anything else.
    static func literalBytes(_ text: String) -> [UInt8]? {
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 { return withUnsafeBytes(of: &v4) { Array($0) } }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, text, &v6) == 1 { return withUnsafeBytes(of: &v6) { Array($0) } }
        return nil
    }

    func check(host: String, port: Int) async -> Decision {
        let guardian = self
        return await withCheckedContinuation { continuation in
            Self.lookups.addOperation { continuation.resume(returning: guardian.decision(host: host, port: port)) }
        }
    }

    /// Where `check` blocks in `getaddrinfo`: not Swift's cooperative pool, which has only a thread per core, so a few stuck
    /// lookups there would stall every task, a request's deadline included.
    private static let lookups: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 16
        return queue
    }()

    /// The rule while a system proxy is configured. Whether a request actually goes through it isn't known here (an exclusion or a
    /// PAC file's `DIRECT` sends it straight out), so a name is still looked up: one that resolves into the reader's network is refused
    /// unless approved, as without a proxy. A name that doesn't resolve here may be one only the proxy can resolve, so it is let through
    /// (`.connect([])`): if the system sends it direct after all, it fails to resolve there too. An IP literal needs no lookup.
    func proxiedCheck(host: String, port: Int) async -> Decision {
        if let literal = literalDecision(host: host, port: port) { return literal }
        let decision = await check(host: host, port: port)
        return decision == .unresolved ? .connect([]) : decision
    }

    /// `getaddrinfo`: the addresses the system resolves `host` to, in network byte order -- an IPv6 address with an interface scope
    /// (a link-local or mDNS answer) as its 16 bytes followed by the 4 of its scope ID, which the connection needs.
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
                        var bytes = withUnsafeBytes(of: &raw) { Array($0) }
                        let scope = pointer.pointee.sin6_scope_id
                        if scope != 0 { bytes += withUnsafeBytes(of: scope.bigEndian) { Array($0) } }
                        addresses.append(bytes)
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
    private var approvalChanges = 0

    init(_ servers: [String] = [], networkHosts: [String] = []) {
        self.servers = servers
        self.networkHosts = Set(networkHosts.map { DestinationPolicy.authority($0) })
    }

    /// Other hosts the reader configured themselves -- their Mastodon accounts' instances, their Bluesky accounts' PDS -- which may
    /// resolve to private addresses (a self-hosted instance on the reader's network) like the approved servers.
    func setNetworkHosts(_ hosts: [String]) {
        lock.withLock {
            let new = Set(hosts.map { DestinationPolicy.authority($0) })
            if new != networkHosts { approvalChanges += 1 }
            networkHosts = new
        }
    }

    /// Whether `authority` (`host:port`, 443 when no port) is one the reader approved, so its private addresses may be used: by the
    /// exact authority, so approving one port of a machine doesn't open its others.
    func allowsPrivateAddresses(_ authority: String) -> Bool {
        let wanted = DestinationPolicy.authority(authority)
        return lock.withLock { networkHosts.contains(wanted) || servers.contains { DestinationPolicy.authority($0) == wanted } }
    }

    /// Replaces the approved servers. `generation` goes up only when the set really changed, so what was learned under the old
    /// approval (`RellmRPC`'s backend and port caches) can be dropped.
    func set(_ servers: [String]) {
        lock.withLock {
            let old = Set(self.servers.map { DestinationPolicy.authority($0) })
            self.servers = servers
            if Set(servers.map { DestinationPolicy.authority($0) }) != old {
                changes += 1
                approvalChanges += 1
            }
        }
    }

    /// How many times the approved set has changed.
    var generation: Int { lock.withLock { changes } }

    /// How many times anything that lets a private address be used -- the servers or the network hosts -- has changed: what a
    /// connection already open on such an approval checks (`AddressCheckingRelay`).
    var approvalGeneration: Int { lock.withLock { approvalChanges } }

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
