import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Closes the DNS-rebinding gap `PrivateAddressGuard` alone leaves: `URLSession` has no hook for name resolution, so a check made
/// before a request can't stop the session's *own* lookup, a moment later, from getting a different (private) answer. So the
/// app's sessions don't resolve names at all: they are pointed at this HTTP `CONNECT` proxy on 127.0.0.1 (`GuardedNetwork`), which
/// resolves each name once, applies the guard's rule to what it got (`PrivateAddressGuard.decision(host:port:)`), and connects to exactly
/// those addresses. TLS still runs end to end between the session and the server, under the real host name (SNI and certificate
/// checks are untouched); the relay only ever sees ciphertext. It is the counterpart of the Android app's OkHttp `Dns` hook.
///
/// It speaks only `CONNECT` (the app speaks only HTTPS), listens only on loopback, holds at most `maxConnections` tunnels, and
/// serves only this process: every `CONNECT` must carry the relay's own random credential (`username`/`password`, which the app's
/// session presents -- `Proxy-Authorization: Basic`), or it is answered `407` before anything is resolved or connected, so another
/// process on the device that finds the port can't borrow the reader's approvals. A tunnel that a private-address approval let
/// through is closed as soon as that approval is withdrawn (`DestinationTrust.approvalGeneration`), so a pooled connection can't
/// outlive it. A
/// refused name is answered `403` and remembered for a moment (`refusedRecently`) so the transport can report
/// `RellmClientError.destinationRefused` rather than the session's generic proxy error; one that doesn't resolve is a `502`, not a
/// refusal (approving it wouldn't help).
final class AddressCheckingRelay: @unchecked Sendable {
    static let maxConnections = 128
    static let headerLimit = 8192
    /// How long the request line may take to arrive, and the upstream connection to open.
    static let setupTimeout: Int32 = 10
    /// A tunnel with no traffic either way for this long is closed (the session reopens one when it needs it).
    static let idleTimeoutMillis: Int32 = 300_000

    private let addressGuard: PrivateAddressGuard
    /// The credential the app's session presents on every `CONNECT`; random per process, never stored or sent anywhere else.
    let username = "rellm"
    let password: String
    private let expectedAuthorization: [UInt8]
    private let lock = NSLock()
    private var listener: Int32 = -1
    private var boundPort: UInt16 = 0
    private var stopped = false
    private var open = 0
    private var refused: [String: Date] = [:]

    init(guard addressGuard: PrivateAddressGuard = .shared) throws {
        self.addressGuard = addressGuard
        var generator = SystemRandomNumberGenerator()
        password = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
        expectedAuthorization = Array("basic \(Data("\(username):\(password)".utf8).base64EncodedString())".utf8)
        let (socket, port) = try Self.listen(preferring: 0)
        listener = socket
        boundPort = port
        Thread { [self] in acceptLoop() }.start()
    }

    /// The port the relay listens on (it can change if iOS reclaimed the listening socket while the app was suspended).
    var port: UInt16 { lock.withLock { boundPort } }

    /// Whether `host` was refused within the last half minute (and not allowed since).
    func refusedRecently(_ host: String) -> Bool {
        let name = DestinationPolicy.hostname(host)
        return lock.withLock { refused[name].map { Date().timeIntervalSince($0) < 30 } ?? false }
    }

    /// Stops listening (tests); open tunnels run to their end.
    func stop() {
        let socket: Int32 = lock.withLock {
            stopped = true
            defer { listener = -1 }
            return listener
        }
        if socket >= 0 {
            _ = shutdown(socket, Int32(SHUT_RDWR))
            _ = Darwinish.close(socket)
        }
    }

    // MARK: - Listening

