import SwiftProtobuf
import XCTest

@testable import RellmCore

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A scripted Rellm server: answers `/rellm.Rellm/<Method>` calls from per-method closures and records them.
final class FakeRellm: HTTPTransport, @unchecked Sendable {
    struct Call { var method: String; var body: [UInt8]; var authorization: String?; var host: String? = nil }

    private let lock = NSLock()
    private var calls: [Call] = []
    private var handlers: [String: @Sendable (Call) throws -> Result<[UInt8], RPCError>] = [:]

    func on(_ method: String, _ handler: @escaping @Sendable (Call) throws -> Result<[UInt8], RPCError>) {
        lock.withLock { handlers[method] = handler }
    }

    func on<M: SwiftProtobuf.Message>(_ method: String, reply: @escaping @Sendable (Call) -> M) {
        on(method) { call in
            let bytes: [UInt8] = try reply(call).serializedBytes()
            return .success(bytes)
        }
    }

    func calls(_ method: String) -> [Call] { lock.withLock { calls.filter { $0.method == method } } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        func respond(_ data: Data, _ status: Int, _ headers: [String: String] = [:]) -> (Data, HTTPURLResponse) {
            (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!)
        }
        guard url.path.hasPrefix("/rellm.Rellm/") else { return respond(Data(), 404) }
        let method = String(url.path.dropFirst("/rellm.Rellm/".count))
        // Strip the 5-byte gRPC-Web frame header.
        let body = request.httpBody.map { [UInt8]($0.dropFirst(5)) } ?? []
        let call = Call(method: method, body: body, authorization: request.value(forHTTPHeaderField: "Authorization"), host: url.host)
        let handler = lock.withLock { () -> (@Sendable (Call) throws -> Result<[UInt8], RPCError>)? in
            calls.append(call)
            return handlers[method]
        }
        guard let handler else { return respond(Data(), 200, ["grpc-status": "12"]) }
        switch try handler(call) {
        case .success(let message):
            var out = [UInt8](GrpcWeb.requestBody(message: message))
            let trailers = Array("grpc-status: 0\r\n".utf8)
            out += [0x80, 0, 0, 0, UInt8(trailers.count)] + trailers
            return respond(Data(out), 200)
        case .failure(let error):
            return respond(Data(), 200, ["grpc-status": String(error.code), "grpc-message": error.message ?? ""])
        }
    }
}

extension RPCError {
    static let invalidToken = RPCError(code: 16, message: "invalid_auth_token")
    static let notAuthorized = RPCError(code: 16, message: "not_authorized")
}

final class AccountServiceTests: XCTestCase {
    private static func timestamp(_ date: Date) -> SwiftProtobuf.Google_Protobuf_Timestamp {
        SwiftProtobuf.Google_Protobuf_Timestamp(date: date)
    }

    private static func tokenResponse(access: String, expires: Date, refresh: String = "refresh-1", user: String = "u1")
        -> Rellm_RefreshTokenResponse
    {
        var response = Rellm_RefreshTokenResponse()
        response.refreshToken.token = refresh
        response.accessToken.token = access
        response.accessToken.expiresAt = timestamp(expires)
        response.user.id = user
        response.user.username = "jon"
        response.user.realName = "Jon L"
        return response
    }

    private func service(
        _ fake: FakeRellm, store: InMemorySecretStore = InMemorySecretStore(), now: @escaping @Sendable () -> Date = { Date() }
    ) -> AccountService {
        AccountService(store: store, rpc: RellmRPC(transport: fake), deviceName: "Test Phone", now: now)
    }

    private struct BrokenStore: SecretStore {
        func read() throws -> Data? { throw CocoaError(.fileReadNoPermission) }
        func write(_ data: Data?) throws { throw CocoaError(.fileWriteNoPermission) }
    }

    private final class Spy: SecretStore, @unchecked Sendable {
        var writes = 0
        var failReads = true
        func read() throws -> Data? { if failReads { throw CocoaError(.fileReadNoPermission) }; return nil }
        func write(_ data: Data?) throws { writes += 1 }
    }

