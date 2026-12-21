import XCTest

@testable import RellmCore

final class DemoAccountsTests: XCTestCase {
    func testTheDemoBookHasEachKindOfAccountAndNoRealCredentials() {
        let book = DemoAccounts.book(mainHost: "rellm.org")
        XCTAssertEqual(book.rellm.count, 2)
        XCTAssertEqual(book.rellm.first?.host, "rellm.org")
        XCTAssertEqual(book.mastodon.count, 1)
        XCTAssertEqual(book.bluesky.count, 1)
        XCTAssertEqual(book.extraServers.count, 2)
        XCTAssertFalse(book.extraServers.contains("rellm.org"), "the app's own server is never an extra one")
        XCTAssertTrue(book.rellm.allSatisfy { $0.refreshToken == DemoAccounts.placeholder && $0.accessToken == nil })
        XCTAssertTrue(book.rellm.allSatisfy { $0.enabled && !$0.needsPassword })
        XCTAssertTrue(book.mastodon.allSatisfy { $0.accessToken == DemoAccounts.placeholder })
        XCTAssertTrue(book.bluesky.allSatisfy { $0.accessJwt == DemoAccounts.placeholder })
    }

    func testAnyBrandsServerGetsTwoOthers() {
        for host in DemoAccounts.otherServers {
            let book = DemoAccounts.book(mainHost: host)
            XCTAssertEqual(book.extraServers.count, 2, host)
            XCTAssertFalse(book.extraServers.contains(host), host)
            XCTAssertEqual(Set(book.rellm.map(\.host)).count, 2, host)
        }
    }

    func testTheStoreHoldsTheBookAndLoadsAsOne() async throws {
        let store = DemoAccounts.store(mainHost: "bullcity.social")
        let service = AccountService(store: store, demo: true)
        await service.load()
        let book = await service.book
        XCTAssertEqual(book, DemoAccounts.book(mainHost: "bullcity.social"))
    }

    /// Demo accounts never reach a server and never read as signed out (the panel would then ask for passwords).
    func testDemoAccountsAreNeverUsedNorEnded() async throws {
        let fake = FakeRellm()
        let service = AccountService(store: DemoAccounts.store(mainHost: "rellm.org"), rpc: RellmRPC(transport: fake), demo: true)
        await service.load()
        let book = await service.book
        let account = try XCTUnwrap(book.rellm.first)
        do {
            _ = try await service.accessToken(for: account.id)
            XCTFail("a demo account has no token")
        } catch AccountError.sessionEnded {}
        do {
            _ = try await service.refresh(account.id)
            XCTFail("a demo account is never refreshed")
        } catch AccountError.sessionEnded {}
        let mastodon = try XCTUnwrap(book.mastodon.first)
        do {
            _ = try await service.performMastodon(accountId: mastodon.id) { _ in 1 }
            XCTFail("a demo Mastodon account is never used")
        } catch AccountError.sessionEnded {}
        let bluesky = try XCTUnwrap(book.bluesky.first)
        do {
            _ = try await service.performBluesky(accountId: bluesky.id) { _ in 1 }
            XCTFail("a demo Bluesky account is never used")
        } catch AccountError.sessionEnded {}
        XCTAssertTrue(fake.calls("AccessToken").isEmpty)
        let after = await service.book
        XCTAssertEqual(after, book, "nothing was marked signed out")
    }
}
