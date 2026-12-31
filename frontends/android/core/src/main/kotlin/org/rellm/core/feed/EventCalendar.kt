package org.rellm.core.feed

import org.rellm.core.CalendarSpan
import java.time.DayOfWeek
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
        /** The Events tab has the list, the grid and the calendar; an embedded copy (Home, a profile) is a strip: a row or a calendar. */
        fun allowed(embedded: Boolean) = if (embedded) listOf(ROW, CALENDAR) else listOf(LIST, GRID, CALENDAR)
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

/**
 * One block placed on the hour grid of a day (week/day views): minutes from midnight, and the lane among overlapping blocks.
 *
 * With "Group Crowded Events" on, a block can be a *group* ([stack]): many events at about the same time drawn as one block that opens
 * into a row of their cards (see [timeGridDay]). [event] is then the first of them.
 */
data class TimeSlot(
    val event: FeedEvent,
    val startMinute: Int,
    val endMinute: Int,
    val lane: Int,
    val lanes: Int,
    /** Every event in a group, in start order; empty for an ordinary block. */
    val stack: List<FeedEvent> = emptyList(),
    /**
     * [startMinute]/[endMinute] with their seconds (the grid draws whole minutes): what the grouping tolerances are measured in, so
     * events 10 minutes 59 seconds apart are not "within 10 minutes".
     */
    val exactStart: Double = startMinute.toDouble(),
    val exactEnd: Double = endMinute.toDouble(),
    /** Everything this block stands for began on an earlier day: it carries on into this column from the top rather than starting in it. */
    val continued: Boolean = false,
) {
    val isStack: Boolean get() = stack.isNotEmpty()

    /** Every event this block stands for. */
    val members: List<FeedEvent> get() = if (isStack) stack else listOf(event)
    val id: String get() = if (isStack) "stack:${event.id}" else event.id
}

data class TimeGridDay(val date: LocalDate, val allDay: List<FeedEvent>, val slots: List<TimeSlot>) {
    companion object {
        /**
         * Where the hours should open: the earliest start among [days]' blocks. A block that only carries on from an earlier day (it is at the
         * very top of its column, whatever it is) doesn't count while any block starts in its own day -- a week with an event from 7 PM one day
         * to 7 PM the next would otherwise open at midnight, with its 7 PM start below the fold and the event looking as though it began on
         * the second day. Null when there are no blocks.
         */
        fun firstStart(days: List<TimeGridDay>): Int? {
            val blocks = days.flatMap { it.slots }
            return blocks.filter { !it.continued }.minOfOrNull { it.startMinute } ?: blocks.minOfOrNull { it.startMinute }
        }
    }
}

/** The shortest a block is drawn (and counted as overlapping for), as FullCalendar's default slot of 30 minutes. */
const val MINIMUM_BLOCK_MINUTES = 30

/** How far apart events' starts may be and still be "at the same time" (a group's first event is what the others are measured against)... */
const val GROUP_START_TOLERANCE_MINUTES = 10

/** ...and how far apart their ends: 7:00-8:00 and 7:00-8:30 are "2 events". */
const val GROUP_END_TOLERANCE_MINUTES = 30

/**
 * How many minutes of start time one group takes in, finest first: events starting in the same slot become a group, and a day that is still
 * too crowded is grouped again with the next, wider slot (the last is the whole day).
 */
val GROUPING_SLOTS = listOf(30, 60, 120, 240, 1440)

/** Where the week and day views start grouping: more blocks than this would sit side by side in a column (the iOS app's numbers). */
fun maxLanesFor(span: CalendarSpan): Int = if (span == CalendarSpan.DAY) 4 else 2

/** How many whole-day events the all-day strip shows before it says "+N more" (with grouping on; it shows one more when that is all there is). */
const val ALL_DAY_LIMIT = 3

