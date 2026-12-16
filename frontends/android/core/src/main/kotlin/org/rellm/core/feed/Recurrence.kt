package org.rellm.core.feed

import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.temporal.ChronoUnit

/** How far apart new occasions of an event are. */
enum class Recurrence(val label: String, private val unit: ChronoUnit, private val amount: Long) {
    DAY("Every day", ChronoUnit.DAYS, 1),
    WEEK("Every week", ChronoUnit.WEEKS, 1),
    TWO_WEEKS("Every 2 weeks", ChronoUnit.WEEKS, 2),
    MONTH("Every month", ChronoUnit.MONTHS, 1),
    YEAR("Every year", ChronoUnit.YEARS, 1);

    /**
     * The start times of [count] more occasions after [last], in the zone the event happens in (so a weekly event stays at the
     * same wall-clock time across a change of daylight saving; a month that is too short ends on its last day).
     */
    fun startsAfter(last: Instant, count: Int, timeZoneId: String?): List<Instant> {
        if (count <= 0) return emptyList()
        val zone = timeZoneId?.let { runCatching { ZoneId.of(it) }.getOrNull() } ?: ZoneOffset.UTC
        val start = last.atZone(zone)
        return (1..count).map { start.plus(amount * it, unit).toInstant() }
    }
}
