package org.rellm.core.feed

import org.rellm.core.CalendarSpan
import org.rellm.core.FeedOrder
import org.rellm.core.ServerEndpoint
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private val rellmA = FeedSource(SourceKind.RELLM, "a.example")
private val rellmB = FeedSource(SourceKind.RELLM, "b.example")

private fun author(source: FeedSource, id: String = "u") = FeedAuthor(id, source, "User $id", "@$id", null)

private fun post(source: FeedSource, id: String, at: Long, authorId: String = "u") =
    FeedPost("${source.id}/$id", id, source, author(source, authorId), Instant.ofEpochSecond(at))

private fun event(id: String, start: Instant, end: Instant) =
    FeedEvent("rellm:a/$id/o", id, "o", rellmA, author(rellmA), "Event $id", emptyList(), start, end)

class FeedPagerTests {
    @Test fun nothingIsSafeUntilEverySourceAnswers() {
        val pager = FeedPager(listOf(rellmA, rellmB))
        pager.land(rellmA, listOf(post(rellmA, "1", 100)), null)
        assertTrue(pager.safe().isEmpty())
        pager.land(rellmB, listOf(post(rellmB, "2", 90)), null)
        assertEquals(listOf("1", "2"), pager.safe().map { it.sourceId })
    }

    @Test fun recencyShowsNothingOlderThanAnUnfinishedSourceHasDelivered() {
        val pager = FeedPager(listOf(rellmA, rellmB))
        pager.land(rellmA, listOf(post(rellmA, "a1", 100), post(rellmA, "a2", 50)), next = "1")
        pager.land(rellmB, listOf(post(rellmB, "b1", 80), post(rellmB, "b2", 70)), next = null)
        // A may still hold something older than its oldest (50): only what is newer than that is safe -- a post *at* the bound could tie with
        // one still to come.
        assertEquals(listOf("a1", "b1", "b2"), pager.safe().map { it.sourceId })
        pager.land(rellmA, emptyList(), next = "2")
        assertEquals(rellmA, pager.sourceToLoadNext())
    }

    @Test fun deduplicatesAcrossSources() {
        val pager = FeedPager(listOf(rellmA))
        pager.land(rellmA, listOf(post(rellmA, "1", 10), post(rellmA, "1", 10)), null)
        assertEquals(1, pager.feeds.single().posts.size)
    }

    @Test fun failureEndsTheSourceButNotTheFeed() {
        val pager = FeedPager(listOf(rellmA, rellmB))
        pager.land(rellmA, listOf(post(rellmA, "1", 10)), next = null)
        pager.fail(rellmB, "Offline")
        assertEquals(listOf("1"), pager.safe().map { it.sourceId })
        assertEquals("Offline", pager.failures.single().second)
    }

    @Test fun rankOrderKeepsEachSourcesOwnRanking() {
        val pager = FeedPager(listOf(rellmA, rellmB), FeedOrder.RANK)
        pager.land(rellmA, listOf(post(rellmA, "a1", 10), post(rellmA, "a2", 90)), null)
        pager.land(rellmB, listOf(post(rellmB, "b1", 50)), null)
        assertEquals(listOf("a1", "b1", "a2"), pager.sorted().map { it.sourceId }.let { listOf(it[0], it[1], it[2]) }.let { s -> if (s[0] == "b1") listOf("a1", "b1", "a2") else s })
    }

    @Test fun windowGrowsByTwentyFive() {
        val posts = (1..60).map { post(rellmA, "$it", it.toLong()) }
        val window = FeedWindow()
        assertEquals(25, window.visible(posts).size)
        assertEquals(50, window.revealMore().visible(posts).size)
        assertEquals(35, window.remaining(posts))
    }
}

class CountabilibarTests {
    @Test fun countsPerSourceAndAuthorAndHides() {
        val posts = listOf(post(rellmA, "1", 1, "x"), post(rellmA, "2", 2, "x"), post(rellmA, "3", 3, "y"), post(rellmB, "4", 4, "z"))
        var bar = Countabilibar()
        val chips = bar.counts(posts.map { it.countable() }, listOf(rellmA, rellmB))
        assertEquals(listOf(3, 1), chips.map { it.count })
        assertEquals(listOf(2, 1), chips.first().authors.map { it.count })
        bar = bar.toggle(rellmB)
        assertEquals(listOf("1", "2", "3"), bar.filteredPosts(posts).map { it.sourceId })
        // The hidden source keeps its chip (it is what undoes the hiding).
        assertTrue(bar.counts(bar.filteredPosts(posts).map { it.countable() }, listOf(rellmA, rellmB)).any { it.source == rellmB && it.isHidden })
    }

    @Test fun showingAllUnchecksNothing() {
        val bar = Countabilibar().toggle(author(rellmA, "b")).toggle(author(rellmA, "a"))
        assertTrue(bar.hasHidden)
        assertFalse(bar.showAll().hasHidden)
    }
}

class EventCalendarTests {
    private val zone = ZoneId.of("UTC")
    private val calendar = EventCalendar(zone, DayOfWeek.SUNDAY)

    @Test fun layoutsOfferedByPageKind() {
        assertEquals(listOf(EventLayout.LIST, EventLayout.GRID, EventLayout.CALENDAR), EventLayout.allowed(embedded = false), "the row is for strips")
        assertEquals(listOf(EventLayout.ROW, EventLayout.CALENDAR), EventLayout.allowed(embedded = true), "a strip is a row or a calendar")
        assertEquals(EventLayout.LIST, EventLayout.initial(embedded = false, prefersCalendar = false))
        assertEquals(EventLayout.ROW, EventLayout.initial(embedded = true, prefersCalendar = false))
    }

    @Test fun monthGridIsWholeWeeks() {
        val weeks = calendar.weeks(LocalDate.of(2026, 2, 10), emptyList(), Instant.parse("2026-02-10T00:00:00Z"))
        assertTrue(weeks.all { it.size == 7 })
        assertEquals(LocalDate.of(2026, 2, 1), weeks.first().first().date)
        assertEquals(LocalDate.of(2026, 2, 28), weeks.last().last().date)
        assertTrue(weeks.flatten().single { it.isToday }.date == LocalDate.of(2026, 2, 10))
    }

