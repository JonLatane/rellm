import XCTest

@testable import RellmCore

final class AccountOrderTests: XCTestCase {
    private func book(extra: [String] = ["b.example", "c.example"]) -> AccountBook {
        var book = AccountBook()
        book.extraServers = extra
        book.browsedMastodon = ["m.example"]
        book.browsedBluesky = "bsky.app"
        return book
    }

    func testServerChipsStartInDefaultOrderWithTheAppsOwnServerFirst() {
        XCTAssertEqual(
            book().serverChips(main: "a.example").map(\.key),
            ["rellm:a.example", "rellm:b.example", "rellm:c.example", "mastodon:m.example", "bluesky"])
    }

    func testMovingServersByOnePlace() {
        var book = book()
        XCTAssertTrue(book.moveServer("rellm:c.example", by: -1, main: "a.example"))
        XCTAssertEqual(book.serverChips(main: "a.example").map(\.key).prefix(3), ["rellm:a.example", "rellm:c.example", "rellm:b.example"])
        // The first place is the app's own server's: nothing moves into it, and it can't move.
        XCTAssertFalse(book.moveServer("rellm:c.example", by: -1, main: "a.example"))
        XCTAssertFalse(book.moveServer("rellm:a.example", by: 1, main: "a.example"))
        // Nor past the end.
        XCTAssertFalse(book.moveServer("bluesky", by: 1, main: "a.example"))
    }

    func testDroppingAServerOntoAnother() {
        var book = book()
        XCTAssertTrue(book.moveServer("bluesky", onto: "rellm:b.example", main: "a.example"))
        XCTAssertEqual(book.serverChips(main: "a.example").map(\.key), ["rellm:a.example", "bluesky", "rellm:b.example", "rellm:c.example", "mastodon:m.example"])
        // Dropped on the app's own server it goes right behind it; that server can't be dragged.
        XCTAssertTrue(book.moveServer("mastodon:m.example", onto: "rellm:a.example", main: "a.example"))
        XCTAssertEqual(book.serverChips(main: "a.example").map(\.key).prefix(2), ["rellm:a.example", "mastodon:m.example"])
        XCTAssertFalse(book.moveServer("rellm:a.example", onto: "bluesky", main: "a.example"))
    }

    func testANewServerFollowsTheReadersOrderAndARemovedOneLeavesNoGap() {
        var book = book()
        book.moveServer("bluesky", by: -1, main: "a.example")
        book.extraServers.append("d.example")
        XCTAssertEqual(book.serverChips(main: "a.example").last, .rellm(host: "d.example"))
        book.extraServers.removeAll { $0 == "b.example" }
        XCTAssertFalse(book.serverChips(main: "a.example").map(\.key).contains("rellm:b.example"))
    }

    func testAccountsMoveUpAndDownAndDrop() {
        var book = AccountBook()
        func rellm(_ id: String) -> RellmAccount {
            RellmAccount(host: "a.example", userId: id, username: id, displayName: nil, avatarMediaId: nil, refreshToken: "t")
        }
        book.rellm = [rellm("one"), rellm("two"), rellm("three")]
        XCTAssertEqual(book.accountRows.map(\.key), ["rellm:a.example:one", "rellm:a.example:two", "rellm:a.example:three"])
        XCTAssertTrue(book.moveAccount("rellm:a.example:three", by: -1))
        XCTAssertFalse(book.moveAccount("rellm:a.example:one", by: -1))
        XCTAssertEqual(book.accountRows.map(\.key), ["rellm:a.example:one", "rellm:a.example:three", "rellm:a.example:two"])
        XCTAssertTrue(book.moveAccount("rellm:a.example:two", onto: "rellm:a.example:one"))
        XCTAssertEqual(book.accountRows.map(\.key), ["rellm:a.example:two", "rellm:a.example:one", "rellm:a.example:three"])
    }