    func testSigningInToARecommendedButSwitchedOffServerSwitchesItOn() async throws {
        let fake = FakeRellm()
        fake.on("Login") { _ in Self.tokenResponse(access: "a1", expires: Date().addingTimeInterval(600)) }
        let accounts = service(fake)
        await accounts.update { $0.apply(FederationDefaults(servers: [.init(host: "rellm.org", configured: true)]), main: "main.example") }
        var book = await accounts.book
        XCTAssertTrue(book.isPaused(FeedSource(kind: .rellm, host: "rellm.org")), "configured only: added, not shown")
        _ = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
        book = await accounts.book
        XCTAssertFalse(book.isPaused(FeedSource(kind: .rellm, host: "rellm.org")), "a new account is on, and so is its server")
    }

    func testUnreadableStorageIsReportedAndNeverOverwritten() async {
        let spy = Spy()
        let accounts = AccountService(store: spy, rpc: RellmRPC(transport: FakeRellm()), deviceName: "Test Phone")
        await accounts.load()
        let problem = await accounts.storageProblem
        XCTAssertTrue(problem, "a store that can't be read is something the person should hear about")
        await accounts.addServer("other.example")
        XCTAssertEqual(spy.writes, 0, "what is stored may be readable again, so nothing is written over it")
    }

    func testStorageThatCannotBeWrittenIsReported() async {
        let accounts = AccountService(store: BrokenStore(), rpc: RellmRPC(transport: FakeRellm()), deviceName: "Test Phone")
        await accounts.addServer("other.example")
        let problem = await accounts.storageProblem
        XCTAssertTrue(problem)
    }

    func testFeedContextTracksWhoIsInUseButNotTokens() {
        var book = AccountBook()
        book.rellm = [RellmAccount(host: "a.example", userId: "1", username: "u", refreshToken: "r1", accessToken: "x")]
        let before = book.feedContext
        book.rellm[0].refreshToken = "r2"
        book.rellm[0].accessToken = "y"
        XCTAssertEqual(book.feedContext, before, "a token refresh is not a reason to reload feeds")
        book.rellm[0].enabled = false
        XCTAssertNotEqual(book.feedContext, before)
        book.rellm[0].enabled = true
        book.rellm[0].needsPassword = true
        XCTAssertNotEqual(book.feedContext, before)
        book.extraServers = ["b.example"]
        XCTAssertTrue(book.feedContext.contains("server:b.example"))
    }

    func testSignInStoresTheAccountAndSendsCredentialsAndDeviceName() async throws {
        let fake = FakeRellm()
        let expiry = Date().addingTimeInterval(900)
        fake.on("Login") { _ in Self.tokenResponse(access: "access-1", expires: expiry) }
        let store = InMemorySecretStore()
        let accounts = service(fake, store: store)

        let account = try await accounts.signIn(host: "rellm.org", username: "jon", password: "hunter2")

        XCTAssertEqual(account.id, "rellm:rellm.org:u1")
        XCTAssertEqual(account.shownName, "Jon L")
        XCTAssertEqual(account.accessToken, "access-1")
        let request = try Rellm_LoginRequest(serializedBytes: fake.calls("Login")[0].body)
        XCTAssertEqual(request.usernamePassword.username, "jon")
        XCTAssertEqual(request.usernamePassword.password, "hunter2")
        XCTAssertEqual(request.usernamePassword.deviceName, "Test Phone")
        XCTAssertNil(fake.calls("Login")[0].authorization)

        // Persisted: a fresh service reading the same store has the account.
        let reloaded = service(FakeRellm(), store: store)
        await reloaded.load()
        let book = await reloaded.book
        XCTAssertEqual(book.rellm.map(\.id), ["rellm:rellm.org:u1"])
        XCTAssertEqual(book.rellm[0].refreshToken, "refresh-1")
    }

    func testSigningInAgainReplacesTokensAndSwitchesTheAccountOn() async throws {
        let fake = FakeRellm()
        let counter = Counter()
        fake.on("Login") { _ in
            let n = counter.next() + 1
            return Self.tokenResponse(access: "access-\(n)", expires: Date().addingTimeInterval(900), refresh: "refresh-\(n)")
        }
        let accounts = service(fake)
        let first = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
        await accounts.setEnabled(false, accountId: first.id)
        _ = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
        let book = await accounts.book
        XCTAssertEqual(book.rellm.count, 1)
        XCTAssertEqual(book.rellm[0].refreshToken, "refresh-2")
        XCTAssertTrue(book.rellm[0].enabled)
    }