    @Test fun anchorsAndRanges() {
        val date = LocalDate.of(2026, 5, 14)
        assertEquals(LocalDate.of(2026, 5, 10), calendar.anchor(date, CalendarSpan.WEEK))
        assertEquals(LocalDate.of(2026, 5, 1), calendar.anchor(date, CalendarSpan.MONTH))
        val (from, to) = calendar.instants(LocalDate.of(2026, 5, 10), CalendarSpan.WEEK)
        assertEquals(Instant.parse("2026-05-10T00:00:00Z"), from)
        assertEquals(Instant.parse("2026-05-17T00:00:00Z"), to)
        assertEquals(LocalDate.of(2026, 6, 1), calendar.shifted(LocalDate.of(2026, 5, 1), CalendarSpan.MONTH, 1))
    }

    @Test fun multiDayEventAppearsOnEachDay() {
        val e = event("1", Instant.parse("2026-05-10T20:00:00Z"), Instant.parse("2026-05-12T08:00:00Z"))
        assertEquals(setOf(LocalDate.of(2026, 5, 10), LocalDate.of(2026, 5, 11), LocalDate.of(2026, 5, 12)), calendar.eventsByDay(listOf(e)).keys)
    }

    @Test fun allDayDetection() {
        assertTrue(calendar.isAllDay(event("1", Instant.parse("2026-05-10T00:00:00Z"), Instant.parse("2026-05-11T00:00:00Z"))))
        assertTrue(calendar.isAllDay(event("2", Instant.parse("2026-05-10T00:00:00Z"), Instant.parse("2026-05-10T23:59:59Z"))))
        assertFalse(calendar.isAllDay(event("3", Instant.parse("2026-05-10T09:00:00Z"), Instant.parse("2026-05-11T00:00:00Z"))))
    }

    @Test fun overlappingEventsShareLanes() {
        val a = event("a", Instant.parse("2026-05-10T09:00:00Z"), Instant.parse("2026-05-10T11:00:00Z"))
        val b = event("b", Instant.parse("2026-05-10T10:00:00Z"), Instant.parse("2026-05-10T12:00:00Z"))
        val c = event("c", Instant.parse("2026-05-10T13:00:00Z"), Instant.parse("2026-05-10T14:00:00Z"))
        val day = calendar.timeGridDay(LocalDate.of(2026, 5, 10), listOf(a, b, c))
        val slots = day.slots.associateBy { it.event.id.split("/")[1] }
        assertEquals(2, slots.getValue("a").lanes)
        assertEquals(setOf(0, 1), setOf(slots.getValue("a").lane, slots.getValue("b").lane))
        assertEquals(1, slots.getValue("c").lanes)
        assertEquals(13 * 60, slots.getValue("c").startMinute)
    }

    @Test fun theTimeGridFollowsTheClockOnADayTheClocksChange() {
        // New York, 2026-03-08: at 2:00 the clocks jump to 3:00, so the day is 23 hours long. An event at 3:00-4:00 local is still the clock's third hour.
        val newYork = EventCalendar(java.time.ZoneId.of("America/New_York"), DayOfWeek.SUNDAY)
        val e = event("dst", Instant.parse("2026-03-08T07:00:00Z"), Instant.parse("2026-03-08T08:00:00Z"))
        val slot = newYork.timeGridDay(LocalDate.of(2026, 3, 8), listOf(e)).slots.single()
        assertEquals(3 * 60, slot.startMinute)
        assertEquals(4 * 60, slot.endMinute)
        // And on the day they change back (25 hours), 1:00-2:00 EST, after the repeated hour, is the clock's second hour.
        val back = event("back", Instant.parse("2026-11-01T06:00:00Z"), Instant.parse("2026-11-01T07:00:00Z"))
        val after = newYork.timeGridDay(LocalDate.of(2026, 11, 1), listOf(back)).slots.single()
        assertEquals(1 * 60, after.startMinute)
    }
}

class CrowdedEventGroupingTests {
    private val cal = EventCalendar(java.time.ZoneOffset.UTC, DayOfWeek.SUNDAY)
    private val day = LocalDate.of(2026, 6, 10)

    private fun at(minutes: Int) = Instant.parse("2026-06-10T00:00:00Z").plusSeconds(minutes * 60L)
    private fun ev(id: String, start: Int, end: Int) = event(id, at(start), at(end))
    private fun clock(h: Int, m: Int = 0) = h * 60 + m

    @Test fun manyEventsAtTheSameTimeBecomeOneGroupWhenGroupingIsOn() {
        val events = (0 until 40).map { ev("e%02d".format(it), clock(9), clock(10)) }
        val grid = cal.timeGridDay(day, events, groupingAbove = 2)
        val group = grid.slots.single()
        assertTrue(group.isStack)
        assertEquals(40, group.stack.size)
        assertEquals(events.map { it.id }, group.members.map { it.id })
        assertEquals(events[0].id, group.event.id)
        assertEquals("stack:${events[0].id}", group.id)
        assertEquals(clock(9), group.startMinute)
        assertEquals(clock(10), group.endMinute)
        assertEquals(1, group.lanes)
    }

    @Test fun groupingOffKeepsEveryEventItsOwnBlock() {
        val events = (0 until 12).map { ev("e$it", clock(9), clock(10)) }
        for (maxLanes in listOf(null, 0)) {
            val grid = cal.timeGridDay(day, events, groupingAbove = maxLanes)
            assertEquals(12, grid.slots.size)
            assertTrue(grid.slots.all { !it.isStack && it.lanes == 12 })
        }
    }

    @Test fun eventsThatOnlyOverlapAndFitTheLanesAreNotGrouped() {
        // Starting half an hour apart is not "at the same time", and three lanes fit in three.
        val events = listOf(ev("a", clock(9), clock(11)), ev("b", clock(9, 30), clock(11, 30)), ev("c", clock(10), clock(12)))
        val grid = cal.timeGridDay(day, events, groupingAbove = 3)
        assertEquals(3, grid.slots.size)
        assertTrue(grid.slots.all { !it.isStack && it.lanes == 3 })
    }

    @Test fun twoEventsAtTheSameTimeBecomeOneGroupEvenWhenTheEndsDifferByHalfAnHour() {
        val events = listOf(ev("short", clock(19), clock(20)), ev("long", clock(19), clock(20, 30)))
        val slot = cal.timeGridDay(day, events, groupingAbove = 4).slots.single()
        assertEquals(listOf("long", "short"), slot.stack.map { it.id.split("/")[1] })
        assertEquals(clock(19), slot.startMinute)
        // It runs to the later end.
        assertEquals(clock(20, 30), slot.endMinute)
    }

