import XCTest

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

@testable import RellmCore

/// A loopback TCP server that keeps what it was sent and echoes it back.
private final class EchoServer: @unchecked Sendable {
    let port: UInt16
    private let socket: Int32
    private let lock = NSLock()
    private var received: [UInt8] = []

    init() throws {
        (socket, port) = try AddressCheckingRelay.listen(preferring: 0)
        Thread { [self] in
            while true {
                let client = accept(socket, nil, nil)
                guard client >= 0 else { return }
                Sockets.noSigPipe(client)
                Thread { [self] in
                    defer { _ = Darwinish.close(client) }
                    var buffer = [UInt8](repeating: 0, count: 4096)
                    while true {
                        let count = buffer.withUnsafeMutableBytes { recv(client, $0.baseAddress, $0.count, 0) }
                        guard count > 0 else { return }
                        lock.withLock { received += buffer[0..<count] }
                        guard Sockets.sendAll(client, buffer[0..<count]) else { return }
                    }
                }.start()
            }
        }.start()
    }

    var bytes: [UInt8] { lock.withLock { received } }

    func stop() {
        _ = shutdown(socket, Int32(SHUT_RDWR))
        _ = Darwinish.close(socket)
    }
}

final class AddressCheckingRelayTests: XCTestCase {
    private let resolver: @Sendable (String) -> [[UInt8]]? = { name in
        switch name {
        case "approved.example", "rebind.example", "127.0.0.1": return [[127, 0, 0, 1]]
        default: return nil
        }
    }

    /// Sends `request` to the relay -- with its credential, unless `authorization` says otherwise -- and returns the status line of
    /// its answer and the open socket.
    private func ask(_ relay: AddressCheckingRelay, _ request: String, authorization: String? = nil) throws -> (String, Int32) {
        let socket = try XCTUnwrap(Sockets.connect(to: [[127, 0, 0, 1]], port: relay.port, timeoutMillis: 2000))
        Sockets.noSigPipe(socket)
        Sockets.setTimeouts(socket, seconds: 5)
        let credential = Data("\(relay.username):\(relay.password)".utf8).base64EncodedString()
        let credentialLine = authorization ?? "Proxy-Authorization: Basic \(credential)\r\n"
        // (The request's own header lines end at its first blank line; the credential goes in just before it.)
        let lines = request.components(separatedBy: "\r\n\r\n")
        let sent = lines.count > 1 ? lines[0] + "\r\n" + credentialLine + "\r\n" + lines.dropFirst().joined(separator: "\r\n\r\n") : request
        XCTAssertTrue(Sockets.sendAll(socket, Array(sent.utf8)))
        let (header, _) = try XCTUnwrap(Sockets.readHeader(socket, limit: 4096, within: 5))
        return (String(header.split(separator: "\r\n").first ?? ""), socket)
    }

    func testTheRequestLineMustBeAConnectToAHostAndPort() {
        XCTAssertEqual(AddressCheckingRelay.connectTarget("CONNECT rellm.org:443 HTTP/1.1\r\nHost: rellm.org:443").map { "\($0.host) \($0.port)" }, "rellm.org 443")
        XCTAssertEqual(AddressCheckingRelay.connectTarget("CONNECT [2001:db8::1]:27707 HTTP/1.1").map { "\($0.host) \($0.port)" }, "2001:db8::1 27707")
        for bad in [
            "GET http://rellm.org/ HTTP/1.1", "CONNECT rellm.org HTTP/1.1", "CONNECT rellm.org:0 HTTP/1.1", "CONNECT rellm.org:70000 HTTP/1.1",
            "CONNECT :443 HTTP/1.1", "CONNECT rel lm.org:443 HTTP/1.1", "CONNECT a/b:443 HTTP/1.1", "CONNECT [zz]:443 HTTP/1.1",
            "CONNECT rellm.org:443 SPDY/3", "",
        ] {
            XCTAssertNil(AddressCheckingRelay.connectTarget(bad), bad)
        }
    }

    func testOnlyTheOneLookupItMadeDecidesAndItConnectsThere() throws {
        let echo = try EchoServer()
        defer { echo.stop() }
        let trust = DestinationTrust(["approved.example:\(echo.port)"])
        let relay = try AddressCheckingRelay(guard: PrivateAddressGuard(trust: trust, resolve: resolver))
        defer { relay.stop() }

        let (status, socket) = try ask(relay, "CONNECT approved.example:\(echo.port) HTTP/1.1\r\nHost: approved.example\r\n\r\n")
        defer { _ = Darwinish.close(socket) }
        XCTAssertEqual(status, "HTTP/1.1 200 Connection Established", "an approved host may be on the reader's network")
        XCTAssertTrue(Sockets.sendAll(socket, Array("hello".utf8)))
        var buffer = [UInt8](repeating: 0, count: 16)
        let count = buffer.withUnsafeMutableBytes { recv(socket, $0.baseAddress, $0.count, 0) }
        XCTAssertEqual(count, 5)
        XCTAssertEqual(Array(buffer.prefix(5)), Array("hello".utf8), "the tunnel carries bytes both ways")
        XCTAssertEqual(echo.bytes, Array("hello".utf8))
        XCTAssertFalse(relay.refusedRecently("approved.example"))
    }