    func testTwoPhaseLoginChallengeIsNotAnAccount() async throws {
        let fake = FakeRellm()
        fake.on("Login") { _ in
            var response = Rellm_RefreshTokenResponse()
            response.verificationChallenge = Rellm_VerificationChallenge()
            return response
        }
        let accounts = service(fake)
        do {
            _ = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AccountError, .verificationRequired)
        }
        let isEmpty = await accounts.book.isEmpty
        XCTAssertTrue(isEmpty)
    }

    func testBadPasswordSurfacesTheServersStatusAndStoresNothing() async throws {
        let fake = FakeRellm()
        fake.on("Login") { _ in .failure(RPCError(code: 16, message: "invalid_username_or_password")) }
        let accounts = service(fake)
        do {
            _ = try await accounts.signIn(host: "rellm.org", username: "jon", password: "nope")
            XCTFail("expected an error")
        } catch let error as RPCError {
            XCTAssertEqual(error.message, "invalid_username_or_password")
        }
        let isEmpty = await accounts.book.isEmpty
        XCTAssertTrue(isEmpty)
    }

    func testAccessTokenIsReusedUntilNearExpiryThenRefreshed() async throws {
        let fake = FakeRellm()
        let clock = Clock(Date(timeIntervalSince1970: 1_000_000))
        fake.on("Login") { _ in Self.tokenResponse(access: "access-1", expires: clock.date.addingTimeInterval(900)) }
        fake.on("AccessToken") { _ in
            var response = Rellm_AccessTokenResponse()
            response.accessToken.token = "access-2"
            response.accessToken.expiresAt = Self.timestamp(clock.date.addingTimeInterval(900))
            return response
        }
        let accounts = service(fake, now: { clock.date })
        let account = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")

        var token = try await accounts.accessToken(for: account.id)
        XCTAssertEqual(token, "access-1")
        clock.advance(by: 800)  // 100 s left: still outside the 60 s margin
        token = try await accounts.accessToken(for: account.id)
        XCTAssertEqual(token, "access-1")
        XCTAssertEqual(fake.calls("AccessToken").count, 0)

        clock.advance(by: 50)  // 50 s left: refresh
        token = try await accounts.accessToken(for: account.id)
        XCTAssertEqual(token, "access-2")
        XCTAssertEqual(fake.calls("AccessToken").count, 1)
        let request = try Rellm_AccessTokenRequest(serializedBytes: fake.calls("AccessToken")[0].body)
        XCTAssertEqual(request.refreshToken, "refresh-1")
        XCTAssertEqual(request.deviceName, "Test Phone")
    }

    func testRenewedRefreshTokenIsStoredAndAbsentOneKeepsTheOld() async throws {
        let fake = FakeRellm()
        let clock = Clock(Date(timeIntervalSince1970: 1_000_000))
        fake.on("Login") { _ in Self.tokenResponse(access: "a1", expires: clock.date.addingTimeInterval(10)) }
        let renew = Counter()
        fake.on("AccessToken") { _ in
            var response = Rellm_AccessTokenResponse()
            response.accessToken.token = "a\(renew.next() + 1)"
            response.accessToken.expiresAt = Self.timestamp(clock.date.addingTimeInterval(10))
            if renew.value == 1 { response.refreshToken.token = "refresh-renewed" }
            return response
        }
        let accounts = service(fake, now: { clock.date })
        let account = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")

        _ = try await accounts.accessToken(for: account.id)
        var book = await accounts.book
        XCTAssertEqual(book.rellm[0].refreshToken, "refresh-renewed")
        _ = try await accounts.accessToken(for: account.id)
        book = await accounts.book
        XCTAssertEqual(book.rellm[0].refreshToken, "refresh-renewed", "a response without a refresh token changes nothing")
        let second = try Rellm_AccessTokenRequest(serializedBytes: fake.calls("AccessToken")[1].body)
        XCTAssertEqual(second.refreshToken, "refresh-renewed")
    }

    func testSessionEndedMarksNeedsPasswordButKeepsTheAccount() async throws {
        let fake = FakeRellm()
        let clock = Clock(Date(timeIntervalSince1970: 1_000_000))
        fake.on("Login") { _ in Self.tokenResponse(access: "a1", expires: clock.date.addingTimeInterval(10)) }
        fake.on("AccessToken") { _ in .failure(.notAuthorized) }
        let accounts = service(fake, now: { clock.date })
        let account = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
        do {
            _ = try await accounts.accessToken(for: account.id)
            XCTFail("expected sessionEnded")
        } catch {
            XCTAssertEqual(error as? AccountError, .sessionEnded)
        }
        let book = await accounts.book
        XCTAssertEqual(book.rellm.count, 1)
        XCTAssertTrue(book.rellm[0].needsPassword)
        XCTAssertNil(book.rellm[0].accessToken)
        XCTAssertNil(book.activeRellmAccount(on: "rellm.org"), "an account that needs its password is not active")
        // And the next call fails at once, without asking the server again.
        do {
            _ = try await accounts.accessToken(for: account.id)
            XCTFail("expected sessionEnded")
        } catch {
            XCTAssertEqual(error as? AccountError, .sessionEnded)
        }
        XCTAssertEqual(fake.calls("AccessToken").count, 1)
    }

    func testOtherAccessTokenFailuresNeverEndTheSession() async throws {
        let fake = FakeRellm()
        let clock = Clock(Date(timeIntervalSince1970: 1_000_000))
        fake.on("Login") { _ in Self.tokenResponse(access: "a1", expires: clock.date.addingTimeInterval(10)) }
        fake.on("AccessToken") { _ in .failure(RPCError(code: 14, message: "unavailable")) }
        let accounts = service(fake, now: { clock.date })
        let account = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
        do {
            _ = try await accounts.accessToken(for: account.id)
            XCTFail("expected an error")
        } catch let error as RPCError {
            XCTAssertEqual(error.code, 14)
        }
        let book = await accounts.book
        XCTAssertFalse(book.rellm[0].needsPassword, "an outage must never ask for a password")
        XCTAssertEqual(book.rellm[0].refreshToken, "refresh-1")
    }

    func testConcurrentRefreshesShareOneRequest() async throws {
        let fake = FakeRellm()
        let clock = Clock(Date(timeIntervalSince1970: 1_000_000))
        fake.on("Login") { _ in Self.tokenResponse(access: "a1", expires: clock.date.addingTimeInterval(10)) }
        fake.on("AccessToken") { _ in
            var response = Rellm_AccessTokenResponse()
            response.accessToken.token = "a2"
            response.accessToken.expiresAt = Self.timestamp(clock.date.addingTimeInterval(900))
            return response
        }
        let accounts = service(fake, now: { clock.date })
        let account = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<5 { group.addTask { try await accounts.accessToken(for: account.id) } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        XCTAssertEqual(Set(tokens), ["a2"])
        // Calls that arrive after the first finishes see a fresh token, so at most a couple of requests, never five.
        XCTAssertLessThanOrEqual(fake.calls("AccessToken").count, 2)
    }

    func testPerformRetriesOnceWithAFreshTokenAfterInvalidAuthToken() async throws {
        let fake = FakeRellm()
        let clock = Clock(Date(timeIntervalSince1970: 1_000_000))
        fake.on("Login") { _ in Self.tokenResponse(access: "stale", expires: clock.date.addingTimeInterval(900)) }
        fake.on("AccessToken") { _ in
            var response = Rellm_AccessTokenResponse()
            response.accessToken.token = "fresh"
            response.accessToken.expiresAt = Self.timestamp(clock.date.addingTimeInterval(900))
            return response
        }
        let accounts = service(fake, now: { clock.date })
        let account = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
        let used = Used()
        let result: String = try await accounts.perform(as: account.id) { token in
            used.add(token)
            if token == "stale" { throw RPCError.invalidToken }
            return "ok"
        }
        XCTAssertEqual(result, "ok")
        XCTAssertEqual(used.values, ["stale", "fresh"])
    }

    func testPerformGivesUpAfterOneRetry() async throws {
        let fake = FakeRellm()
        fake.on("Login") { _ in Self.tokenResponse(access: "a", expires: Date().addingTimeInterval(900)) }
        fake.on("AccessToken") { _ in
            var response = Rellm_AccessTokenResponse()
            response.accessToken.token = "b"
            response.accessToken.expiresAt = Self.timestamp(Date().addingTimeInterval(900))
            return response
        }
        let accounts = service(fake)
        let account = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
        let used = Used()
        do {
            let _: String = try await accounts.perform(as: account.id) { token in
                used.add(token)
                throw RPCError.invalidToken
            }
            XCTFail("expected an error")
        } catch let error as RPCError {
            XCTAssertTrue(error.isInvalidAuthToken)
        }
        XCTAssertEqual(used.values.count, 2)
    }

    func testSignOutDeletesTheSessionOnTheServerAndForgetsTheAccountEvenIfThatFails() async throws {
        let fake = FakeRellm()
        fake.on("Login") { _ in Self.tokenResponse(access: "a", expires: Date().addingTimeInterval(900)) }
        fake.on("DeleteRefreshTokens") { _ in .failure(RPCError(code: 14, message: "down")) }
        let accounts = service(fake)
        let account = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
        await accounts.signOut(accountId: account.id)
        XCTAssertEqual(fake.calls("DeleteRefreshTokens").count, 1)
        XCTAssertEqual(fake.calls("DeleteRefreshTokens")[0].authorization, "a")
        let isEmpty = await accounts.book.isEmpty
        XCTAssertTrue(isEmpty)
    }

    func testADeletedAccountIsForgottenWithNothingSent() async throws {
        let fake = FakeRellm()
        fake.on("Login") { _ in Self.tokenResponse(access: "a", expires: Date().addingTimeInterval(900)) }
        let accounts = service(fake)
        let account = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
        await accounts.forgetDeleted(accountId: account.id)
        XCTAssertEqual(fake.calls("DeleteRefreshTokens").count, 0)
        let isEmpty = await accounts.book.isEmpty
        XCTAssertTrue(isEmpty)
    }

    func testSignOutOfAnEndedSessionJustForgetsIt() async throws {
        let fake = FakeRellm()
        fake.on("Login") { _ in Self.tokenResponse(access: "a", expires: Date().addingTimeInterval(1)) }
        fake.on("AccessToken") { _ in .failure(.notAuthorized) }
        let accounts = service(fake)
        let account = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
        _ = try? await accounts.accessToken(for: account.id)
        await accounts.signOut(accountId: account.id)
        XCTAssertEqual(fake.calls("DeleteRefreshTokens").count, 0)
        let isEmpty = await accounts.book.isEmpty
        XCTAssertTrue(isEmpty)
    }

    func testDamagedStoreLoadsAsEmpty() async {
        let accounts = service(FakeRellm(), store: InMemorySecretStore(Data("not json".utf8)))
        await accounts.load()
        let isEmpty = await accounts.book.isEmpty
        XCTAssertTrue(isEmpty)
    }

    func testServersAreDeduplicatedAndNormalized() async {
        let accounts = service(FakeRellm())
        await accounts.addServer("https://Other.Example/path")
        await accounts.addServer("other.example")
        await accounts.addServer("not a host")
        let book = await accounts.book
        XCTAssertEqual(book.extraServers, ["other.example"])
        XCTAssertEqual(book.rellmServers(main: "rellm.org"), ["rellm.org", "other.example"])
        XCTAssertEqual(book.rellmServers(main: "other.example"), ["other.example"])
    }
}

// MARK: Test helpers

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    /// Returns the count *before* incrementing.
    func next() -> Int { lock.withLock { defer { count += 1 }; return count } }
}

final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ date: Date) { current = date }
    var date: Date { lock.withLock { current } }
    func advance(by seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

final class Used: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String] = []
    var values: [String] { lock.withLock { all } }
    func add(_ value: String) { lock.withLock { all.append(value) } }
}
