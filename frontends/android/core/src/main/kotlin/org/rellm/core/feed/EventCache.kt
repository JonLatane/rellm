package org.rellm.core.feed

import java.time.Duration
import java.time.Instant

/** A stretch of time `[from, until)`. */
data class TimeSpan(val from: Instant, val until: Instant)

/**
 * What the calendar and event lists have in hand from one server, and how much of time it is *all* of -- so that moving around a
 * calendar only asks for what isn't here yet (a week forward and back again asks for nothing).
 *
 * [covered] is one stretch such that every event of the listing that touches it has been fetched; its end is [Instant.MAX] when the
 * server had nothing more. Events from outside it are kept (they are shown while being asked for again) but prove nothing by their
 * absence. The rules match the iOS app's `EventCache`.
 */
data class EventCache(
    val events: List<FeedEvent> = emptyList(),
    val covered: TimeSpan? = null,
    /** When the oldest part of [covered] was asked for. */
    val fetchedAt: Instant? = null,
) {
    private fun isFresh(now: Instant): Boolean = fetchedAt != null && Duration.between(fetchedAt, now) < FRESH_FOR

    /**
     * The stretch to ask the server for so that [need] is in hand (with [margin] more on either side, so the next few steps need
     * nothing), or null when it already is and is fresh.
     */
    fun rangeToFetch(need: TimeSpan, margin: Duration, now: Instant): TimeSpan? {
        val wide = TimeSpan(need.from.minus(margin), need.until.plus(margin))
        val have = covered
        if (have == null || !isFresh(now)) return wide
        val before = need.from < have.from
        val after = need.until > have.until
        return when {
            !before && !after -> null
            // Far from what is covered (or around both ends of it): there is no gap to fill, only the new stretch.
            wide.until < have.from || wide.from > have.until || (before && after) -> wide
            before -> TimeSpan(wide.from, have.from)
            else -> TimeSpan(have.until, wide.until)
        }
    }

    /**
     * This cache as it will be once the requests still out ([pending]) have answered, as far as that is one stretch around [need]:
     * what [rangeToFetch] is asked of, so a step past the edge of a request in flight asks only for what that one won't bring.
     */
    fun assuming(pending: List<TimeSpan>, need: TimeSpan, now: Instant): EventCache {
        if (pending.isEmpty()) return this
        val spans = mutableListOf<TimeSpan>()
        for (span in (pending + listOfNotNull(covered.takeIf { isFresh(now) })).sortedBy { it.from }) {
            val last = spans.lastOrNull()
            if (last != null && span.from <= last.until) spans[spans.lastIndex] = TimeSpan(last.from, maxOf(last.until, span.until))
            else spans.add(span)
        }
        fun overlap(span: TimeSpan): Duration = Duration.between(maxOf(span.from, need.from), minOf(span.until, need.until))
        val span = spans.maxByOrNull { overlap(it) }?.takeIf { !overlap(it).isNegative } ?: return this
        return copy(covered = span, fetchedAt = if (isFresh(now)) fetchedAt else now)
    }

    /**
     * Takes in what the server said when asked for [asked] at [at]. What it returned replaces the copy in hand; what it didn't is
     * dropped only where the answer was the whole story (up to [coveredUntil]).
     */
    fun merged(incoming: List<FeedEvent>, asked: TimeSpan, coveredUntil: Instant?, at: Instant): EventCache {
        val upper = coveredUntil?.let { maxOf(asked.from, it) }
        val fresh = incoming.distinctBy { it.id }
        val returned = fresh.mapTo(HashSet()) { it.id }
        val kept = events.filter { it.id !in returned && (upper == null || !(it.endsAt > asked.from && it.startsAt < upper)) }
        val all = (kept + fresh).sortedWith(compareBy<FeedEvent> { it.startsAt }.thenBy { it.id })
        if (upper == null || upper <= asked.from) return copy(events = all)
        val new = TimeSpan(asked.from, upper)
        val have = covered
        return if (have != null && isFresh(at) && new.from <= have.until && have.from <= new.until) {
            EventCache(all, TimeSpan(minOf(have.from, new.from), maxOf(have.until, new.until)), minOf(fetchedAt!!, at))
        } else {
            EventCache(all, new, at)
        }
    }

    /** Something changed (a pull to refresh, an RSVP, a new event): ask again, showing what is in hand meanwhile. */
    fun expired(): EventCache = copy(covered = null, fetchedAt = null)

    companion object {
        /** How long what was fetched is believed before it is asked for again (in the background, the old events staying up). */
        val FRESH_FOR: Duration = Duration.ofMinutes(5)

        /**
         * What to ask next when the answer to [asked] was cut short before the dates on screen ([need]) were all in: a busy server
         * can fill a whole reply with the margin before them. Asking again from the start of [need] brings those first.
         */
        fun visibleRetry(asked: TimeSpan, coveredUntil: Instant?, need: TimeSpan): TimeSpan? {
            if (coveredUntil == null || asked.from >= need.from || need.from >= asked.until) return null
            return if (coveredUntil < minOf(need.until, asked.until)) TimeSpan(need.from, asked.until) else null
        }
    }
}