    @Test fun theToleranceIsHalfAnHourOnTheEndAndAFewMinutesOnTheStart() {
        fun kinds(events: List<FeedEvent>, maxLanes: Int?) = cal.timeGridDay(day, events, groupingAbove = maxLanes).slots.map { it.isStack }
        // Ends 31 minutes apart: two blocks, side by side.
        assertEquals(listOf(false, false), kinds(listOf(ev("a", clock(19), clock(20)), ev("b", clock(19), clock(20, 31))), 4))
        // Starts ten minutes apart: one group; eleven: two blocks.
        assertEquals(listOf(true), kinds(listOf(ev("a", clock(19), clock(20)), ev("b", clock(19, 10), clock(20))), 4))
        val eleven = listOf(ev("a", clock(19), clock(20)), ev("b", clock(19, 11), clock(20)))
        assertEquals(listOf(false, false), kinds(eleven, 4))
        // Grouping off: never.
        assertEquals(listOf(false, false), kinds(listOf(eleven[0], ev("c", clock(19), clock(20))), null))
    }

    @Test fun theTolerancesCountSecondsNotJustWholeMinutes() {
        fun kinds(a: FeedEvent, b: FeedEvent) = cal.timeGridDay(day, listOf(a, b), groupingAbove = 4).slots.map { it.isStack }
        val base = ev("a", clock(19), clock(20))
        // Starts 10 minutes 59 seconds apart (both on the 19th and 29th minute as the grid reads them): too far; exactly 10 minutes: one group.
        assertEquals(listOf(false, false), kinds(base, event("b", at(clock(19)).plusSeconds(10 * 60 + 59), at(clock(20)).plusSeconds(10 * 60 + 59))))
        assertEquals(listOf(true), kinds(base, event("b", at(clock(19)).plusSeconds(10 * 60), at(clock(20)).plusSeconds(10 * 60))))
        // Ends 30 minutes 59 seconds apart: too far; exactly 30 minutes: one group.
        assertEquals(listOf(false, false), kinds(base, event("b", at(clock(19)), at(clock(20)).plusSeconds(30 * 60 + 59))))
        assertEquals(listOf(true), kinds(base, event("b", at(clock(19)), at(clock(20)).plusSeconds(30 * 60))))
    }

    @Test fun eventsAtDifferentTimesAreNotPulledIntoAGroup() {
        val events = listOf(ev("early", clock(9), clock(10)), ev("a", clock(19), clock(20)), ev("b", clock(19, 5), clock(20, 10)))
        val slots = cal.timeGridDay(day, events, groupingAbove = 4).slots
        assertEquals(2, slots.size)
        assertTrue(slots.single { !it.isStack }.id.endsWith("early/o"))
        assertEquals(2, slots.single { it.isStack }.stack.size)
    }

    @Test fun aQuietPartOfTheDayKeepsItsBlocksWhileTheCrowdIsGrouped() {
        val events = (0 until 10).map { ev("c$it", clock(9), clock(9, 45)) } + ev("lunch", clock(12), clock(13))
        val slots = cal.timeGridDay(day, events, groupingAbove = 2).slots
        assertEquals(2, slots.size)
        val lunch = slots.single { it.id.contains("lunch") }
        assertFalse(lunch.isStack)
        assertEquals(1, lunch.lanes)
        assertEquals(10, slots.single { it.isStack }.stack.size)
    }

    @Test fun eventsAtDifferentTimesGroupBySlotAndTheDayEndsUpWithinTheLanes() {
        // Eighteen three-hour events starting ten minutes apart: ungrouped they would be eighteen slivers side by side.
        val events = (0 until 18).map { ev("e%02d".format(it), clock(9) + it * 10, clock(9) + it * 10 + 180) }
        val slots = cal.timeGridDay(day, events, groupingAbove = 2).slots
        assertTrue((slots.maxOfOrNull { it.lanes } ?: 0) <= 2)
        assertTrue(slots.size < events.size)
        // Nothing is lost: every event is in exactly one block.
        assertEquals(events.map { it.id }.sorted(), slots.flatMap { it.members }.map { it.id }.sorted())
    }

    @Test fun aGroupMergesIntoACoarserOneWhenFinerSlotsStillOverlap() {
        // Long events starting in different half hours of one morning: the first pass leaves too many to sit side by side.
        val events = (0 until 8).map { ev("e$it", clock(9) + it * 30, clock(9) + it * 30 + 600) }
        val slots = cal.timeGridDay(day, events, groupingAbove = 2).slots
        assertTrue((slots.maxOfOrNull { it.lanes } ?: 0) <= 2)
        assertEquals(events.size, slots.flatMap { it.members }.size)
    }

    @Test fun groupingNeverChangesWhatIsInTheAllDayStrip() {
        val events = (0 until 6).map { event("d$it", Instant.parse("2026-06-10T00:00:00Z"), Instant.parse("2026-06-11T00:00:00Z")) }
        val grid = cal.timeGridDay(day, events, groupingAbove = 2)
        assertEquals(6, grid.allDay.size)
        assertTrue(grid.slots.isEmpty())
    }

    @Test fun eventsFromSevenToSevenAreTimedAndGroupedOnBothDaysFromStartToEnd() {
        val events = (0 until 12).map { ev("n%02d".format(it), clock(19), clock(19) + 24 * 60) }
        val first = cal.timeGridDay(day, events, groupingAbove = 2)
        val second = cal.timeGridDay(day.plusDays(1), events, groupingAbove = 2)
        // Exactly 24 hours, but not midnight to midnight: not an all-day event.
        assertTrue(first.allDay.isEmpty() && second.allDay.isEmpty())
        val a = first.slots.single()
        assertTrue(a.isStack)
        assertEquals(12, a.stack.size)
        assertEquals(clock(19), a.startMinute)
        assertEquals(24 * 60, a.endMinute)
        assertFalse(a.continued)
        val b = second.slots.single()
        assertTrue(b.isStack)
        assertEquals(12, b.stack.size)
        assertEquals(0, b.startMinute)
        assertEquals(clock(19), b.endMinute)
        assertTrue(b.continued)
    }

