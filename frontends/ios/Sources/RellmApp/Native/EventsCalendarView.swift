import SwiftUI
import UIKit

/// The Events calendar, as the web app's FullCalendar one: a month of days with each event a colored chip in its day, a week of
/// day columns with every event a block placed (and sized) by the hours it covers, or a single day the same way -- never a
/// list of cards. Events are in their server's primary color. Tapping an event opens the preview overlay (the event's card with
/// its neighbors to the left and right, `EventPreviewOverlay`); tapping a day's number or a week's column header opens that day.
struct EventsCalendarView: View {
    @ObservedObject var model: EventsModel
    var strip = false
    @EnvironmentObject private var session: NativeSession
    /// The coordinate space of the whole content of the page the calendar is on, which the page names (`coordinateSpace(name:)`): how far
    /// down it the calendar starts says how much of the page is left for it.
    nonisolated static let pageSpace = "eventsPageContent"

    var body: some View {
        Content(model: model, strip: strip, brandings: session.serverBrandings, preferences: session.preferences)
    }

    private struct Content: View {
        @ObservedObject var model: EventsModel
        let strip: Bool
        @ObservedObject var brandings: ServerBrandingStore
        /// Holds "Group Crowded Events".
        @ObservedObject var preferences: UserPreferences
        @EnvironmentObject private var session: NativeSession
        @EnvironmentObject private var app: AppModel
        @Environment(\.appTheme) private var theme
        @Environment(\.colorScheme) private var scheme
        @Environment(\.unverifiedAuthors) private var unverifiedAuthors
        @StateObject private var pager = CalendarPager()
        @ObservedObject private var repro = Repro.shared

        var body: some View {
            let palette = makePalette()
            let _ = { Repro.shared.title = title }()
            VStack(spacing: 8) {
                toolbar
                // Every span is three pages side by side, of which a swipe (or an arrow, or "Today") slides to the one before or
                // after: the month by whole months, the week by days (up to a week), the day by days.
                switch model.span {
                case .month: MonthGrid(model: model, pager: pager, strip: strip, palette: palette, open: { open($0, from: $1, palette: palette) })
                case .week:
                    TimeGridSection(
                        model: model, pager: pager, strip: strip, grids: model.panGrids(groupingAbove: groupingLanes), groups: preferences.groupsCrowdedEvents,
                        visibleStart: 7, visibleCount: 7, palette: palette, open: { open($0, from: $1, palette: palette) },
                        openGroup: { openGroup($0, selecting: $1, from: $2, palette: palette) },
                        showDay: { if pager.tapsAllowed { model.showDay($0) } })
                case .day:
                    TimeGridSection(
                        model: model, pager: pager, strip: strip, grids: model.panGrids(groupingAbove: groupingLanes), groups: preferences.groupsCrowdedEvents,
                        visibleStart: 1, visibleCount: 1, palette: palette,
                        open: { open($0, from: $1, palette: palette) },
                        openGroup: { openGroup($0, selecting: $1, from: $2, palette: palette) }, showDay: nil)
                }
                if !model.failedHosts.isEmpty {
                    Label("Couldn't load events from \(model.failedHosts.joined(separator: ", "))", systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .animation(Motion.smooth(duration: 0.3), value: model.span)
            .onAppear { if Repro.isOn { model.setSpan(Repro.span == "month" ? .month : .week) } }
        }

        // MARK: Toolbar

        private var toolbar: some View {
            VStack(spacing: 6) {
                HStack {
                    Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 36, height: 32) }
                        .accessibilityLabel("Previous \(spanName)")
                    Spacer()
                    Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer()
                    Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 36, height: 32) }
                        .accessibilityLabel("Next \(spanName)")
                }
                // The loading spinner sits in the header, just left of the right arrow, always laid out and only faded: it never
                // moves anything around it.
                .overlay(alignment: .trailing) {
                    ProgressView()
                        .controlSize(.small)
                        .opacity(model.isLoading ? 1 : 0)
                        .padding(.trailing, 40)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .animation(.easeInOut(duration: 0.25), value: model.isLoading)
                }
                HStack(spacing: 10) {
                    Button("Today") { goToToday() }.font(.subheadline).buttonStyle(.bordered).controlSize(.small)
                    Picker(
                        "View",
                        selection: Binding(get: { model.span }, set: { if !pager.busy && model.jump == nil { model.setSpan($0) } })
                    ) {
                        Text("Month").tag(CalendarSpan.month)
                        Text("Week").tag(CalendarSpan.week)
                        Text("Day").tag(CalendarSpan.day)
                    }
                    .pickerStyle(.segmented)
                    .blocksTabSwipe()
                }
            }
        }

        /// The arrows: the calendar slides a page, and moves there when it arrives.
        private func step(_ direction: Int) {
            guard !pager.busy, model.jump == nil else { return }
            pager.slide(direction) { model.shift(by: direction) }
        }

        /// "Today" slides there in one shift -- the page that comes in from the side is today's, however far away -- rather
        /// than paging through everything between.
        private func goToToday() {
            guard !pager.busy, model.jump == nil else { return }
            let calendar = model.calendar
            let target = calendar.anchor(for: Date(), span: model.span)
            let current = model.month
            guard target != current else { model.goToToday(); return }
            let direction = target > current ? 1 : -1
            if target == calendar.shifted(current, span: model.span, by: direction) {
                pager.slide(direction) { model.shift(by: direction); model.selectToday() }
                return
            }
            model.beginJump(to: target, direction: direction)
            Task {
                // Its events first (but not for long: a slow server shouldn't hold the slide up; a late answer still lands).
                let load = Task { await model.preload(around: target) }
                await Deadline.race(milliseconds: 900) { await load.value }
                pager.slide(direction) { model.finishJump(selecting: calendar.calendar.startOfDay(for: Date())) }
            }
        }

