package org.rellm.core.feed

import java.time.Duration
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull

private val now = Instant.ofEpochSecond(1_700_000_000)
private fun at(days: Long) = now.plus(Duration.ofDays(days))
private fun span(from: Long, to: Long) = TimeSpan(at(from), at(to))
private fun days(n: Long) = Duration.ofDays(n)

private fun event(id: String, start: Long): FeedEvent {
    val source = FeedSource(SourceKind.RELLM, "a.example")
    return FeedEvent(
        id = id, eventId = id, occasionId = id, source = source,
        author = FeedAuthor(id = "u", source = source, name = "u", handle = "@u", avatarUrl = null, profile = null),
        title = id, content = emptyList(), startsAt = at(start), endsAt = at(start).plusSeconds(3600),
    )
}

class EventCacheTest {
    @Test fun aStepForwardAndBackAsksOnce() {
        val first = EventCache().rangeToFetch(span(0, 21), days(28), now)
        assertEquals(span(-28, 49), first)
        val cache = EventCache().merged(listOf(event("1", 3)), first!!, at(60), now)
        assertNull(cache.rangeToFetch(span(7, 28), days(28), now))
        assertNull(cache.rangeToFetch(span(0, 21), days(28), now))
    }

    @Test fun onlyTheGapIsAskedFor() {
        val cache = EventCache().merged(emptyList(), span(-28, 49), at(49), now)
        assertEquals(span(49, 84), cache.rangeToFetch(span(35, 56), days(28), now))
        assertEquals(span(-63, -28), cache.rangeToFetch(span(-35, -14), days(28), now))
        assertEquals(span(337, 414), cache.rangeToFetch(span(365, 386), days(28), now))
    }

    @Test fun aListingThatReachedItsEndCoversEverythingAfter() {
        val cache = EventCache().merged(emptyList(), span(-1, 90), Instant.MAX, now)
        assertNull(cache.rangeToFetch(span(500, 520), days(7), now))
    }

    @Test fun staleCoverageIsAskedAgainAndTheEventsStay() {
        val cache = EventCache().merged(listOf(event("1", 3)), span(-28, 49), at(49), now)
        val later = now.plus(EventCache.FRESH_FOR).plusSeconds(1)
        assertEquals(span(-28, 49), cache.rangeToFetch(span(0, 21), days(28), later))
        assertNotNull(cache.expired().rangeToFetch(span(0, 21), days(28), now))
        assertEquals(listOf("1"), cache.expired().events.map { it.id })
    }

    @Test fun absenceRemovesOnlyWhereTheAnswerWasWhole() {
        var cache = EventCache().merged(listOf(event("gone", 2), event("far", 40)), span(0, 49), Instant.MAX, now)
        cache = cache.merged(listOf(event("new", 1)), span(0, 30), at(20), now)
        assertEquals(listOf("new", "far"), cache.events.map { it.id })
        cache = cache.merged(emptyList(), span(0, 49), null, now)
        assertEquals(listOf("new", "far"), cache.events.map { it.id })
    }

    @Test fun aStepPastARequestInFlightAsksOnlyForWhatItWontBring() {
        val expected = EventCache().assuming(listOf(span(-28, 49)), span(35, 56), now)
        assertEquals(span(49, 84), expected.rangeToFetch(span(35, 56), days(28), now))
        assertNull(EventCache().assuming(listOf(span(-28, 49)), span(7, 28), now).rangeToFetch(span(7, 28), days(28), now))
        // A gap already being asked for on the edge of what is in hand.
        val cache = EventCache().merged(emptyList(), span(-28, 49), at(49), now)
        assertNull(cache.assuming(listOf(span(49, 84)), span(42, 63), now).rangeToFetch(span(42, 63), days(28), now))
        // One far away says nothing about here.
        assertEquals(span(-28, 49), EventCache().assuming(listOf(span(300, 400)), span(0, 21), now).rangeToFetch(span(0, 21), days(28), now))
    }

    @Test fun aReplyCutShortBeforeTheScreenIsAskedAgainFromTheScreen() {
        assertEquals(span(0, 83), EventCache.visibleRetry(span(-62, 83), at(-5), span(0, 21)))
        assertEquals(span(0, 83), EventCache.visibleRetry(span(-62, 83), at(10), span(0, 21)))
        assertNull(EventCache.visibleRetry(span(-62, 83), at(30), span(0, 21)))
        assertNull(EventCache.visibleRetry(span(-62, 83), Instant.MAX, span(0, 21)))
        assertNull(EventCache.visibleRetry(span(-62, 83), null, span(0, 21)))
        // Asking from the screen's start already: nothing better to ask.
        assertNull(EventCache.visibleRetry(span(0, 83), at(10), span(0, 21)))
    }
}