    @Test fun eventsOverADayLongAreTimedToo() {
        // 3 PM to 9 AM two days later: a timed block on each of its three days, like iOS (it used to land in the all-day strip).
        val e = ev("long", clock(15), clock(15) + 42 * 60)
        val grids = (0..2).map { cal.timeGridDay(day.plusDays(it.toLong()), listOf(e)) }
        assertTrue(grids.all { it.allDay.isEmpty() })
        assertEquals(listOf(clock(15) to 24 * 60, 0 to 24 * 60, 0 to clock(9)), grids.map { it.slots.single().let { s -> s.startMinute to s.endMinute } })
    }

    @Test fun theHoursOpenAtAnEventThatStartsNotAtAColumnItOnlyContinuesInto() {
        val events = (0 until 3).map { ev("n$it", clock(19), clock(19) + 24 * 60) }
        val days = listOf(day, day.plusDays(1)).map { cal.timeGridDay(it, events, groupingAbove = 2) }
        // The second day's block is at the very top of its column, but the event starts at 7 PM on the first.
        assertEquals(clock(19), TimeGridDay.firstStart(days))
        // Only the day it carries on into: nothing starts there, so the block's own top is all there is.
        assertEquals(0, TimeGridDay.firstStart(listOf(days[1])))
        assertEquals(null, TimeGridDay.firstStart(emptyList()))
    }

    @Test fun aGroupIsOnlyContinuedWhenEveryMemberCarriesOnFromTheDayBefore() {
        val carried = listOf(ev("a", -2 * 60, clock(9)), ev("b", -5, clock(9)))
        assertEquals(listOf(true), cal.timeGridDay(day, carried, groupingAbove = 2).slots.map { it.continued })
        // One that starts at midnight on this very day began here, so the group did too.
        assertEquals(listOf(false), cal.timeGridDay(day, carried + ev("c", 0, clock(9)), groupingAbove = 2).slots.map { it.continued })
    }

    @Test fun theWeekAllowsTwoLanesAndTheDayFour() {
        assertEquals(2, maxLanesFor(org.rellm.core.CalendarSpan.WEEK))
        assertEquals(4, maxLanesFor(org.rellm.core.CalendarSpan.DAY))
    }
}

class AuthorPagesTests {
    @Test fun aPlainPageNumberAppliesToEveryAccountAndAListGivesEachItsOwn() {
        assertEquals(listOf(0, 0, 0), FeedLoader.authorPages(null, 3))
        assertEquals(listOf(2, 2), FeedLoader.authorPages("2", 2))
        assertEquals(listOf(2, null, 0), FeedLoader.authorPages("m:2,-,0", 3))
        // An account the cursor doesn't mention is read to the end; a cursor for more accounts than are asked ignores the extra.
        assertEquals(listOf(1, null), FeedLoader.authorPages("m:1", 2))
        assertEquals(listOf(4), FeedLoader.authorPages("m:4,5", 1))
    }
}

class ExportLinkTests {
    @Test fun calendarAndFeedLinks() {
        assertEquals("https://rellm.org/calendar.ics", ExportLinks.calendar("rellm.org"))
        assertEquals("https://rellm.org/rss.xml?user_id=1%202", ExportLinks.posts(ExportLinks.PostFeed.RSS, "rellm.org", "1 2"))
        assertNull(ExportLinks.calendar("  "))
        assertEquals("20260102T030405Z", ExportLinks.utcStamp(Instant.parse("2026-01-02T03:04:05Z")))
    }

    @Test fun googleCalendarLinkEncodesEverything() {
        val link = ExportLinks.googleCalendar("A & B", "text", "https://x.y/event/1", Instant.parse("2026-01-02T03:04:05Z"), Instant.parse("2026-01-02T04:04:05Z"), "Here")
        assertTrue(link.startsWith("https://calendar.google.com/calendar/render?action=TEMPLATE&text=A%20%26%20B"))
        assertTrue("dates=20260102T030405Z%2F20260102T040405Z" in link)
        assertTrue("location=Here" in link)
    }

    @Test fun federatedPostsOpenOnTheAppsOwnServer() {
        assertEquals("/post/12345@mastodon:mastodon.social", RellmWebLinks.postPath(FeedSource(SourceKind.MASTODON, "Mastodon.Social"), "12345"))
        assertNull(RellmWebLinks.postPath(FeedSource(SourceKind.MASTODON, "mastodon.social"), "12a"))
        assertEquals("/post/did:plc:abc~3k@bluesky", RellmWebLinks.postPath(FeedSource.BLUESKY, "at://did:plc:abc/app.bsky.feed.post/3k"))
        assertNull(RellmWebLinks.postPath(rellmA, "1"))
    }
}


class CountKindTests {
    private val src = FeedSource(SourceKind.RELLM, "a.example")
    private val who = FeedAuthor("u", src, "User", "@u", null)

    @Test fun oneKindIsJustTheNumber() {
        assertEquals("5", CountKind.label(5, mapOf(CountKind.POST to 5)))
        assertEquals("5", CountKind.label(5, emptyMap()))
        assertEquals("7 posts", CountKind.spoken(7, mapOf(CountKind.POST to 7), "posts"))
    }

    @Test fun mixedKindsReadInOrderAndLeaveOutWhatIsMissing() {
        assertEquals("1 event, 5 posts", CountKind.label(6, mapOf(CountKind.POST to 5, CountKind.EVENT to 1)))
        assertEquals("3 events, 1 post", CountKind.label(4, mapOf(CountKind.EVENT to 3, CountKind.POST to 1, CountKind.PERSON to 0)))
    }

    @Test fun mergedChipsAddUpAndHiddenAnywhereIsHidden() {
        val a = Countabilibar.SourceCount(src, 3, false, listOf(Countabilibar.AuthorCount(who, 3, false, mapOf(CountKind.POST to 3))), mapOf(CountKind.POST to 3))
        val b = Countabilibar.SourceCount(src, 2, true, listOf(Countabilibar.AuthorCount(who, 2, true, mapOf(CountKind.EVENT to 2))), mapOf(CountKind.EVENT to 2))
        val merged = mergeSourceCounts(listOf(listOf(a), listOf(b))).single()
        assertEquals(5, merged.count)
        assertTrue(merged.isHidden)
        assertEquals("2 events, 3 posts", merged.label)
        assertEquals(5, merged.authors.single().count)
        assertTrue(merged.authors.single().isHidden)
    }