    static func listen(preferring port: UInt16) throws -> (Int32, UInt16) {
        let socket = Darwinish.socket(AF_INET, Sockets.stream, 0)
        guard socket >= 0 else { throw RelayError.cannotListen }
        var yes: Int32 = 1
        _ = setsockopt(socket, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        Sockets.noSigPipe(socket)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = UInt32(0x7f00_0001).bigEndian
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, Darwinish.listen(socket, 64) == 0 else {
            _ = Darwinish.close(socket)
            throw RelayError.cannotListen
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(socket, $0, &length) }
        }
        guard named == 0 else {
            _ = Darwinish.close(socket)
            throw RelayError.cannotListen
        }
        return (socket, UInt16(bigEndian: actual.sin_port))
    }

    private func acceptLoop() {
        var failures = 0
        while true {
            let (socket, isStopped) = lock.withLock { (listener, stopped) }
            if isStopped { return }
            let client = accept(socket, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                if lock.withLock({ stopped }) { return }
                failures += 1
                // iOS can reclaim a listening socket while the app is suspended; after that every accept fails. Listen again,
                // on the same port if it is still free (the sessions already point at it), else on a new one.
                if failures >= 5 { relisten(); failures = 0 }
                usleep(50_000)
                continue
            }
            failures = 0
            let admitted: Bool = lock.withLock {
                guard open < Self.maxConnections else { return false }
                open += 1
                return true
            }
            guard admitted else {
                Sockets.noSigPipe(client)
                Sockets.sendAll(client, Array("HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
                _ = Darwinish.close(client)
                continue
            }
            Thread { [self] in
                defer {
                    _ = Darwinish.close(client)
                    lock.withLock { open -= 1 }
                }
                serve(client)
            }.start()
        }
    }

    private func relisten() {
        let (old, port) = lock.withLock { (listener, boundPort) }
        if old >= 0 { _ = Darwinish.close(old) }
        guard let (socket, newPort) = (try? Self.listen(preferring: port)) ?? (try? Self.listen(preferring: 0)) else { return }
        lock.withLock {
            if stopped {
                _ = Darwinish.close(socket)
            } else {
                listener = socket
                boundPort = newPort
            }
        }
    }

    // MARK: - One tunnel

    private func serve(_ client: Int32) {
        Sockets.noSigPipe(client)
        Sockets.setTimeouts(client, seconds: Self.setupTimeout)
        guard let (request, extra) = Sockets.readHeader(client, limit: Self.headerLimit, within: TimeInterval(Self.setupTimeout)),
            let target = Self.connectTarget(request)
        else {
            reply(client, "400 Bad Request")
            return
        }
        // Only this process's own sessions: checked before anything is resolved or connected.
        guard authorized(request) else {
            Sockets.sendAll(client, Array((
                "HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"rellm\"\r\n"
                + "Content-Length: 0\r\nConnection: close\r\n\r\n").utf8))
            return
        }
        let name = DestinationPolicy.hostname(target.host)
        let authority = PrivateAddressGuard.authority(target.host, Int(target.port))
        let trust = addressGuard.trust
        let approvals = trust.approvalGeneration
        let addresses: [[UInt8]]
        switch addressGuard.decision(host: target.host, port: Int(target.port)) {
        case .connect(let checked):
            addresses = checked
            lock.withLock { _ = refused.removeValue(forKey: name) }
        case .refused:
            lock.withLock {
                if refused.count > 256 { refused.removeAll() }
                refused[name] = Date()
            }
            reply(client, "403 Forbidden")
            return
        case .unresolved:
            reply(client, "502 Bad Gateway")
            return
        }
        guard let upstream = Sockets.connect(to: addresses, port: target.port, timeoutMillis: Self.setupTimeout * 1000) else {
            reply(client, "502 Bad Gateway")
            return
        }
        defer { _ = Darwinish.close(upstream) }
        Sockets.noSigPipe(upstream)
        // Only a private address needed an approval; while the tunnel is open, a change to the approvals is checked against it (and
        // one that came while it was being set up, too) and a withdrawn approval closes it.
        let needsApproval = !addresses.allSatisfy(DestinationPolicy.isPublicAddress)
        var checkedApprovals = approvals
        let stillAllowed: () -> Bool = {
            guard needsApproval else { return true }
            let now = trust.approvalGeneration
            guard now != checkedApprovals else { return true }
            checkedApprovals = now
            return trust.allowsPrivateAddresses(authority)
        }
        guard stillAllowed() else {
            reply(client, "403 Forbidden")
            return
        }
        // From here a read waits in `poll` (the idle limit); a send to a side that has stopped reading gives up after a minute.
        Sockets.setTimeouts(client, seconds: 60)
        Sockets.setTimeouts(upstream, seconds: 60)
        guard Sockets.sendAll(client, Array("HTTP/1.1 200 Connection Established\r\n\r\n".utf8)) else { return }
        if !extra.isEmpty, !Sockets.sendAll(upstream, extra) { return }
        Sockets.pump(client, upstream, idleMillis: Self.idleTimeoutMillis, while: stillAllowed)
    }

    /// Whether the request's `Proxy-Authorization` is this relay's credential (compared in constant time).
    private func authorized(_ header: String) -> Bool {
        for line in header.split(separator: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":"), line[..<colon].lowercased() == "proxy-authorization" else { continue }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            // The scheme is case-insensitive; the credential itself isn't.
            let parts = value.split(separator: " ", maxSplits: 1)
            guard parts.count == 2 else { return false }
            let given = Array("\(parts[0].lowercased()) \(parts[1])".utf8)
            guard given.count == expectedAuthorization.count else { return false }
            return zip(given, expectedAuthorization).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
        }
        return false
    }

    private func reply(_ client: Int32, _ status: String) {
        Sockets.sendAll(client, Array("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
    }

    /// The host and port of a `CONNECT host:port HTTP/1.x` request (IPv6 literals bracketed), or nil for anything else.
    static func connectTarget(_ header: String) -> (host: String, port: UInt16)? {
        guard let line = header.split(separator: "\r\n", omittingEmptySubsequences: false).first else { return nil }
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 3, parts[0] == "CONNECT", parts[2].hasPrefix("HTTP/1.") else { return nil }
        let authority = String(parts[1])
        let host: String
        let portText: Substring
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]"), authority[authority.index(after: close)...].hasPrefix(":") else { return nil }
            host = String(authority[authority.index(after: authority.startIndex)..<close])
            portText = authority[authority.index(close, offsetBy: 2)...]
            guard !host.isEmpty, host.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) else { return nil }
        } else {
            guard let colon = authority.lastIndex(of: ":") else { return nil }
            host = String(authority[..<colon])
            portText = authority[authority.index(after: colon)...]
            let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
            guard !host.isEmpty, host.count <= 253, host.allSatisfy({ allowed.contains($0) }) else { return nil }
        }
        guard let port = UInt16(portText), port > 0 else { return nil }
        return (host, port)
    }
}