        /// How many events may sit side by side in a day's column before the ones at about the same time are grouped into one block
        /// (nil: never, grouping is off): a week's columns are narrow, a day's are not.
        private var groupingLanes: Int? {
            guard preferences.groupsCrowdedEvents else { return nil }
            return model.span == .day ? 4 : 2
        }

        private var spanName: String {
            switch model.span {
            case .month: return "month"
            case .week: return "week"
            case .day: return "day"
            }
        }

        private var title: String {
            let cal = model.calendar
            func style() -> Date.FormatStyle {
                Date.FormatStyle(date: .omitted, time: .omitted, locale: cal.calendar.locale ?? .current, calendar: cal.calendar, timeZone: cal.calendar.timeZone)
            }
            switch model.span {
            case .month: return model.month.formatted(style().month(.wide).year())
            case .week:
                let end = cal.calendar.date(byAdding: .day, value: 6, to: model.month) ?? model.month
                return "\(model.month.formatted(style().month(.abbreviated).day())) – \(end.formatted(style().month(.abbreviated).day().year()))"
            case .day: return model.month.formatted(style().weekday(.wide).month(.wide).day().year())
            }
        }

        // MARK: Colors and taps

        /// Each event is drawn in its server's colors (primary, with its contrasting text), as the web app's `border-color-primary` chips.
        private func makePalette() -> EventPalette {
            var colors: [FeedSource: (fill: Color, text: Color)] = [:]
            for source in model.eventSources {
                if source.kind == .rellm {
                    let branding = source.host == session.mainHost ? app.branding : (brandings.branding(for: source.host) ?? .fallback)
                    let look = AppTheme(branding: branding, dark: scheme == .dark)
                    colors[source] = (look.bar, look.onBar)
                } else {
                    colors[source] = (Color.gray, Color.white)
                }
            }
            return EventPalette(colors: colors, fallback: (theme.bar, theme.onBar))
        }

        private func open(_ event: FeedEvent, from frame: CGRect?, palette: EventPalette) {
            // A sweep through the calendar that happens to end (or begin) on an event is not a tap on it.
            guard !pager.swallowsTap, !TabSwipeGuard.swallowsTap else { return }
            let window = model.calendar.previewWindow(of: model.events, around: event.id)
            guard !window.isEmpty else { return }
            withAnimation(Motion.smooth) {
                session.eventPreviews.open(EventPreview(
                    events: window, selectedId: event.id, calendar: model.calendar, unverifiedAuthors: unverifiedAuthors,
                    origin: frame, originColor: palette(event.source).fill))
            }
        }

        /// A group of events (a block standing for many at about the same time, an all-day strip's "+N more") opens in the
        /// preview overlay -- the same one a single event opens -- with all of them, the first at the left.
        private func openGroup(_ events: [FeedEvent], selecting id: String?, from frame: CGRect?, palette: EventPalette) {
            guard !pager.swallowsTap, !TabSwipeGuard.swallowsTap, let first = events.first else { return }
            withAnimation(Motion.smooth) {
                session.eventPreviews.open(EventPreview(
                    events: events, selectedId: id ?? first.id, calendar: model.calendar, startsAtLeading: true, unverifiedAuthors: unverifiedAuthors,
                    origin: frame, originColor: palette(first.source).fill))
            }
        }
    }
}

/// Where a view is on the window, asked for only when needed -- a chip when it is tapped -- rather than tracked while the calendar pans
/// and scrolls (a frame preference on every chip would re-run on every frame of a pan). SwiftUI's own proxy, not a `UIView` per chip: on
/// the Mac every scroll event is also a hover, for which SwiftUI looks through the page for what is under the pointer, and each
/// platform view in it made that search so much longer that the calendar scrolled at a few frames a second.
private final class FrameBox {
    var proxy: GeometryProxy?
}

/// A `Button` whose action is handed where the button is on the window at the moment it is tapped.
struct FrameCapturingButton<Label: View>: View {
    let action: (CGRect?) -> Void
    let label: () -> Label
    @State private var box = FrameBox()

    init(action: @escaping (CGRect?) -> Void, @ViewBuilder label: @escaping () -> Label) {
        self.action = action
        self.label = label
    }

    var body: some View {
        Button { action(box.proxy?.frame(in: .global)) } label: {
            label().reproIf(!Repro.shared.on("old")) { $0.background(ReproMarker()) }.background(
                GeometryReader { proxy in
                    let _ = { box.proxy = proxy }()
                    Color.clear
                })
        }
    }
}

struct EventPalette {
    let colors: [FeedSource: (fill: Color, text: Color)]
    let fallback: (fill: Color, text: Color)
    func callAsFunction(_ source: FeedSource) -> (fill: Color, text: Color) { colors[source] ?? fallback }
}

// MARK: - Month

