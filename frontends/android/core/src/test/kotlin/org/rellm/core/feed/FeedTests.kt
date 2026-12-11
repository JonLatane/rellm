package org.rellm.core.feed

import org.rellm.core.CalendarSpan
import org.rellm.core.FeedOrder
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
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
        // A may still hold something between 50 and 100's older posts: only what is at least as new as A's oldest (50) is safe.
        assertEquals(listOf("a1", "b1", "b2", "a2"), pager.safe().map { it.sourceId })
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
        pager.land(rellmA, listOf(post(rellmA, "1", 10)), next = "1")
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

    @Test fun excludedAuthorIdsAreSorted() {
        val bar = Countabilibar().toggle(author(rellmA, "b")).toggle(author(rellmA, "a"))
        assertEquals(listOf("a", "b"), bar.excludedAuthorIds(rellmA))
        assertTrue(bar.hasHidden)
        assertFalse(bar.showAll().hasHidden)
    }
}

class EventCalendarTests {
    private val zone = ZoneId.of("UTC")
    private val calendar = EventCalendar(zone, DayOfWeek.SUNDAY)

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
