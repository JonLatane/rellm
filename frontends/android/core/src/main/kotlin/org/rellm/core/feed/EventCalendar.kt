package org.rellm.core.feed

import org.rellm.core.CalendarSpan
import java.time.DayOfWeek
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.temporal.WeekFields
import java.util.Locale

data class CalendarDay(val date: LocalDate, val inMonth: Boolean, val isToday: Boolean, val events: List<FeedEvent>)

enum class EventLayout(val label: String) {
    LIST("List"), GRID("Grid"), ROW("Row"), CALENDAR("Calendar");

    companion object {
        fun allowed(embedded: Boolean) = if (embedded) listOf(ROW, CALENDAR) else listOf(LIST, GRID, ROW, CALENDAR)
        fun initial(embedded: Boolean, prefersCalendar: Boolean = true) = if (prefersCalendar) CALENDAR else if (embedded) ROW else LIST
        const val UPCOMING_DAYS = 120
    }
}

/** Month/week/day arithmetic in one time zone, as the web app's FullCalendar lays it out. Days are `LocalDate`s in that zone. */
class EventCalendar(val zone: ZoneId = ZoneId.systemDefault(), val firstDay: DayOfWeek = WeekFields.of(Locale.getDefault()).firstDayOfWeek) {
    fun startOfDay(date: LocalDate): Instant = date.atStartOfDay(zone).toInstant()
    fun dayOf(instant: Instant): LocalDate = instant.atZone(zone).toLocalDate()

    fun startOfMonth(date: LocalDate): LocalDate = date.withDayOfMonth(1)
    fun month(date: LocalDate, offset: Int): LocalDate = startOfMonth(date).plusMonths(offset.toLong())

    fun weekStartOnOrBefore(date: LocalDate): LocalDate {
        val back = (date.dayOfWeek.value - firstDay.value + 7) % 7
        return date.minusDays(back.toLong())
    }

    fun weekdayLabels(locale: Locale = Locale.getDefault()): List<String> =
        (0 until 7).map { firstDay.plus(it.toLong()).getDisplayName(java.time.format.TextStyle.SHORT, locale) }

    fun gridRange(month: LocalDate): ClosedRange<LocalDate> {
        val start = startOfMonth(month)
        val lastDay = start.plusMonths(1).minusDays(1)
        return weekStartOnOrBefore(start)..weekStartOnOrBefore(lastDay).plusDays(6)
    }

    fun anchor(date: LocalDate, span: CalendarSpan): LocalDate = when (span) {
        CalendarSpan.MONTH -> startOfMonth(date)
        CalendarSpan.WEEK -> weekStartOnOrBefore(date)
        CalendarSpan.DAY -> date
    }

    /** The days a span shows, first through last (inclusive). */
    fun range(anchor: LocalDate, span: CalendarSpan): ClosedRange<LocalDate> = when (span) {
        CalendarSpan.MONTH -> gridRange(anchor)
        CalendarSpan.WEEK -> anchor..anchor.plusDays(6)
        CalendarSpan.DAY -> anchor..anchor
    }

    /** The instants a span covers, for the request: start of the first day to the start of the day after the last. */
    fun instants(anchor: LocalDate, span: CalendarSpan): Pair<Instant, Instant> {
        val days = range(anchor, span)
        return startOfDay(days.start) to startOfDay(days.endInclusive.plusDays(1))
    }

    fun shifted(anchor: LocalDate, span: CalendarSpan, by: Int): LocalDate = when (span) {
        CalendarSpan.MONTH -> month(anchor, by)
        CalendarSpan.WEEK -> anchor.plusDays(7L * by)
        CalendarSpan.DAY -> anchor.plusDays(by.toLong())
    }

    fun days(anchor: LocalDate, span: CalendarSpan, events: List<FeedEvent>, now: Instant): List<CalendarDay> {
        val byDay = eventsByDay(events)
        val today = dayOf(now)
        val range = range(anchor, span)
        return generateSequence(range.start) { it.plusDays(1) }.takeWhile { it <= range.endInclusive }
            .map { CalendarDay(it, true, it == today, byDay[it].orEmpty()) }.toList()
    }

    fun weeks(month: LocalDate, events: List<FeedEvent>, now: Instant): List<List<CalendarDay>> {
        val monthStart = startOfMonth(month)
        val range = gridRange(month)
        val byDay = eventsByDay(events)
        val today = dayOf(now)
        val days = generateSequence(range.start) { it.plusDays(1) }.takeWhile { it <= range.endInclusive }
            .map { CalendarDay(it, YearMonth.from(it) == YearMonth.from(monthStart), it == today, byDay[it].orEmpty()) }.toList()
        return days.chunked(7)
    }

    /** Events by every day they touch (an event over several days appears on each, up to `maxDays`). */
    fun eventsByDay(events: List<FeedEvent>, maxDays: Int = 62): Map<LocalDate, List<FeedEvent>> {
        val result = LinkedHashMap<LocalDate, MutableList<FeedEvent>>()
        for (event in events.sortedWith(compareBy<FeedEvent> { it.startsAt }.thenBy { it.id })) {
            var day = dayOf(event.startsAt)
            val end = maxOf(event.endsAt, event.startsAt)
            var count = 0
            do {
                result.getOrPut(day) { mutableListOf() }.add(event)
                day = day.plusDays(1)
                count++
            } while (startOfDay(day) < end && count < maxDays)
        }
        return result
    }

    /** What is coming, grouped by day (from `now`'s day on). */
    fun agenda(events: List<FeedEvent>, from: Instant? = null): List<Pair<LocalDate, List<FeedEvent>>> {
        val first = from?.let(::dayOf)
        return eventsByDay(events).filter { first == null || it.key >= first }.toList().sortedBy { it.first }
    }