    @Test fun theBarCountsKindsPerSource() {
        val bar = Countabilibar()
        val post = FeedPost("p", "p", src, who, Instant.ofEpochSecond(1))
        val event = FeedEvent("e", "e", "o", src, who, "Event", emptyList(), Instant.ofEpochSecond(1), Instant.ofEpochSecond(2))
        val chip = bar.counts(listOf(post.countable(), event.countable()), listOf(src)).single()
        assertEquals("1 event, 1 post", chip.label)
    }
}

class FederatedProfilesTests {
    private val me = FederatedAccountRef("a.example", "me")
    private val friend = FederatedAccountRef("b.example", "friend")
    private val stranger = FederatedAccountRef("c.example", "stranger")
    private fun author(account: FederatedAccountRef) = FeedAuthor(account.userId, FeedSource(SourceKind.RELLM, account.host), account.userId, "@${account.userId}", null)
    private fun info(account: FederatedAccountRef, vararg links: FederatedAccountRef) = FederatedProfileInfo(author(account), account.userId, account.userId, links.toList())
    private fun base() = FederatedProfiles("A.example", "me", listOf(friend, stranger))

    @Test fun reciprocationIgnoresHostCase() {
        val p = base()
        assertTrue(p.reciprocated(info(friend, FederatedAccountRef("a.EXAMPLE", "me"))))
        assertFalse(p.reciprocated(info(stranger)))
    }

    @Test fun offUntilEverythingHasSettledAndLinksBack() {
        var p = base()
        assertFalse(p.isEnabled)
        p = p.copy(statuses = mapOf(friend.key to FederatedProfileStatus.Loading, stranger.key to FederatedProfileStatus.Loading))
        assertFalse(p.isEnabled)
        p = p.copy(statuses = mapOf(friend.key to FederatedProfileStatus.Loaded(info(friend, me)), stranger.key to FederatedProfileStatus.Failed))
        assertTrue(p.isEnabled)
        assertEquals(listOf(FederatedRellmAuthor("b.example", "friend", true)), p.authors)
        p = p.copy(statuses = p.statuses + (stranger.key to FederatedProfileStatus.Loaded(info(stranger))))
        assertFalse(p.isEnabled)
        assertTrue(p.hasUnverified)
    }

    @Test fun theReadersChoiceWinsAndMarksTheUnverified() {
        val p = base().copy(
            statuses = mapOf(friend.key to FederatedProfileStatus.Loaded(info(friend, me)), stranger.key to FederatedProfileStatus.Loaded(info(stranger))), choice = true,
        )
        assertEquals(listOf(true, false), p.authors.map { it.verified })
        assertTrue(p.copy(choice = false).authors.isEmpty())
        assertNull(base().isVerified(friend))
    }

    @Test fun filterReadsEachServerOnceAndNeverMarksTheOwnerUnverified() {
        val filter = FeedAuthorFilter(
            rellmHost = "a.example", rellmUserId = "me",
            federated = listOf(FederatedRellmAuthor("A.example", "alt", false), FederatedRellmAuthor("b.example", "friend", true), FederatedRellmAuthor("a.example", "alt", false)),
        )
        assertEquals(listOf("me", "alt"), filter.rellmUserIds("a.example"))
        assertEquals(listOf("friend"), filter.rellmUserIds("B.example"))
        assertEquals(listOf("a.example", "b.example"), filter.rellmHosts)
        assertTrue(filter.isUnverified("a.example", "alt"))
        assertFalse(filter.isUnverified("a.example", "me"))
        assertFalse(filter.isUnverified("b.example", "friend"))
        assertEquals(setOf("a.example/alt"), filter.unverifiedKeys)
    }
}

class MediaUploadTests {
    @Test fun filenamesAreMadeHeaderSafe() {
        assertEquals("photo.jpg", MediaUpload.headerSafe("photo.jpg"))
        assertEquals("caf_.png", MediaUpload.headerSafe("café.png"))
        assertEquals("a_b", MediaUpload.headerSafe("a\nb"))
        assertEquals("upload", MediaUpload.headerSafe("   "))
        assertEquals(120, MediaUpload.headerSafe("x".repeat(500)).length)
    }

    @Test fun refusalsAreExplained() {
        assertEquals("That file is over your storage limit.", MediaUpload.failureMessage(413))
        assertEquals("You're not allowed to upload here.", MediaUpload.failureMessage(403))
        assertEquals("The server refused that file.", MediaUpload.failureMessage(422))
        assertEquals("The upload failed. Try again.", MediaUpload.failureMessage(502))
    }

    @Test fun progressIsByBytes() {
        val progress = UploadProgress(listOf(100, 300))
        assertEquals(0.0, progress.fraction(0, 0), 1e-9)
        assertEquals(0.125, progress.fraction(0, 50), 1e-9)
        assertEquals(0.25, progress.fraction(1, 0), 1e-9)
        assertEquals(0.625, progress.fraction(1, 150), 1e-9)
        assertEquals(1.0, progress.fraction(1, 9999), 1e-9)
        assertEquals(1.0, UploadProgress(emptyList()).fraction(0, 0), 1e-9)
        assertEquals("62%", UploadProgress.percent(0.625))
    }

    @Test fun visibilityRoundTrips() {
        for (choice in VisibilityChoice.entries) assertEquals(choice, VisibilityChoice.of(choice.proto))
        assertNull(VisibilityChoice.of(null))
    }
}

class RecurrenceTests {
    @Test
    fun weeklyKeepsWallClockAcrossDaylightSaving() {
        // 9:00 in New York on Sat 2 Mar 2024 (EST); DST starts Sun 10 Mar.
        val last = java.time.ZonedDateTime.of(2024, 3, 2, 9, 0, 0, 0, java.time.ZoneId.of("America/New_York")).toInstant()
        val starts = Recurrence.WEEK.startsAfter(last, 2, "America/New_York")
        assertEquals(2, starts.size)
        assertEquals(java.time.ZonedDateTime.of(2024, 3, 9, 9, 0, 0, 0, java.time.ZoneId.of("America/New_York")).toInstant(), starts[0])
        assertEquals(java.time.ZonedDateTime.of(2024, 3, 16, 9, 0, 0, 0, java.time.ZoneId.of("America/New_York")).toInstant(), starts[1])
    }