/**
 * Lays `events` out in the column for [date]: those that touch the day, split into all-day and timed, the timed ones clipped to the day and
 * divided into side-by-side lanes wherever they overlap.
 *
 * [groupingAbove] turns "Group Crowded Events" on (`null`, or less than 1: never, every event is its own block):
 *  - events at about the same time -- starting within [GROUP_START_TOLERANCE_MINUTES] of the first of a group and ending within
 *    [GROUP_END_TOLERANCE_MINUTES] of its end -- become one block each ([TimeSlot.stack]), however few there are;
 *  - and where more than [groupingAbove] blocks would still have to sit side by side, the ones that start in the same [GROUPING_SLOTS]
 *    window are grouped too (coarser until the lanes fit), so a day with hundreds of events is a few blocks, not hundreds of slivers.
 *    Only a crowded cluster is grouped; a quiet part of the day keeps its blocks.
 */
fun EventCalendar.timeGridDay(date: LocalDate, events: List<FeedEvent>, groupingAbove: Int? = null): TimeGridDay {
    val dayStart = startOfDay(date)
    val dayEnd = startOfDay(date.plusDays(1))
    val touching = events.filter { it.startsAt < dayEnd && maxOf(it.endsAt, it.startsAt.plusSeconds(1)) > dayStart }
        .sortedWith(compareBy<FeedEvent> { it.startsAt }.thenBy { it.id })
    // Only what fills whole days (midnight to midnight) is an all-day event, as on iOS: one that runs 7 PM to 7 PM the next day is a timed
    // event, drawn on each day it is on from where it starts (or the top of the column) to where it ends (or the bottom).
    val (allDay, timed) = touching.partition { isAllDay(it) }
    // Positions are wall-clock minutes from the day's local midnight (the grid's rows are the clock's hours), not elapsed time: on a day the
    // clocks change, an hour after the change is still the clock's hour, whatever has really elapsed since midnight.
    fun wallMinute(instant: Instant): Int {
        if (instant <= dayStart) return 0
        if (instant >= dayEnd) return 24 * 60
        val local = instant.atZone(zone)
        return if (local.toLocalDate() == date) local.hour * 60 + local.minute else 24 * 60
    }
    // The same, with the seconds.
    fun wallMinuteExact(instant: Instant): Double {
        val whole = wallMinute(instant)
        if (whole >= 24 * 60 || instant <= dayStart) return whole.toDouble()
        return whole + instant.atZone(zone).second / 60.0
    }
    val blocks = timed.map { e ->
        val s = wallMinute(e.startsAt)
        val en = wallMinute(maxOf(e.endsAt, e.startsAt))
        val exactS = wallMinuteExact(e.startsAt)
        val exactEn = wallMinuteExact(maxOf(e.endsAt, e.startsAt))
        val end = maxOf(en, s + MINIMUM_BLOCK_MINUTES).coerceAtMost(24 * 60)
        TimeSlot(e, s, end, 0, 1, exactStart = exactS, exactEnd = minOf(24 * 60.0, maxOf(exactEn, exactS + MINIMUM_BLOCK_MINUTES)), continued = e.startsAt < dayStart)
    }
    return TimeGridDay(date, allDay, assignLanes(blocks, groupingAbove))
}

private fun assignLanes(blocks: List<TimeSlot>, maxLanes: Int?): List<TimeSlot> {
    if (maxLanes == null || maxLanes < 1) return assignLanes(blocks)
    var items = groupingSimilar(blocks)
    for (slot in GROUPING_SLOTS) {
        val laned = assignLanes(items)
        if (laned.none { it.lanes > maxLanes }) return laned
        // Only what is in a crowded cluster is grouped; a quiet part of the day keeps its blocks.
        val (crowded, quiet) = laned.partition { it.lanes > maxLanes }
        val kept = quiet.toMutableList()
        for ((_, group) in crowded.groupBy { it.startMinute / slot }.toSortedMap()) {
            if (group.size == 1) { kept += group; continue }
            // As short as any block: what it stands for is in what it opens into, not in its height.
            kept += stacked(group, group.minOf { it.startMinute } + MINIMUM_BLOCK_MINUTES, 0.0)
        }
        items = kept
    }
    return assignLanes(items)
}