enum RelayError: Error {
    case cannotListen
}

/// The app's URL sessions. Requests go through the `AddressCheckingRelay` where it can run (Darwin, where `URLSession` takes a
/// `CONNECT` proxy) and no system proxy is configured (a configured one resolves names itself, and the app must keep using it);
/// otherwise through `direct`, where `URLSessionTransport` checks each name before sending (`PrivateAddressGuard.permits`).
enum GuardedNetwork {
    struct Route: Sendable {
        let session: URLSession
        /// The relay `session` goes through, if any.
        let relay: AddressCheckingRelay?
    }

    static let relay: AddressCheckingRelay? = {
        #if canImport(Network)
        return try? AddressCheckingRelay()
        #else
        return nil
        #endif
    }()

    static let direct = URLSession(configuration: .default, delegate: PublicRedirectsDelegate(checksAddresses: true), delegateQueue: nil)

    private static let sessions = RelayedSessions()

    /// The route a request takes now.
    static func route() -> Route {
        guard let relay, !systemProxyIsConfigured(), let session = sessions.session(through: relay) else {
            return Route(session: direct, relay: nil)
        }
        return Route(session: session, relay: relay)
    }

    static func systemProxyIsConfigured() -> Bool {
        #if canImport(Darwin)
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else { return false }
        func on(_ key: String) -> Bool { (settings[key] as? NSNumber)?.boolValue ?? false }
        return on("HTTPSEnable") || on("HTTPEnable") || on("ProxyAutoConfigEnable") || on("ProxyAutoDiscoveryEnable")
        #else
        return false
        #endif
    }
}

