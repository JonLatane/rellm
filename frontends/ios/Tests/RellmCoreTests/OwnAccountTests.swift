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

    func testASavedProfileUpdatesTheStoredAccountsNameAndPicture() {
        var book = AccountBook()
        book.rellm = [account("a.example", "1")]
        let id = book.rellm[0].id
        XCTAssertTrue(book.updateRellmIdentity(accountId: id, username: "new", displayName: "New Name", avatarMediaId: "m9"))
        XCTAssertEqual(book.rellm[0].username, "new")
        XCTAssertEqual(book.rellm[0].shownName, "New Name")
        XCTAssertEqual(book.rellm[0].avatarMediaId, "m9")
        XCTAssertFalse(book.updateRellmIdentity(accountId: id, username: "new", displayName: "New Name", avatarMediaId: "m9"), "nothing changed")
        // A removed picture and a cleared name are stored as absent, not as empty strings.
        XCTAssertTrue(book.updateRellmIdentity(accountId: id, username: "new", displayName: "", avatarMediaId: nil))
        XCTAssertNil(book.rellm[0].displayName)
        XCTAssertNil(book.rellm[0].avatarMediaId)
        XCTAssertFalse(book.updateRellmIdentity(accountId: "rellm:none:0", username: "x", displayName: nil, avatarMediaId: nil))
    }

    func testAnAccountsPictureIsItsMediaOnItsOwnServer() {
        var withPicture = account("a.example", "1")
        XCTAssertNil(withPicture.avatarURL)
        withPicture.avatarMediaId = "m9"
        let url = withPicture.avatarURL?.absoluteString ?? ""
        XCTAssertTrue(url.contains("m9"), url)
        XCTAssertTrue(url.contains("a.example"), url)
    }
}
