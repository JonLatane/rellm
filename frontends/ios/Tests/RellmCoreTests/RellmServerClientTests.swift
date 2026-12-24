import XCTest

@testable import RellmCore

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Answers requests from a closure and records them.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let handler: @Sendable (URLRequest) throws -> (Data, Int, [String: String])

    init(_ handler: @escaping @Sendable (URLRequest) throws -> (Data, Int, [String: String])) {
        self.handler = handler
    }

    var requests: [URLRequest] {
        lock.withLock { recorded }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { recorded.append(request) }
        let (data, status, headers) = try handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        return (data, response)
    }
}

final class RellmServerClientTests: XCTestCase {
    private let endpoint = ServerEndpoint("rellm.org")!

    private static func grpcOK(_ message: [UInt8]) -> Data {
        var body = [UInt8](GrpcWeb.requestBody(message: message))
        let trailers = Array("grpc-status: 0\r\n".utf8)
        body += [0x80, 0, 0, 0, UInt8(trailers.count)] + trailers
        return Data(body)
    }

    func testFetchesBrandingFromTheBackendHostTheServerNames() async throws {
        let transport = FakeTransport { request in
            switch request.url!.path {
            case "/backend_host": return (Data("backend.rellm.org\n".utf8), 200, [:])
            default:
                return (Self.grpcOK(PB.serverConfiguration(name: "Rellm.org", primary: 0x336699)), 200, [:])
            }
        }
        let branding = try await RellmServerClient(transport: transport).fetchBranding(for: endpoint)
        XCTAssertEqual(branding.name, "Rellm.org")
        XCTAssertEqual(branding.primary.hex, "#336699")

        let requests = transport.requests
        XCTAssertEqual(requests.map { $0.url!.absoluteString }, [
            "https://rellm.org/backend_host", "https://backend.rellm.org:443/rellm.Rellm/GetServerConfiguration",
        ])
        let call = requests[1]
        XCTAssertEqual(call.httpMethod, "POST")
        XCTAssertEqual(call.value(forHTTPHeaderField: "Content-Type"), "application/grpc-web+proto")
        XCTAssertEqual(call.value(forHTTPHeaderField: "X-Grpc-Web"), "1")
        XCTAssertEqual(call.httpBody.map { [UInt8]($0) }, [0, 0, 0, 0, 0])
        XCTAssertNil(call.value(forHTTPHeaderField: "Authorization"), "branding is fetched anonymously")
    }

    func testAnExplicitPortOnTheBackendHostIsTheOnlyOneTried() async throws {
        let transport = FakeTransport { request in
            switch request.url!.path {
            case "/backend_host": return (Data("backend.rellm.org:443\n".utf8), 200, [:])
            default: return (Self.grpcOK(PB.serverConfiguration(name: "Rellm.org")), 200, [:])
            }
        }
        _ = try await RellmServerClient(transport: transport).fetchBranding(for: endpoint)
        XCTAssertEqual(transport.requests.compactMap(\.url?.port), [443], "the advertised :443 is used as given; 27707 is never probed")
    }

    func testUses443AndFallsBackToAnOlderServersGrpcPort() async throws {
        let on443 = FakeTransport { request in
            switch (request.url!.path, request.url!.port) {
            case ("/backend_host", _): return (Data(), 404, [:])
            case (_, 443): return (Self.grpcOK(PB.serverConfiguration(name: "On 443")), 200, [:])
            default: throw URLError(.cannotConnectToHost)
            }
        }
        let first = try await RellmServerClient(transport: on443).fetchBranding(for: endpoint)
        XCTAssertEqual(first.name, "On 443")
        XCTAssertEqual(on443.requests.filter { $0.url!.path != "/backend_host" }.compactMap(\.url?.port), [443], "no second attempt once one answers")

        // A server from before gRPC moved to 443: a plain web server (404) there, gRPC-Web on 27707.
        let on27707 = FakeTransport { request in
            switch (request.url!.path, request.url!.port) {
            case (_, 27707): return (Self.grpcOK(PB.serverConfiguration(name: "On 27707")), 200, [:])
            default: return (Data("not found".utf8), 404, [:])
            }
        }
        let second = try await RellmServerClient(transport: on27707).fetchBranding(for: endpoint)
        XCTAssertEqual(second.name, "On 27707")
        XCTAssertEqual(on27707.requests.filter { $0.url!.path != "/backend_host" }.compactMap(\.url?.port), [443, 27707])
    }