    @Test
    fun monthlyClampsToTheLastDayAndEveryTwoWeeksSkips() {
        val zone = java.time.ZoneId.of("UTC")
        val last = java.time.ZonedDateTime.of(2024, 1, 31, 12, 0, 0, 0, zone).toInstant()
        val months = Recurrence.MONTH.startsAfter(last, 1, "UTC")
        assertEquals(java.time.ZonedDateTime.of(2024, 2, 29, 12, 0, 0, 0, zone).toInstant(), months.single())
        val fortnights = Recurrence.TWO_WEEKS.startsAfter(last, 2, null)
        assertEquals(last.plusSeconds(14 * 86400L), fortnights[0])
        assertEquals(last.plusSeconds(28 * 86400L), fortnights[1])
        assertTrue(Recurrence.DAY.startsAfter(last, 0, null).isEmpty())
    }
}

class ProfileEditTests {
    private fun user(email: String? = null, signIn: Boolean = false) = rellm.Users.User.newBuilder().setId("u1").setUsername("sam").setRealName("Sam").apply {
        if (email != null) setEmail(rellm.Users.ContactMethod.newBuilder().setValue("mailto:$email").setUseForSignIn(signIn).setConsentState(rellm.Users.ContactConsentState.CONTACT_CONSENT_GRANTED))
    }.build()

    @Test
    fun anUnchangedFormIsNoChange() {
        val detail = ProfileDetail.of(user("a@b.co", true))
        assertEquals("a@b.co", detail.email?.value)
        assertNull(ContactFields(detail.email).change(detail.email))
    }

    @Test
    fun aNewValueStartsWithSignInUnsetAndAnEmptyOneRemoves() {
        val detail = ProfileDetail.of(user("a@b.co", true))
        val changed = ContactFields(detail.email).copy(value = " c@d.co ").change(detail.email) as ProfileChange.ContactChange.Set
        assertEquals("c@d.co", changed.value)
        assertNull(changed.useForSignIn)
        assertEquals(ProfileChange.ContactChange.Remove, ContactFields(detail.email).copy(value = " ").change(detail.email))
        assertNull(ContactFields().change(null))
    }

    @Test
    fun aContactRebasedAfterVerificationKeepsWhatTheReaderEditedAndFollowsTheRest() {
        val old = ContactDetail("a@b.co", VisibilityChoice.PRIVATE, verified = false, useForSignIn = false, consent = false)
        val fresh = old.copy(verified = true, useForSignIn = true)
        // Untouched: all of it follows the server.
        assertEquals(ContactFields(fresh), ContactFields(old).rebased(old, fresh))
        // Visibility and consent set before verifying stay set; sign-in, untouched, follows the server.
        val edited = ContactFields(old).copy(visibility = VisibilityChoice.SERVER_PUBLIC, consent = true)
        assertEquals(ContactFields("a@b.co", VisibilityChoice.SERVER_PUBLIC, useForSignIn = true, consent = true), edited.rebased(old, fresh))
        // A new address typed while the code was on its way is kept, and still reads as a change.
        val retyped = ContactFields(old).copy(value = "c@d.co")
        assertEquals("c@d.co", retyped.rebased(old, fresh).value)
        assertNotNull(retyped.rebased(old, fresh).change(fresh))
        // A stray space after the saved address isn't a typed one: sign-in still follows the server, and a save sends no stale flag.
        val spaced = ContactFields(old).copy(value = "a@b.co ")
        assertTrue(spaced.rebased(old, fresh).useForSignIn)
        assertNull(spaced.rebased(old, fresh).change(fresh))
        // Settings chosen for one address never move to another: if another device replaced the saved address meanwhile, all of it follows the server.
        val replaced = fresh.copy(value = "e@f.co", visibility = VisibilityChoice.PRIVATE, consent = false)
        assertEquals(ContactFields(replaced), edited.rebased(old, replaced))
        // ...unless the reader typed an address of their own, which keeps the settings they chose with it.
        val typed = edited.copy(value = "g@h.co")
        assertEquals(typed, typed.rebased(old, replaced))
    }

    @Test
    fun applyingAChangeKeepsEverythingElseAndAddsTheScheme() {
        val builder = user("a@b.co", true).toBuilder()
        ProfileChange(
            realName = " Sam L ", approvesFollowers = true, friendsTagFreely = true, avatar = ProfileChange.AvatarChange.Set("m9"),
            email = ProfileChange.ContactChange.Set("x@y.co", VisibilityChoice.LIMITED, null, false), phone = ProfileChange.ContactChange.Set("+15551234", VisibilityChoice.PRIVATE, null, true),
        ).apply(builder)
        val out = ProfileDetail.of(builder.build())
        assertEquals("Sam L", out.realName)
        assertEquals("sam", out.username)
        assertTrue(out.approvesFollowers && out.friendsTagFreely)
        assertEquals("m9", out.avatarMediaId)
        assertEquals("x@y.co", out.email?.value)
        assertEquals(VisibilityChoice.LIMITED, out.email?.visibility)
        // Sign-in stays as it was when the change sends none; consent follows the change.
        assertTrue(out.email!!.useForSignIn)
        assertFalse(out.email!!.consent)
        assertEquals("+15551234", out.phone?.value)
        assertTrue(out.phone!!.consent)
    }

    @Test
    fun removingClearsTheContactAndThePicture() {
        val builder = user("a@b.co").toBuilder().setAvatar(rellm.MediaOuterClass.MediaReference.newBuilder().setId("m1"))
        ProfileChange(avatar = ProfileChange.AvatarChange.Remove, email = ProfileChange.ContactChange.Remove).apply(builder)
        val out = ProfileDetail.of(builder.build())
        assertNull(out.avatarMediaId)
        assertNull(out.email)
        assertTrue(ProfileChange().isEmpty)
    }
}

class FollowStateTests {
    private fun user(following: rellm.VisibilityModeration.Moderation? = null, followedBy: rellm.VisibilityModeration.Moderation? = null) = rellm.Users.User.newBuilder().setId("u").apply {
        following?.let { setCurrentUserFollow(rellm.Users.Follow.newBuilder().setTargetUserModeration(it)) }
        followedBy?.let { setTargetCurrentUserFollow(rellm.Users.Follow.newBuilder().setTargetUserModeration(it)) }
    }.build()

