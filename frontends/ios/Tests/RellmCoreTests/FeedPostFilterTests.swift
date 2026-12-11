import XCTest

@testable import RellmCore

private let rellmA = FeedSource(kind: .rellm, host: "a.example")
private let rellmB = FeedSource(kind: .rellm, host: "b.example")
private let mastodon = FeedSource(kind: .mastodon, host: "m.example")

private func post(_ id: String, _ source: FeedSource, sensitive: Bool = false, media: Bool = false) -> FeedPost {
    FeedPost(
        id: "\(source.id)/\(id)", sourceId: id, source: source,
        author: FeedAuthor(id: "u", source: source, name: "u", handle: "@u", avatarURL: nil, profile: nil),
        createdAt: Date(timeIntervalSince1970: 1), title: nil, content: [], sensitive: sensitive,
        media: media ? [FeedMedia(kind: .image, url: URL(string: "https://x.example/i.png")!, previewURL: nil, alt: "")] : [])
}

final class FeedPostFilterTests: XCTestCase {
    func testAServersFeaturedPostsAreHiddenOnlyOnThatServer() {
        let filter = FeedPostFilter(hiddenPostIds: ["a.example": ["7"]])
        let posts = [post("7", rellmA), post("7", rellmB), post("8", rellmA), post("7", mastodon)]
        XCTAssertEqual(filter.apply(posts).map(\.id), [posts[1].id, posts[2].id, posts[3].id])
    }

    func testAHeldServersPostsWaitWhileEveryOtherSourceShows() {
        var filter = FeedPostFilter()
        filter.heldHosts = ["a.example"]
        let posts = [post("1", rellmA), post("1", rellmB), post("1", mastodon)]
        XCTAssertEqual(filter.apply(posts).map(\.id), [posts[1].id, posts[2].id])
        filter.heldHosts = []
        XCTAssertEqual(filter.apply(posts).count, 3, "released once its branding answers (or fails)")
    }

    func testSensitiveFederatedPostsWithMediaAreHiddenUnlessAsked() {
        let posts = [
            post("1", mastodon, sensitive: true, media: true), post("2", mastodon, sensitive: true), post("3", mastodon, media: true),
            post("4", rellmA, sensitive: true, media: true),
        ]
        XCTAssertEqual(FeedPostFilter().apply(posts).map(\.sourceId), ["2", "3", "4"])
        XCTAssertEqual(FeedPostFilter.showAll.apply(posts).count, 4)
    }

    func testCustomNavPostIdsCollectTabsHomeAndPinned() throws {
        var branding = ServerBranding()
        branding.tabs.tabs = [
            NavigationTab(target: .post("t1"), path: "about-us"), NavigationTab(target: .page(.events), path: "events"),
            NavigationTab(target: .profile, path: "someone"),
        ]
        var home = HomeConfig()
        home.target = .post("h1")
        home.pinnedPostIds = ["p1", "p2"]
        branding.tabs.home = home
        XCTAssertEqual(branding.customNavPostIds, ["t1", "h1", "p1", "p2"])
        XCTAssertEqual(ServerBranding().customNavPostIds, [])
    }
}

final class EventLayoutDefaultTests: XCTestCase {
    /// The web app's `EventsPage.defaultMode`: the calendar while the reader prefers it (the start), else the strip's row / the tab's list.
    func testInitialLayoutFollowsThePreferenceForCalendar() {
        XCTAssertEqual(EventLayout.initial(embedded: false), .calendar)
        XCTAssertEqual(EventLayout.initial(embedded: true), .calendar)
        XCTAssertEqual(EventLayout.initial(embedded: false, prefersCalendar: false), .list)
        XCTAssertEqual(EventLayout.initial(embedded: true, prefersCalendar: false), .row)
    }
}
