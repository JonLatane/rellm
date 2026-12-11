import XCTest

@testable import RellmCore

final class RellmWebLinksTests: XCTestCase {
    func testBlueskyAndMastodonPostsAddressedThroughRellm() {
        XCTAssertEqual(RellmWebLinks.postPath(source: .bluesky, id: "at://did:plc:abc123/app.bsky.feed.post/3kxyz"), "/post/did:plc:abc123~3kxyz@bluesky")
        XCTAssertEqual(RellmWebLinks.postPath(source: FeedSource(kind: .mastodon, host: "Mastodon.Social"), id: "112233"), "/post/112233@mastodon:mastodon.social")
        XCTAssertNil(RellmWebLinks.postPath(source: FeedSource(kind: .rellm, host: "a.example"), id: "1"))
        XCTAssertNil(RellmWebLinks.postPath(source: .bluesky, id: "at://did:plc:abc/app.bsky.graph.list/3k"), "not a post record")
        XCTAssertNil(RellmWebLinks.postPath(source: FeedSource(kind: .mastodon, host: "m.example"), id: "12/../x"))
        XCTAssertNil(RellmWebLinks.postPath(source: FeedSource(kind: .mastodon, host: "m.example/evil"), id: "12"))
    }

    func testProfiles() {
        XCTAssertEqual(RellmWebLinks.profilePath(.bluesky(handle: "someone.bsky.social")), "/someone.bsky.social@bluesky")
        XCTAssertEqual(RellmWebLinks.profilePath(.mastodon(username: "jon", instance: "mastodon.social")), "/jon@mastodon:mastodon.social")
        XCTAssertNil(RellmWebLinks.profilePath(.rellm(username: "jon", host: nil)))
        XCTAssertNil(RellmWebLinks.profilePath(.mastodon(username: "a/b", instance: "m.example")))
    }
}