    /// The port that answered is remembered, but not past the server moving: an upgrade while the app runs takes 27707 away.
    func testARememberedPortIsForgottenWhenItStopsAnswering() async throws {
        final class Upgraded: @unchecked Sendable { var value = false }
        let upgraded = Upgraded()
        let transport = FakeTransport { request in
            if request.url!.path == "/backend_host" { return (Data(), 404, [:]) }
            guard (request.url!.port == 443) == upgraded.value else {
                if upgraded.value { throw URLError(.cannotConnectToHost) }
                return (Data("not found".utf8), 404, [:])
            }
            return (Data(), 200, ["grpc-status": "16", "grpc-message": "not_authorized"])
        }
        let rpc = RellmRPC(transport: transport, trust: DestinationTrust())
        func ask() async -> [Int] {
            let before = transport.requests.count
            let _: Rellm_RefreshTokenResponse? = try? await rpc.call("Login", Rellm_LoginRequest(), on: endpoint)
            return transport.requests.dropFirst(before).filter { $0.url!.path != "/backend_host" }.compactMap(\.url?.port)
        }
        let probed = await ask(), remembered = await ask()
        XCTAssertEqual(probed, [443, 27707])
        XCTAssertEqual(remembered, [27707])
        upgraded.value = true
        let failed = await ask(), moved = await ask()
        XCTAssertEqual(failed, [27707])
        XCTAssertEqual(moved, [443])
    }

    func testAllPortsFailingThrowsTheLastError() async {
        let transport = FakeTransport { request in
            request.url!.path == "/backend_host" ? (Data(), 404, [:]) : (Data(), 404, [:])
        }
        do {
            _ = try await RellmServerClient(transport: transport).fetchBranding(for: endpoint)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? RellmClientError, .httpStatus(404))
        }
    }

    func testAGrpcErrorStopsTheProbe() async {
        let transport = FakeTransport { request in
            request.url!.path == "/backend_host" ? (Data(), 404, [:]) : (Data(), 200, ["grpc-status": "14"])
        }
        do {
            _ = try await RellmServerClient(transport: transport).fetchBranding(for: endpoint)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? RellmClientError, .grpcStatus(14))
        }
        XCTAssertEqual(transport.requests.filter { $0.url!.path != "/backend_host" }.count, 1)
    }

    func testABackendHostWithAPortIsUsedAsGiven() async throws {
        let transport = FakeTransport { _ in (Self.grpcOK(PB.serverConfiguration()), 200, [:]) }
        _ = try await RellmServerClient(transport: transport).fetchBranding(backendHost: "localhost:8443")
        XCTAssertEqual(transport.requests.map { $0.url!.absoluteString },
            ["https://localhost:8443/rellm.Rellm/GetServerConfiguration"])
    }

    func testBackendHostFallsBackToTheServerItself() async {
        for (data, status) in [(Data(), 200), (Data("not a host!".utf8), 200), (Data("x.y".utf8), 404)] {
            let transport = FakeTransport { _ in (data, status, [:]) }
            let host = await RellmServerClient(transport: transport).backendHost(for: endpoint)
            XCTAssertEqual(host, "rellm.org")
        }
        let failing = FakeTransport { _ in throw URLError(.notConnectedToInternet) }
        let host = await RellmServerClient(transport: failing).backendHost(for: endpoint)
        XCTAssertEqual(host, "rellm.org")
    }

    func testHttpErrorThrows() async {
        let transport = FakeTransport { request in
            request.url!.path == "/backend_host" ? (Data(), 404, [:]) : (Data(), 503, [:])
        }
        do {
            _ = try await RellmServerClient(transport: transport).fetchBranding(for: endpoint)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? RellmClientError, .httpStatus(503))
        }
    }

    func testTrailersOnlyGrpcErrorInHeadersThrows() async {
        let transport = FakeTransport { request in
            request.url!.path == "/backend_host" ? (Data(), 404, [:]) : (Data(), 200, ["grpc-status": "12"])
        }
        do {
            _ = try await RellmServerClient(transport: transport).fetchBranding(for: endpoint)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? RellmClientError, .grpcStatus(12))
        }
    }

    func testGrpcErrorInTrailerFrameThrows() async {
        let trailers = Array("grpc-status: 14\r\n".utf8)
        let body = Data([0x80, 0, 0, 0, UInt8(trailers.count)] + trailers)
        let transport = FakeTransport { request in
            request.url!.path == "/backend_host" ? (Data(), 404, [:]) : (body, 200, [:])
        }
        do {
            _ = try await RellmServerClient(transport: transport).fetchBranding(for: endpoint)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? RellmClientError, .grpcStatus(14))
        }
    }

    func testResponseWithNoMessageThrows() async {
        let transport = FakeTransport { request in
            request.url!.path == "/backend_host" ? (Data(), 404, [:]) : (Data(), 200, [:])
        }
        do {
            _ = try await RellmServerClient(transport: transport).fetchBranding(for: endpoint)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? RellmClientError, .emptyResponse)
        }
    }

    func testFetchImageReturnsNilOnFailure() async {
        let url = URL(string: "https://rellm.org/media/x")!
        let good = FakeTransport { _ in (Data([1, 2, 3]), 200, [:]) }
        let gotGood = await RellmServerClient(transport: good).fetchImage(url)
        XCTAssertEqual(gotGood, Data([1, 2, 3]))
        let missing = FakeTransport { _ in (Data([1]), 404, [:]) }
        let gotMissing = await RellmServerClient(transport: missing).fetchImage(url)
        XCTAssertNil(gotMissing)
        let empty = FakeTransport { _ in (Data(), 200, [:]) }
        let gotEmpty = await RellmServerClient(transport: empty).fetchImage(url)
        XCTAssertNil(gotEmpty)
    }
}