/// The month: a header of weekday names over weeks of day cells, each cell its day's number (tap: that day) and as many of its
/// events as fit, as chips, then "+N" (tap: that day).
private struct MonthGrid: View {
    @ObservedObject var model: EventsModel
    @ObservedObject var pager: CalendarPager
    let strip: Bool
    let palette: EventPalette
    let open: (FeedEvent, CGRect?) -> Void
    @Environment(\.appTheme) private var theme
    @State private var width: CGFloat = 0
    @State private var panIsSideways: Bool?

    /// The height the page shows at once, and where in the page's content the weeks start (`CalendarFill`).
    @State private var room: CGFloat = 0
    @State private var top: CGFloat?

    private func cellHeight(_ weeks: Int) -> CGFloat { CalendarFill.monthCell(weeks: weeks, room: room, top: top, strip: strip) }
    private var pageWidth: CGFloat { width > 0 ? width : 320 }

    var body: some View {
        let pages = model.monthPages
        let cells = pages.map { cellHeight($0.count) }
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(model.calendar.weekdaySymbols(short: false).enumerated()), id: \.offset) { _, symbol in
                    Text(String(symbol.prefix(3))).font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 4)
            // (One page across the width it is offered, with the month before one page to the left and the next one to the right:
            // `ColumnStrip` sizes them from that offer by itself, so no measured width can leave them too wide.)
            ColumnStrip(visible: 1, leading: 1) {
                ForEach(0..<3, id: \.self) { index in
                    VStack(spacing: 0) {
                        ForEach(Array(pages[index].enumerated()), id: \.offset) { _, week in
                            HStack(spacing: 0) {
                                ForEach(week) { day in cell(day, height: cells[index]) }
                            }
                        }
                    }
                    // (The months either side are only there to slide in.)
                    .allowsHitTesting(index == 1)
                    .accessibilityHidden(index != 1)
                }
            }
            .modifier(MonthSlide(offset: pager.offset, pageWidth: pageWidth, heights: pages.indices.map { cells[$0] * CGFloat(pages[$0].count) }))
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(EventsCalendarView.pageSpace)).minY } action: { new in
                top = top.map { SettledMeasurement.settled($0, measured: new) } ?? new
            }
        }
        // (Behind the month, so its height is nobody's: only read.)
        .background(alignment: .top) {
            Color.clear
                .containerRelativeFrame(.vertical)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = SettledMeasurement.settled(room, measured: $0) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        // The width the parent offers (see `offeredWidth`): the pages' own width is fixed from this very number.
        .offeredWidth($width)
        .clipped()
        .onChange(of: pageWidth, initial: true) { _, new in pager.step = new }
        .scrollDisabled(panIsSideways == true)
        .modifier(PanWeek(enabled: true, changed: panChanged, ended: panEnded, cancelled: panCancelled))
    }

    private func panChanged(_ drag: CalendarPan) {
        pager.dragMoved()
        guard !pager.busy, model.jump == nil else { return }
        if panIsSideways == nil { panIsSideways = abs(drag.translation.width) > abs(drag.translation.height) }
        guard panIsSideways == true else { return }
        pager.pan = min(max(drag.translation.width, -pageWidth), pageWidth)
    }

    private func panCancelled() {
        pager.dragEnded()
        guard panIsSideways != nil else { return }
        panIsSideways = nil
        if !pager.busy { withAnimation(Motion.smooth(duration: 0.2)) { pager.pan = 0 } }
    }

    /// Lets go on the month it is nearest -- or, flicked, the next one in that direction.
    private func panEnded(_ drag: CalendarPan) {
        pager.dragEnded()
        defer { panIsSideways = nil }
        guard panIsSideways == true, !pager.busy, model.jump == nil else { return }
        let momentum = drag.momentum
        var direction = 0
        if let velocity = drag.trackpadVelocity {
            direction = TrackpadSwipe.page(translation: pager.pan, velocity: velocity, width: pageWidth)
        } else if abs(pager.pan) > pageWidth * 0.4 || abs(momentum) > pageWidth * 0.6 {
            direction = (abs(momentum) > pageWidth * 0.6 ? momentum : pager.pan) < 0 ? 1 : -1
        }
        pager.settle(toward: direction) { if direction != 0 { model.shift(by: direction) } }
    }

    private func cell(_ day: CalendarDay, height: CGFloat) -> some View {
        let chipLimit = CalendarFill.chips(cellHeight: height)
        return VStack(spacing: 2) {
            Button { if pager.tapsAllowed { model.showDay(day.date) } } label: {
                Text("\(model.calendar.calendar.component(.day, from: day.date))")
                    .font(.caption.weight(day.isToday ? .bold : .regular))
                    .foregroundStyle(day.isToday ? theme.onAccentAnchor : (day.inMonth ? Color.primary : Color.secondary.opacity(0.6)))
                    .frame(minWidth: 22, minHeight: 22)
                    .background { if day.isToday { Circle().fill(theme.accentAnchor) } }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(day.date, format: .dateTime.weekday(.wide).month().day()))
            .accessibilityHint("Shows this day")
            ForEach(day.events.prefix(chipLimit)) { event in chip(event) }
            if day.events.count > chipLimit {
                Button { if pager.tapsAllowed { model.showDay(day.date) } } label: {
                    Text("+\(day.events.count - chipLimit) more").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 1)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .top)
        .background(day.isToday ? theme.anchor.opacity(0.08) : Color.clear)
        .overlay(Rectangle().strokeBorder(Color.secondary.opacity(0.25), lineWidth: 0.5))
        .opacity(day.inMonth ? 1 : 0.65)
    }

    private func chip(_ event: FeedEvent) -> some View {
        let colors = palette(event.source)
        return FrameCapturingButton(action: { open(event, $0) }) {
            Text(event.title)
                .font(.system(size: 9.5, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(colors.fill, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                .foregroundStyle(colors.text)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(event.title)
        .accessibilityHint("Opens the event")
    }
}

/// The month's three pages slid by the drag, in a window one page wide whose height eases from this month's to the one being slid to
/// (months have four to six weeks). It reads the offset itself, so a touch re-runs this body and not the month's cells.
private struct MonthSlide: ViewModifier {
    @ObservedObject var offset: FollowingOffset
    /// One page's width, for how far through a slide the drag is (the pages' own width comes from the layout, not from this).
    let pageWidth: CGFloat
    /// How tall the month before, this month and the month after are.
    let heights: [CGFloat]

    func body(content: Content) -> some View {
        let pan = offset.value
        let progress = min(1, abs(pan) / pageWidth)
        let neighbor = pan < 0 ? heights[2] : heights[0]
        let height = heights[1] + (neighbor - heights[1]) * progress
        content
            .offset(x: pan)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
            .clipped()
    }
}

// MARK: - Week and day

/// The hours of one or seven days, as FullCalendar's `timeGrid`: a column per day under a header (the weekday and date; in the
/// week, tap: that day), a strip above the hours for all-day events, then the day's 24 hours -- scrolled to the first event --
/// with each timed event a block as tall as it lasts, overlapping events side by side, and a line for now in today's column.
private struct TimeGridSection: View {
    @ObservedObject var model: EventsModel
    @ObservedObject var pager: CalendarPager
    let strip: Bool
    /// Every day drawn, laid out (`EventsModel.panGrids`): the visible ones (`visibleCount` from `visibleStart`) and the days
    /// either side of them (a page each way).
    let grids: [TimeGridDay]
    /// "Group Crowded Events": crowded blocks are groups, and a crowded all-day strip shows only its first few events.
    let groups: Bool
    let visibleStart: Int
    let visibleCount: Int
    let palette: EventPalette
    /// Opens an event's card, with where its chip was on the window (the overlay grows out of it).
    let open: (FeedEvent, CGRect?) -> Void
    /// Opens a group of events as a row of cards, the second argument being the one in the middle (nil: the first).
    let openGroup: ([FeedEvent], String?, CGRect?) -> Void
    let showDay: ((Date) -> Void)?
    @Environment(\.appTheme) private var theme
    /// Whether the drag in progress is a sideways one (nil: not decided). A horizontal drag pans the days, following the
    /// finger, and settles on a day -- or, flicked, a page (a week, a day) on.
    @State private var panIsSideways: Bool?
    @State private var width: CGFloat = 0
    @ObservedObject private var repro = Repro.shared

    /// How many all-day events a day's strip lists before "+N more" (with grouping on).
    private static let allDayLimit = 3
    private let gutter: CGFloat = 40
    private let hourHeight: CGFloat = 48
    private static let bottomRoom: CGFloat = 20
    /// Where in the page's content the hours start: they take the rest of the page (`CalendarFill`).
    @State private var hoursTop: CGFloat?
    /// (Held, not observed: only what is in the hours cares.)
    @State private var hoursScrolling = ScrollingState()
    private var dayHeight: CGFloat { hourHeight * 24 + Self.bottomRoom }
    /// One day's width -- for what a drag and an arrow move by; the columns themselves are laid out by `ColumnStrip`.
    private var columnWidth: CGFloat { max((width > 0 ? width : 320) - gutter, 1) / CGFloat(visibleCount) }
    /// The most a drag can move: a week (what is loaded and drawn beyond the visible days).
    private var panLimit: CGFloat { columnWidth * CGFloat(visibleStart) }

    var body: some View {
        let now = Date()
        // What the all-day strip and the hours' start are about: the days on screen.
        let visible = Array(grids.dropFirst(visibleStart).prefix(visibleCount))
        VStack(spacing: 0) {
            header(grids, now: now)
            // (From every day drawn, so the all-day events of a week being swiped in are there as it arrives.)
            if grids.contains(where: { !$0.allDay.isEmpty }) { allDayStrip(grids) }
            hours(grids, visible: visible, now: now)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(Rectangle().strokeBorder(Color.secondary.opacity(0.25), lineWidth: 0.5))
        // (The width the parent offers, as in `MonthGrid`: the columns' own width comes from this number.)
        .offeredWidth($width)
        .clipped()
        .scrollDisabled(panIsSideways == true)
        .onChange(of: panLimit, initial: true) { _, new in pager.step = new }
        .modifier(PanWeek(enabled: true, changed: panChanged, ended: panEnded, cancelled: panCancelled))
    }

    /// The days' columns as one strip, wider than the window: shifted by the drag and clipped to the visible days.
    /// (Every column is a direct child, one `ForEach`: `ColumnStrip` makes each the offered width over `visibleCount`, wherever the
    /// window is, so the columns follow the width the parent offers on every layout pass -- nothing measured earlier can keep them
    /// as wide as a landscape screen.)
    private func strip<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ColumnStrip(visible: visibleCount, leading: visibleStart) { content() }
            .modifier(FollowingShift(offset: pager.offset))
            .clipped()
    }

    /// Whether the day at `index` of the days drawn is one of the days on screen at rest (the others are only there to slide in).
    private func inWindow(_ index: Int) -> Bool { index >= visibleStart && index < visibleStart + visibleCount }

    // MARK: Panning

    private func panChanged(_ drag: CalendarPan) {
        pager.dragMoved()
        guard !pager.busy, model.jump == nil else { return }
        if panIsSideways == nil { panIsSideways = abs(drag.translation.width) > abs(drag.translation.height) }
        guard panIsSideways == true else { return }
        pager.pan = min(max(drag.translation.width, -panLimit), panLimit)
    }

    private func panCancelled() {
        pager.dragEnded()
        guard panIsSideways != nil else { return }
        panIsSideways = nil
        if !pager.busy { withAnimation(Motion.smooth(duration: 0.2)) { pager.pan = 0 } }
    }

    /// Lets go on the nearest day -- or, flicked, a week away -- and then (once it has slid there) moves the calendar to it,
    /// with the strip back at rest, so nothing visibly changes.
    private func panEnded(_ drag: CalendarPan) {
        pager.dragEnded()
        defer { panIsSideways = nil }
        guard panIsSideways == true, !pager.busy, model.jump == nil else { return }
        let travelled = pager.pan
        let momentum = drag.momentum
        let days: Int
        if let velocity = drag.trackpadVelocity, visibleCount == 1 {
            days = TrackpadSwipe.page(translation: travelled, velocity: velocity, width: columnWidth)
        } else if abs(momentum) > columnWidth * 2.5 {
            days = momentum < 0 ? visibleStart : -visibleStart
        } else {
            days = max(-visibleStart, min(visibleStart, Int((-travelled / columnWidth).rounded())))
        }
        pager.settle(to: -CGFloat(days) * columnWidth) { if days != 0 { model.moveCalendar(byDays: days) } }
    }

    // MARK: Header and all-day

    private func header(_ grids: [TimeGridDay], now: Date) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: gutter)
            strip {
                ForEach(Array(grids.enumerated()), id: \.element.date) { index, grid in
                    headerCell(grid, now: now).windowed(inWindow(index))
                }
            }
        }
        .background(Color(.secondarySystemBackground).opacity(0.6))
    }

    private func headerCell(_ grid: TimeGridDay, now: Date) -> some View {
        let today = model.calendar.calendar.isDate(grid.date, inSameDayAs: now)
        return Button { showDay?(grid.date) } label: {
            VStack(spacing: 1) {
                Text(grid.date, format: .dateTime.weekday(.abbreviated)).font(.caption2).foregroundStyle(.secondary)
                Text(grid.date, format: .dateTime.day())
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(today ? theme.onAccentAnchor : Color.primary)
                    .frame(minWidth: 26, minHeight: 26)
                    .background { if today { Circle().fill(theme.accentAnchor) } }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(showDay == nil)
        .accessibilityLabel(Text(grid.date, format: .dateTime.weekday(.wide).month().day()))
        .accessibilityHint(showDay == nil ? "" : "Shows this day")
    }

    private func allDayStrip(_ grids: [TimeGridDay]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text("all-day").font(.system(size: 9)).foregroundStyle(.secondary).frame(width: gutter).padding(.top, 3)
            strip {
                ForEach(Array(grids.enumerated()), id: \.element.date) { index, grid in
                    // With grouping on, a crowded day lists its first few and "+N more", which opens the rest as a row of cards (a
                    // hundred all-day events would otherwise be a hundred chips, and a strip as tall as the screen).
                    let limit = groups && grid.allDay.count > Self.allDayLimit + 1 ? Self.allDayLimit : grid.allDay.count
                    VStack(spacing: 2) {
                        ForEach(grid.allDay.prefix(limit)) { event in
                            let colors = palette(event.source)
                            FrameCapturingButton(action: { open(event, $0) }) {
                                Text(event.title)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .lineLimit(1)
                                    .padding(.horizontal, 3).padding(.vertical, 1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(colors.fill, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                                    .foregroundStyle(colors.text)
                            }
                            .buttonStyle(.plain)
                        }
                        if limit < grid.allDay.count {
                            FrameCapturingButton(action: { openGroup(grid.allDay, grid.allDay[limit].id, $0) }) {
                                Text("+\(grid.allDay.count - limit) more")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(grid.allDay.count - limit) more all-day events")
                            .accessibilityHint("Opens them")
                        }
                    }
                    .padding(.horizontal, 1)
                    .frame(maxWidth: .infinity)
                    .windowed(inWindow(index))
                }
            }
        }
        .padding(.vertical, 2)
        .overlay(alignment: .top) { Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 0.5) }
    }

    // MARK: Hours

    private func hours(_ grids: [TimeGridDay], visible: [TimeGridDay], now: Date) -> some View {
        let first = TimeGridDay.firstStart(of: visible, skippingContinuations: true)
        let todayVisible = visible.contains { model.calendar.calendar.isDate($0.date, inSameDayAs: now) }
        let startHour: Int = {
            if let first { return max(0, Int(first / 60) - 1) }
            if todayVisible { return max(0, model.calendar.calendar.component(.hour, from: now) - 1) }
            return 8
        }()
        return ScrollViewReader { reader in
            ScrollView(.vertical, showsIndicators: true) {
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { hour in
                            HStack(alignment: .top, spacing: 0) {
                                Text(label(forHour: hour))
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                    .frame(width: gutter - 4, alignment: .trailing)
                                    .padding(.trailing, 4)
                                    .offset(y: -5)
                                Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 0.5)
                            }
                            .frame(height: hourHeight, alignment: .top)
                            .id(hour)
                        }
                    }
                    HStack(spacing: 0) {
                        Color.clear.frame(width: gutter)
                        strip {
                            ForEach(Array(grids.enumerated()), id: \.element.date) { index, grid in
                                column(grid, now: now, interactive: inWindow(index)).windowed(inWindow(index))
                            }
                        }
                    }
                }
                .modifier(ScrollingIsNotPointing(enabled: !repro.on("phase")))
                // A little room under midnight, for a block that starts just before it.
                .frame(height: dayHeight)
                // At the top or bottom of the hours, a drag carries on into the page the calendar is in.
                .background(ScrollChaining())
            }
            .modifier(ScrollPhaseReporter(scrolling: hoursScrolling))
            .environmentObject(hoursScrolling)
            .containerRelativeFrame(.vertical, alignment: .top) { room, _ in
                CalendarFill.hours(room: room, top: hoursTop, strip: strip, content: dayHeight)
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(EventsCalendarView.pageSpace)).minY } action: { new in
                hoursTop = hoursTop.map { SettledMeasurement.settled($0, measured: new) } ?? new
            }
            .onAppear { reader.scrollTo(startHour, anchor: .top) }
            // (A swiped calendar keeps the hours where the reader has them.)
            // Events that arrive after the range opened (a slow server) bring the grid to the first of them -- once, so a
            // later refresh doesn't pull the reader back from wherever they scrolled.
            .onChange(of: first == nil) { _, none in if !none && pager.commitCount == 0 { reader.scrollTo(startHour, anchor: .top) } }
        }
    }

    /// Where a block is in its day's column, `width` wide. Never wider than its lane, so a crowded day can't spill over into the next one.
    private func frame(of item: TimeGridItem, width: CGFloat) -> CGRect {
        let lane = width / CGFloat(item.lanes)
        return CGRect(
            x: CGFloat(item.lane) * lane + 1, y: CGFloat(item.startMinute / 60) * hourHeight,
            width: max(1, lane - 2), height: max(16, CGFloat((item.endMinute - item.startMinute) / 60) * hourHeight - 1))
    }

    /// One day's column. `interactive` is false for the days only drawn to slide in: their blocks are plain shapes (no taps,
    /// no accessibility elements) and they have no clock line, so the week either side costs little until it arrives.
    ///
    /// The blocks are never buttons: the column takes the taps and finds the block by where it is. On the Mac every scroll event is
    /// also a hover, which looks through everything that could be under the pointer: with a button per block the hours scrolled at
    /// a few frames a second.
    private func column(_ grid: TimeGridDay, now: Date, interactive: Bool) -> some View {
        let calendar = model.calendar.calendar
        // The line for now lives in today's column; the days next to it get one too, for the turn of midnight.
        let nearToday = abs(calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: grid.date).day ?? 99) <= 1
        return GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if interactive {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .local) { point in
                            // (The last one drawn is on top.)
                            guard let item = grid.timed.last(where: { frame(of: $0, width: geo.size.width).contains(point) }) else { return }
                            tapped(item, in: geo)
                        }
                        .accessibilityHidden(true)
                }
                ForEach(repro.on("empty") && (interactive || repro.on("neighbors")) ? grid.timed : []) { item in
                    let place = frame(of: item, width: geo.size.width)
                    block(item, height: place.height, action: interactive ? { tapped(item, in: geo) } : nil)
                        .frame(width: place.width, height: place.height)
                        .offset(x: place.minX, y: place.minY)
                }
                .allowsHitTesting(!repro.on("old"))
                // Its own timeline, so the line moves with the clock (and into the next day's column at midnight) without
                // rebuilding the day's blocks.
                if nearToday {
                    TimelineView(.everyMinute) { context in
                        if model.calendar.calendar.isDate(grid.date, inSameDayAs: context.date) {
                            let minutes = Self.minutes(of: context.date, in: model.calendar.calendar)
                            Rectangle().fill(Color.red).frame(height: 1.5).offset(y: CGFloat(minutes / 60) * hourHeight)
                                .accessibilityHidden(true)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: dayHeight)
        .overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.25)).frame(width: 0.5) }
    }

    private func tapped(_ item: TimeGridItem, in column: GeometryProxy) {
        let day = column.frame(in: .global)
        let origin = frame(of: item, width: column.size.width).offsetBy(dx: day.minX, dy: day.minY)
        if item.isStack { openGroup(item.stack, nil, origin) } else { open(item.event, origin) }
    }

    /// `action`: what activating it does for VoiceOver (nil: it is only drawn).
    @ViewBuilder
    private func block(_ item: TimeGridItem, height: CGFloat, action: (() -> Void)?) -> some View {
        let label = Group {
            if item.isStack { stackLabel(item) } else { eventLabel(item, height: height) }
        }
        if let action, !repro.on("old") {
            Button(action: action) { label.background(ReproMarker()) }.buttonStyle(.plain)
        } else if let action, repro.on("noax") {
            label
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.isStack ? stackAccessibilityLabel(item) : "\(item.event.title), \(model.calendar.timeRange(item.event))")
                .accessibilityHint(item.isStack ? "Opens them" : "Opens the event")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, action)
        } else {
            label
        }
    }

    /// "12 events at 9:00 AM", or "12 events starting between 9:00 AM and 9:25 AM": the group's own span of start times, not
    /// one member's start and end.
    private func stackAccessibilityLabel(_ item: TimeGridItem) -> String {
        let cal = model.calendar.calendar
        let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: cal.locale ?? .current, calendar: cal, timeZone: cal.timeZone)
        let starts = item.stack.map(\.startsAt)
        guard let first = starts.min(), let last = starts.max() else { return "\(item.stack.count) events" }
        let from = first.formatted(style)
        let to = last.formatted(style)
        return from == to
            ? "\(item.stack.count) events at \(from)"
            : "\(item.stack.count) events starting between \(from) and \(to)"
    }

    private func eventLabel(_ item: TimeGridItem, height: CGFloat) -> some View {
        let colors = palette(item.event.source)
        return VStack(alignment: .leading, spacing: 0) {
            Text(item.event.title).font(.system(size: 10, weight: .bold)).lineLimit(height > 36 ? 2 : 1)
            if height >= 34 {
                Text(model.calendar.timeRange(item.event)).font(.system(size: 9)).lineLimit(1).opacity(0.9)
            }
        }
        .padding(.horizontal, 3).padding(.vertical, 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(colors.fill, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
        .foregroundStyle(colors.text)
        .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    /// Many events at about the same time as one block: how many, in the colors of their server (the app's when they are from
    /// several), with a second card edge behind it. Tapping it opens them as a row of cards.
    private func stackLabel(_ item: TimeGridItem) -> some View {
        let sources = Set(item.stack.map(\.source))
        let colors = sources.count == 1 ? palette(item.event.source) : palette.fallback
        let count = item.stack.count
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 3) {
                Image(systemName: "rectangle.stack.fill").font(.system(size: 9))
                Text("\(count) events").font(.system(size: 10, weight: .bold)).lineLimit(1)
            }
            HStack(spacing: 2) {
                Image(systemName: "rectangle.stack.fill").font(.system(size: 9))
                Text("\(count)").font(.system(size: 10, weight: .bold)).lineLimit(1)
            }
            Text("\(count)").font(.system(size: 10, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
        }
        .padding(.horizontal, 3).padding(.vertical, 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(colors.fill, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.white.opacity(0.55), lineWidth: 1))
        .foregroundStyle(colors.text)
        .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private func label(forHour hour: Int) -> String {
        guard hour > 0 else { return "" }
        let cal = model.calendar.calendar
        let date = cal.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
        return date.formatted(Date.FormatStyle(date: .omitted, time: .omitted, locale: cal.locale ?? .current, calendar: cal, timeZone: cal.timeZone).hour())
    }

    private static func minutes(of date: Date, in calendar: Calendar) -> Double {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }
}

/// Whether a scroll view is being scrolled, observed only by the small modifier that needs it.
@MainActor
private final class ScrollingState: ObservableObject {
    @Published var isScrolling = false
}

private struct ScrollPhaseReporter: ViewModifier {
    let scrolling: ScrollingState

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in
                if scrolling.isScrolling != phase.isScrolling { scrolling.isScrolling = phase.isScrolling }
            }
        } else {
            content
        }
    }
}