    func testOrdersSurviveSavingAndAnOlderBookStillLoads() throws {
        var book = book()
        book.moveServer("bluesky", by: -1, main: "a.example")
        let decoded = try JSONDecoder().decode(AccountBook.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(decoded.serverOrder, book.serverOrder)
        let old = try JSONDecoder().decode(AccountBook.self, from: Data(#"{"version":1,"extraServers":["x.example"]}"#.utf8))
        XCTAssertEqual(old.serverOrder, [])
        XCTAssertEqual(old.serverChips(main: "a.example").map(\.key), ["rellm:a.example", "rellm:x.example"])
    }

    func testTheAccountsButtonShowsOnlySignedInEnabledAccountsInThePanelsOrder() {
        func rellm(_ user: String, enabled: Bool = true, needsPassword: Bool = false) -> RellmAccount {
            RellmAccount(
                host: "a.example", userId: user, username: user, displayName: nil, avatarMediaId: nil, refreshToken: "r",
                enabled: enabled, needsPassword: needsPassword)
        }
        var book = AccountBook()
        book.rellm = [rellm("one"), rellm("off", enabled: false), rellm("expired", needsPassword: true), rellm("two")]
        book.mastodon = [
            MastodonAccount(instanceHost: "m.example", username: "tooter", accessToken: "t", clientId: "c"),
            MastodonAccount(instanceHost: "m.example", username: "away", accessToken: "t", clientId: "c", enabled: false),
        ]
        book.bluesky = [
            BlueskyAccount(did: "did:1", handle: "sky.example", pdsHost: "p.example", accessJwt: "a", refreshJwt: "r", needsReauth: true),
            BlueskyAccount(did: "did:2", handle: "sky2.example", pdsHost: "p.example", accessJwt: "a", refreshJwt: "r"),
        ]
        XCTAssertEqual(
            book.menuAccounts.map(\.key),
            ["rellm:a.example:one", "rellm:a.example:two", "mastodon:m.example:tooter", "bluesky:did:2"])
        // Reordering in the panel reorders the button's avatars the same way.
        XCTAssertTrue(book.moveAccount("bluesky:did:2", onto: "rellm:a.example:one"))
        XCTAssertEqual(book.menuAccounts.first?.key, "bluesky:did:2")
        XCTAssertTrue(AccountBook().menuAccounts.isEmpty)
    }

    func testAnAvatarWithoutAPictureShowsTheFirstLetterOfTheName() {
        XCTAssertEqual(AvatarInitial.letter(for: "jon"), "J")
        XCTAssertEqual(AvatarInitial.letter(for: "  élan "), "É")
        XCTAssertEqual(AvatarInitial.letter(for: "🎸 band"), "🎸")
        XCTAssertEqual(AvatarInitial.letter(for: "   "), "?")
        XCTAssertEqual(AvatarInitial.letter(for: ""), "?")
    }

    // MARK: Account and server switches

    private func switchBook() -> AccountBook {
        var book = AccountBook()
        book.rellm = [
            RellmAccount(host: "a.example", userId: "1", username: "one", displayName: nil, avatarMediaId: nil, refreshToken: "t"),
            RellmAccount(host: "a.example", userId: "2", username: "two", displayName: nil, avatarMediaId: nil, refreshToken: "t"),
            RellmAccount(host: "b.example", userId: "3", username: "three", displayName: nil, avatarMediaId: nil, refreshToken: "t"),
        ]
        book.mastodon = [MastodonAccount(instanceHost: "m.example", username: "tooter", accessToken: "t", clientId: "c")]
        book.bluesky = [BlueskyAccount(did: "did:1", handle: "sky.example", pdsHost: "p.example", accessJwt: "a", refreshJwt: "r")]
        return book
    }

    func testSwitchingAServerOffSwitchesItsAccountsOffAndNoOthers() {
        var book = switchBook()
        book.setServerShown(false, FeedSource(kind: .rellm, host: "a.example"))
        XCTAssertEqual(book.rellm.map(\.enabled), [false, false, true])
        XCTAssertTrue(book.isPaused(FeedSource(kind: .rellm, host: "a.example")))
        XCTAssertTrue(book.mastodon[0].enabled && book.bluesky[0].enabled)

        book.setServerShown(false, FeedSource(kind: .mastodon, host: "m.example"))
        XCTAssertFalse(book.mastodon[0].enabled)
        book.setServerShown(false, .bluesky)
        XCTAssertFalse(book.bluesky[0].enabled)
    }

    func testSwitchingAServerBackOnLeavesItsAccountsAlone() {
        var book = switchBook()
        let a = FeedSource(kind: .rellm, host: "a.example")
        book.setServerShown(false, a)
        book.setServerShown(true, a)
        XCTAssertFalse(book.isPaused(a))
        XCTAssertEqual(book.rellm.map(\.enabled), [false, false, true])
    }

    func testSwitchingAnAccountOnSwitchesItsServerOn() {
        var book = switchBook()
        let a = FeedSource(kind: .rellm, host: "a.example")
        book.setServerShown(false, a)
        book.setEnabled(true, accountId: "rellm:a.example:2")
        XCTAssertFalse(book.isPaused(a))
        XCTAssertEqual(book.rellm.map(\.enabled), [false, true, true])

        let m = FeedSource(kind: .mastodon, host: "m.example")
        book.setServerShown(false, m)
        book.setEnabled(true, accountId: book.mastodon[0].id)
        XCTAssertFalse(book.isPaused(m))
        book.setServerShown(false, .bluesky)
        book.setEnabled(true, accountId: book.bluesky[0].id)
        XCTAssertFalse(book.isPaused(.bluesky))
    }

    func testSwitchingAnAccountOffLeavesItsServerOn() {
        var book = switchBook()
        book.setEnabled(false, accountId: "rellm:a.example:1")
        XCTAssertFalse(book.isPaused(FeedSource(kind: .rellm, host: "a.example")))
        XCTAssertEqual(book.rellm.map(\.enabled), [false, true, true])
    }
}
