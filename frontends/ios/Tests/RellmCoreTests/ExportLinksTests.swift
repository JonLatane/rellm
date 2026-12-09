import XCTest

@testable import RellmCore

final class ExportLinksTests: XCTestCase {
    func testCalendarAndPostFeedLinksAreTheBackendsEndpoints() {
        XCTAssertEqual(ExportLinks.calendar(host: "oakcity.social")?.absoluteString, "https://oakcity.social/calendar.ics")
        XCTAssertEqual(ExportLinks.calendar(host: "oakcity.social", userId: "ab12")?.absoluteString, "https://oakcity.social/calendar.ics?user_id=ab12")
        XCTAssertEqual(ExportLinks.posts(.rss, host: "rellm.org")?.absoluteString, "https://rellm.org/rss.xml")
        XCTAssertEqual(ExportLinks.posts(.atom, host: "rellm.org", userId: "u")?.absoluteString, "https://rellm.org/atom.xml?user_id=u")
        XCTAssertNil(ExportLinks.calendar(host: "  "))
    }

    func testAnEventsLinkNamesItsPostAndCarriesAnAnonymousToken() {
        XCTAssertEqual(ExportLinks.eventCalendar(host: "h.example", postId: "occ1")?.absoluteString, "https://h.example/calendar.ics?post_id=occ1")
        XCTAssertEqual(
            ExportLinks.eventCalendar(host: "h.example", postId: "e", anonymousAuthToken: "a b&c")?.absoluteString,
            "https://h.example/calendar.ics?post_id=e&anonymous_auth_token=a%20b%26c")
    }

    func testGoogleCalendarFormIsPrefilledAndStrictlyEncoded() throws {
        let start = Date(timeIntervalSince1970: 1_793_000_000)  // 2026-10-26 07:33:20 UTC
        let url = try XCTUnwrap(
            ExportLinks.googleCalendar(
                title: "Jam & Jelly", content: String(repeating: "x", count: 2000), eventURL: URL(string: "https://h.example/event/1"),
                start: start, end: start.addingTimeInterval(3600), location: "The Pour House"))
        let text = url.absoluteString
        XCTAssertTrue(text.hasPrefix("https://calendar.google.com/calendar/render?action=TEMPLATE&text=Jam%20%26%20Jelly&details="))
        XCTAssertTrue(text.contains("&dates=20261026T073320Z%2F20261026T083320Z&location=The%20Pour%20House"))
        XCTAssertTrue(text.contains("via%3A%20https%3A%2F%2Fh.example%2Fevent%2F1"))
        // The description is cut at 1500 characters.
        XCTAssertFalse(text.contains(String(repeating: "x", count: 1501)))
    }

    func testUTCStampPadsAndUsesUTC() {
        XCTAssertEqual(ExportLinks.utcStamp(Date(timeIntervalSince1970: 0)), "19700101T000000Z")
    }
}

final class EventFilterTests: XCTestCase {
    private func event(_ start: TimeInterval, _ end: TimeInterval) -> FeedEvent {
        FeedEvent(
            id: "i", eventId: "e", occasionId: "o", source: FeedSource(kind: .rellm, host: "h"),
            author: FeedAuthor(id: "a", source: FeedSource(kind: .rellm, host: "h"), name: "a", handle: "@a@h", avatarURL: nil, profile: nil),
            title: "t", content: [], startsAt: Date(timeIntervalSince1970: start), endsAt: Date(timeIntervalSince1970: end))
    }

    func testTheListFilterHidesEventsUnderWayAndTheCalendarFilterLongOnes() {
        let now = Date(timeIntervalSince1970: 1000)
        let future = event(2000, 3000)
        let underWay = event(500, 1500)
        let over = event(100, 900)
        let multiDay = event(2000, 2000 + 3 * 86_400)
        XCTAssertFalse(future.isHiddenByFilter(calendar: false, now: now))
        XCTAssertTrue(underWay.isHiddenByFilter(calendar: false, now: now))
        // Already over: not the filter's business (the listing leaves it out anyway).
        XCTAssertFalse(over.isHiddenByFilter(calendar: false, now: now))
        XCTAssertTrue(multiDay.isHiddenByFilter(calendar: true, now: now))
        XCTAssertFalse(underWay.isHiddenByFilter(calendar: true, now: now))
        XCTAssertFalse(event(0, 86_400).isLong)  // exactly a day is not "more than" a day
    }
}

final class FeedExportTargetTests: XCTestCase {
    func testAnUnfilteredListingIsTheMainServers() {
        XCTAssertEqual(FeedExportTarget.of(filter: nil, mainHost: "rellm.org"), FeedExportTarget(host: "rellm.org", userId: nil))
    }

    func testAPersonsListingIsTheirServersAndTheirId() {
        let filter = FeedAuthorFilter(rellmHost: "oakcity.social", rellmUserId: "u1")
        XCTAssertEqual(FeedExportTarget.of(filter: filter, mainHost: "rellm.org"), FeedExportTarget(host: "oakcity.social", userId: "u1"))
    }

    func testAPersonOnMastodonHasNoFeedsOfOurs() {
        let filter = FeedAuthorFilter(mastodonInstance: "mastodon.social", mastodonAccountId: "1")
        XCTAssertNil(FeedExportTarget.of(filter: filter, mainHost: "rellm.org"))
    }

    func testTheServersSortAndFilterDefaults() {
        var branding = ServerBranding.fallback
        XCTAssertEqual(branding.defaultFeedMode, .recent)
        XCTAssertTrue(branding.hidesStartedOrLongEventsByDefault)
        branding.defaultPostsSort = .popular
        branding.showStartedOrLongEventsByDefault = true
        XCTAssertEqual(branding.defaultFeedMode, .popular)
        XCTAssertFalse(branding.hidesStartedOrLongEventsByDefault)
    }
}
