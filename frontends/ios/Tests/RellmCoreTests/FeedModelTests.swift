import XCTest

@testable import RellmCore

private let rellmA = FeedSource(kind: .rellm, host: "a.example")
private let rellmB = FeedSource(kind: .rellm, host: "b.example")
private let mastodon = FeedSource(kind: .mastodon, host: "m.example")

private func author(_ id: String, _ name: String, _ source: FeedSource) -> FeedAuthor {
    FeedAuthor(id: id, source: source, name: name, handle: "@\(name)", avatarURL: nil, profile: nil)
}

private func post(_ id: String, _ source: FeedSource, at seconds: Double, by who: String = "u", likes: Int = 0, boostedBy: FeedAuthor? = nil) -> FeedPost {
    FeedPost(
        id: "\(source.id)/\(id)", sourceId: id, source: source, author: author(who, who, source),
        createdAt: Date(timeIntervalSince1970: seconds), title: nil, content: [], likeCount: likes, boostedBy: boostedBy)
}

final class FeedPagerTests: XCTestCase {
    func testASourceCheckedAgainBeforeItWasAskedDoesNotBlankTheOthers() {
        var pager = FeedPager(sources: [rellmA, mastodon])
        pager.ignored = [mastodon]
        pager.land(rellmA, posts: [post("1", rellmA, at: 100)], next: nil)
        pager.ignored = []
        pager.joining = [mastodon]
        XCTAssertEqual(pager.safe().map(\.sourceId), ["1"])
        XCTAssertEqual(pager.sourceToLoadNext(), mastodon)
        XCTAssertFalse(pager.hasStarted(mastodon))
    }

    func testSourcesThatHaveNotAnsweredHoldTheListBack() {
        var pager = FeedPager(sources: [rellmA, mastodon])
        XCTAssertEqual(pager.sourceToLoadNext(), rellmA)
        pager.begin(rellmA)
        XCTAssertEqual(pager.sourceToLoadNext(), mastodon, "a source being loaded isn't asked twice")
        pager.land(rellmA, posts: [post("1", rellmA, at: 100)], next: nil)
        // mastodon is silent but has pages to give: it could precede anything.
        pager.begin(mastodon)
        XCTAssertEqual(pager.safe().map(\.sourceId), [], "nothing is shown while a source hasn't been heard from")
        pager.fail(mastodon, message: "offline")
        XCTAssertEqual(pager.safe().map(\.sourceId), ["1"], "a failed source stops holding the list back")
    }

    func testRecencyOnlyShowsWhatNoOpenSourceCouldPrecede() {
        var pager = FeedPager(sources: [rellmA, mastodon])
        pager.land(rellmA, posts: [post("a3", rellmA, at: 300), post("a2", rellmA, at: 200), post("a1", rellmA, at: 100)], next: "1")
        pager.land(mastodon, posts: [post("m5", mastodon, at: 500), post("m4", mastodon, at: 400), post("m2", mastodon, at: 250)], next: "x")
        // Both can still hold older posts: the safe list stops above the *newer* of their last posts (250) -- a post at the
        // bound itself could tie with one still to come.
        XCTAssertEqual(pager.safe().map(\.sourceId), ["m5", "m4", "a3"])
        XCTAssertEqual(pager.sorted().map(\.sourceId), ["m5", "m4", "a3", "m2", "a2", "a1"])
        XCTAssertEqual(pager.sourceToLoadNext(), mastodon, "the list stops at the newer frontier (250), so mastodon is what holds it there")
        // mastodon finishes: only rellmA holds anything back now (its frontier is 100).
        pager.land(mastodon, posts: [post("m1", mastodon, at: 50)], next: nil)
        XCTAssertEqual(pager.safe().map(\.sourceId), ["m5", "m4", "a3", "m2", "a2"])
        pager.land(rellmA, posts: [], next: nil)
        XCTAssertEqual(pager.safe().map(\.sourceId), ["m5", "m4", "a3", "m2", "a2", "a1", "m1"])
        XCTAssertTrue(pager.isFinished)
    }

    /// One server page that merges a profile with the profiles it links: the account that has run out of posts (or reached far
    /// back) must not let the others' next page land above posts already shown.
    func testAMergedPageIsOnlySafeDownToTheNewestUnfinishedAccount() {
        var pager = FeedPager(sources: [rellmA])
        // "busy" has 900 and 800 and more to come; "quiet" is read to the end, all the way back to 100.
        pager.land(
            rellmA, posts: [post("b9", rellmA, at: 900, by: "busy"), post("q8", rellmA, at: 850, by: "quiet"), post("b8", rellmA, at: 800, by: "busy"), post("q1", rellmA, at: 100, by: "quiet")],
            next: "m:1,-", unfinishedAuthors: ["busy"])
        XCTAssertEqual(pager.safe().map(\.sourceId), ["b9", "q8"], "the quiet account's 100 waits, and busy's 800 is its frontier: it still owes posts older than that")
        XCTAssertEqual(pager.sorted().count, 4)
        // busy's next page lands inside the gap, and what was shown stays where it was.
        pager.land(
            rellmA, posts: [post("b9", rellmA, at: 900, by: "busy"), post("q8", rellmA, at: 850, by: "quiet"), post("b8", rellmA, at: 800, by: "busy"), post("q1", rellmA, at: 100, by: "quiet"), post("b7", rellmA, at: 700, by: "busy"), post("b2", rellmA, at: 200, by: "busy")],
            next: nil)
        XCTAssertEqual(pager.safe().map(\.sourceId), ["b9", "q8", "b8", "b7", "b2", "q1"])
    }

    /// Equal instants split across two pages: the one at the bound could sort above one still to come, so it waits for the next page.
    func testAPostAtTheFrontierWaitsSoATieOnTheNextPageCannotLandAboveIt() {
        var pager = FeedPager(sources: [rellmA])
        pager.land(rellmA, posts: [post("b", rellmA, at: 300), post("a2", rellmA, at: 200)], next: "1")
        XCTAssertEqual(pager.safe().map(\.sourceId), ["b"], "a2 is at the frontier: a post with the same instant may follow")
        // the next page brings a tie ("a1" sorts above "a2" by id) and older posts: nothing shown has to move.
        pager.land(rellmA, posts: [post("a2", rellmA, at: 200), post("a1", rellmA, at: 200), post("c", rellmA, at: 100)], next: nil)
        XCTAssertEqual(pager.safe().map(\.sourceId), ["b", "a1", "a2", "c"])
    }