/// While its scroll view moves, nothing in it can be under the pointer.
private struct ScrollingIsNotPointing: ViewModifier {
    var enabled = true
    @EnvironmentObject private var scrolling: ScrollingState

    func body(content: Content) -> some View {
        content.allowsHitTesting(!(enabled && scrolling.isScrolling))
    }
}

/// A sideways drag of the calendar's pages, by a finger or a click-drag (`DragGesture`) or by two fingers on a trackpad (`TrackpadPan`).
private struct CalendarPan {
    let translation: CGSize
    /// How much further it would have gone by itself.
    let momentum: CGFloat
    /// The horizontal velocity of a trackpad's swipe; nil for a drag.
    var trackpadVelocity: CGFloat?

    init(_ drag: DragGesture.Value) {
        translation = drag.translation
        momentum = drag.predictedEndTranslation.width - drag.translation.width
    }

    init(trackpad translation: CGSize, velocity: CGFloat) {
        self.translation = translation
        momentum = velocity * 0.25
        trackpadVelocity = velocity
    }
}

/// A sideways drag on the week, alongside the vertical scroll of the hours. It also keeps the drag from switching tabs
/// (`blocksTabSwipe()`): on the week, a swipe moves the days.
private struct PanWeek: ViewModifier {
    let enabled: Bool
    let changed: (CalendarPan) -> Void
    let ended: (CalendarPan) -> Void
    /// The system took the drag away (a call, a gesture that won): there is no `ended`, so the view puts itself back.
    let cancelled: () -> Void
    @GestureState private var active = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content
                .blocksTabSwipe()
                .background(
                    TrackpadPan(
                        changed: { changed(CalendarPan(trackpad: $0, velocity: 0)) },
                        ended: { ended(CalendarPan(trackpad: $0, velocity: $1)) },
                        cancelled: cancelled))
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .updating($active) { _, state, _ in state = true }
                        .onChanged { changed(CalendarPan($0)) }.onEnded { ended(CalendarPan($0)) })
                // (After a normal end `ended` has already put things back and this finds nothing to do.)
                .onChange(of: active) { _, now in if !now { cancelled() } }
        } else {
            content
        }
    }
}