    func testAPublicLookingNameThatResolvesPrivatelyIsRefusedAndNeverConnected() throws {
        let echo = try EchoServer()
        defer { echo.stop() }
        let trust = DestinationTrust()
        let relay = try AddressCheckingRelay(guard: PrivateAddressGuard(trust: trust, resolve: resolver))
        defer { relay.stop() }

        let (status, socket) = try ask(relay, "CONNECT rebind.example:\(echo.port) HTTP/1.1\r\n\r\n")
        _ = Darwinish.close(socket)
        XCTAssertEqual(status, "HTTP/1.1 403 Forbidden")
        XCTAssertTrue(relay.refusedRecently("Rebind.Example"), "so the transport can say why")
        XCTAssertTrue(echo.bytes.isEmpty)

        let (gone, other) = try ask(relay, "CONNECT gone.example:443 HTTP/1.1\r\n\r\n")
        _ = Darwinish.close(other)
        XCTAssertEqual(gone, "HTTP/1.1 502 Bad Gateway", "a name that doesn't resolve isn't reached either")
        XCTAssertFalse(relay.refusedRecently("gone.example"), "but that is an outage, not a private address")

        trust.setNetworkHosts(["rebind.example:\(echo.port)"])
        let (approved, third) = try ask(relay, "CONNECT rebind.example:\(echo.port) HTTP/1.1\r\n\r\n")
        _ = Darwinish.close(third)
        XCTAssertEqual(approved, "HTTP/1.1 200 Connection Established", "the reader's own Mastodon/Bluesky host may be private")
        XCTAssertFalse(relay.refusedRecently("rebind.example"), "allowing it forgets the refusal")
    }

    func testAPrivateIPLiteralNeedsApprovalOfThatPortAndAnythingButConnectIsRefused() throws {
        let echo = try EchoServer()
        defer { echo.stop() }
        let trust = DestinationTrust()
        let relay = try AddressCheckingRelay(guard: PrivateAddressGuard(trust: trust, resolve: PrivateAddressGuard.systemResolve))
        defer { relay.stop() }

        let (literal, socket) = try ask(relay, "CONNECT 127.0.0.1:\(echo.port) HTTP/1.1\r\n\r\n")
        _ = Darwinish.close(socket)
        XCTAssertEqual(literal, "HTTP/1.1 403 Forbidden", "not every caller applies the name rule first")
        trust.set(["127.0.0.1:\(echo.port)"])
        let (approved, approvedSocket) = try ask(relay, "CONNECT 127.0.0.1:\(echo.port) HTTP/1.1\r\n\r\n")
        _ = Darwinish.close(approvedSocket)
        XCTAssertEqual(approved, "HTTP/1.1 200 Connection Established")

        let (get, other) = try ask(relay, "GET http://127.0.0.1:\(echo.port)/ HTTP/1.1\r\n\r\n")
        _ = Darwinish.close(other)
        XCTAssertEqual(get, "HTTP/1.1 400 Bad Request")
    }

    func testOnlyThisProcessWithTheRelaysOwnCredentialMayUseIt() throws {
        let echo = try EchoServer()
        defer { echo.stop() }
        let relay = try AddressCheckingRelay(guard: PrivateAddressGuard(trust: DestinationTrust(["approved.example:\(echo.port)"]), resolve: resolver))
        defer { relay.stop() }
        let request = "CONNECT approved.example:\(echo.port) HTTP/1.1\r\n\r\n"

        let (none, first) = try ask(relay, request, authorization: "")
        _ = Darwinish.close(first)
        XCTAssertEqual(none, "HTTP/1.1 407 Proxy Authentication Required", "another process that finds the port borrows nothing")
        let wrong = Data("rellm:guess".utf8).base64EncodedString()
        let (guessed, second) = try ask(relay, request, authorization: "Proxy-Authorization: Basic \(wrong)\r\n")
        _ = Darwinish.close(second)
        XCTAssertEqual(guessed, "HTTP/1.1 407 Proxy Authentication Required")
        XCTAssertTrue(echo.bytes.isEmpty, "nothing was connected for them")
        let right = Data("\(relay.username):\(relay.password)".utf8).base64EncodedString()
        let (ok, third) = try ask(relay, request, authorization: "proxy-authorization: BASIC \(right)\r\n")
        _ = Darwinish.close(third)
        XCTAssertEqual(ok, "HTTP/1.1 200 Connection Established", "header name and scheme are case-insensitive")
        XCTAssertNotEqual(relay.password, try AddressCheckingRelay(guard: .shared).password, "each relay has its own")
    }

