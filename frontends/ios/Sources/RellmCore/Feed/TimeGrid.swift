import Foundation

/// One event laid out in a day's column of the week and day views, as FullCalendar's `timeGrid` does: where it starts and ends
/// (minutes from the top of the day) and which of the side-by-side lanes it takes when it overlaps others.
struct TimeGridItem: Identifiable, Equatable, Sendable {
    var event: FeedEvent
    /// Minutes since the day began on the wall clock, 0...1440. An event that began on an earlier day starts at 0.
    var startMinute: Double
    /// Where the block ends. Never less than `EventCalendar.minimumBlockMinutes` after `startMinute` (an instant, or a
    /// five-minute event, would be too thin to read or touch) and never past the end of the day.
    var endMinute: Double
    /// The lane (0-based) among `lanes` overlapping events, left to right.
    var lane: Int
    var lanes: Int
    /// For a *group* -- many events at about the same time, drawn as one block that opens into a row of their cards (see
    /// `EventCalendar.timeGridDay(_:events:groupingAbove:)`) -- every event in it, in start order; empty for an ordinary block.
    /// `event` is then the first of them.
    var stack: [FeedEvent] = []
    /// Everything this block stands for began on an earlier day: it carries on into this column from the top (`startMinute` is 0)
    /// rather than starting in it.
    var continued = false
    var isStack: Bool { !stack.isEmpty }
    /// Every event this block stands for.
    var members: [FeedEvent] { isStack ? stack : [event] }
    var id: String { isStack ? "stack:\(event.id)" : event.id }
}

/// What one day's column of the week or day view holds: the events that fill whole days (shown in the strip above the hours)
/// and the timed ones, positioned.
struct TimeGridDay: Equatable, Sendable {
    var date: Date
    var allDay: [FeedEvent]
    var timed: [TimeGridItem]

    /// Where the hours should open: the earliest start among `days`' blocks. With `skippingContinuations`, a block that only carries on
    /// from an earlier day (it is at the very top of its column, whatever it is) doesn't count while any block starts in its own day --
    /// a week with an event from 7 PM one day to 7 PM the next would otherwise open at midnight, with the 7 PM start hours below the
    /// fold and the event looking as though it began on the second day. Nil when there are no blocks.
    static func firstStart(of days: [TimeGridDay], skippingContinuations: Bool) -> Double? {
        let blocks = days.flatMap(\.timed)
        if skippingContinuations, let own = blocks.filter({ !$0.continued }).map(\.startMinute).min() { return own }
        return blocks.map(\.startMinute).min()
    }
}

extension EventCalendar {
    /// The shortest a block is drawn (and counted as overlapping for), as FullCalendar's default slot of 30 minutes.
    static let minimumBlockMinutes = 30.0