    fun isAllDay(event: FeedEvent): Boolean {
        val start = dayOf(event.startsAt)
        if (event.startsAt != startOfDay(start) || event.endsAt <= event.startsAt) return false
        // Ends at a midnight, or one second short of it (how some clients write "until the end of the day").
        val end = event.endsAt.plusSeconds(1)
        val endDay = dayOf(end)
        return (end == startOfDay(endDay) || event.endsAt == startOfDay(endDay)) && endDay > start
    }

    fun timeRange(event: FeedEvent, locale: Locale = Locale.getDefault()): String {
        if (isAllDay(event)) return "All day"
        val time = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale).withZone(zone)
        val withDay = DateTimeFormatter.ofPattern("EEE ").withLocale(locale).withZone(zone)
        fun at(i: Instant, day: Boolean) = (if (day) withDay.format(i) else "") + time.format(i)
        var text = when {
            event.endsAt <= event.startsAt -> at(event.startsAt, false)
            dayOf(event.startsAt) == dayOf(event.endsAt) -> "${at(event.startsAt, false)} – ${at(event.endsAt, false)}"
            else -> "${at(event.startsAt, true)} – ${at(event.endsAt, true)}"
        }
        event.timeZoneId?.let { id ->
            val other = runCatching { ZoneId.of(id) }.getOrNull()
            if (other != null && other.rules.getOffset(event.startsAt) != zone.rules.getOffset(event.startsAt)) {
                text += " (${java.time.format.DateTimeFormatter.ofPattern("zzz", locale).format(ZonedDateTime.ofInstant(event.startsAt, other))})"
            }
        }
        return text
    }

    /**
     * What the calendar's preview overlay pages through: [events] in time order, cut to [radius] on either side of the one tapped ([id]).
     * Empty if that event isn't among them.
     */
    fun previewWindow(events: List<FeedEvent>, id: String, radius: Int = 5): List<FeedEvent> {
        val sorted = events.sortedWith(compareBy<FeedEvent> { it.startsAt }.thenBy { it.endsAt }.thenBy { it.id })
        val index = sorted.indexOfFirst { it.id == id }
        if (index < 0) return emptyList()
        return sorted.subList(maxOf(0, index - radius), minOf(sorted.size - 1, index + radius) + 1)
    }

    /** Events not yet over (or on `now`'s day), in start order. */
    fun upcoming(events: List<FeedEvent>, now: Instant): List<FeedEvent> =
        events.filter { it.endsAt >= now || dayOf(it.startsAt) == dayOf(now) }.sortedWith(compareBy<FeedEvent> { it.startsAt }.thenBy { it.id })
}

/** One event placed on the hour grid of a day (week/day views): minutes from midnight, and the lane among overlapping events. */
data class TimeSlot(val event: FeedEvent, val startMinute: Int, val endMinute: Int, val lane: Int, val lanes: Int)

data class TimeGridDay(val date: LocalDate, val allDay: List<FeedEvent>, val slots: List<TimeSlot>)

fun EventCalendar.timeGridDay(date: LocalDate, events: List<FeedEvent>): TimeGridDay {
    val dayStart = startOfDay(date)
    val dayEnd = startOfDay(date.plusDays(1))
    val touching = events.filter { it.startsAt < dayEnd && maxOf(it.endsAt, it.startsAt.plusSeconds(1)) > dayStart }
        .sortedWith(compareBy<FeedEvent> { it.startsAt }.thenBy { it.id })
    val (allDay, timed) = touching.partition { isAllDay(it) || Duration.between(it.startsAt, it.endsAt) >= Duration.ofHours(24) }
    // Positions are wall-clock minutes from the day's local midnight (the grid's rows are the clock's hours), not elapsed time: on a day the
    // clocks change, an hour after the change is still the clock's hour, whatever has really elapsed since midnight.
    fun wallMinute(instant: Instant): Int {
        if (instant <= dayStart) return 0
        if (instant >= dayEnd) return 24 * 60
        val local = instant.atZone(zone)
        return if (local.toLocalDate() == date) local.hour * 60 + local.minute else 24 * 60
    }
    val minutes = timed.map { e ->
        val s = wallMinute(e.startsAt)
        val en = wallMinute(maxOf(e.endsAt, e.startsAt))
        Triple(e, s, maxOf(en, s + 30).coerceAtMost(24 * 60))
    }.sortedWith(compareBy<Triple<FeedEvent, Int, Int>>({ it.second }, { it.third }, { it.first.id }))
    // ...and clustered in that order: on the night the clocks fall back, an event in the repeated hour starts *later* than one in the first
    // occurrence but at an *earlier* wall minute than ones after it, so start-time order would close a cluster it still overlaps.
    // Overlapping events share the width: group into clusters, give each event the first free lane in its cluster.
    val slots = mutableListOf<TimeSlot>()
    var cluster = mutableListOf<Triple<FeedEvent, Int, Int>>()
    var clusterEnd = -1
    fun flush() {
        if (cluster.isEmpty()) return
        val laneEnds = mutableListOf<Int>()
        val placed = cluster.map { (e, s, en) ->
            var lane = laneEnds.indexOfFirst { it <= s }
            if (lane < 0) { laneEnds += en; lane = laneEnds.lastIndex } else laneEnds[lane] = en
            Triple(e, s to en, lane)
        }
        placed.forEach { (e, range, lane) -> slots += TimeSlot(e, range.first, range.second, lane, laneEnds.size) }
        cluster = mutableListOf()
    }
    for (item in minutes) {
        if (item.second >= clusterEnd) flush()
        cluster += item
        clusterEnd = if (cluster.size == 1) item.third else maxOf(clusterEnd, item.third)
    }
    flush()
    return TimeGridDay(date, allDay, slots)
}
