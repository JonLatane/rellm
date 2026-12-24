import XCTest

@testable import RellmCore

final class OneAccountPerServerTests: XCTestCase {
    private func rellm(_ host: String, _ id: String, enabled: Bool = true, needsPassword: Bool = false) -> RellmAccount {
        var account = RellmAccount(host: host, userId: id, username: id, refreshToken: "t")
        account.enabled = enabled
        account.needsPassword = needsPassword
        return account
    }

    private func mastodon(_ host: String, _ name: String, enabled: Bool = true) -> MastodonAccount {
        MastodonAccount(instanceHost: host, username: name, accessToken: "t", clientId: "c", enabled: enabled)
    }

    func testSwitchingAnAccountOnSwitchesOffTheOthersOnItsServerOnly() {
        var book = AccountBook()
        book.rellm = [rellm("a.example", "1"), rellm("a.example", "2", enabled: false), rellm("b.example", "3")]
        book.mastodon = [mastodon("m.example", "x"), mastodon("m.example", "y", enabled: false), mastodon("n.example", "z")]

        book.setEnabled(true, accountId: "rellm:a.example:2")
        XCTAssertEqual(book.rellm.map(\.enabled), [false, true, true])
        XCTAssertEqual(book.mastodon.map(\.enabled), [true, false, true], "another network is left alone")

        book.setEnabled(true, accountId: "mastodon:m.example:y")
        XCTAssertEqual(book.mastodon.map(\.enabled), [false, true, true])

        book.setEnabled(false, accountId: "rellm:a.example:2")
        XCTAssertEqual(book.rellm.map(\.enabled), [false, false, true], "switching one off switches nothing else on")
    }

    func testASavedBookKeepsTheAccountThatWasBeingActedAs() {
        var book = AccountBook()
        book.rellm = [
            rellm("a.example", "1", needsPassword: true), rellm("a.example", "2"), rellm("a.example", "3"),
            rellm("b.example", "4", needsPassword: true),
        ]
        book.mastodon = [mastodon("m.example", "x"), mastodon("m.example", "y")]
        book.enforceOneAccountPerServer()
        XCTAssertEqual(book.rellm.map(\.enabled), [false, true, false, true])
        XCTAssertEqual(book.mastodon.map(\.enabled), [true, false])
    }

    func testSigningInAsAnotherUserSwitchesTheFirstOff() async throws {
        let fake = FakeRellm()
        let counter = Counter()
        fake.on("Login", reply: { _ -> Rellm_RefreshTokenResponse in
            let n = counter.next() + 1
            var response = Rellm_RefreshTokenResponse()
            response.refreshToken.token = "refresh-\(n)"
            response.user.id = "u\(n)"
            response.user.username = "user\(n)"
            return response
        })
        let accounts = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: fake))
        _ = try await accounts.signIn(host: "rellm.org", username: "user1", password: "x")
        _ = try await accounts.signIn(host: "rellm.org", username: "user2", password: "x")
        let book = await accounts.book
        XCTAssertEqual(book.rellm.map(\.enabled), [false, true])
    }

    func testASwitchedOffAccountsUnusedSessionIsRenewedOnce() async throws {
        let fake = FakeRellm()
        fake.on("Login", reply: { _ -> Rellm_RefreshTokenResponse in
            var response = Rellm_RefreshTokenResponse()
            response.refreshToken.token = "refresh"
            response.user.id = "u1"
            response.user.username = "jon"
            return response
        })
        fake.on("AccessToken", reply: { _ -> Rellm_AccessTokenResponse in
            var response = Rellm_AccessTokenResponse()
            response.accessToken.token = "access"
            response.accessToken.expiresAt = .init(date: Date().addingTimeInterval(900))
            return response
        })
        let accounts = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: fake))
        let account = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
        await accounts.setEnabled(false, accountId: account.id)
        await accounts.keepSessionsAlive()
        await accounts.keepSessionsAlive()
        XCTAssertEqual(fake.calls("AccessToken").count, 1)
    }
}