    /// Lays `events` out in the column for `day`: those that touch the day, split into all-day and timed, the timed ones
    /// clipped to the day (an event that runs past midnight fills the rest of this column and the start of the next) and
    /// divided into side-by-side lanes wherever they overlap.
    ///
    /// `groupingAbove` turns grouping on (`nil`: never, every event is its own block):
    /// - events at about the same time -- starting within `groupStartToleranceMinutes` of each other and ending within
    ///   `groupEndToleranceMinutes` of each other, so 7:00-8:00 and 7:00-8:30 are "2 events" -- become one block each
    ///   (`TimeGridItem.stack`), however few there are;
    /// - and where more than `groupingAbove` blocks would still have to sit side by side, the ones that start in the same
    ///   `EventCalendar.groupingSlots` minutes are grouped too (coarser slots until the lanes fit), so a day with hundreds of
    ///   events is a few blocks, not hundreds of slivers.
    func timeGridDay(_ day: Date, events: [FeedEvent], groupingAbove maxLanes: Int? = nil) -> TimeGridDay {
        let start = calendar.startOfDay(for: day)
        let end = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400))
        var allDay: [FeedEvent] = []
        var items: [TimeGridItem] = []
        for event in events.sorted(by: { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }) {
            let eventEnd = max(event.endsAt, event.startsAt)
            // Touches the day: an event ending exactly at its start (an instant) counts on the day it is on.
            let touches = event.startsAt < end && (eventEnd > start || (eventEnd == event.startsAt && event.startsAt >= start))
            guard touches else { continue }
            if isAllDay(event) {
                allDay.append(event)
                continue
            }
            let from = event.startsAt <= start ? 0 : wallMinutes(event.startsAt)
            // The end, on the wall-clock axis the hours are labeled by. Where the clocks jumped inside the event, the wall
            // clock alone gets it wrong one way or the other (the repeated hour of a fall-back runs *backwards*, a spring-forward
            // hour doesn't exist but the elapsed time doesn't count it), so take whichever is later of the wall-clock end and
            // the start plus the real elapsed time: never shorter than it lasts, and on the labeled hour it ends on.
            let to: Double
            if eventEnd >= end {
                to = 1_440
            } else if event.startsAt >= start {
                to = max(wallMinutes(eventEnd), from + eventEnd.timeIntervalSince(event.startsAt) / 60)
            } else {
                to = wallMinutes(eventEnd)
            }
            // A short event is drawn at least `minimumBlockMinutes` tall, but always from where it really starts; one that
            // starts near midnight is cut at the day's end (the view gives every block a minimum height of its own).
            let shown = min(1_440, max(to, from + Self.minimumBlockMinutes))
            items.append(TimeGridItem(event: event, startMinute: from, endMinute: shown, lane: 0, lanes: 1, continued: event.startsAt < start))
        }
        return TimeGridDay(date: start, allDay: allDay, timed: Self.assignLanes(items, groupingAbove: maxLanes))
    }

    /// Minutes since midnight on the wall clock (so a day whose clocks changed still reads 9:00 as 540).
    private func wallMinutes(_ date: Date) -> Double {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) + Double(parts.second ?? 0) / 60
    }

    /// How far apart events' starts may be and still be "at the same time" (a group's first event is what the others are measured
    /// against), and how far apart their ends.
    static let groupStartToleranceMinutes = 10.0
    static let groupEndToleranceMinutes = 30.0

    /// How many minutes of start time one group takes in, finest first: events starting in the same slot become a group, and
    /// a day that is still too crowded is grouped again with the next, wider slot (the last is the whole day).
    static let groupingSlots: [Double] = [30, 60, 120, 240, 1_440]

    /// Lanes for `input`; with `maxLanes`, the crowded clusters (those needing more lanes) are first grouped.
    private static func assignLanes(_ input: [TimeGridItem], groupingAbove maxLanes: Int?) -> [TimeGridItem] {
        guard let maxLanes, maxLanes >= 1 else { return assignLanes(input) }
        var items = groupingSimilar(input)
        for slot in groupingSlots {
            let laned = assignLanes(items)
            guard laned.contains(where: { $0.lanes > maxLanes }) else { return laned }
            // Only what is in a crowded cluster is grouped; a quiet part of the day keeps its blocks.
            var groups: [Int: [TimeGridItem]] = [:]
            var kept: [TimeGridItem] = []
            for item in laned {
                if item.lanes > maxLanes { groups[Int((item.startMinute / slot).rounded(.down)), default: []].append(item) } else { kept.append(item) }
            }
            for key in groups.keys.sorted() {
                let group = groups[key] ?? []
                guard group.count > 1 else { kept.append(contentsOf: group); continue }
                // As short as any block: what it stands for is in what it opens into, not in its height.
                let start = group.map(\.startMinute).min() ?? 0
                kept.append(stacked(group, endMinute: start + minimumBlockMinutes))
            }
            items = kept
        }
        return assignLanes(items)
    }

    /// One block standing for all of `group` (several events, or groups): from the earliest start to `endMinute`.
    private static func stacked(_ group: [TimeGridItem], endMinute: Double) -> TimeGridItem {
        let members = group.flatMap(\.members).sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
        let start = group.map(\.startMinute).min() ?? 0
        return TimeGridItem(
            event: members[0], startMinute: start, endMinute: min(1_440, max(endMinute, start + minimumBlockMinutes)), lane: 0, lanes: 1, stack: members,
            continued: group.allSatisfy(\.continued))
    }

    /// Joins the events at about the same time into one block each: an event joins the most recent group whose first event it
    /// starts within `groupStartToleranceMinutes` of and ends within `groupEndToleranceMinutes` of. The block runs to the latest
    /// end among them. Single events stay as they are.
    private static func groupingSimilar(_ input: [TimeGridItem]) -> [TimeGridItem] {
        let sorted = input.sorted { ($0.startMinute, $0.endMinute, $0.id) < ($1.startMinute, $1.endMinute, $1.id) }
        var groups: [[TimeGridItem]] = []
        for item in sorted {
            var index = groups.count - 1
            var joined = false
            while index >= 0 {
                let first = groups[index][0]
                // (Groups are in order of their first start: no earlier one can be close enough either.)
                if item.startMinute - first.startMinute > groupStartToleranceMinutes { break }
                if abs(item.endMinute - first.endMinute) <= groupEndToleranceMinutes {
                    groups[index].append(item)
                    joined = true
                    break
                }
                index -= 1
            }
            if !joined { groups.append([item]) }
        }
        return groups.flatMap { group -> [TimeGridItem] in
            guard group.count > 1 else { return group }
            return [stacked(group, endMinute: group.map(\.endMinute).max() ?? 0)]
        }
    }

    /// Gives every item of a cluster of overlapping events a lane, so none covers another: each takes the first lane that is
    /// free by its start, and the whole cluster shares as many lanes as it needed.
    private static func assignLanes(_ input: [TimeGridItem]) -> [TimeGridItem] {
        let sorted = input.sorted {
            ($0.startMinute, $1.endMinute - $1.startMinute, $0.id) < ($1.startMinute, $0.endMinute - $0.startMinute, $1.id)
        }
        var result: [TimeGridItem] = []
        var cluster: [Int] = []
        var laneEnds: [Double] = []
        var clusterEnd = -Double.infinity
        func close() {
            for index in cluster { result[index].lanes = max(1, laneEnds.count) }
            cluster = []
            laneEnds = []
        }
        for var item in sorted {
            if item.startMinute >= clusterEnd { close() }
            let lane = laneEnds.firstIndex { $0 <= item.startMinute } ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(item.endMinute) } else { laneEnds[lane] = item.endMinute }
            item.lane = lane
            clusterEnd = cluster.isEmpty ? item.endMinute : max(clusterEnd, item.endMinute)
            cluster.append(result.count)
            result.append(item)
        }
        close()
        return result
    }

    // MARK: The preview's neighbors

    /// What the calendar's preview overlay pages through: `events` in time order, cut to `radius` on either side of the one
    /// tapped (`id`). Empty if that event isn't among them.
    func previewWindow(of events: [FeedEvent], around id: String, radius: Int = 5) -> [FeedEvent] {
        let sorted = events.sorted { ($0.startsAt, $0.endsAt, $0.id) < ($1.startsAt, $1.endsAt, $1.id) }
        guard let index = sorted.firstIndex(where: { $0.id == id }) else { return [] }
        return Array(sorted[max(0, index - radius)...min(sorted.count - 1, index + radius)])
    }
}