/// Where the calendar's pages are while they slide: how far the strip of three pages is from rest (a drag follows the
/// finger, an arrow or "Today" animates it), and the settling back to rest once the calendar has moved to the page it reached.
@MainActor
final class CalendarPager: ObservableObject {
    /// How far the strip is from where it rests (negative: showing the page after). Held in its own object, observed only by the
    /// small modifiers that move the pages (`FollowingShift`, `MonthSlide`): a drag changes it on every touch sample, and
    /// publishing it from the pager rebuilt the calendar's every day cell and event chip each time (choppy drags).
    let offset = FollowingOffset()
    var pan: CGFloat {
        get { offset.value }
        set { if offset.value != newValue { offset.value = newValue } }
    }
    /// One page's width in points (what an arrow slides): reported by whichever calendar is showing.
    var step: CGFloat = 0
    /// A slide is under way: another can't start until it lands.
    private(set) var busy = false
    /// How many times the calendar has moved by a slide (the hours stay where the reader scrolled them from then on).
    private(set) var commitCount = 0
    /// Taps are ignored until this moment: forever while a drag is on the calendar, a moment past its end -- a finger that sweeps
    /// across an event is swiping, not tapping it (the buttons under a simultaneous drag still fire when it lifts).
    private var swallowTapsUntil: Date = .distantPast
    var swallowsTap: Bool { Date() < swallowTapsUntil }
    /// Nothing is sliding and no sweep has just happened.
    var tapsAllowed: Bool { !busy && !swallowsTap }
    func dragMoved() { swallowTapsUntil = .distantFuture }
    func dragEnded() { swallowTapsUntil = Date().addingTimeInterval(0.4) }

