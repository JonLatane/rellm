import Foundation

/// A day cell in the month grid.
struct CalendarDay: Equatable, Identifiable, Sendable {
    var date: Date  // start of the day in the calendar's zone
    var inMonth: Bool
    var isToday: Bool
    var events: [FeedEvent]
    var id: Date { date }
}

/// Pure calendar maths for the Events page: the month grid, which events fall on which day (multi-day events appear on
/// every day they cover, in the *viewer's* zone), and the agenda grouping. Nothing here touches the clock or the
/// device's zone -- both are passed in -- so it is testable on Linux in any zone.
struct EventCalendar: Sendable {
    var calendar: Calendar

    init(timeZone: TimeZone = .current, firstWeekday: Int? = nil, locale: Locale = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        calendar.firstWeekday = firstWeekday ?? locale.calendar.firstWeekday
        self.calendar = calendar
    }

    func startOfMonth(containing date: Date) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    func month(_ date: Date, offset: Int) -> Date {
        calendar.date(byAdding: .month, value: offset, to: startOfMonth(containing: date)) ?? date
    }

    /// Weekday header labels, in the calendar's week order ("S", "M", ...).
    func weekdaySymbols(short: Bool = true) -> [String] {
        let symbols = short ? calendar.veryShortStandaloneWeekdaySymbols : calendar.standaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    /// The first and last instants the grid for `month` covers (whole weeks, so leading/trailing days show too) --
    /// what to ask the server for.
    func gridRange(for month: Date) -> Range<Date> {
        let start = startOfMonth(containing: month)
        let weekStart = weekStartOnOrBefore(start)
        let end = calendar.date(byAdding: .month, value: 1, to: start)!
        let lastDay = calendar.date(byAdding: .day, value: -1, to: end)!
        // A start of day, like every cell: where a zone skips midnight, +7 days from the week's start lands at 01:00,
        // which would make `weeks` take the next week's first day as an extra cell.
        let gridEnd = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 7, to: weekStartOnOrBefore(lastDay))!)
        return weekStart..<gridEnd
    }

    func weekStartOnOrBefore(_ date: Date) -> Date {
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day)
        let back = (weekday - calendar.firstWeekday + 7) % 7
        return calendar.date(byAdding: .day, value: -back, to: day)!
    }

    // MARK: Spans (the month, a week, or a day)

    /// The date a calendar of `span` is anchored at when it shows `date`: the first of the month, the first day of the
    /// week, or the day.
    func anchor(for date: Date, span: CalendarSpan) -> Date {
        switch span {
        case .month: return startOfMonth(containing: date)
        case .week: return weekStartOnOrBefore(date)
        case .day: return calendar.startOfDay(for: date)
        }
    }

    /// What to ask the server for: the month's whole-week grid, the week, or the day.
    func range(of anchor: Date, span: CalendarSpan) -> Range<Date> {
        switch span {
        case .month: return gridRange(for: anchor)
        // Both ends are starts of day: an anchor that kept 01:00 (the day after a skipped midnight, paged by whole days)
        // would otherwise start the request an hour late and miss that hour's events.
        case .week:
            let start = calendar.startOfDay(for: anchor)
            return start..<calendar.startOfDay(for: calendar.date(byAdding: .day, value: 7, to: start)!)
        case .day:
            let start = calendar.startOfDay(for: anchor)
            return start..<calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: start)!)
        }
    }

    /// The anchor `count` spans away (negative: earlier).
    func shifted(_ anchor: Date, span: CalendarSpan, by count: Int) -> Date {
        switch span {
        case .month: return month(anchor, offset: count)
        case .week: return calendar.date(byAdding: .day, value: 7 * count, to: anchor) ?? anchor
        case .day: return calendar.date(byAdding: .day, value: count, to: anchor) ?? anchor
        }
    }

    /// The days of a week or a day (a month is `weeks`), each with its events.
    func days(of anchor: Date, span: CalendarSpan, events: [FeedEvent], now: Date) -> [CalendarDay] {
        days(of: anchor, span: span, byDay: eventsByDay(events), now: now)
    }

    /// `days(of:span:events:now:)` from `eventsByDay` already worked out (a page that draws several spans of the same events
    /// sorts and spreads them across the days once, not once per span).
    func days(of anchor: Date, span: CalendarSpan, byDay: [Date: [FeedEvent]], now: Date) -> [CalendarDay] {
        let today = calendar.startOfDay(for: now)
        let range = self.range(of: anchor, span: span)
        var result: [CalendarDay] = []
        // Each cell is the start of its day: a zone that skips midnight (a clock change at 00:00) must not leave the
        // following cells at 01:00, where `byDay` (keyed by start of day) would not find their events.
        var day = calendar.startOfDay(for: range.lowerBound)
        while day < range.upperBound {
            result.append(CalendarDay(date: day, inMonth: true, isToday: day == today, events: byDay[day] ?? []))
            day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: day)!)
        }
        return result
    }

    /// The month as weeks of seven days.
    func weeks(of month: Date, events: [FeedEvent], now: Date) -> [[CalendarDay]] {
        weeks(of: month, byDay: eventsByDay(events), now: now)
    }

    /// `weeks(of:events:now:)` from `eventsByDay` already worked out.
    func weeks(of month: Date, byDay: [Date: [FeedEvent]], now: Date) -> [[CalendarDay]] {
        let monthStart = startOfMonth(containing: month)
        let range = gridRange(for: month)
        let today = calendar.startOfDay(for: now)
        var days: [CalendarDay] = []
        var day = calendar.startOfDay(for: range.lowerBound)
        while day < range.upperBound {
            days.append(CalendarDay(
                date: day, inMonth: calendar.isDate(day, equalTo: monthStart, toGranularity: .month),
                isToday: day == today, events: byDay[day] ?? []))
            day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: day)!)
        }
        return stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<$0 + 7]) }
    }

    /// Start-of-day -> events touching it, each day's list in start order. An event ending exactly at midnight does not
    /// spill onto the next day; an event ending before it starts (bad data) is treated as an instant. Capped so a
    /// bogus multi-year event can't make this loop for ever.
    func eventsByDay(_ events: [FeedEvent], maxDays: Int = 62) -> [Date: [FeedEvent]] {
        var result: [Date: [FeedEvent]] = [:]
        for event in events.sorted(by: { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }) {
            var day = calendar.startOfDay(for: event.startsAt)
            let end = max(event.endsAt, event.startsAt)
            var count = 0
            repeat {
                result[day, default: []].append(event)
                day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: day)!)
                count += 1
            } while day < end && count < maxDays
        }
        return result
    }

    /// The agenda: days with events from `now`'s day on, in order. Days with nothing don't appear, and neither do the
    /// days an event that is still running began on -- it is listed under today.
    func agenda(_ events: [FeedEvent], from now: Date? = nil) -> [(day: Date, events: [FeedEvent])] {
        let first = now.map { calendar.startOfDay(for: $0) }
        return eventsByDay(events).map { ($0.key, $0.value) }.filter { first == nil || $0.0 >= first! }.sorted { $0.0 < $1.0 }
    }

    /// A whole number of local days, midnight to midnight (a spring-forward day is 23 hours long, a fall-back day 25).
    func isAllDay(_ event: FeedEvent) -> Bool {
        let start = calendar.startOfDay(for: event.startsAt)
        guard event.startsAt == start, event.endsAt > event.startsAt else { return false }
        // Ends at a midnight, or one second short of it (how some clients write "until the end of the day").
        let end = event.endsAt.addingTimeInterval(1)
        let endDay = calendar.startOfDay(for: end)
        return (end == endDay || event.endsAt == endDay) && endDay > start
    }

    /// "9:00 – 10:30 AM", "All day", "Fri 9:00 AM – Sat 1:00 AM"; the zone suffix when the event's own zone differs from the viewer's.
    func timeRange(_ event: FeedEvent, locale: Locale = .current) -> String {
        if isAllDay(event) { return "All day" }
        let sameDay = calendar.isDate(event.startsAt, inSameDayAs: event.endsAt) || event.endsAt <= event.startsAt
        func style(_ withDay: Bool) -> Date.FormatStyle {
            var s = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            if withDay { s = s.weekday(.abbreviated) }
            return s
        }
        var text: String
        if event.endsAt <= event.startsAt { text = event.startsAt.formatted(style(false)) }
        else if sameDay { text = "\(event.startsAt.formatted(style(false))) – \(event.endsAt.formatted(style(false)))" }
        else { text = "\(event.startsAt.formatted(style(true))) – \(event.endsAt.formatted(style(true)))" }
        if let id = event.timeZoneId, let zone = TimeZone(identifier: id), zone != calendar.timeZone,
            zone.secondsFromGMT(for: event.startsAt) != calendar.timeZone.secondsFromGMT(for: event.startsAt) {
            text += " (\(zone.abbreviation(for: event.startsAt) ?? id))"
        }
        return text
    }
}

