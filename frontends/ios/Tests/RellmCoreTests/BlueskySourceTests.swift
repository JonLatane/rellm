import XCTest

@testable import RellmCore

/// A Bluesky account is also a server (as in the web app): the bsky.app server and the accounts are one source, on one at a time.
final class BlueskySourceTests: XCTestCase {
    private func account(_ did: String, enabled: Bool = true) -> BlueskyAccount {
        var account = BlueskyAccount(did: did, handle: "\(did).example", pdsHost: "pds.example", accessJwt: "a", refreshJwt: "r")
        account.enabled = enabled
        return account
    }

    func testEnablingAnAccountSwitchesTheAppViewAndOtherAccountsOff() {
        var book = AccountBook()
        book.browsedBluesky = "public.api.bsky.app"
        book.bluesky = [account("one", enabled: false), account("two")]
        XCTAssertTrue(!book.blueskyAppViewOn, "an account is on, so it is the source and the server is off")

        book.setBlueskyAppView(true)
        XCTAssertTrue(book.blueskyAppViewOn)
        XCTAssertTrue(book.enabledBluesky.isEmpty, "switching the server on switches the accounts off")

        book.setEnabled(true, accountId: "bluesky:one")
        XCTAssertFalse(book.blueskyAppViewOn, "switching an account on switches the bsky.app server off")
        XCTAssertEqual(book.enabledBluesky.map(\.did), ["one"])
        XCTAssertFalse(book.isPaused(.bluesky), "the network itself is shown, through the account")

        book.setEnabled(true, accountId: "bluesky:two")
        XCTAssertEqual(book.enabledBluesky.map(\.did), ["two"], "one Bluesky account at a time")
    }

    func testSwitchingTheLastAccountOffLeavesTheNetworkOff() {
        var book = AccountBook()
        book.browsedBluesky = "public.api.bsky.app"
        book.bluesky = [account("one")]
        book.setEnabled(false, accountId: "bluesky:one")
        XCTAssertFalse(book.blueskyAppViewOn, "nothing is read until the reader picks the server or an account")
        XCTAssertTrue(book.isPaused(.bluesky))
        book.setBlueskyAppView(true)
        XCTAssertTrue(book.blueskyAppViewOn)
    }

    func testSwitchingTheServerOff() {
        var book = AccountBook()
        book.browsedBluesky = "public.api.bsky.app"
        XCTAssertTrue(book.blueskyAppViewOn)
        book.setBlueskyAppView(false)
        XCTAssertFalse(book.blueskyAppViewOn)
        XCTAssertTrue(book.isPaused(.bluesky))
    }

    func testAnAccountThatNeedsReauthDoesNotCountAsTheSource() {
        var book = AccountBook()
        book.browsedBluesky = "public.api.bsky.app"
        var stale = account("one")
        stale.needsReauth = true
        book.bluesky = [stale]
        XCTAssertTrue(book.blueskyAppViewOn)
    }
}