    /// An account that failed (to be asked again) has nothing loaded to place it by: it must not blank what the others have
    /// handed over -- but it is still retried (the source keeps its next page).
    func testAnAccountThatFailedDoesNotBlankTheMergedPageButIsRetried() {
        var pager = FeedPager(sources: [rellmA])
        pager.land(rellmA, posts: [post("q8", rellmA, at: 850, by: "quiet"), post("q7", rellmA, at: 800, by: "quiet")], next: "m:-,0", unfinishedAuthors: ["busy"])
        XCTAssertEqual(pager.safe().map(\.sourceId), ["q8"])
        XCTAssertEqual(pager.sourceToLoadNext(), rellmA, "the retry is the next page")
    }

    /// A Rellm server whose branding isn't known yet is *held*: loaded, but out of the merge, so a held source whose first page is
    /// newer than everything else neither blanks the other sources nor gets paged until it is let go.
    func testAHeldSourceNeitherBlanksTheOthersNorIsPaged() {
        var pager = FeedPager(sources: [rellmA, mastodon])
        pager.land(rellmA, posts: [post("a9", rellmA, at: 900), post("a8", rellmA, at: 800)], next: "2")
        pager.land(mastodon, posts: [post("m3", mastodon, at: 300), post("m2", mastodon, at: 200)], next: nil)
        // Unheld, rellmA's page still owes posts older than 800, so nothing of mastodon's (all older) can be shown yet.
        XCTAssertEqual(pager.safe().map(\.sourceId), ["a9"])
        pager.held = [rellmA]
        XCTAssertEqual(pager.safe().map(\.sourceId), ["m3", "m2"], "the others show without waiting for it")
        XCTAssertNil(pager.sourceToLoadNext(), "a held source isn't paged until it is let go")
        XCTAssertEqual(pager.everything().map(\.sourceId), ["m3", "m2"], "its posts aren't counted either")
        XCTAssertFalse(pager.isFinished, "it still has pages the feed will take")
        pager.held = []
        XCTAssertEqual(pager.sourceToLoadNext(), rellmA)
        XCTAssertEqual(pager.safe().map(\.sourceId), ["a9"])
    }

    func testAFailedSourceStopsHoldingTheListBack() {
        var pager = FeedPager(sources: [rellmA, mastodon])
        pager.land(rellmA, posts: [post("a1", rellmA, at: 100)], next: "2")
        pager.land(mastodon, posts: [post("m9", mastodon, at: 900), post("m8", mastodon, at: 800)], next: "x")
        XCTAssertEqual(pager.safe().map(\.sourceId), ["m9"], "rellmA's frontier is 100, mastodon's 800: safe above 800")
        pager.fail(mastodon, message: "offline")
        XCTAssertEqual(pager.failures.count, 1)
        XCTAssertEqual(pager.safe().map(\.sourceId), ["m9", "m8"], "only rellmA holds anything back now: above 100")
        pager.land(rellmA, posts: [], next: nil)
        XCTAssertEqual(pager.safe().map(\.sourceId), ["m9", "m8", "a1"])
    }

    func testRankOrderInterleavesBySourceRanking() {
        var pager = FeedPager(sources: [rellmA, mastodon], order: .rank)
        pager.land(rellmA, posts: [post("a0", rellmA, at: 10), post("a1", rellmA, at: 90), post("a2", rellmA, at: 80)], next: nil)
        pager.land(mastodon, posts: [post("m0", mastodon, at: 20), post("m1", mastodon, at: 30)], next: "n")
        XCTAssertEqual(pager.sorted().map(\.sourceId), ["m0", "a0", "a1", "m1", "a2"], "equal ranks: newer first")
        XCTAssertEqual(pager.safe().map(\.sourceId), ["m0", "a0", "a1", "m1"], "mastodon may still owe rank 2 or later")
    }

    func testDuplicatesAreShownOnceAndRefreshReplaces() {
        var pager = FeedPager(sources: [rellmA])
        let p = post("1", rellmA, at: 1)
        pager.land(rellmA, posts: [p, p], next: nil)
        XCTAssertEqual(pager.loadedCount, 1)
        pager.land(rellmA, posts: [post("2", rellmA, at: 2)], next: nil, replacing: true)
        XCTAssertEqual(pager.sorted().map(\.sourceId), ["2"])
        pager.reset()
        XCTAssertEqual(pager.loadedCount, 0)
        XCTAssertFalse(pager.isFinished)
    }

    func testWindowGrowsByStepAndAsksForMoreNearTheEnd() {
        let posts = (0..<60).map { post("\($0)", rellmA, at: Double(1000 - $0)) }
        var window = FeedWindow()
        XCTAssertEqual(window.visible(posts).count, 25)
        XCTAssertEqual(window.remaining(posts), 35)
        XCTAssertFalse(window.wantsMoreLoaded(posts))
        window.revealMore()
        XCTAssertEqual(window.visible(posts).count, 50)
        XCTAssertTrue(window.wantsMoreLoaded(posts), "10 left is under a step")
        window.reset()
        XCTAssertEqual(window.shown, 25)
    }
}

final class CountabilibarTests: XCTestCase {
    func testCountsPerSourceAndAuthorMostFirst() {
        let posts = [
            post("1", rellmA, at: 1, by: "ann"), post("2", rellmA, at: 2, by: "ann"), post("3", rellmA, at: 3, by: "bob"),
            post("4", mastodon, at: 4, by: "cy"),
        ]
        let bar = Countabilibar()
        let chips = bar.counts(for: posts, sources: [rellmA, rellmB, mastodon])
        XCTAssertEqual(chips.map(\.id), [rellmA.id, mastodon.id])
        XCTAssertEqual(chips.map(\.count), [3, 1], "a source with no posts has no chip")
        XCTAssertEqual(chips[0].authors.map(\.count), [2, 1])
        XCTAssertEqual(chips[0].authors.map(\.author.name), ["ann", "bob"])
    }

    func testSourceCountsAreCountsOnlyAndKeepAnUncheckedServer() {
        var bar = Countabilibar()
        bar.toggle(rellmB)
        let people = [
            FeedUser(id: "1", source: rellmA, author: author("1", "ann", rellmA), bio: "", following: nil),
            FeedUser(id: "2", source: rellmA, author: author("2", "bob", rellmA), bio: "", following: nil),
        ]
        let chips = bar.sourceCounts(for: people, sources: [rellmA, rellmB, mastodon])
        XCTAssertEqual(chips.map(\.id), [rellmA.id, rellmB.id], "a server with nobody and not unchecked has no chip")
        XCTAssertEqual(chips.map(\.count), [2, 0])
        XCTAssertTrue(chips.allSatisfy { $0.authors.isEmpty })
        XCTAssertEqual(chips.last?.isHidden, true)
    }

    func testPeopleKeepDistinctListIdentitiesAcrossServers() {
        let a = FeedUser(id: "7", source: rellmA, author: author("7", "ann", rellmA), bio: "", following: nil)
        let b = FeedUser(id: "7", source: rellmB, author: author("7", "ann", rellmB), bio: "", following: nil)
        XCTAssertEqual(a.id, b.id)
        XCTAssertNotEqual(a.listID, b.listID)
    }