    func testWithdrawingAnApprovalClosesTheTunnelsThatNeededIt() throws {
        let echo = try EchoServer()
        defer { echo.stop() }
        let trust = DestinationTrust(["approved.example:\(echo.port)"])
        let relay = try AddressCheckingRelay(guard: PrivateAddressGuard(trust: trust, resolve: resolver))
        defer { relay.stop() }
        let (status, socket) = try ask(relay, "CONNECT approved.example:\(echo.port) HTTP/1.1\r\n\r\n")
        defer { _ = Darwinish.close(socket) }
        XCTAssertEqual(status, "HTTP/1.1 200 Connection Established")

        trust.set([])
        // The relay notices within a second and closes the tunnel: the next read sees the end.
        var buffer = [UInt8](repeating: 0, count: 16)
        let count = buffer.withUnsafeMutableBytes { recv(socket, $0.baseAddress, $0.count, 0) }
        XCTAssertEqual(count, 0, "a pooled connection can't outlive the approval it was opened on")
    }

    func testABackedUpTunnelStillClosesWhenItsApprovalGoes() throws {
        // The upstream side never reads: the relay's send to it backs up, and withdrawing the approval must still end the tunnel.
        let (silent, silentPort) = try AddressCheckingRelay.listen(preferring: 0)
        defer { _ = Darwinish.close(silent) }
        let trust = DestinationTrust(["approved.example:\(silentPort)"])
        let relay = try AddressCheckingRelay(guard: PrivateAddressGuard(trust: trust, resolve: resolver))
        defer { relay.stop() }
        let (status, socket) = try ask(relay, "CONNECT approved.example:\(silentPort) HTTP/1.1\r\n\r\n")
        defer { _ = Darwinish.close(socket) }
        XCTAssertEqual(status, "HTTP/1.1 200 Connection Established")
        let flags = fcntl(socket, F_GETFL, 0)
        _ = fcntl(socket, F_SETFL, flags | O_NONBLOCK)
        let chunk = [UInt8](repeating: 7, count: 64 * 1024)
        let fillUntil = Date().addingTimeInterval(3)
        while Date() < fillUntil { if !Sockets.sendAll(socket, chunk) { break } }
        _ = fcntl(socket, F_SETFL, flags)
        trust.set([])
        // The relay is waiting to send; it notices within a second or two and closes the client side.
        Sockets.setTimeouts(socket, seconds: 5)
        let start = Date()
        var buffer = [UInt8](repeating: 0, count: 16)
        let count = buffer.withUnsafeMutableBytes { recv(socket, $0.baseAddress, $0.count, 0) }
        XCTAssertLessThanOrEqual(count, 0, "closed, not left waiting for the peer to read")
        XCTAssertLessThan(Date().timeIntervalSince(start), 4.5)
    }

    func testConnectionsThatNeverAskCannotKeepTheAppOut() throws {
        let echo = try EchoServer()
        defer { echo.stop() }
        let relay = try AddressCheckingRelay(guard: PrivateAddressGuard(trust: DestinationTrust(["approved.example:\(echo.port)"]), resolve: resolver))
        defer { relay.stop() }
        // More silent connections than there are waiting slots...
        var idle: [Int32] = []
        for _ in 0..<(AddressCheckingRelay.maxWaiting + 8) {
            if let socket = Sockets.connect(to: [[127, 0, 0, 1]], port: relay.port, timeoutMillis: 2000) { idle.append(socket) }
        }
        defer { idle.forEach { _ = Darwinish.close($0) } }
        usleep(200_000)
        // ... and the app's own request still gets through.
        let (status, socket) = try ask(relay, "CONNECT approved.example:\(echo.port) HTTP/1.1\r\n\r\n")
        _ = Darwinish.close(socket)
        XCTAssertEqual(status, "HTTP/1.1 200 Connection Established")
    }