/** One block standing for all of [group] (several events, or groups): from the earliest start to [endMinute] ([exactEndMinute], with seconds). */
private fun stacked(group: List<TimeSlot>, endMinute: Int, exactEndMinute: Double): TimeSlot {
    val members = group.flatMap { it.members }.sortedWith(compareBy<FeedEvent> { it.startsAt }.thenBy { it.id })
    val start = group.minOf { it.startMinute }
    val exactStart = group.minOf { it.exactStart }
    return TimeSlot(
        members[0], start, minOf(24 * 60, maxOf(endMinute, start + MINIMUM_BLOCK_MINUTES)), 0, 1, members,
        exactStart = exactStart, exactEnd = minOf(24 * 60.0, maxOf(exactEndMinute, exactStart + MINIMUM_BLOCK_MINUTES)),
        continued = group.all { it.continued },
    )
}

/**
 * Joins the events at about the same time into one block each: an event joins the most recent group whose first event it starts within
 * [GROUP_START_TOLERANCE_MINUTES] of and ends within [GROUP_END_TOLERANCE_MINUTES] of. The block runs to the latest end among them.
 */
private fun groupingSimilar(blocks: List<TimeSlot>): List<TimeSlot> {
    val sorted = blocks.sortedWith(compareBy<TimeSlot>({ it.exactStart }, { it.exactEnd }, { it.id }))
    val groups = mutableListOf<MutableList<TimeSlot>>()
    for (item in sorted) {
        var index = groups.lastIndex
        var joined = false
        while (index >= 0) {
            val first = groups[index][0]
            // (Groups are in order of their first start: no earlier one can be close enough either.)
            if (item.exactStart - first.exactStart > GROUP_START_TOLERANCE_MINUTES) break
            if (kotlin.math.abs(item.exactEnd - first.exactEnd) <= GROUP_END_TOLERANCE_MINUTES) {
                groups[index] += item
                joined = true
                break
            }
            index--
        }
        if (!joined) groups += mutableListOf(item)
    }
    return groups.map { if (it.size > 1) stacked(it, it.maxOf { m -> m.endMinute }, it.maxOf { m -> m.exactEnd }) else it[0] }
}

/**
 * Gives every block of a cluster of overlapping ones a lane, so none covers another: each takes the first lane that is free by its start,
 * and the whole cluster shares as many lanes as it needed.
 */
private fun assignLanes(blocks: List<TimeSlot>): List<TimeSlot> {
    // Clustered in start, end order: on the night the clocks fall back, an event in the repeated hour starts *later* than one in the first
    // occurrence but at an *earlier* wall minute than ones after it, so start-time order would close a cluster it still overlaps.
    val sorted = blocks.sortedWith(compareBy<TimeSlot>({ it.startMinute }, { it.endMinute }, { it.id }))
    val result = mutableListOf<TimeSlot>()
    var cluster = mutableListOf<TimeSlot>()
    var clusterEnd = -1
    fun flush() {
        if (cluster.isEmpty()) return
        val laneEnds = mutableListOf<Int>()
        val placed = cluster.map { b ->
            var lane = laneEnds.indexOfFirst { it <= b.startMinute }
            if (lane < 0) { laneEnds += b.endMinute; lane = laneEnds.lastIndex } else laneEnds[lane] = b.endMinute
            b to lane
        }
        placed.forEach { (b, lane) -> result += b.copy(lane = lane, lanes = laneEnds.size) }
        cluster = mutableListOf()
    }
    for (item in sorted) {
        if (item.startMinute >= clusterEnd) flush()
        cluster += item
        clusterEnd = if (cluster.size == 1) item.endMinute else maxOf(clusterEnd, item.endMinute)
    }
    flush()
    return result
}
