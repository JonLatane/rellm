import XCTest

@testable import RellmCore

/// The same cases as the web app's `ServerStatusTabTests` and Android's `ServerFailuresTests`.
final class ServerFailuresTests: XCTestCase {
    private static func failure(_ source: Rellm_ServerFailureSource, _ component: String) -> Rellm_ServerFailure {
        var failure = Rellm_ServerFailure()
        failure.source = source
        failure.component = component
        return failure
    }

    func testAFailureIsTitledByWhereItCameFrom() {
        let titles = [
            Self.failure(.serverFailureRpc, "GetPosts"), Self.failure(.serverFailureWeb, "GET /posts"),
            Self.failure(.serverFailureBackgroundJob, "sync_sources"), Self.failure(.serverFailureServerTask, ""), Self.failure(.unknown, ""),
        ].map { ServerFailureItem($0).title }
        XCTAssertEqual(titles, ["API: GetPosts", "Website: GET /posts", "Background Job: sync_sources", "Server Task", "Server"])
    }

    func testPanicsAreToldFromErrorsAndCounted() {
        var failure = Self.failure(.serverFailureRpc, "")
        failure.kind = .serverFailurePanic
        failure.occurrences = 1
        XCTAssertEqual([ServerFailureItem(failure).kindLabel, ServerFailureItem(failure).occurrencesLabel], ["Panic", "Once"])
        failure.kind = .serverFailureError
        failure.occurrences = 2
        XCTAssertEqual([ServerFailureItem(failure).kindLabel, ServerFailureItem(failure).occurrencesLabel], ["Error", "2 times"])
    }

    func testTheListIsReadAsTheAdmin() async throws {
        let fake = FakeRellm()
        fake.on("GetServerFailures") { (_: FakeRellm.Call) -> Rellm_GetServerFailuresResponse in
            var response = Rellm_GetServerFailuresResponse()
            response.failures = [Self.failure(.serverFailureWeb, "GET /")]
            response.hasMore_p = true
            return response
        }
        let accounts = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: fake), deviceName: nil)
        var admin = RellmAccount(host: "rellm.example", userId: "a1", username: "admin", displayName: nil, avatarMediaId: nil, refreshToken: "r")
        admin.accessToken = "admin-token"
        admin.accessTokenExpiresAt = Date().addingTimeInterval(600)
        let added = admin
        await accounts.update { $0.rellm = [added] }
        let data = RellmDataSource(endpoint: ServerEndpoint("rellm.example")!, rpc: RellmRPC(transport: fake), accounts: accounts, accountId: admin.id)

        let listing = try await data.serverFailures()
        XCTAssertEqual(listing.failures.map(\.title), ["Website: GET /"])
        XCTAssertTrue(listing.hasMore)
        XCTAssertEqual(fake.calls("GetServerFailures").map(\.authorization), ["admin-token"])
    }
}
