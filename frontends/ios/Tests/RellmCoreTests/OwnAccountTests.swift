import XCTest

@testable import RellmCore

final class OwnAccountTests: XCTestCase {
    private func account(_ host: String, _ user: String, enabled: Bool = true, needsPassword: Bool = false) -> RellmAccount {
        var account = RellmAccount(host: host, userId: user, username: user, displayName: nil, avatarMediaId: nil, refreshToken: "r", accessToken: nil, accessTokenExpiresAt: nil)
        account.enabled = enabled
        account.needsPassword = needsPassword
        return account
    }

    func testAProfileIsTheReadersOwnWhenAnAccountOfTheirsIsThatUserOnThatServer() {
        var book = AccountBook()
        book.rellm = [account("a.example", "1"), account("a.example", "2"), account("b.example", "1")]
        XCTAssertEqual(book.ownRellmAccount(host: "a.example", userId: "2")?.userId, "2")
        XCTAssertEqual(book.ownRellmAccount(host: "A.Example", userId: "2")?.host, "a.example")
        // The same ID on another server is someone else; so is a user the reader has no account as.
        XCTAssertNil(book.ownRellmAccount(host: "c.example", userId: "1"))
        XCTAssertNil(book.ownRellmAccount(host: "a.example", userId: "3"))
    }

    func testASwitchedOffOrEndedAccountIsNotUsedToActAsAnOwner() {
        var book = AccountBook()
        book.rellm = [account("a.example", "1", enabled: false), account("a.example", "2", needsPassword: true)]
        XCTAssertNil(book.ownRellmAccount(host: "a.example", userId: "1"))
        XCTAssertNil(book.ownRellmAccount(host: "a.example", userId: "2"))
    }
}