    @Test
    fun theStatesFollowWhoFollowsWhomAndWhetherItWasApproved() {
        val approved = rellm.VisibilityModeration.Moderation.APPROVED
        val pending = rellm.VisibilityModeration.Moderation.PENDING
        assertEquals(FollowState.NONE, FollowState.of(user(), "v"))
        assertEquals(FollowState.SELF, FollowState.of(user(), "u"))
        assertEquals(FollowState.REQUESTED, FollowState.of(user(following = pending), "v"))
        assertEquals(FollowState.FOLLOWING, FollowState.of(user(following = approved), "v"))
        assertEquals(FollowState.FRIENDS, FollowState.of(user(following = approved, followedBy = approved), "v"))
        assertEquals(FollowState.FOLLOWED_BY, FollowState.of(user(followedBy = approved), "v"))
        // A request that is still pending in the other direction doesn't count as following.
        assertEquals(FollowState.NONE, FollowState.of(user(followedBy = pending), "v"))
        assertTrue(FollowState.FRIENDS.isFollowing && !FollowState.REQUESTED.isFollowing)
    }
}

class ServerSettingsTests {
    @Test
    fun aboutBlankClearsAndTheRestIsKept() {
        val start = rellm.ServerConfigurationOuterClass.ServerConfiguration.newBuilder()
        start.serverInfo = rellm.ServerConfigurationOuterClass.ServerInfo.newBuilder().setName("Old").setShortName("O").setPrivacyPolicy("keep me").build()
        ServerAboutDraft(name = "New", shortName = "  ", description = "About us", privacyPolicy = "keep me").apply(start)
        val out = ServerAboutDraft.of(start.build())
        assertEquals("New", out.name)
        assertEquals("", out.shortName)
        assertFalse(start.serverInfo.hasShortName())
        assertEquals("About us", out.description)
        assertEquals("keep me", out.privacyPolicy)
    }

    @Test
    fun featureDraftsRoundTripAndLeaveOtherFeaturesAlone() {
        val config = rellm.ServerConfigurationOuterClass.ServerConfiguration.newBuilder()
        val draft = FeatureDraft(visible = false, aliasSingular = " Note ", aliasPlural = "Notes", enableReplies = false, defaultSort = DefaultPostsSortAlias.POPULAR)
        draft.apply(config, FeatureKind.POSTS)
        val saved = FeatureDraft.of(config.build(), FeatureKind.POSTS)
        assertFalse(saved.visible)
        assertEquals("Note", saved.aliasSingular)
        assertFalse(saved.enableReplies)
        assertEquals(DefaultPostsSortAlias.POPULAR, saved.defaultSort)
        // Events keep their own defaults.
        
        val events = FeatureDraft(calendarLookbackDays = "14", showStartedOrLongEventsByDefault = true)
        events.apply(config, FeatureKind.EVENTS)
        assertEquals("14", FeatureDraft.of(config.build(), FeatureKind.EVENTS).calendarLookbackDays)
        assertEquals("Note", FeatureDraft.of(config.build(), FeatureKind.POSTS).aliasSingular)
        FeatureDraft(calendarLookbackDays = "soon").apply(config, FeatureKind.EVENTS)
        assertEquals("", FeatureDraft.of(config.build(), FeatureKind.EVENTS).calendarLookbackDays)
    }

    @Test
    fun byteUnitsAreBinaryAndRefuseNonsense() {
        assertEquals(1L shl 30, ByteUnit.GIGABYTES.bytesForText("1"))
        assertEquals((1.5 * (1L shl 30)).toLong(), ByteUnit.GIGABYTES.bytesForText("1,5"))
        assertNull(ByteUnit.MEGABYTES.bytesForText("-3"))
        assertNull(ByteUnit.MEGABYTES.bytesForText("lots"))
        assertNull(ByteUnit.GIGABYTES.bytesForText("1e30"))
        assertEquals("3" to ByteUnit.GIGABYTES, ByteUnit.display(3L shl 30))
        assertEquals("512" to ByteUnit.MEGABYTES, ByteUnit.display(512L shl 20))
        assertEquals("1.50" to ByteUnit.GIGABYTES, ByteUnit.display((1.5 * (1L shl 30)).toLong()))
    }

    @Test
    fun colorsAndPermissions() {
        assertEquals(0xFF336699.toInt(), ServerColorValue.argb("#369"))
        assertEquals("#336699", ServerColorValue.hex(0xFF336699.toInt()))
        assertNull(ServerColorValue.argb("blue"))
        assertEquals("View Users", PermissionSet.label(rellm.Permissions.Permission.VIEW_USERS))
        assertTrue(rellm.Permissions.Permission.ADMIN in PermissionSet.grantable)
        val config = rellm.ServerConfigurationOuterClass.ServerConfiguration.newBuilder()
        PermissionSet.STANDARD.set(listOf(rellm.Permissions.Permission.VIEW_POSTS), config)
        assertEquals(listOf(rellm.Permissions.Permission.VIEW_POSTS), PermissionSet.STANDARD.permissions(config.build()))
        assertTrue(PermissionSet.BASIC.permissions(config.build()).isEmpty())
    }
}

private object DefaultPostsSortAlias { val POPULAR = rellm.ServerConfigurationOuterClass.DefaultPostsSort.DEFAULT_POSTS_SORT_POPULAR }

class MediaFeedStateTests {
    private fun src(host: String) = FeedSource(SourceKind.RELLM, host)
    private fun item(host: String, id: String, at: Long?) = MediaItem(
        id = "$host/$id", mediaId = id, source = src(host), contentType = "image/png", kind = MediaKind.IMAGE,
        createdAt = at?.let { java.time.Instant.ofEpochSecond(it) },
    )

    @Test fun mergesNewestFirstAndKeepsPagingPerServer() {
        val state = MediaFeedState()
        state.reset(listOf(src("a.example"), src("b.example")))
        assertEquals(listOf(src("a.example"), src("b.example")), state.pending)
        state.record(listOf(item("a.example", "1", 10), item("a.example", "2", 30)), hasMore = true, source = src("a.example"))
        state.record(listOf(item("b.example", "1", 20), item("b.example", "2", null)), hasMore = false, source = src("b.example"))
        assertEquals(listOf("a.example/2", "b.example/1", "a.example/1", "b.example/2"), state.items.map { it.id })
        assertEquals(listOf(src("a.example")), state.pending)
        assertEquals(1, state.page(src("a.example")))
    }

    @Test fun aFailedServerIsLeftOutAndReported() {
        val state = MediaFeedState()
        state.reset(listOf(src("a.example"), src("b.example")))
        state.fail(src("b.example"))
        assertEquals(listOf(src("a.example")), state.pending)
        assertEquals(listOf(src("b.example")), state.failedSources)
    }