    func testAnUncheckedSourceKeepsItsChipEvenAtZero() {
        var bar = Countabilibar()
        bar.toggle(rellmB)
        let chips = bar.counts(for: [post("1", rellmA, at: 1, by: "ann")], sources: [rellmA, rellmB])
        XCTAssertEqual(chips.map(\.id), [rellmA.id, rellmB.id])
        XCTAssertEqual(chips.last?.isHidden, true)
    }

    func testHidingASourceOrAuthorFiltersPostsAndKeepsTheChipToUncheck() {
        var bar = Countabilibar()
        let posts = [post("1", rellmA, at: 1, by: "ann"), post("2", rellmA, at: 2, by: "bob"), post("3", mastodon, at: 3, by: "cy")]
        bar.toggle(posts[0].author)
        XCTAssertEqual(bar.filtered(posts).map(\.sourceId), ["2", "3"])
        // After a reload that brings nothing of ann's, ann is still listed (hidden) to bring back.
        let refetched = bar.filtered(posts)
        bar.register(refetched, sources: [rellmA, mastodon])
        let chip = bar.counts(for: refetched, sources: [rellmA, mastodon]).first { $0.source == rellmA }!
        XCTAssertEqual(chip.authors.map(\.author.name).sorted(), ["ann", "bob"])
        XCTAssertEqual(chip.authors.first { $0.author.name == "ann" }?.isHidden, true)
        XCTAssertEqual(chip.authors.first { $0.author.name == "ann" }?.count, 0)
        XCTAssertEqual(chip.hiddenAuthorCount, 1)

        bar.toggle(mastodon)
        XCTAssertEqual(bar.filtered(posts).map(\.sourceId), ["2"])
        XCTAssertFalse(bar.shouldFetch(mastodon))
        XCTAssertTrue(bar.hasHidden)

        bar.toggle(posts[0].author)
        bar.toggle(mastodon)
        XCTAssertFalse(bar.hasHidden)
        XCTAssertEqual(bar.filtered(posts).count, 3)
    }

    func testABoostIsHiddenWhenItsBoosterIs() {
        var bar = Countabilibar()
        let booster = author("b", "booster", mastodon)
        let p = post("1", mastodon, at: 1, by: "orig", boostedBy: booster)
        XCTAssertFalse(bar.isHidden(p))
        bar.toggle(booster)
        XCTAssertTrue(bar.isHidden(p))
    }

    func testShowAllResets() {
        var bar = Countabilibar()
        bar.toggle(rellmA)
        bar.toggle(author("x", "x", rellmA))
        bar.showAll()
        XCTAssertFalse(bar.hasHidden)
    }
}

