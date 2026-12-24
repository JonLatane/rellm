import XCTest

@testable import RellmCore

private let day: TimeInterval = 86_400
private let now = Date(timeIntervalSince1970: 1_700_000_000)
private func at(_ days: Double) -> Date { now.addingTimeInterval(days * day) }
private func span(_ from: Double, _ to: Double) -> Range<Date> { at(from)..<at(to) }

private func event(_ id: String, _ start: Double, _ end: Double? = nil) -> FeedEvent {
    let source = FeedSource(kind: .rellm, host: "a.example")
    return FeedEvent(
        id: id, eventId: id, occasionId: id, source: source,
        author: FeedAuthor(id: "u", source: source, name: "u", handle: "@u", avatarURL: nil, profile: nil),
        title: id, content: [], startsAt: at(start), endsAt: at(end ?? start + 0.1))
}

final class EventCacheTests: XCTestCase {
    func testAStepPastARequestInFlightAsksOnlyForWhatItWontBring() {
        let expected = EventCache().assuming([span(-28, 49)], near: span(35, 56), now: now)
        XCTAssertEqual(expected.rangeToFetch(for: span(35, 56), margin: 28 * day, now: now), span(49, 84))
        let inFlight = EventCache().assuming([span(-28, 49)], near: span(7, 28), now: now)
        XCTAssertNil(inFlight.rangeToFetch(for: span(7, 28), margin: 28 * day, now: now))
        // A gap already being asked for on the edge of what is in hand.
        var cache = EventCache()
        cache.merge([], asked: span(-28, 49), coveredUntil: at(49), at: now)
        XCTAssertNil(cache.assuming([span(49, 84)], near: span(42, 63), now: now).rangeToFetch(for: span(42, 63), margin: 28 * day, now: now))
        // One far away says nothing about here.
        let elsewhere = EventCache().assuming([span(300, 400)], near: span(0, 21), now: now)
        XCTAssertEqual(elsewhere.rangeToFetch(for: span(0, 21), margin: 28 * day, now: now), span(-28, 49))
    }

    func testAReplyCutShortBeforeTheScreenIsAskedAgainFromTheScreen() {
        XCTAssertEqual(EventCache.visibleRetry(asked: span(-62, 83), coveredUntil: at(-5), need: span(0, 21)), span(0, 83))
        XCTAssertEqual(EventCache.visibleRetry(asked: span(-62, 83), coveredUntil: at(10), need: span(0, 21)), span(0, 83))
        XCTAssertNil(EventCache.visibleRetry(asked: span(-62, 83), coveredUntil: at(30), need: span(0, 21)))
        XCTAssertNil(EventCache.visibleRetry(asked: span(-62, 83), coveredUntil: .distantFuture, need: span(0, 21)))
        XCTAssertNil(EventCache.visibleRetry(asked: span(-62, 83), coveredUntil: nil, need: span(0, 21)))
        // Asking from the screen's start already: nothing better to ask.
        XCTAssertNil(EventCache.visibleRetry(asked: span(0, 83), coveredUntil: at(10), need: span(0, 21)))
    }

    func testAStepForwardAndBackAsksOnce() {
        var cache = EventCache()
        let first = cache.rangeToFetch(for: span(0, 21), margin: 28 * day, now: now)
        XCTAssertEqual(first, span(-28, 49))
        cache.merge([event("1", 3)], asked: first!, coveredUntil: at(60), at: now)
        XCTAssertNil(cache.rangeToFetch(for: span(7, 28), margin: 28 * day, now: now))
        XCTAssertNil(cache.rangeToFetch(for: span(0, 21), margin: 28 * day, now: now))
    }

    func testOnlyTheGapIsAskedFor() {
        var cache = EventCache()
        cache.merge([], asked: span(-28, 49), coveredUntil: at(49), at: now)
        XCTAssertEqual(cache.rangeToFetch(for: span(35, 56), margin: 28 * day, now: now), span(49, 84))
        XCTAssertEqual(cache.rangeToFetch(for: span(-35, -14), margin: 28 * day, now: now), span(-63, -28))
        XCTAssertEqual(cache.rangeToFetch(for: span(365, 386), margin: 28 * day, now: now), span(337, 414), "a far jump asks only for where it lands")
    }

    func testAListingThatReachedItsEndCoversEverythingAfter() {
        var cache = EventCache()
        cache.merge([], asked: span(-1, 90), coveredUntil: .distantFuture, at: now)
        XCTAssertNil(cache.rangeToFetch(for: span(500, 520), margin: 7 * day, now: now))
    }

    func testStaleCoverageIsAskedAgainAndTheEventsStay() {
        var cache = EventCache()
        cache.merge([event("1", 3)], asked: span(-28, 49), coveredUntil: at(49), at: now)
        let later = now.addingTimeInterval(EventCache.freshFor + 1)
        XCTAssertEqual(cache.rangeToFetch(for: span(0, 21), margin: 28 * day, now: later), span(-28, 49))
        XCTAssertEqual(cache.events.map(\.id), ["1"])
        cache.expire()
        XCTAssertNotNil(cache.rangeToFetch(for: span(0, 21), margin: 28 * day, now: now))
        XCTAssertEqual(cache.events.map(\.id), ["1"])
    }

    func testAbsenceRemovesOnlyWhereTheAnswerWasWhole() {
        var cache = EventCache()
        cache.merge([event("gone", 2), event("far", 40)], asked: span(0, 49), coveredUntil: .distantFuture, at: now)
        cache.merge([event("new", 1)], asked: span(0, 30), coveredUntil: at(20), at: now)
        XCTAssertEqual(cache.events.map(\.id), ["new", "far"])
        // Nothing is known about an answer that was cut short with no order to go by.
        cache.merge([], asked: span(0, 49), coveredUntil: nil, at: now)
        XCTAssertEqual(cache.events.map(\.id), ["new", "far"])
    }
}
