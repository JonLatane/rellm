import SwiftProtobuf
import XCTest

@testable import RellmCore

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A call nobody waits for any more (the search it belonged to changed) must not leave anything behind: not a backend lookup it cut
/// short remembered as "the server itself", and not a probe of the next port.
final class RellmRPCCancellationTests: XCTestCase {
    /// A server whose frontend (`rellm.example`) names another backend. The first `hang` requests of each kind wait until their task
    /// is cancelled -- as URLSession does -- then fail with `URLError.cancelled`; the rest are answered.
    private final class SplitServer: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var lookupsToHang: Int
        private var callsToHang: Int
        private(set) var lookups = 0
        private(set) var calls: [String] = []

        init(hangingLookups: Int = 0, hangingCalls: Int = 0) {
            lookupsToHang = hangingLookups
            callsToHang = hangingCalls
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = request.url!
            let hang: Bool = lock.withLock {
                if url.path == "/backend_host" {
                    lookups += 1
                    defer { lookupsToHang = max(0, lookupsToHang - 1) }
                    return lookupsToHang > 0
                }
                calls.append("\(url.host!):\(url.port ?? 443)")
                defer { callsToHang = max(0, callsToHang - 1) }
                return callsToHang > 0
            }
            if hang {
                while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
                throw URLError(.cancelled)
            }
            if url.path == "/backend_host" {
                return (Data("backend.example\n".utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            // An empty message, then `grpc-status: 0`.
            let trailers = Array("grpc-status: 0\r\n".utf8)
            let body = [UInt8](GrpcWeb.requestBody(message: [])) + [0x80, 0, 0, 0, UInt8(trailers.count)] + trailers
            return (Data(body), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        var started: Bool { lock.withLock { lookups > 0 || !calls.isEmpty } }
        var callCount: Int { lock.withLock { calls.count } }
        var hosts: Set<String> { lock.withLock { Set(calls.compactMap { $0.split(separator: ":").first.map(String.init) }) } }
    }

    private func waitUntilStarted(_ server: SplitServer) async throws {
        for _ in 0..<400 where !server.started { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(server.started, "the request never went out")
    }

    func testACancelledBackendLookupIsNotRememberedAsTheServerItself() async throws {
        let server = SplitServer(hangingLookups: 1)
        let rpc = RellmRPC(transport: server, trust: DestinationTrust())
        let endpoint = ServerEndpoint("rellm.example")!

        let first = Task { () -> Bool in
            do { let _: Google_Protobuf_Empty = try await rpc.call("GetUsers", Google_Protobuf_Empty(), on: endpoint); return true } catch { return false }
        }
        try await waitUntilStarted(server)
        first.cancel()
        let answered = await first.value
        XCTAssertFalse(answered, "a cancelled call is not answered")
        XCTAssertEqual(server.callCount, 0, "nothing is sent for a call nobody waits for")

        // The next read looks the backend up again, and goes there -- not to the frontend the cut-short lookup fell back to.
        let _: Google_Protobuf_Empty = try await rpc.call("GetUsers", Google_Protobuf_Empty(), on: endpoint)
        XCTAssertEqual(server.lookups, 2)
        XCTAssertEqual(server.hosts, ["backend.example"])
    }

    func testACancelledCallDoesNotProbeTheNextPort() async throws {
        let server = SplitServer(hangingCalls: 1)
        let rpc = RellmRPC(transport: server, trust: DestinationTrust())
        let endpoint = ServerEndpoint("rellm.example")!

        let first = Task { () -> Error? in
            do { let _: Google_Protobuf_Empty = try await rpc.call("GetUsers", Google_Protobuf_Empty(), on: endpoint); return nil } catch { return error }
        }
        // The lookup answers at once; wait for the first port's request to be out.
        for _ in 0..<400 where server.callCount == 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(server.callCount, 1)
        first.cancel()
        let error = await first.value
        XCTAssertNotNil(error)
        XCTAssertTrue(error is CancellationError || (error as? URLError)?.code == .cancelled, "\(String(describing: error))")
        XCTAssertEqual(server.callCount, 1, "the next port is not tried for a cancelled call")

        // An ordinary failure still moves on to the next port: the call is answered by it.
        let _: Google_Protobuf_Empty = try await rpc.call("GetUsers", Google_Protobuf_Empty(), on: endpoint)
    }
}