final class EventCalendarTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private func calendar(_ zone: TimeZone? = nil) -> EventCalendar {
        EventCalendar(timeZone: zone ?? utc, firstWeekday: 1, locale: Locale(identifier: "en_US"))
    }
    private func date(_ text: String, _ zone: TimeZone? = nil) -> Date {
        let f = ISO8601DateFormatter()
        f.timeZone = zone ?? utc
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: text)!
    }
    private func event(_ id: String, _ start: String, _ end: String, zone: String? = nil) -> FeedEvent {
        FeedEvent(
            id: id, eventId: id, occasionId: "o", source: rellmA, author: author("u", "u", rellmA), title: id, content: [],
            startsAt: date(start), endsAt: date(end), timeZoneId: zone)
    }

    func testDaysStayOnTheStartOfTheirDayWhereAZoneSkipsMidnight() throws {
        // São Paulo's clock went from 00:00 to 01:00 on 2018-11-04: that day starts at 01:00 and the next at 00:00.
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))
        let cal = calendar(zone)
        let anchor = cal.anchor(for: date("2018-11-06T12:00:00-02:00", zone), span: .week)
        let days = cal.days(of: anchor, span: .week, events: [event("e", "2018-11-06T10:00:00-02:00", "2018-11-06T11:00:00-02:00")], now: date("2018-11-06T12:00:00-02:00", zone))
        XCTAssertEqual(days.count, 7)
        let withEvent = days.filter { !$0.events.isEmpty }
        XCTAssertEqual(withEvent.count, 1, "the event shows on its own day")
        for day in days { XCTAssertEqual(day.date, cal.calendar.startOfDay(for: day.date)) }
    }

    func testShiftedWeekAndDayRangesStartAtMidnight() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))
        let cal = calendar(zone)
        // Sunday 2018-11-04 starts at 01:00; paging a day back and forward again keeps whatever time of day the anchor had.
        let lateOctober = date("2018-10-28T00:00:00-03:00", zone)
        let shifted = cal.shifted(lateOctober, span: .week, by: 1)
        let range = cal.range(of: shifted, span: .week)
        XCTAssertEqual(range.lowerBound, cal.calendar.startOfDay(for: shifted))
        let day = cal.range(of: cal.shifted(date("2018-11-03T00:00:00-03:00", zone), span: .day, by: 1), span: .day)
        XCTAssertEqual(day.lowerBound, cal.calendar.startOfDay(for: day.lowerBound))
        XCTAssertEqual(day.upperBound, cal.calendar.startOfDay(for: date("2018-11-05T12:00:00-02:00", zone)))
    }

    func testMonthGridEndingAtASkippedMidnightHasWholeWeeks() throws {
        // São Paulo's Sunday 2018-11-04 starts at 01:00, and it is the day after October's last grid week (Oct 28 - Nov 3).
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))
        let cal = calendar(zone)
        let october = date("2018-10-15T12:00:00-03:00", zone)
        let weeks = cal.weeks(of: october, events: [], now: october)
        XCTAssertEqual(weeks.count, 5)
        XCTAssertTrue(weeks.allSatisfy { $0.count == 7 })
        XCTAssertEqual(cal.gridRange(for: october).upperBound, cal.calendar.startOfDay(for: date("2018-11-04T12:00:00-02:00", zone)))
    }

    func testMonthGridCoversWholeWeeks() {
        let cal = calendar()
        // December 2026 starts on a Tuesday and ends on a Thursday: Sun Nov 29 ... Sat Jan 2.
        let weeks = cal.weeks(of: date("2026-12-15T12:00:00Z"), events: [], now: date("2026-12-07T08:00:00Z"))
        XCTAssertEqual(weeks.count, 5)
        XCTAssertTrue(weeks.allSatisfy { $0.count == 7 })
        XCTAssertEqual(weeks[0][0].date, date("2026-11-29T00:00:00Z"))
        XCTAssertFalse(weeks[0][0].inMonth)
        XCTAssertTrue(weeks[0][2].inMonth)
        XCTAssertEqual(weeks[4][6].date, date("2027-01-02T00:00:00Z"))
        XCTAssertEqual(weeks.flatMap { $0 }.filter(\.isToday).map(\.date), [date("2026-12-07T00:00:00Z")])
        let range = cal.gridRange(for: date("2026-12-15T12:00:00Z"))
        XCTAssertEqual(range.lowerBound, date("2026-11-29T00:00:00Z"))
        XCTAssertEqual(range.upperBound, date("2027-01-03T00:00:00Z"))
    }

    func testLayoutsOfferedByPageKind() {
        XCTAssertEqual(EventLayout.allowed(embedded: false), [.list, .grid, .calendar], "the row is for strips")
        XCTAssertEqual(EventLayout.allowed(embedded: true), [.row, .calendar], "a strip is a row or a calendar")
        XCTAssertEqual(EventLayout.initial(embedded: true, prefersCalendar: false), .row)
        XCTAssertEqual(EventLayout.initial(embedded: false, prefersCalendar: false), .list)
        XCTAssertEqual(EventLayout.allCases.filter(\.showsMonth), [.calendar])
    }

    func testUpcomingKeepsRunningAndTodaysEventsSoonestFirst() {
        let cal = calendar()
        let now = date("2026-12-07T15:00:00Z")
        let morning = event("morning", "2026-12-07T08:00:00Z", "2026-12-07T09:00:00Z")  // over, but today
        let running = event("running", "2026-12-07T14:00:00Z", "2026-12-07T16:00:00Z")
        let later = event("later", "2026-12-09T10:00:00Z", "2026-12-09T11:00:00Z")
        let yesterday = event("yesterday", "2026-12-06T10:00:00Z", "2026-12-06T11:00:00Z")
        XCTAssertEqual(cal.upcoming([later, yesterday, running, morning], now: now).map(\.id), ["morning", "running", "later"])
    }

    func testWeekAndDaySpans() {
        let cal = calendar()  // Sunday-first
        let wed = date("2026-12-09T15:30:00Z")
        XCTAssertEqual(cal.anchor(for: wed, span: .week), date("2026-12-06T00:00:00Z"))
        XCTAssertEqual(cal.anchor(for: wed, span: .day), date("2026-12-09T00:00:00Z"))
        XCTAssertEqual(cal.anchor(for: wed, span: .month), date("2026-12-01T00:00:00Z"))
        let week = cal.anchor(for: wed, span: .week)
        XCTAssertEqual(cal.range(of: week, span: .week), date("2026-12-06T00:00:00Z")..<date("2026-12-13T00:00:00Z"))
        XCTAssertEqual(cal.shifted(week, span: .week, by: -1), date("2026-11-29T00:00:00Z"))
        XCTAssertEqual(cal.shifted(date("2026-12-01T00:00:00Z"), span: .month, by: 1), date("2027-01-01T00:00:00Z"))
        let trip = event("trip", "2026-12-07T22:00:00Z", "2026-12-08T10:00:00Z")
        let days = cal.days(of: week, span: .week, events: [trip], now: wed)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days.filter { !$0.events.isEmpty }.map(\.date), [date("2026-12-07T00:00:00Z"), date("2026-12-08T00:00:00Z")])
        XCTAssertEqual(days.filter(\.isToday).map(\.date), [date("2026-12-09T00:00:00Z")])
        XCTAssertEqual(cal.days(of: cal.anchor(for: wed, span: .day), span: .day, events: [], now: wed).count, 1)
    }

    func testMondayFirstWeeksAndSymbols() {
        let cal = EventCalendar(timeZone: utc, firstWeekday: 2, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(cal.weekdaySymbols().count, 7)
        XCTAssertEqual(cal.weekdaySymbols().first, "M")
        let weeks = cal.weeks(of: date("2026-12-15T12:00:00Z"), events: [], now: date("2026-12-07T08:00:00Z"))
        XCTAssertEqual(weeks[0][0].date, date("2026-11-30T00:00:00Z"))
    }

    func testMultiDayEventsAppearOnEveryDayTheyCover() {
        let cal = calendar()
        let trip = event("trip", "2026-12-10T22:00:00Z", "2026-12-12T01:00:00Z")
        let byDay = cal.eventsByDay([trip])
        XCTAssertEqual(byDay.keys.sorted(), [date("2026-12-10T00:00:00Z"), date("2026-12-11T00:00:00Z"), date("2026-12-12T00:00:00Z")])
        let midnight = event("m", "2026-12-10T20:00:00Z", "2026-12-11T00:00:00Z")
        XCTAssertEqual(cal.eventsByDay([midnight]).keys.count, 1, "ending exactly at midnight doesn't spill")
        let bad = event("bad", "2026-12-10T20:00:00Z", "2026-12-01T00:00:00Z")
        XCTAssertEqual(cal.eventsByDay([bad]).keys.count, 1)
        let forever = event("forever", "2026-01-01T00:00:00Z", "2040-01-01T00:00:00Z")
        XCTAssertEqual(cal.eventsByDay([forever]).count, 62)
    }

    func testDaysUseTheViewersZoneNotTheEventsZone() {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        // 2026-12-10 20:00 UTC is already Dec 11 05:00 in Tokyo.
        let e = event("late", "2026-12-10T20:00:00Z", "2026-12-10T21:00:00Z", zone: "America/New_York")
        XCTAssertEqual(calendar(utc).eventsByDay([e]).keys.first, date("2026-12-10T00:00:00Z"))
        let inTokyo = EventCalendar(timeZone: tokyo, firstWeekday: 1, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(inTokyo.eventsByDay([e]).keys.first, date("2026-12-11T00:00:00+09:00", tokyo))
    }

    func testEventsOnADayAreInStartOrderAndAgendaSkipsEmptyDays() {
        let cal = calendar()
        let late = event("late", "2026-12-10T18:00:00Z", "2026-12-10T19:00:00Z")
        let early = event("early", "2026-12-10T08:00:00Z", "2026-12-10T09:00:00Z")
        let next = event("next", "2026-12-14T08:00:00Z", "2026-12-14T09:00:00Z")
        let agenda = cal.agenda([next, late, early])
        XCTAssertEqual(agenda.map(\.day), [date("2026-12-10T00:00:00Z"), date("2026-12-14T00:00:00Z")])
        XCTAssertEqual(agenda[0].events.map(\.id), ["early", "late"])
    }

    func testAgendaStartsAtTodayAndAllDayFollowsLocalMidnights() {
        let cal = calendar()
        let old = event("old", "2026-12-01T08:00:00Z", "2026-12-01T09:00:00Z")
        let today = event("today", "2026-12-07T20:00:00Z", "2026-12-07T21:00:00Z")
        let agenda = cal.agenda([old, today], from: date("2026-12-07T08:00:00Z"))
        XCTAssertEqual(agenda.map(\.day), [date("2026-12-07T00:00:00Z")], "days before today are not part of the agenda")
        XCTAssertEqual(cal.agenda([old, today]).count, 2, "without a start, every day is listed")

        // A spring-forward day is 23 hours long and a fall-back day 25: both are still "all day".
        let ny = TimeZone(identifier: "America/New_York")!
        let nyCal = calendar(ny)
        func local(_ id: String, _ start: String, _ end: String) -> FeedEvent {
            event(id, start, end, zone: "America/New_York")
        }
        XCTAssertTrue(nyCal.isAllDay(local("spring", "2026-03-08T00:00:00-05:00", "2026-03-09T00:00:00-04:00")))
        XCTAssertTrue(nyCal.isAllDay(local("fall", "2026-11-01T00:00:00-04:00", "2026-11-02T00:00:00-05:00")))
        XCTAssertTrue(nyCal.isAllDay(local("two", "2026-12-10T00:00:00-05:00", "2026-12-12T00:00:00-05:00")))
        XCTAssertFalse(nyCal.isAllDay(local("part", "2026-12-10T00:00:00-05:00", "2026-12-10T12:00:00-05:00")))
        XCTAssertFalse(nyCal.isAllDay(local("late", "2026-12-10T01:00:00-05:00", "2026-12-11T01:00:00-05:00")))
    }

    func testTimeRangeText() {
        let cal = calendar()
        XCTAssertEqual(cal.timeRange(event("a", "2026-12-10T00:00:00Z", "2026-12-11T00:00:00Z")), "All day")
        let same = cal.timeRange(event("b", "2026-12-10T09:00:00Z", "2026-12-10T10:30:00Z"))
        XCTAssertTrue(same.contains("9:00") && same.contains("10:30"), same)
        let across = cal.timeRange(event("c", "2026-12-10T22:00:00Z", "2026-12-11T01:00:00Z"))
        XCTAssertTrue(across.contains("Thu") && across.contains("Fri"), across)
        let foreign = cal.timeRange(event("d", "2026-12-10T09:00:00Z", "2026-12-10T10:00:00Z", zone: "Asia/Tokyo"))
        XCTAssertTrue(foreign.contains("GMT+9") || foreign.contains("JST"), foreign)
        let same2 = cal.timeRange(event("e", "2026-12-10T09:00:00Z", "2026-12-10T10:00:00Z", zone: "UTC"))
        XCTAssertFalse(same2.contains("("), same2)
    }
}

final class ProfileRefURLTests: XCTestCase {
    func testRoundTrip() {
        let refs: [ProfileRef] = [
            .rellm(username: "ann", host: nil), .rellm(username: "ann", host: "rellm.org"),
            .mastodon(username: "bob", instance: "mastodon.social"), .bluesky(handle: "cy.bsky.social"),
            .rellm(username: "ünï&=?", host: "x.example"),
        ]
        for ref in refs { XCTAssertEqual(ref.url.flatMap { ProfileRef(url: $0) }, ref, "\(ref)") }
    }

    func testForeignURLsAreNotProfiles() {
        XCTAssertNil(ProfileRef(url: URL(string: "https://example.com/?kind=rellm&user=x")!))
        XCTAssertNil(ProfileRef(url: URL(string: "rellm-profile://open?kind=rellm")!))
        XCTAssertNil(ProfileRef(url: URL(string: "rellm-profile://open?kind=mastodon&user=x")!))
        XCTAssertNil(ProfileRef(url: URL(string: "rellm-profile://open?kind=other&user=x")!))
    }
}

final class FeedPagerIgnoredTests: XCTestCase {
    func testAnIgnoredSourceIsNeitherShownNorLoadedNorHoldingBack() {
        var pager = FeedPager(sources: [rellmA, mastodon])
        pager.land(rellmA, posts: [post("a1", rellmA, at: 100)], next: nil)
        pager.land(mastodon, posts: [post("m9", mastodon, at: 900)], next: "more")
        XCTAssertEqual(pager.safe().map(\.sourceId), [], "m9 is at mastodon's own frontier")
        pager.ignored = [mastodon]
        XCTAssertEqual(pager.safe().map(\.sourceId), ["a1"])
        XCTAssertNil(pager.sourceToLoadNext())
        XCTAssertTrue(pager.isFinished)
        pager.ignored = []
        XCTAssertEqual(pager.sourceToLoadNext(), mastodon)
    }
}


final class TimeGridTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private func calendar() -> EventCalendar { EventCalendar(timeZone: utc, firstWeekday: 1, locale: Locale(identifier: "en_US")) }
    private func date(_ text: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: text)!
    }
    private func event(_ id: String, _ start: String, _ end: String) -> FeedEvent {
        FeedEvent(
            id: id, eventId: id, occasionId: "o", source: rellmA, author: author("u", "u", rellmA), title: id, content: [],
            startsAt: date(start), endsAt: date(end), timeZoneId: nil)
    }

    func testATimedEventIsPlacedByItsHours() {
        let day = calendar().timeGridDay(date("2026-06-10T00:00:00Z"), events: [event("a", "2026-06-10T09:30:00Z", "2026-06-10T11:00:00Z")])
        XCTAssertEqual(day.timed.count, 1)
        XCTAssertEqual(day.timed[0].startMinute, 570)
        XCTAssertEqual(day.timed[0].endMinute, 660)
        XCTAssertEqual(day.timed[0].lanes, 1)
        XCTAssertTrue(day.allDay.isEmpty)
    }

    func testAWholeDayEventGoesToTheAllDayStrip() {
        let day = calendar().timeGridDay(date("2026-06-10T00:00:00Z"), events: [event("a", "2026-06-10T00:00:00Z", "2026-06-11T00:00:00Z")])
        XCTAssertEqual(day.allDay.map(\.id), ["a"])
        XCTAssertTrue(day.timed.isEmpty)
    }

    func testAnEventPastMidnightFillsTheRestOfOneColumnAndStartsTheNext() {
        let overnight = event("n", "2026-06-10T22:00:00Z", "2026-06-11T02:00:00Z")
        let first = calendar().timeGridDay(date("2026-06-10T00:00:00Z"), events: [overnight])
        let second = calendar().timeGridDay(date("2026-06-11T00:00:00Z"), events: [overnight])
        XCTAssertEqual(first.timed.first?.startMinute, 1_320)
        XCTAssertEqual(first.timed.first?.endMinute, 1_440)
        XCTAssertEqual(second.timed.first?.startMinute, 0)
        XCTAssertEqual(second.timed.first?.endMinute, 120)
        // And not on a day it doesn't touch.
        XCTAssertTrue(calendar().timeGridDay(date("2026-06-12T00:00:00Z"), events: [overnight]).timed.isEmpty)
        // One that ends exactly at midnight stays out of the next day.
        let toMidnight = event("m", "2026-06-10T20:00:00Z", "2026-06-11T00:00:00Z")
        XCTAssertTrue(calendar().timeGridDay(date("2026-06-11T00:00:00Z"), events: [toMidnight]).timed.isEmpty)
    }

    func testOverlappingEventsShareLanesAndOthersKeepTheWholeWidth() {
        let events = [
            event("a", "2026-06-10T09:00:00Z", "2026-06-10T11:00:00Z"),
            event("b", "2026-06-10T10:00:00Z", "2026-06-10T12:00:00Z"),
            event("c", "2026-06-10T10:30:00Z", "2026-06-10T10:45:00Z"),
            event("d", "2026-06-10T13:00:00Z", "2026-06-10T14:00:00Z"),
        ]
        let items = Dictionary(uniqueKeysWithValues: calendar().timeGridDay(date("2026-06-10T00:00:00Z"), events: events).timed.map { ($0.id, $0) })
        XCTAssertEqual(items["a"]?.lane, 0)
        XCTAssertEqual(items["b"]?.lane, 1)
        XCTAssertEqual(items["c"]?.lane, 2)
        XCTAssertEqual([items["a"], items["b"], items["c"]].compactMap { $0?.lanes }, [3, 3, 3])
        XCTAssertEqual(items["d"]?.lane, 0)
        XCTAssertEqual(items["d"]?.lanes, 1)
    }

    // MARK: Events that run past midnight

    func testEventsFromSevenToSevenAreGroupedOnBothDaysAndFilledFromStartToEnd() {
        let events = (0..<12).map { event(String(format: "n%02d", $0), "2026-06-10T19:00:00Z", "2026-06-11T19:00:00Z") }
        let first = calendar().timeGridDay(date(tenthOfJune), events: events, groupingAbove: 2)
        let second = calendar().timeGridDay(date("2026-06-11T00:00:00Z"), events: events, groupingAbove: 2)
        XCTAssertEqual(first.timed.count, 1)
        XCTAssertTrue(first.timed[0].isStack)
        XCTAssertEqual(first.timed[0].stack.count, 12)
        XCTAssertEqual(first.timed[0].startMinute, 1_140)
        XCTAssertEqual(first.timed[0].endMinute, 1_440)
        XCTAssertFalse(first.timed[0].continued)
        XCTAssertEqual(second.timed.count, 1)
        XCTAssertTrue(second.timed[0].isStack)
        XCTAssertEqual(second.timed[0].stack.count, 12)
        XCTAssertEqual(second.timed[0].startMinute, 0)
        XCTAssertEqual(second.timed[0].endMinute, 1_140)
        XCTAssertTrue(second.timed[0].continued)
    }

    func testTheHoursOpenAtAnEventThatStartsNotAtAColumnItOnlyContinuesInto() {
        let events = (0..<3).map { event("n\($0)", "2026-06-10T19:00:00Z", "2026-06-11T19:00:00Z") }
        let days = [date(tenthOfJune), date("2026-06-11T00:00:00Z")].map { calendar().timeGridDay($0, events: events, groupingAbove: 2) }
        // The second day's block is at the very top of its column, but the event starts at 7 PM on the first.
        XCTAssertEqual(TimeGridDay.firstStart(of: days, skippingContinuations: true), 1_140)
        XCTAssertEqual(TimeGridDay.firstStart(of: days, skippingContinuations: false), 0)
        // Only the day it carries on into: nothing starts there, so the block's own top is all there is.
        XCTAssertEqual(TimeGridDay.firstStart(of: [days[1]], skippingContinuations: true), 0)
        XCTAssertNil(TimeGridDay.firstStart(of: [], skippingContinuations: true))
    }

    func testAGroupIsOnlyContinuedWhenEveryMemberCarriesOnFromTheDayBefore() {
        let eleventh = date("2026-06-11T00:00:00Z")
        let carried = [event("a", "2026-06-10T22:00:00Z", "2026-06-11T09:00:00Z"), event("b", "2026-06-10T21:55:00Z", "2026-06-11T09:00:00Z")]
        let both = calendar().timeGridDay(eleventh, events: carried, groupingAbove: 2)
        XCTAssertEqual(both.timed.map(\.isStack), [true])
        XCTAssertEqual(both.timed.map(\.continued), [true])
        // One that starts at midnight on this very day began here, so the group did too.
        let mixed = calendar().timeGridDay(eleventh, events: carried + [event("c", "2026-06-11T00:00:00Z", "2026-06-11T09:00:00Z")], groupingAbove: 2)
        XCTAssertEqual(mixed.timed.map(\.isStack), [true])
        XCTAssertEqual(mixed.timed.map(\.continued), [false])
    }

    // MARK: Grouping crowded days

    private let tenthOfJune = "2026-06-10T00:00:00Z"

    func testManyEventsAtTheSameTimeBecomeOneGroupWhenGroupingIsOn() {
        let events = (0..<40).map { event(String(format: "e%02d", $0), "2026-06-10T09:00:00Z", "2026-06-10T10:00:00Z") }
        let day = calendar().timeGridDay(date(tenthOfJune), events: events, groupingAbove: 2)
        XCTAssertEqual(day.timed.count, 1)
        let group = day.timed[0]
        XCTAssertTrue(group.isStack)
        XCTAssertEqual(group.stack.count, 40)
        XCTAssertEqual(group.members.map(\.id), events.map(\.id))
        XCTAssertEqual(group.event.id, "e00")
        XCTAssertEqual(group.id, "stack:e00")
        XCTAssertEqual(group.startMinute, 540)
        // It lasts as long as what it holds.
        XCTAssertEqual(group.endMinute, 600)
        XCTAssertEqual(group.lanes, 1)
    }

    func testGroupingOffKeepsEveryEventItsOwnBlock() {
        let events = (0..<12).map { event("e\($0)", "2026-06-10T09:00:00Z", "2026-06-10T10:00:00Z") }
        for maxLanes in [nil, 0] as [Int?] {
            let day = calendar().timeGridDay(date(tenthOfJune), events: events, groupingAbove: maxLanes)
            XCTAssertEqual(day.timed.count, 12)
            XCTAssertTrue(day.timed.allSatisfy { !$0.isStack && $0.lanes == 12 })
        }
    }

    func testEventsThatOnlyOverlapAndFitTheLanesAreNotGrouped() {
        // Starting half an hour apart is not "at the same time", and three lanes fit in three.
        let events = [
            event("a", "2026-06-10T09:00:00Z", "2026-06-10T11:00:00Z"),
            event("b", "2026-06-10T09:30:00Z", "2026-06-10T11:30:00Z"),
            event("c", "2026-06-10T10:00:00Z", "2026-06-10T12:00:00Z"),
        ]
        let day = calendar().timeGridDay(date(tenthOfJune), events: events, groupingAbove: 3)
        XCTAssertEqual(day.timed.count, 3)
        XCTAssertTrue(day.timed.allSatisfy { !$0.isStack && $0.lanes == 3 })
    }

    func testTwoEventsAtTheSameTimeBecomeOneGroupEvenWhenTheEndsDifferByHalfAnHour() {
        // 7pm for an hour and 7pm for an hour and a half: "2 events".
        let events = [event("short", "2026-06-10T19:00:00Z", "2026-06-10T20:00:00Z"), event("long", "2026-06-10T19:00:00Z", "2026-06-10T20:30:00Z")]
        let day = calendar().timeGridDay(date(tenthOfJune), events: events, groupingAbove: 4)
        XCTAssertEqual(day.timed.count, 1)
        XCTAssertEqual(day.timed[0].stack.map(\.id), ["long", "short"])
        XCTAssertEqual(day.timed[0].startMinute, 19 * 60)
        // It runs to the later end.
        XCTAssertEqual(day.timed[0].endMinute, 20 * 60 + 30)
    }

    func testTheToleranceIsHalfAnHourOnTheEndAndAFewMinutesOnTheStart() {
        let cal = calendar()
        let day = date(tenthOfJune)
        // Ends 31 minutes apart: two blocks, side by side.
        var events = [event("a", "2026-06-10T19:00:00Z", "2026-06-10T20:00:00Z"), event("b", "2026-06-10T19:00:00Z", "2026-06-10T20:31:00Z")]
        XCTAssertEqual(cal.timeGridDay(day, events: events, groupingAbove: 4).timed.map(\.isStack), [false, false])
        // Starts ten minutes apart: one group; eleven: two blocks.
        events = [event("a", "2026-06-10T19:00:00Z", "2026-06-10T20:00:00Z"), event("b", "2026-06-10T19:10:00Z", "2026-06-10T20:00:00Z")]
        XCTAssertEqual(cal.timeGridDay(day, events: events, groupingAbove: 4).timed.map(\.isStack), [true])
        events = [event("a", "2026-06-10T19:00:00Z", "2026-06-10T20:00:00Z"), event("b", "2026-06-10T19:11:00Z", "2026-06-10T20:00:00Z")]
        XCTAssertEqual(cal.timeGridDay(day, events: events, groupingAbove: 4).timed.map(\.isStack), [false, false])
        // Grouping off: never.
        XCTAssertEqual(cal.timeGridDay(day, events: [events[0], event("c", "2026-06-10T19:00:00Z", "2026-06-10T20:00:00Z")], groupingAbove: nil).timed.map(\.isStack), [false, false])
    }

    func testEventsAtDifferentTimesAreNotPulledIntoAGroup() {
        let events = [
            event("early", "2026-06-10T09:00:00Z", "2026-06-10T10:00:00Z"),
            event("a", "2026-06-10T19:00:00Z", "2026-06-10T20:00:00Z"),
            event("b", "2026-06-10T19:05:00Z", "2026-06-10T20:10:00Z"),
        ]
        let day = calendar().timeGridDay(date(tenthOfJune), events: events, groupingAbove: 4)
        XCTAssertEqual(day.timed.count, 2)
        XCTAssertEqual(day.timed.first { !$0.isStack }?.id, "early")
        XCTAssertEqual(day.timed.first { $0.isStack }?.stack.count, 2)
    }

    func testAQuietPartOfTheDayKeepsItsBlocksWhileTheCrowdIsGrouped() {
        var events = (0..<10).map { event("c\($0)", "2026-06-10T09:00:00Z", "2026-06-10T09:45:00Z") }
        events.append(event("lunch", "2026-06-10T12:00:00Z", "2026-06-10T13:00:00Z"))
        let day = calendar().timeGridDay(date(tenthOfJune), events: events, groupingAbove: 2)
        XCTAssertEqual(day.timed.count, 2)
        let lunch = day.timed.first { $0.id == "lunch" }
        XCTAssertEqual(lunch?.isStack, false)
        XCTAssertEqual(lunch?.lanes, 1)
        XCTAssertEqual(day.timed.first { $0.isStack }?.stack.count, 10)
    }

    func testEventsAtDifferentTimesGroupBySlotAndTheDayEndsUpWithinTheLanes() {
        // Eighteen three-hour events starting ten minutes apart: ungrouped they would be eighteen slivers side by side.
        func clock(_ minutes: Int) -> String { String(format: "2026-06-10T%02d:%02d:00Z", minutes / 60, minutes % 60) }
        let events = (0..<18).map { index in
            event(String(format: "e%02d", index), clock(9 * 60 + index * 10), clock(9 * 60 + index * 10 + 180))
        }
        let day = calendar().timeGridDay(date(tenthOfJune), events: events, groupingAbove: 2)
        XCTAssertLessThanOrEqual(day.timed.map(\.lanes).max() ?? 0, 2)
        XCTAssertLessThan(day.timed.count, events.count)
        // Nothing is lost: every event is in exactly one block.
        XCTAssertEqual(day.timed.flatMap(\.members).map(\.id).sorted(), events.map(\.id).sorted())
    }

    func testAGroupMergesIntoACoarserOneWhenFinerSlotsStillOverlap() {
        // Long events starting in different half hours of one morning: the first pass leaves too many to sit side by side.
        let events = (0..<8).map { index -> FeedEvent in
            let minutes = 9 * 60 + index * 30
            return event(
                "e\(index)", String(format: "2026-06-10T%02d:%02d:00Z", minutes / 60, minutes % 60),
                String(format: "2026-06-10T%02d:%02d:00Z", (minutes + 600) / 60, (minutes + 600) % 60))
        }
        let day = calendar().timeGridDay(date(tenthOfJune), events: events, groupingAbove: 2)
        XCTAssertLessThanOrEqual(day.timed.map(\.lanes).max() ?? 0, 2)
        XCTAssertEqual(day.timed.flatMap(\.members).count, events.count)
    }

    func testGroupingNeverChangesWhatIsInTheAllDayStrip() {
        let events = (0..<6).map { event("d\($0)", "2026-06-10T00:00:00Z", "2026-06-11T00:00:00Z") }
        let day = calendar().timeGridDay(date(tenthOfJune), events: events, groupingAbove: 2)
        XCTAssertEqual(day.allDay.count, 6)
        XCTAssertTrue(day.timed.isEmpty)
    }

    func testDaysFromAPrecomputedIndexAreTheSameAsFromTheEvents() {
        let cal = calendar()
        let events = [event("a", "2026-06-10T09:00:00Z", "2026-06-10T10:00:00Z"), event("b", "2026-06-09T22:00:00Z", "2026-06-11T02:00:00Z")]
        let now = date("2026-06-10T12:00:00Z")
        let anchor = cal.anchor(for: now, span: .week)
        XCTAssertEqual(cal.days(of: anchor, span: .week, byDay: cal.eventsByDay(events), now: now), cal.days(of: anchor, span: .week, events: events, now: now))
        XCTAssertEqual(cal.weeks(of: now, byDay: cal.eventsByDay(events), now: now), cal.weeks(of: now, events: events, now: now))
    }

    func testAnEventSpanningAClockChangeKeepsItsRealLength() throws {
        // New York fell back on 2026-11-01: 1:50 EDT to 1:40 EST (the repeated hour) is 50 minutes, not "ends before it starts".
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let cal = EventCalendar(timeZone: zone, firstWeekday: 1, locale: Locale(identifier: "en_US"))
        let item = cal.timeGridDay(
            date("2026-11-01T00:00:00-04:00"),
            events: [event("d", "2026-11-01T01:50:00-04:00", "2026-11-01T01:40:00-05:00")]).timed[0]
        XCTAssertEqual(item.endMinute - item.startMinute, 50, accuracy: 0.001)
    }

    func testAnEventAcrossASpringForwardEndsOnItsLabeledHour() throws {
        // New York jumped 2:00 -> 3:00 on 2026-03-08: 1:30 EST to 3:30 EDT lasts an hour but ends at the grid's 3:30.
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let cal = EventCalendar(timeZone: zone, firstWeekday: 1, locale: Locale(identifier: "en_US"))
        let item = cal.timeGridDay(
            date("2026-03-08T00:00:00-05:00"),
            events: [event("s", "2026-03-08T01:30:00-05:00", "2026-03-08T03:30:00-04:00")]).timed[0]
        XCTAssertEqual(item.startMinute, 90, accuracy: 0.001)
        XCTAssertEqual(item.endMinute, 210, accuracy: 0.001)
    }

    func testAShortOrInstantEventStaysTallEnoughToSeeAndNeverRunsOffTheDay() {
        let calendar = calendar()
        let short = calendar.timeGridDay(date("2026-06-10T00:00:00Z"), events: [event("s", "2026-06-10T09:00:00Z", "2026-06-10T09:05:00Z")]).timed[0]
        XCTAssertEqual(short.endMinute - short.startMinute, EventCalendar.minimumBlockMinutes)
        let late = calendar.timeGridDay(date("2026-06-10T00:00:00Z"), events: [event("l", "2026-06-10T23:50:00Z", "2026-06-10T23:55:00Z")]).timed[0]
        // It stays at its real start (23:50), cut at midnight, never moved up to look like it starts earlier.
        XCTAssertEqual(late.startMinute, 23 * 60 + 50, accuracy: 0.001)
        XCTAssertEqual(late.endMinute, 1_440)
        // Touching events don't overlap: back to back stay in one lane.
        let back = calendar.timeGridDay(
            date("2026-06-10T00:00:00Z"),
            events: [event("x", "2026-06-10T09:00:00Z", "2026-06-10T10:00:00Z"), event("y", "2026-06-10T10:00:00Z", "2026-06-10T11:00:00Z")])
        XCTAssertEqual(back.timed.map(\.lanes), [1, 1])
    }

    func testThePreviewPagesThroughTheTappedEventAndItsNeighborsInTimeOrder() {
        let events = (0..<20).map { event("e\($0)", "2026-06-\(String(format: "%02d", $0 + 1))T10:00:00Z", "2026-06-\(String(format: "%02d", $0 + 1))T11:00:00Z") }
        let window = calendar().previewWindow(of: events.reversed(), around: "e10", radius: 5)
        XCTAssertEqual(window.map(\.id), (5...15).map { "e\($0)" })
        // Near an end the window is simply shorter.
        XCTAssertEqual(calendar().previewWindow(of: events, around: "e1", radius: 5).map(\.id), (0...6).map { "e\($0)" })
        XCTAssertTrue(calendar().previewWindow(of: events, around: "nope").isEmpty)
    }

    func testAChipThatMixesEventsAndPostsSaysSo() {
        func event(_ id: String, _ source: FeedSource, by who: String) -> FeedEvent {
            FeedEvent(
                id: id, eventId: id, occasionId: "o", source: source, author: author(who, who, source), title: id, content: [],
                startsAt: Date(timeIntervalSince1970: 1), endsAt: Date(timeIntervalSince1970: 2))
        }
        let bar = Countabilibar()
        let posts = bar.counts(for: [post("1", rellmA, at: 1, by: "ann"), post("2", rellmA, at: 2, by: "ann")], sources: [rellmA])
        let events = bar.counts(for: [event("e1", rellmA, by: "ann")], sources: [rellmA])
        XCTAssertEqual(posts[0].label, "2", "one kind is just the number")
        XCTAssertEqual(events[0].label, "1")
        let merged = Countabilibar.SourceCount.merged([posts, events])
        XCTAssertEqual(merged[0].count, 3)
        XCTAssertEqual(merged[0].label, "1 event, 2 posts", "events first, as the web app words it")
        XCTAssertEqual(merged[0].authors[0].label, "1 event, 2 posts")
        XCTAssertEqual(merged[0].spoken(noun: "posts"), "1 event, 2 posts")
        XCTAssertEqual(posts[0].spoken(noun: "posts"), "2 posts")
        XCTAssertEqual(events[0].spoken(noun: "posts"), "1 event", "a Home chip with only events is not read out as posts")
        XCTAssertEqual(CountKind.spoken(total: 4, kinds: [:], noun: "posts"), "4 posts")
        XCTAssertEqual(CountKind.label(total: 5, kinds: [.event: 3, .post: 2]), "3 events, 2 posts")
        XCTAssertEqual(CountKind.label(total: 4, kinds: [:]), "4", "a hand-made count has no breakdown")
    }

    func testHomesBarMergesTheChipsOfItsPostsAndItsEvents() {
        func chip(_ source: FeedSource, _ count: Int, hidden: Bool = false, authors: [(String, Int)]) -> Countabilibar.SourceCount {
            Countabilibar.SourceCount(
                source: source, count: count, isHidden: hidden,
                authors: authors.map { Countabilibar.AuthorCount(author: author($0.0, $0.0, source), count: $0.1, isHidden: false) })
        }
        let merged = Countabilibar.SourceCount.merged([
            [chip(rellmA, 3, authors: [("ann", 2), ("bob", 1)])],
            [chip(rellmA, 2, hidden: true, authors: [("bob", 2)]), chip(rellmB, 1, authors: [("cy", 1)])],
        ])
        XCTAssertEqual(merged.map(\.source), [rellmA, rellmB])
        XCTAssertEqual(merged[0].count, 5)
        XCTAssertTrue(merged[0].isHidden)
        XCTAssertEqual(merged[0].authors.map { "\($0.author.id)\($0.count)" }, ["bob3", "ann2"])
        XCTAssertEqual(Countabilibar.SourceCount.merged([]).count, 0)
    }
}