/// One relayed session per relay port (the port changes only if the relay had to listen again).
final class RelayedSessions: @unchecked Sendable {
    private let lock = NSLock()
    private var cached: (port: UInt16, session: URLSession)?

    func session(through relay: AddressCheckingRelay) -> URLSession? {
        let port = relay.port
        return lock.withLock {
            if let cached, cached.port == port { return cached.session }
            guard let session = Self.make(relay: relay) else { return nil }
            cached?.session.finishTasksAndInvalidate()
            cached = (port, session)
            return session
        }
    }

    /// A session whose every connection is a tunnel through `relay` (nil where `URLSession` can't take one).
    static func make(relay: AddressCheckingRelay) -> URLSession? {
        #if canImport(Network)
        return relayedSession(port: relay.port, username: relay.username, password: relay.password)
        #else
        return nil
        #endif
    }
}

/// The libc calls whose names clash with members elsewhere, spelled once.
enum Darwinish {
    #if canImport(Darwin)
    static func socket(_ domain: Int32, _ type: Int32, _ proto: Int32) -> Int32 { Darwin.socket(domain, type, proto) }
    static func listen(_ socket: Int32, _ backlog: Int32) -> Int32 { Darwin.listen(socket, backlog) }
    static func close(_ socket: Int32) -> Int32 { Darwin.close(socket) }
    static func connect(_ socket: Int32, _ address: UnsafePointer<sockaddr>, _ length: socklen_t) -> Int32 { Darwin.connect(socket, address, length) }
    #else
    static func socket(_ domain: Int32, _ type: Int32, _ proto: Int32) -> Int32 { Glibc.socket(domain, type, proto) }
    static func listen(_ socket: Int32, _ backlog: Int32) -> Int32 { Glibc.listen(socket, backlog) }
    static func close(_ socket: Int32) -> Int32 { Glibc.close(socket) }
    static func connect(_ socket: Int32, _ address: UnsafePointer<sockaddr>, _ length: socklen_t) -> Int32 { Glibc.connect(socket, address, length) }
    #endif
}

/// Blocking-socket helpers for the relay (and its tests).
enum Sockets {
    #if canImport(Glibc)
    static let stream = Int32(SOCK_STREAM.rawValue)
    #else
    static let stream = SOCK_STREAM
    #endif

    /// Writing to a closed peer must be an error, never a `SIGPIPE` that ends the app.
    static func noSigPipe(_ socket: Int32) {
        #if canImport(Darwin)
        var yes: Int32 = 1
        _ = setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }

    static func setTimeouts(_ socket: Int32, seconds: Int32) {
        var time = timeval()
        time.tv_sec = Int(seconds)
        for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
            _ = setsockopt(socket, SOL_SOCKET, option, &time, socklen_t(MemoryLayout<timeval>.size))
        }
    }

    @discardableResult
    static func sendAll(_ socket: Int32, _ bytes: [UInt8]) -> Bool {
        sendAll(socket, bytes[...])
    }

    @discardableResult
    static func sendAll(_ socket: Int32, _ bytes: ArraySlice<UInt8>) -> Bool {
        var offset = bytes.startIndex
        while offset < bytes.endIndex {
            let sent = bytes[offset...].withUnsafeBytes { buffer -> Int in
                #if canImport(Glibc)
                return send(socket, buffer.baseAddress, buffer.count, Int32(MSG_NOSIGNAL))
                #else
                return send(socket, buffer.baseAddress, buffer.count, 0)
                #endif
            }
            if sent < 0, errno == EINTR { continue }
            guard sent > 0 else { return false }
            offset += sent
        }
        return true
    }

    /// Reads up to the end of an HTTP header (`\r\n\r\n`): the header text and any bytes that came after it.
    static func readHeader(_ socket: Int32, limit: Int, within seconds: TimeInterval) -> (String, [UInt8])? {
        let deadline = Date().addingTimeInterval(seconds)
        var buffer: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 1024)
        let end: [UInt8] = [13, 10, 13, 10]
        while buffer.count < limit, Date() < deadline {
            let count = chunk.withUnsafeMutableBytes { recv(socket, $0.baseAddress, min($0.count, limit - buffer.count), 0) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }
            let searchFrom = max(0, buffer.count - 3)
            buffer.append(contentsOf: chunk[0..<count])
            if let range = buffer[searchFrom...].firstRange(of: end) {
                guard let text = String(bytes: buffer[..<range.lowerBound], encoding: .utf8) else { return nil }
                return (text, Array(buffer[range.upperBound...]))
            }
        }
        return nil
    }

    /// A connected blocking socket to the first of `addresses` (4 or 16 bytes each) that answers at `port` in time.
    static func connect(to addresses: [[UInt8]], port: UInt16, timeoutMillis: Int32) -> Int32? {
        for bytes in addresses {
            guard bytes.count == 4 || bytes.count == 16 else { continue }
            let socket = Darwinish.socket(bytes.count == 4 ? AF_INET : AF_INET6, stream, 0)
            guard socket >= 0 else { continue }
            let flags = fcntl(socket, F_GETFL, 0)
            _ = fcntl(socket, F_SETFL, flags | O_NONBLOCK)
            var result: Int32
            if bytes.count == 4 {
                var address = sockaddr_in()
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = port.bigEndian
                withUnsafeMutableBytes(of: &address.sin_addr) { $0.copyBytes(from: bytes) }
                #if canImport(Darwin)
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                #endif
                result = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwinish.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                }
            } else {
                var address = sockaddr_in6()
                address.sin6_family = sa_family_t(AF_INET6)
                address.sin6_port = port.bigEndian
                withUnsafeMutableBytes(of: &address.sin6_addr) { $0.copyBytes(from: bytes) }
                #if canImport(Darwin)
                address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
                #endif
                result = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwinish.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
                }
            }
            var connected = result == 0
            if !connected, errno == EINPROGRESS {
                var poller = pollfd(fd: socket, events: Int16(POLLOUT), revents: 0)
                if poll(&poller, 1, timeoutMillis) > 0 {
                    var error: Int32 = 0
                    var length = socklen_t(MemoryLayout<Int32>.size)
                    connected = getsockopt(socket, SOL_SOCKET, SO_ERROR, &error, &length) == 0 && error == 0
                }
            }
            if connected {
                _ = fcntl(socket, F_SETFL, flags)
                return socket
            }
            _ = Darwinish.close(socket)
        }
        return nil
    }

    /// Copies bytes both ways until either side closes or errs, nothing moves for `idleMillis`, or `keepGoing` (asked about once a
    /// second) says no.
    static func pump(_ a: Int32, _ b: Int32, idleMillis: Int32, while keepGoing: () -> Bool = { true }) {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var pollers = [pollfd(fd: a, events: Int16(POLLIN), revents: 0), pollfd(fd: b, events: Int16(POLLIN), revents: 0)]
        var idle: Int32 = 0
        while true {
            guard keepGoing() else { return }
            pollers[0].revents = 0
            pollers[1].revents = 0
            let wait = min(1000, idleMillis - idle)
            let ready = poll(&pollers, 2, wait)
            if ready < 0, errno == EINTR { continue }
            guard ready >= 0 else { return }
            if ready == 0 {
                idle += wait
                if idle >= idleMillis { return }
                continue
            }
            idle = 0
            for (index, poller) in pollers.enumerated() where poller.revents != 0 {
                let from = index == 0 ? a : b
                let to = index == 0 ? b : a
                let count = buffer.withUnsafeMutableBytes { recv(from, $0.baseAddress, $0.count, 0) }
                if count < 0, errno == EINTR { continue }
                guard count > 0, sendAll(to, buffer[0..<count]) else { return }
            }
        }
    }
}
