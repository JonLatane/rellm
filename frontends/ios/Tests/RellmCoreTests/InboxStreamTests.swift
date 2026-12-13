import SwiftProtobuf
import XCTest

@testable import RellmCore

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The live inbox: frame reading, the reduction (the web app's `Shared.Inbox` rules), the reconnect rules and one connection.
final class InboxStreamTests: XCTestCase {
    // MARK: Frames

    private static func frame(_ payload: [UInt8], trailer: Bool = false) -> [UInt8] {
        let length = UInt32(payload.count)
        return [trailer ? 0x80 : 0x00, UInt8(length >> 24 & 0xFF), UInt8(length >> 16 & 0xFF), UInt8(length >> 8 & 0xFF), UInt8(length & 0xFF)]
            + payload
    }

    func testFramesAreReadAsTheirBytesArrive() throws {
        let body = Self.frame([1, 2, 3]) + Self.frame([]) + Self.frame(Array("grpc-status: 0\r\n".utf8), trailer: true)
        var reader = GrpcWeb.FrameReader()
        var frames: [GrpcWeb.Frame] = []
        // One byte at a time: nothing comes out before a frame's last byte.
        for (index, byte) in body.enumerated() {
            let out = try reader.feed([byte])
            if index < 7 { XCTAssertTrue(out.isEmpty) }
            frames += out
        }
        XCTAssertEqual(frames, [.message([1, 2, 3]), .message([]), .trailers(["grpc-status": "0"])])
        XCTAssertFalse(reader.hasPartialFrame)
        // All at once is the same.
        var whole = GrpcWeb.FrameReader()
        XCTAssertEqual(try whole.feed(body), frames)
        var cut = GrpcWeb.FrameReader()
        _ = try cut.feed(body.prefix(4))
        XCTAssertTrue(cut.hasPartialFrame)
    }

    // MARK: Reduction

    private static func message(_ id: String, at seconds: TimeInterval, read: Bool = false) -> Rellm_Message {
        var message = Rellm_Message()
        message.id = id
        message.createdAt = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: seconds))
        message.bodyText = "body \(id)"
        if read { message.currentUserRead.messageID = id; message.currentUserRead.readAt = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: seconds + 1)) }
        return message
    }

    private static func subscription(_ id: String, at seconds: TimeInterval) -> Rellm_MarketSubscription {
        var subscription = Rellm_MarketSubscription()
        subscription.id = id
        subscription.createdAt = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: seconds))
        return subscription
    }

    private static func event(_ kind: Rellm_InboxEventKind, _ id: String, configure: (inout Rellm_InboxEvent) -> Void = { _ in }) -> Rellm_InboxEvent {
        var event = Rellm_InboxEvent()
        event.kind = kind
        event.entityID = id
        configure(&event)
        return event
    }

    func testEventsReplaceAddInPlaceAndRemove() {
        var snapshot = Rellm_Inbox()
        snapshot.messages = [Self.message("c", at: 300), Self.message("a", at: 100)]
        var state = InboxState(snapshot)

        // New, between the two (newest first).
        state.apply(Self.event(.message, "b") { $0.message = Self.message("b", at: 200) })
        XCTAssertEqual(state.inbox.messages.map(\.id), ["c", "b", "a"])
        // A read: replaced where it is.
        state.apply(Self.event(.message, "a") { $0.message = Self.message("a", at: 100, read: true) })
        XCTAssertEqual(state.inbox.messages.map(\.id), ["c", "b", "a"])
        XCTAssertTrue(state.inbox.messages[2].hasCurrentUserRead)
        // Twice is the same as once.
        let before = state
        state.apply(Self.event(.message, "a") { $0.message = Self.message("a", at: 100, read: true) })
        XCTAssertEqual(state, before)
        // No entity: gone.
        state.apply(Self.event(.message, "c"))
        XCTAssertEqual(state.inbox.messages.map(\.id), ["b", "a"])
        // Newest goes first.
        state.apply(Self.event(.message, "d") { $0.message = Self.message("d", at: 400) })
        XCTAssertEqual(state.inbox.messages.map(\.id), ["d", "b", "a"])
    }

    func testTagsAreKeyedByTheirPost() {
        var tag = Rellm_Tag()
        tag.postID = "p1"
        tag.moderation = .pending
        var snapshot = Rellm_Inbox()
        snapshot.tags = [tag]
        var state = InboxState(snapshot)
        tag.moderation = .approved
        state.apply(Self.event(.tag, "p1") { $0.tag = tag })
        XCTAssertEqual(state.inbox.tags.map(\.moderation), [.approved])
        state.apply(Self.event(.tag, "p1"))
        XCTAssertTrue(state.inbox.tags.isEmpty)
    }

    func testTheAdminQueueStaysOldestFirst() {
        var snapshot = Rellm_Inbox()
        snapshot.subscriptions = [Self.subscription("s2", at: 200), Self.subscription("s1", at: 100)]
        snapshot.fulfillmentSubscriptions = [Self.subscription("f1", at: 100), Self.subscription("f3", at: 300)]
        var state = InboxState(snapshot)
        state.apply(Self.event(.subscription, "s3") { $0.subscription = Self.subscription("s3", at: 300) })
        state.apply(Self.event(.fulfillment, "f2") { $0.fulfillmentSubscription = Self.subscription("f2", at: 200) })
        state.apply(Self.event(.fulfillment, "f4") { $0.fulfillmentSubscription = Self.subscription("f4", at: 400) })
        XCTAssertEqual(state.inbox.subscriptions.map(\.id), ["s3", "s2", "s1"])
        XCTAssertEqual(state.inbox.fulfillmentSubscriptions.map(\.id), ["f1", "f2", "f3", "f4"])
    }

    func testMessagesAreCapped() {
        var snapshot = Rellm_Inbox()
        snapshot.messages = (0..<InboxState.maxMessages).map { Self.message("m\($0)", at: TimeInterval(10_000 - $0)) }
        var state = InboxState(snapshot)
        state.apply(Self.event(.message, "new") { $0.message = Self.message("new", at: 20_000) })
        XCTAssertEqual(state.inbox.messages.count, InboxState.maxMessages)
        XCTAssertEqual(state.inbox.messages.first?.id, "new")
        XCTAssertFalse(state.inbox.messages.contains { $0.id == "m\(InboxState.maxMessages - 1)" })
    }

    // MARK: Reconnecting

    func testReconnectRules() {
        typealias Policy = InboxStreamPolicy
        XCTAssertEqual((1...7).map { Policy.backoff(failures: $0) }, [1, 2, 4, 8, 16, 30, 30])
        XCTAssertEqual(Policy.next(after: InboxStreamEnd(delivered: true, error: nil), failures: 0), .reconnect)
        XCTAssertEqual(Policy.next(after: InboxStreamEnd(delivered: true, error: URLError(.networkConnectionLost)), failures: 0), .reconnect)
        XCTAssertEqual(Policy.next(after: InboxStreamEnd(delivered: false, error: URLError(.timedOut)), failures: 3), .wait(4))
        XCTAssertEqual(Policy.next(after: InboxStreamEnd(delivered: false, error: RPCError(code: 8, message: "too_many_streams")), failures: 1), .wait(60))
        XCTAssertEqual(Policy.next(after: InboxStreamEnd(delivered: false, error: RPCError(code: 12, message: nil)), failures: 1), .unsupported)
        XCTAssertEqual(Policy.next(after: InboxStreamEnd(delivered: false, error: RellmClientError.httpStatus(404)), failures: 1), .unsupported)
        XCTAssertEqual(Policy.next(after: InboxStreamEnd(delivered: false, error: RellmClientError.httpStatus(502)), failures: 1), .wait(1))
        XCTAssertEqual(Policy.next(after: InboxStreamEnd(delivered: false, error: AccountError.sessionEnded), failures: 1), .sessionEnded)
        XCTAssertEqual(Policy.next(after: InboxStreamEnd(delivered: true, error: RPCError.notAuthorized), failures: 0), .sessionEnded)
    }

    // MARK: A connection

    /// A server that answers `StreamInbox` with the given frames (the body arrives whole: the fake can't stream, which is the same
    /// to the reader) and records the requests.
    private final class StreamingServer: HTTPTransport, @unchecked Sendable {
        let lock = NSLock()
        var requests: [(path: String, body: [UInt8], authorization: String?)] = []
        let frames: [Rellm_InboxFrame]
        let status: Int

        init(frames: [Rellm_InboxFrame], status: Int = 0) {
            self.frames = frames
            self.status = status
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = request.url!
            lock.withLock {
                requests.append((url.path, request.httpBody.map { [UInt8]($0.dropFirst(5)) } ?? [], request.value(forHTTPHeaderField: "Authorization")))
            }
            var body: [UInt8] = []
            switch url.path {
            case "/rellm.Rellm/StreamInbox":
                for frame in frames { body += try InboxStreamTests.frame(frame.serializedBytes()) }
            case "/rellm.Rellm/GetServiceVersion":
                body += InboxStreamTests.frame([])
            case "/rellm.Rellm/AccessToken":
                var response = Rellm_AccessTokenResponse()
                response.accessToken.token = "fresh"
                response.accessToken.expiresAt = Google_Protobuf_Timestamp(date: Date().addingTimeInterval(900))
                body += try InboxStreamTests.frame(response.serializedBytes())
            default:
                return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: [:])!)
            }
            body += InboxStreamTests.frame(Array("grpc-status: \(status)\r\n".utf8), trailer: true)
            return (Data(body), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [:])!)
        }
    }

    private final class Frames: @unchecked Sendable {
        let lock = NSLock()
        var received: [Rellm_InboxFrame] = []
        func add(_ frame: Rellm_InboxFrame) { lock.withLock { received.append(frame) } }
        var all: [Rellm_InboxFrame] { lock.withLock { received } }
    }

    private func signedIn(_ server: StreamingServer) async throws -> (AccountService, String) {
        let accounts = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: server), deviceName: nil)
        var account = RellmAccount(host: "rellm.example", userId: "u1", username: "jon", displayName: nil, avatarMediaId: nil, refreshToken: "r")
        account.accessToken = "token-1"
        account.accessTokenExpiresAt = Date().addingTimeInterval(600)
        let added = account
        await accounts.update { $0.rellm = [added] }
        return (accounts, account.id)
    }

    func testAConnectionDeliversEachFrameAndResumesFromTheCursor() async throws {
        var snapshotFrame = Rellm_InboxFrame()
        snapshotFrame.cursor = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 1000))
        snapshotFrame.snapshot.messages = [Self.message("a", at: 100)]
        var heartbeat = Rellm_InboxFrame()
        heartbeat.cursor = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 1025))
        let server = StreamingServer(frames: [snapshotFrame, heartbeat])
        let (accounts, accountId) = try await signedIn(server)
        let connection = InboxStreamConnection(
            accounts: accounts, rpc: RellmRPC(transport: server), accountId: accountId, endpoint: ServerEndpoint("rellm.example")!)
        let frames = Frames()
        let resumeFrom = Date(timeIntervalSince1970: 900)
        let end = await connection.run(resumeFrom: resumeFrom) { frames.add($0) }

        XCTAssertTrue(end.delivered)
        XCTAssertNil(end.error)
        XCTAssertEqual(frames.all, [snapshotFrame, heartbeat])
        let stream = server.lock.withLock { server.requests.filter { $0.path == "/rellm.Rellm/StreamInbox" } }
        XCTAssertEqual(stream.count, 1)
        XCTAssertEqual(stream.first?.authorization, "token-1")
        let request = try Rellm_StreamInboxRequest(serializedBytes: stream.first?.body ?? [])
        XCTAssertEqual(request.resumeFrom.date, resumeFrom)
    }

    func testASlowConsumerGetsEveryFrameInOrderWithNothingQueuedAhead() async throws {
        // Far more frames than any queue could hold, applied slowly: the stream is pull-based, so none is lost, none is skipped
        // and the connection is read no faster than the consumer takes frames.
        let count = 600
        let frames: [Rellm_InboxFrame] = (0..<count).map { index in
            var frame = Rellm_InboxFrame()
            frame.cursor = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 1000 + Double(index)))
            return frame
        }
        let server = StreamingServer(frames: frames)
        let (accounts, accountId) = try await signedIn(server)
        let connection = InboxStreamConnection(
            accounts: accounts, rpc: RellmRPC(transport: server), accountId: accountId, endpoint: ServerEndpoint("rellm.example")!)
        let received = Frames()
        let end = await connection.run(resumeFrom: nil) { frame in
            received.add(frame)
            if received.all.count % 100 == 0 { try? await Task.sleep(for: .milliseconds(1)) }
        }
        XCTAssertNil(end.error)
        XCTAssertEqual(received.all, frames)
    }

    func testAStreamOnAPrivateAddressEndsWhenItsApprovalIsWithdrawn() async throws {
        var frames: [Rellm_InboxFrame] = []
        for index in 0..<3 {
            var frame = Rellm_InboxFrame()
            frame.cursor = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 1000 + Double(index)))
            frames.append(frame)
        }
        let server = StreamingServer(frames: frames)
        let trust = DestinationTrust(["192.168.1.5"])
        let rpc = RellmRPC(transport: server, trust: trust)
        let stream: AsyncThrowingStream<Rellm_InboxFrame, Error> = try await rpc.serverStream(
            "StreamInbox", Rellm_StreamInboxRequest(), on: ServerEndpoint("192.168.1.5")!, accessToken: "token-1")
        var iterator = stream.makeAsyncIterator()
        let first = try await iterator.next()
        XCTAssertEqual(first, frames[0])
        trust.set([])  // the reader switches that server off
        do {
            _ = try await iterator.next()
            XCTFail("the stream kept delivering on an approval that was withdrawn")
        } catch {
            XCTAssertEqual(error as? RellmClientError, .destinationRefused)
        }
    }

    func testARevokedApprovalEndsAReadThatIsWaitingOnTheConnection() async throws {
        // The connection is quiet (no frame is ever supplied): the watcher, not a frame arriving, ends the read.
        final class Quiet: HTTPTransport, @unchecked Sendable {
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                // (The port probe: an empty unary answer.)
                let body = InboxStreamTests.frame([]) + InboxStreamTests.frame(Array("grpc-status: 0\r\n".utf8), trailer: true)
                return (Data(body), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!)
            }
            func stream(_ request: URLRequest, privateApproved: Bool) async throws -> (HTTPURLResponse, AsyncThrowingStream<[UInt8], Error>) {
                (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!,
                 AsyncThrowingStream<[UInt8], Error> { _ in })  // never yields, never finishes
            }
        }
        let trust = DestinationTrust(["192.168.1.5"])
        let rpc = RellmRPC(transport: Quiet(), trust: trust)
        let stream: AsyncThrowingStream<Rellm_InboxFrame, Error> = try await rpc.serverStream(
            "StreamInbox", Rellm_StreamInboxRequest(), on: ServerEndpoint("192.168.1.5")!, accessToken: "token-1")
        Task { try? await Task.sleep(for: .milliseconds(300)); trust.set([]) }
        var iterator = stream.makeAsyncIterator()
        do {
            _ = try await iterator.next()
            XCTFail("a quiet stream outlived its withdrawn approval")
        } catch {
            XCTAssertEqual(error as? RellmClientError, .destinationRefused)
        }
    }

    func testFramesAreReadFromTheConnectionOnlyWhenAskedFor() async throws {
        // The chunker pulls bytes only as far as the frame being asked for (a read-ahead is what would pile up in memory).
        final class Counter: @unchecked Sendable { var pulled = 0 }
        let counter = Counter()
        let body = Self.frame([1, 2, 3]) + Self.frame([4, 5]) + Self.frame([6])
        let source = AsyncThrowingStream<UInt8, Error> { continuation in
            for byte in body { continuation.yield(byte) }
            continuation.finish()
        }
        let counted = source.map { (byte: UInt8) -> UInt8 in counter.pulled += 1; return byte }
        let chunks = GrpcWeb.FrameChunks(counted)
        let first = try await chunks.next()
        XCTAssertEqual(first, Self.frame([1, 2, 3]))
        XCTAssertEqual(counter.pulled, 8)
        let second = try await chunks.next()
        XCTAssertEqual(second, Self.frame([4, 5]))
        XCTAssertEqual(counter.pulled, 15)
        _ = try await chunks.next()
        let end = try await chunks.next()
        XCTAssertNil(end)
    }

    /// A transport whose body is handed over one frame per pull, counting the pulls: what a read-ahead in the stream plumbing would
    /// show up as (the default fake yields the whole body at once, so it can't).
    private final class Pulled: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var chunks: [[UInt8]]
        private var pulled = 0
        var pulls: Int { lock.withLock { pulled } }

        init(chunks: [[UInt8]]) { self.chunks = chunks }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            // (The port probe: an empty unary answer.)
            let body = InboxStreamTests.frame([]) + InboxStreamTests.frame(Array("grpc-status: 0\r\n".utf8), trailer: true)
            return (Data(body), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!)
        }

        func stream(_ request: URLRequest, privateApproved: Bool) async throws -> (HTTPURLResponse, AsyncThrowingStream<[UInt8], Error>) {
            (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!,
             AsyncThrowingStream<[UInt8], Error>(unfolding: { [self] in
                 lock.withLock { () -> [UInt8]? in
                     pulled += 1
                     return chunks.isEmpty ? nil : chunks.removeFirst()
                 }
             }))
        }
    }

    func testTheConnectionIsReadNoFasterThanTheConsumerTakesFrames() async throws {
        // Both kinds of stream -- an ordinary one and one approved for a private address (which races each read against a watcher):
        // nothing is pulled from the connection before a frame is asked for, and then one frame's worth per frame asked for.
        for host in ["rellm.example", "192.168.1.5"] {
            let frames: [Rellm_InboxFrame] = (0..<10).map { index in
                var frame = Rellm_InboxFrame()
                frame.cursor = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 1000 + Double(index)))
                return frame
            }
            let transport = Pulled(chunks: try frames.map { Self.frame(try $0.serializedBytes()) })
            let rpc = RellmRPC(transport: transport, trust: DestinationTrust(["192.168.1.5"]))
            let stream: AsyncThrowingStream<Rellm_InboxFrame, Error> = try await rpc.serverStream(
                "StreamInbox", Rellm_StreamInboxRequest(), on: ServerEndpoint(host)!, accessToken: "token-1")
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(transport.pulls, 0, "\(host): the connection was read before anything asked for a frame")
            var iterator = stream.makeAsyncIterator()
            let first = try await iterator.next()
            XCTAssertEqual(first, frames[0])
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(transport.pulls, 1, "\(host): the connection was read ahead of the consumer")
            let second = try await iterator.next()
            let third = try await iterator.next()
            XCTAssertEqual([second, third], [frames[1], frames[2]])
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(transport.pulls, 3, "\(host): more of the connection was read than the consumer took")
        }
    }

    func testAFrameLongerThanTheLimitIsRefusedBeforeItsBytesAreCollected() async throws {
        let tooLong = UInt32(GrpcWeb.FrameReader.maxFrame + 1)
        let header: [UInt8] = [0, UInt8(tooLong >> 24 & 0xFF), UInt8(tooLong >> 16 & 0xFF), UInt8(tooLong >> 8 & 0xFF), UInt8(tooLong & 0xFF)]
        let source = AsyncThrowingStream<UInt8, Error> { continuation in
            for byte in header { continuation.yield(byte) }
            continuation.finish()
        }
        let chunks = GrpcWeb.FrameChunks(source)
        do {
            _ = try await chunks.next()
            XCTFail("expected the oversized frame to be refused")
        } catch {
            XCTAssertEqual(error as? WireError, .truncated)
        }
    }

    func testAnOlderServerIsUnsupported() async throws {
        let server = StreamingServer(frames: [], status: 12)
        let (accounts, accountId) = try await signedIn(server)
        let connection = InboxStreamConnection(
            accounts: accounts, rpc: RellmRPC(transport: server), accountId: accountId, endpoint: ServerEndpoint("rellm.example")!)
        let end = await connection.run(resumeFrom: nil) { _ in }
        XCTAssertFalse(end.delivered)
        XCTAssertEqual(InboxStreamPolicy.next(after: end, failures: 1), .unsupported)
    }
}