/// How events are laid out, by the web app's names (`EventsDisplayMode`). Which ones a page offers is `allowed`.
enum EventLayout: String, CaseIterable, Identifiable, Sendable {
    /// One full-width column of cards, a heading per day.
    case list = "List"
    /// A wrapping grid of fixed-size tiles.
    case grid = "Grid"
    /// A single horizontally scrolling row of the same tiles: only in the strips on Home and a profile.
    case row = "Row"
    /// A month grid.
    case calendar = "Calendar"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .list: return "list.bullet"
        case .grid: return "square.grid.2x2"
        case .row: return "rectangle.split.3x1"
        case .calendar: return "calendar"
        }
    }

    /// The layouts a page offers. The Events tab has the list, the grid and the calendar; the embedded copies (Home, a
    /// profile) are a strip, so they offer the row and the calendar.
    static func allowed(embedded: Bool) -> [EventLayout] { embedded ? [.row, .calendar] : [.list, .grid, .calendar] }

    /// What a copy opens in, as the web app's `EventsPage.defaultMode`: the calendar while the reader prefers it (they do until
    /// they switch out of it on the Events page or Home), else the strip's row, else the Events tab's list.
    static func initial(embedded: Bool, prefersCalendar: Bool = true) -> EventLayout {
        prefersCalendar ? .calendar : (embedded ? .row : .list)
    }

    /// The calendar needs the month on screen; every other layout is "what's coming".
    var showsMonth: Bool { self == .calendar }

    /// Days of upcoming events the non-calendar layouts ask for (and, a day back, what is still running).
    static let upcomingDays = 120
}

extension EventCalendar {
    /// What is still to come or happening today, soonest first: events that have ended don't belong in a "coming up"
    /// list (an event running right now, or earlier today, stays until the day is over).
    func upcoming(_ events: [FeedEvent], now: Date) -> [FeedEvent] {
        events.filter { $0.endsAt >= now || calendar.isDate($0.startsAt, inSameDayAs: now) }
            .sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
    }
}