    func testAConnectAttemptEndsWhenTheClientHangsUp() throws {
        // A connection attempt that stays pending, on any runner: a local listener whose accept queue is full drops further connection
        // requests (the attempt keeps retrying), where an outside address could be rejected at once and make the test pass vacuously.
        let (listener, port) = try AddressCheckingRelay.listen(preferring: 0)
        defer { _ = Darwinish.close(listener) }
        _ = Darwinish.listen(listener, 0)
        var filling: [Int32] = []
        defer { filling.forEach { _ = Darwinish.close($0) } }
        let (idle0, idle1) = try socketPair()
        defer { _ = Darwinish.close(idle0); _ = Darwinish.close(idle1) }
        var pending = false
        for _ in 0..<64 {
            let started = Date()
            if let socket = Sockets.connect(to: [[127, 0, 0, 1]], port: port, timeoutMillis: 600, unless: idle0) {
                filling.append(socket)
            } else if Date().timeIntervalSince(started) >= 0.5 {
                pending = true  // the queue is full: this one waited out its deadline
                break
            }
        }
        guard pending else { throw XCTSkip("couldn't fill a listener's accept queue on this runner") }

        let (pair0, pair1) = try socketPair()
        defer { _ = Darwinish.close(pair0) }
        let start = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { _ = Darwinish.close(pair1) }
        XCTAssertNil(Sockets.connect(to: [[127, 0, 0, 1]], port: port, timeoutMillis: 5000, unless: pair0))
        XCTAssertLessThan(Date().timeIntervalSince(start), 3, "it gave up when the client left, not at the deadline")
    }

    private func socketPair() throws -> (Int32, Int32) {
        var fds: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, Sockets.stream, 0, &fds) == 0 else { throw RelayError.cannotListen }
        return (fds[0], fds[1])
    }

    func testTheGuardGivesTheAddressesItCheckedAndNothingWhenItRefuses() {
        let trust = DestinationTrust(["approved.example"])
        let guardian = PrivateAddressGuard(trust: trust) { name in
            switch name {
            case "approved.example", "rebind.example": return [[192, 168, 1, 1]]
            case "mixed.example": return [[93, 184, 216, 34], [10, 0, 0, 1]]
            case "public.example": return [[93, 184, 216, 34]]
            case "2606:4700::1111": return [[0x26, 0x06, 0x47, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x11, 0x11]]
            default: return nil
            }
        }
        XCTAssertEqual(guardian.decision(host: "public.example", port: 443), .connect([[93, 184, 216, 34]]))
        XCTAssertEqual(guardian.decision(host: "approved.example", port: 443), .connect([[192, 168, 1, 1]]))
        XCTAssertEqual(guardian.decision(host: "approved.example", port: 8443), .refused, "approval is per port")
        XCTAssertEqual(guardian.decision(host: "rebind.example", port: 443), .refused)
        XCTAssertEqual(guardian.decision(host: "mixed.example", port: 443), .refused)
        XCTAssertEqual(guardian.decision(host: "gone.example", port: 443), .unresolved)
        XCTAssertEqual(guardian.decision(host: "[2606:4700::1111]", port: 443).allows, true)
    }

    #if canImport(Network)
    /// The real thing: `URLSession` itself sends its connections through the relay, so its own name lookup never happens.
    func testTheAppsSessionTunnelsThroughTheRelayUnderTheRealHostName() async throws {
        let echo = try EchoServer()
        defer { echo.stop() }
        let trust = DestinationTrust()
        let guardian = PrivateAddressGuard(trust: trust, resolve: resolver)
        let relay = try AddressCheckingRelay(guard: guardian)
        trust.set(["approved.example:\(echo.port)"])
        defer { relay.stop() }
        let session = try XCTUnwrap(RelayedSessions.make(relay: relay))
        let transport = URLSessionTransport(session: session, relay: relay, guard: guardian)

        var refused = URLRequest(url: try XCTUnwrap(URL(string: "https://rebind.example:\(echo.port)/")))
        refused.timeoutInterval = 10
        do {
            _ = try await transport.send(refused)
            XCTFail("a name resolving privately must not be reached")
        } catch {
            XCTAssertEqual(error as? RellmClientError, .destinationRefused, "\(error)")
        }

        // The echo server is no TLS server, so this request fails -- after its ClientHello, naming the real host, came through.
        var tunneled = URLRequest(url: try XCTUnwrap(URL(string: "https://approved.example:\(echo.port)/")))
        tunneled.timeoutInterval = 10
        _ = try? await transport.send(tunneled)
        let hello = echo.bytes
        XCTAssertEqual(hello.first, 0x16, "a TLS handshake record arrived through the tunnel")
        XCTAssertNotNil(hello.firstRange(of: Array("approved.example".utf8)), "with the real host name as its SNI")
    }
    #endif
}
