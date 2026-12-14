import XCTest

@testable import RellmCore

final class SessionsOverviewTests: XCTestCase {
    private func account(_ host: String, _ user: String, enabled: Bool = true, needsPassword: Bool = false) -> RellmAccount {
        var account = RellmAccount(host: host, userId: user, username: user, displayName: nil, avatarMediaId: nil, refreshToken: "r", accessToken: nil, accessTokenExpiresAt: nil)
        account.enabled = enabled
        account.needsPassword = needsPassword
        return account
    }

    func testEveryAccountWithALiveSessionIsListedSwitchedOffOnesToo() {
        var book = AccountBook()
        book.rellm = [account("a.example", "1"), account("b.example", "2", enabled: false), account("a.example", "3", needsPassword: true)]
        XCTAssertEqual(SessionsOverview.accounts(in: book).map(\.userId), ["1", "2"])
    }

    func testAccountsFollowTheOrderTheReaderPutThemIn() {
        var book = AccountBook()
        book.rellm = [account("a.example", "1"), account("b.example", "2"), account("c.example", "3")]
        book.accountOrder = [book.rellm[2].id, book.rellm[0].id]
        XCTAssertEqual(SessionsOverview.accounts(in: book).map(\.userId), ["3", "1", "2"])
    }

    func testTheAdminTabAsksAsTheFirstEnabledAdminOfEachServer() {
        var book = AccountBook()
        book.rellm = [
            account("a.example", "off", enabled: false), account("a.example", "1"), account("a.example", "2"),
            account("b.example", "3"), account("c.example", "4"),
        ]
        let admins: Set<String> = ["off", "1", "2", "3"]
        XCTAssertEqual(SessionsOverview.adminAccounts(in: book) { admins.contains($0.userId) }.map(\.userId), ["1", "3"])
    }

    func testTheRefreshIntervalsAreTheWebAppsFour() {
        XCTAssertEqual(SessionsRefreshInterval.allCases.map(\.seconds), [5, 10, 30, 60])
        XCTAssertEqual(SessionsRefreshInterval.standard, .tenSeconds)
    }
}