extension Countabilibar.SourceCount {
    /// One chip per source from several pages' chips (Home's posts feed and events strip share one Countabilibar, as the web
    /// app's Home does): counts add up, a source or author counts as hidden if any page has it hidden, and the order is
    /// the bar's own -- most first, ties by name.
    static func merged(_ lists: [[Countabilibar.SourceCount]]) -> [Countabilibar.SourceCount] {
        var bySource: [FeedSource: Countabilibar.SourceCount] = [:]
        var firstSeen: [FeedSource] = []
        for list in lists {
            for chip in list {
                guard var known = bySource[chip.source] else {
                    bySource[chip.source] = chip
                    firstSeen.append(chip.source)
                    continue
                }
                known.count += chip.count
                for (kind, count) in chip.kinds { known.kinds[kind, default: 0] += count }
                known.isHidden = known.isHidden || chip.isHidden
                for author in chip.authors {
                    if let index = known.authors.firstIndex(where: { $0.id == author.id }) {
                        known.authors[index].count += author.count
                        for (kind, count) in author.kinds { known.authors[index].kinds[kind, default: 0] += count }
                        known.authors[index].isHidden = known.authors[index].isHidden || author.isHidden
                    } else {
                        known.authors.append(author)
                    }
                }
                known.authors.sort {
                    $0.count != $1.count ? $0.count > $1.count : $0.author.name.localizedCaseInsensitiveCompare($1.author.name) == .orderedAscending
                }
                bySource[chip.source] = known
            }
        }
        return firstSeen.compactMap { bySource[$0] }.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }
}