    /// Slides a page `direction` (1: the next) and then runs `commit` (which moves the calendar there).
    func slide(_ direction: Int, commit: @escaping () -> Void) {
        settle(to: -CGFloat(direction) * step, commit: commit)
    }

    /// A drag let go: slides on to where a page is (`direction` pages away) or back, and runs `commit`.
    func settle(toward direction: Int, commit: @escaping () -> Void) {
        settle(to: -CGFloat(direction) * step, commit: commit)
    }

    /// Animates to `offset` and then, with the strip at rest and nothing animating, runs `commit`, so the calendar's
    /// content changing under the reset is invisible.
    func settle(to offset: CGFloat, commit: @escaping () -> Void) {
        guard !busy else { return }
        if Motion.reduced || step <= 0 {
            commit()
            commitCount += 1
            pan = 0
            return
        }
        busy = true
        withAnimation(.smooth(duration: 0.3), completionCriteria: .logicallyComplete) {
            pan = offset
        } completion: { [self] in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                commit()
                pan = 0
            }
            commitCount += 1
            busy = false
        }
    }
}

private extension View {
    /// A column that is only drawn to slide in: out of reach of taps and of VoiceOver until it is one of the days on screen.
    func windowed(_ inWindow: Bool) -> some View {
        allowsHitTesting(inWindow).accessibilityHidden(!inWindow)
    }
}