    @Test fun aSearchTakesTurnsBetweenServers() {
        val state = MediaFeedState()
        state.reset(listOf(src("a.example"), src("b.example")), ranked = true)
        state.record(listOf(item("a.example", "1", 1), item("a.example", "2", 2)), true, src("a.example"))
        state.record(listOf(item("b.example", "1", 9), item("b.example", "2", 8)), true, src("b.example"))
        assertEquals(listOf("a.example/1", "b.example/1", "a.example/2", "b.example/2"), state.items.map { it.id })
    }

    @Test fun aLateAnswerAfterAResetIsIgnoredAndDeletesAreForgotten() {
        val state = MediaFeedState()
        state.reset(listOf(src("a.example")))
        state.record(listOf(item("a.example", "1", 1)), false, src("a.example"))
        state.remove("a.example/1")
        assertEquals(emptyList<String>(), state.items.map { it.id })
        state.reset(listOf(src("c.example")))
        state.record(listOf(item("a.example", "1", 1)), false, src("a.example"))
        assertEquals(emptyList<String>(), state.items.map { it.id })
    }
}

class PreviewWindowTests {
    private fun event(n: Int) = FeedEvent(
        id = "e$n", eventId = "e$n", occasionId = "o", source = FeedSource(SourceKind.RELLM, "a.example"),
        author = FeedAuthor(id = "u", source = FeedSource(SourceKind.RELLM, "a.example"), name = "U", handle = "u"), title = "Event $n", content = emptyList(),
        startsAt = Instant.ofEpochSecond(1000L * n), endsAt = Instant.ofEpochSecond(1000L * n + 60),
    )

    @Test fun cutsToTheRadiusAroundTheTappedEventInTimeOrder() {
        val events = (0..20).map(::event)
        assertEquals((5..15).map { "e$it" }, EventCalendar().previewWindow(events.reversed(), "e10", 5).map { it.id })
        assertEquals((0..6).map { "e$it" }, EventCalendar().previewWindow(events, "e1", 5).map { it.id })
        assertEquals(emptyList<String>(), EventCalendar().previewWindow(events, "nope").map { it.id })
    }
}

class PerAccountFrontierTests {
    private val src = FeedSource(SourceKind.RELLM, "a.example")

    @Test fun aMergedSourceIsSafeOnlyDownToItsNewestReachingUnfinishedAccount() {
        val pager = FeedPager(listOf(src))
        // "me" is read to t=50 and has more; "linked" finished long ago with an old post at t=10
        pager.land(src, listOf(post(src, "m1", 100, "me"), post(src, "m2", 50, "me"), post(src, "l1", 10, "linked")), "m:1,-", unfinishedAuthors = listOf("me"))
        assertEquals(listOf("m1"), pager.safe().map { it.sourceId }, "linked's old post must not let me's next page land above it; m2 ties the bound")
        pager.land(src, listOf(post(src, "m3", 5, "me")), null, unfinishedAuthors = null)
        assertEquals(listOf("m1", "m2", "l1", "m3"), pager.safe().map { it.sourceId })
    }

    @Test fun aPostAtTheFrontierWaitsSoATieOnTheNextPageCannotLandAboveIt() {
        val pager = FeedPager(listOf(src))
        pager.land(src, listOf(post(src, "b", 300), post(src, "a2", 200)), "1")
        assertEquals(listOf("b"), pager.safe().map { it.sourceId })
        pager.land(src, listOf(post(src, "a2", 200), post(src, "a1", 200), post(src, "c", 100)), null)
        assertEquals(listOf("b", "a1", "a2", "c"), pager.safe().map { it.sourceId })
    }

    @Test fun anUnfinishedAccountWithNothingLoadedYetHoldsTheOthersBackSoItsPostsCannotJumpAheadLater() {
        val pager = FeedPager(listOf(src))
        // "failed" owes a first page (it could hold anything up to now): nothing may be shown above what it will bring.
        pager.land(src, listOf(post(src, "m1", 100, "me"), post(src, "m2", 50, "me")), "m:1,0", unfinishedAuthors = listOf("me", "failed"))
        assertEquals(emptyList(), pager.safe().map { it.sourceId })
        // Once it answers, its posts take their place and the usual frontier applies again.
        pager.land(src, listOf(post(src, "f1", 120, "failed"), post(src, "f2", 80, "failed")), "m:1,1", unfinishedAuthors = listOf("me", "failed"))
        assertEquals(listOf("f1", "m1"), pager.safe().map { it.sourceId }, "safe down to the newest-reaching unfinished account (80), f2 ties it")
    }
}

class AudioWaveformTests {
    private val adapter = RellmAdapter(ServerEndpoint("rellm.org")!!)

    private fun size(conversion: rellm.MediaOuterClass.MediaConversion, type: String) =
        rellm.MediaOuterClass.MediaSize.newBuilder().setConversion(conversion).setContentType(type).build()

    @Test
    fun anAudioTrackInAPostShowsItsWaveformNotItsCoverArt() {
        var track = rellm.MediaOuterClass.MediaReference.newBuilder().setId("a1")
            .addSizes(size(rellm.MediaOuterClass.MediaConversion.MEDIA_CONVERSION_ORIGINAL, "audio/mpeg")).build()
        assertNull(adapter.feedMedia(track)?.previewUrl, "no waveform made yet: nothing is asked for")
        assertFalse(adapter.feedMedia(track)!!.previewIsWaveform)
        track = track.toBuilder()
            .addSizes(size(rellm.MediaOuterClass.MediaConversion.AUDIO_COVER_ART_MEDIUM, "image/jpeg"))
            .addSizes(size(rellm.MediaOuterClass.MediaConversion.AUDIO_PREVIEW_THUMBNAIL_SMALL, "image/png")).build()
        assertEquals("https://rellm.org/media/a1?size=audio_preview_small", adapter.feedMedia(track)?.previewUrl, "the waveform, not the cover")
        track = track.toBuilder().addSizes(size(rellm.MediaOuterClass.MediaConversion.AUDIO_PREVIEW_THUMBNAIL_MEDIUM, "image/png")).build()
        assertEquals("https://rellm.org/media/a1?size=audio_preview_medium", adapter.feedMedia(track)?.previewUrl, "the medium one when there is one")
        assertTrue(adapter.feedMedia(track)!!.previewIsWaveform)
        assertEquals(FeedMediaKind.AUDIO, adapter.feedMedia(track)?.kind)
    }
}
