import XCTest

@testable import RellmCore

/// Switching accounts on one server changes how that server is read, and no other: what every feed compares to decide what to reload.
final class PerServerReloadTests: XCTestCase {
    private let a = FeedSource(kind: .rellm, host: "a.example")
    private let b = FeedSource(kind: .rellm, host: "b.example")
    private let m = FeedSource(kind: .mastodon, host: "m.example")

    private func rellm(_ host: String, _ id: String, enabled: Bool = true) -> RellmAccount {
        var account = RellmAccount(host: host, userId: id, username: id, refreshToken: "t")
        account.enabled = enabled
        return account
    }

    private var book: AccountBook {
        var book = AccountBook()
        book.rellm = [rellm("a.example", "1"), rellm("a.example", "2", enabled: false), rellm("b.example", "3")]
        book.mastodon = [MastodonAccount(instanceHost: "m.example", username: "x", accessToken: "t", clientId: "c")]
        return book
    }

    private func changed(_ before: AccountBook, _ after: AccountBook) -> [FeedSource] {
        let sources = [a, b, m, .bluesky]
        let was = before.contexts(sources), now = after.contexts(sources)
        return sources.filter { was[$0] != now[$0] }
    }

    func testSwitchingOrDisablingAnAccountChangesItsServerOnly() {
        var switched = book
        switched.setEnabled(true, accountId: "rellm:a.example:2")
        XCTAssertEqual(changed(book, switched), [a])

        var off = book
        off.setEnabled(false, accountId: "rellm:b.example:3")
        XCTAssertEqual(changed(book, off), [b])

        var network = book
        network.setEnabled(false, accountId: "mastodon:m.example:x")
        XCTAssertEqual(changed(book, network), [m])
    }

    func testReorderingAccountsOrRefreshingATokenChangesNothing() {
        var after = book
        after.rellm.swapAt(0, 1)
        after.rellm[0].refreshToken = "new"
        XCTAssertEqual(changed(book, after), [])
    }

    func testResyncKeepsTheOtherSourcesPosts() {
        func post(_ id: String, _ source: FeedSource, at seconds: Double) -> FeedPost {
            FeedPost(
                id: "\(source.id)/\(id)", sourceId: id, source: source,
                author: FeedAuthor(id: "u", source: source, name: "u", handle: "@u", avatarURL: nil, profile: nil),
                createdAt: Date(timeIntervalSince1970: seconds), title: nil, content: [], likeCount: 0, boostedBy: nil)
        }
        var pager = FeedPager(sources: [a, b])
        pager.land(a, posts: [post("1", a, at: 100)], next: nil)
        pager.land(b, posts: [post("2", b, at: 90)], next: nil)

        pager.resync(sources: [a, b], resetting: [a])
        XCTAssertFalse(pager.hasStarted(a))
        XCTAssertEqual(pager.safe().map(\.sourceId), ["2"], "the reset source neither keeps its posts nor blanks the others")

        pager.land(a, posts: [post("3", a, at: 95)], next: nil)
        XCTAssertEqual(pager.safe().map(\.sourceId), ["3", "2"])

        pager.resync(sources: [a], resetting: [])
        XCTAssertEqual(pager.safe().map(\.sourceId), ["3"], "a source no longer listed is dropped")
    }

    func testAReplacementPageWithMoreToComeHidesNothingThatWasShown() {
        func post(_ id: String, _ source: FeedSource, at seconds: Double) -> FeedPost {
            FeedPost(
                id: "\(source.id)/\(id)", sourceId: id, source: source,
                author: FeedAuthor(id: "u", source: source, name: "u", handle: "@u", avatarURL: nil, profile: nil),
                createdAt: Date(timeIntervalSince1970: seconds), title: nil, content: [], likeCount: 0, boostedBy: nil)
        }
        for order in [FeedOrder.recency, .rank] {
            var pager = FeedPager(sources: [a, b], order: order)
            pager.land(a, posts: [post("1", a, at: 100)], next: nil)
            pager.land(b, posts: [post("2", b, at: 90), post("3", b, at: 80), post("4", b, at: 70)], next: nil)

            pager.resync(sources: [a, b], resetting: [a])
            pager.land(a, posts: [post("5", a, at: 200)], next: "1")
            XCTAssertTrue(pager.isCatchingUp(a))
            XCTAssertEqual(pager.sourceToLoadNext(), a)
            XCTAssertEqual(Set(pager.safe().map(\.sourceId)), ["2", "3", "4", "5"], "\(order)")

            pager.land(a, posts: [post("6", a, at: 75), post("7", a, at: 60), post("8", a, at: 50)], next: "2")
            XCTAssertFalse(pager.isCatchingUp(a))
            XCTAssertTrue(Set(pager.safe().map(\.sourceId)).isSuperset(of: ["2", "3", "4", "5"]), "\(order)")
        }
    }

    func testASlowCatchUpNeverHidesWhatWasShown() {
        func post(_ id: String, _ source: FeedSource, at seconds: Double) -> FeedPost {
            FeedPost(
                id: "\(source.id)/\(id)", sourceId: id, source: source,
                author: FeedAuthor(id: "u", source: source, name: "u", handle: "@u", avatarURL: nil, profile: nil),
                createdAt: Date(timeIntervalSince1970: seconds), title: nil, content: [], likeCount: 0, boostedBy: nil)
        }
        var pager = FeedPager(sources: [a, b])
        pager.land(a, posts: [post("1", a, at: 100)], next: nil)
        pager.land(b, posts: [post("2", b, at: 10)], next: nil)
        pager.resync(sources: [a, b], resetting: [a])
        for page in 0..<FeedPager.catchUpPages {
            pager.land(a, posts: [post("n\(page)", a, at: 1000 - Double(page))], next: "more")
        }
        XCTAssertFalse(pager.isCatchingUp(a), "no longer loaded ahead")
        XCTAssertTrue(pager.safe().contains { $0.sourceId == "2" })
        pager.land(a, posts: [post("tie", a, at: 10)], next: "more")
        XCTAssertTrue(pager.safe().contains { $0.sourceId == "2" }, "a page reaching exactly the mark hides nothing")
    }
}