/// Waits for `work` or for `milliseconds`, whichever is first -- without waiting for `work` once the time is up (a task group
/// would, since the work may not answer to being cancelled).
@MainActor
enum Deadline {
    private final class Once {
        var done = false
    }

    static func race(milliseconds: Int, _ work: @escaping @Sendable () async -> Void) async {
        let once = Once()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let finish: @MainActor () -> Void = {
                if !once.done {
                    once.done = true
                    continuation.resume()
                }
            }
            Task { await work(); finish() }
            Task { try? await Task.sleep(for: .milliseconds(milliseconds)); finish() }
        }
    }
}

/// `visible` equal columns across the width it is offered, the children one column each: the first `leading` of them lie to the left
/// of the left edge (so a calendar can have the days either side of the ones on screen ready to slide in) and the rest run on to the
/// right. It always takes exactly the width it is offered -- however wide its children's columns lie -- and gives each child that
/// share of it, so what it draws can never be wider than what the parent has room for, and follows it as soon as the room changes
/// (a phone turned back to portrait). The caller clips it.
private struct ColumnStrip: Layout {
    let visible: Int
    let leading: Int

    /// The width to lay out for: the one offered, or (for a pass that offers none -- a probe for how flexible this is) a stand-in.
    private func offeredWidth(_ proposal: ProposedViewSize) -> CGFloat {
        if let width = proposal.width, width.isFinite { return max(width, 0) }
        return 320
    }

    private func share(of width: CGFloat) -> CGFloat { width / CGFloat(max(visible, 1)) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = offeredWidth(proposal)
        let column = share(of: width)
        let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let column = share(of: bounds.width)
        for index in subviews.indices {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + CGFloat(index - leading) * column, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: column, height: bounds.height))
        }
    }
}

extension View {
    /// Reports the width the parent *offers* this view into `width`.
    ///
    /// The calendar's columns are sized from that number, so it must not be read off the view's own size: a frame that takes
    /// "whatever it is offered" still reports the size of a child that is wider than the offer, so once the columns were as
    /// wide as a landscape screen the view measured itself at that width, kept it, and never shrank when the phone turned
    /// back to portrait (nor did the header above it, centered on the wide view). The probe here is a zero-height sibling that
    /// has no content of its own, so it always measures exactly the offer, whatever the content has been sized to.
    fileprivate func offeredWidth(_ width: Binding<CGFloat>) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 0)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { width.wrappedValue = proxy.size.width }
                            .onChange(of: proxy.size.width) { _, new in
                                width.wrappedValue = SettledMeasurement.settled(width.wrappedValue, measured: new)
                            }
                    })
                .accessibilityHidden(true)
            self
        }
    }
}
