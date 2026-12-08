import SwiftUI

/// Events in the web app's four layouts -- List (a column of cards under a heading per day), Grid (wrapping tiles),
/// Row (one scrolling row of tiles) and Calendar (a month; tap a day to see its events) -- with the Countabilibar over
/// them. Embeddable (Home, profiles: `strip`): the caller supplies the scroll view, and the layouts offered are the
/// strip's (Row, Calendar), with a shorter calendar.
struct EventsContent: View {
    @ObservedObject var model: EventsModel
    var showControls = true
    /// An embedded copy: no Countabilibar, and a shorter calendar.
    var strip = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            if showControls {
                layoutPicker
                CountabilibarView(
                    chips: model.chips, hasHidden: model.bar.hasHidden,
                    toggleSource: { model.toggle(source: $0) }, toggleAuthor: { model.toggle(author: $0) },
                    showAll: { Task { await model.showAllAndReload() } },
                    failures: model.failedHosts.map { (FeedSource(kind: .rellm, host: $0), "Couldn't load") })
            }
            switch model.layout {
            case .list: list
            case .grid: grid
            case .row: row
            case .calendar: calendar
            }
        }
        .padding(.horizontal, strip ? 0 : 12)
        .task { await model.loadIfNeeded() }
    }

    /// The layout switch. Also used on its own by the Home strip's header.
    var layoutPicker: some View {
        EventLayoutPicker(model: model)
    }

    // MARK: Calendar

    private var calendar: some View {
        VStack(spacing: 8) {
            HStack {
                Button { model.shift(by: -1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Previous \(spanName)")
                Spacer()
                VStack(spacing: 0) {
                    Text(calendarTitle).font(.headline)
                }
                Spacer()
                if strip {
                    Menu {
                        Picker("Show", selection: Binding(get: { model.span }, set: { model.setSpan($0) })) {
                            Text("Day").tag(CalendarSpan.day)
                            Text("Week").tag(CalendarSpan.week)
                            Text("Month").tag(CalendarSpan.month)
                        }
                    } label: {
                        Image(systemName: "calendar.badge.clock")
                    }
                    .accessibilityLabel("Calendar size")
                    .padding(.trailing, 6)
                }
                Button { model.shift(by: 1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Next \(spanName)")
            }
            .padding(.horizontal, 4)
            if model.span != .day {
                HStack(spacing: 0) {
                    ForEach(Array(model.calendar.weekdaySymbols().enumerated()), id: \.offset) { _, symbol in
                        Text(symbol).font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                }
            }
            switch model.span {
            case .month:
                let weeks = model.weeks
                VStack(spacing: 4) {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                        HStack(spacing: 4) {
                            ForEach(week) { day in dayCell(day) }
                        }
                    }
                }
            case .week:
                HStack(spacing: 4) {
                    ForEach(model.spanDays) { day in dayCell(day) }
                }
            case .day:
                EmptyView()
            }
            Button("Today") { model.goToToday() }.font(.subheadline).buttonStyle(.bordered)
            if model.isLoading { ProgressView() }
            selectedDayEvents
        }
    }

    private var spanName: String {
        switch model.span {
        case .month: return "month"
        case .week: return "week"
        case .day: return "day"
        }
    }

    private var calendarTitle: String {
        let cal = model.calendar
        switch model.span {
        case .month: return model.month.formatted(Date.FormatStyle(date: .omitted, time: .omitted, locale: cal.calendar.locale ?? .current, calendar: cal.calendar, timeZone: cal.calendar.timeZone).month(.wide).year())
        case .week:
            let end = cal.calendar.date(byAdding: .day, value: 6, to: model.month) ?? model.month
            let style = Date.FormatStyle(date: .omitted, time: .omitted, locale: cal.calendar.locale ?? .current, calendar: cal.calendar, timeZone: cal.calendar.timeZone).month(.abbreviated).day()
            return "\(model.month.formatted(style)) – \(end.formatted(style))"
        case .day:
            return model.month.formatted(Date.FormatStyle(date: .omitted, time: .omitted, locale: cal.calendar.locale ?? .current, calendar: cal.calendar, timeZone: cal.calendar.timeZone).weekday(.wide).month(.wide).day())
        }
    }

    private func dayCell(_ day: CalendarDay) -> some View {
        let selected = model.selectedDay.map { model.calendar.calendar.isDate($0, inSameDayAs: day.date) } ?? false
        return Button {
            model.selectedDay = selected ? nil : day.date
        } label: {
            VStack(spacing: 3) {
                Text("\(model.calendar.calendar.component(.day, from: day.date))")
                    .font(.subheadline.weight(day.isToday ? .bold : .regular))
                    .foregroundStyle(selected ? theme.onBar : (day.inMonth ? Color.primary : Color.secondary.opacity(0.6)))
                    .frame(width: 28, height: 28)
                    .background {
                        if selected { Circle().fill(theme.accent) } else if day.isToday { Circle().strokeBorder(theme.accent, lineWidth: 1.5) }
                    }
                HStack(spacing: 2) {
                    ForEach(0..<min(day.events.count, 3), id: \.self) { _ in
                        Circle().fill(theme.accent).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: strip ? 38 : 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(day.date, format: .dateTime.weekday(.wide).month().day()))
        .accessibilityValue(day.events.isEmpty ? "No events" : "\(day.events.count) events")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var selectedDayEvents: some View {
        // A one-day calendar shows its day's events straight away; the others, the day that was tapped.
        if let selected = model.span == .day ? model.month : model.selectedDay {
            let events = model.calendar.eventsByDay(model.events)[model.calendar.calendar.startOfDay(for: selected)] ?? []
            VStack(alignment: .leading, spacing: 8) {
                Text(selected, format: .dateTime.weekday(.wide).month(.wide).day()).font(.headline)
                if events.isEmpty {
                    Text("No events").foregroundStyle(.secondary)
                } else {
                    ForEach(events) { EventCard(event: $0, calendar: model.calendar) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: List, Grid, Row

    @ViewBuilder
    private var list: some View {
        let days = model.agenda
        if model.isLoading && days.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else if days.isEmpty {
            ContentUnavailableView("No upcoming events", systemImage: "calendar")
        } else {
            ForEach(days, id: \.day) { entry in
                VStack(alignment: .leading, spacing: 8) {
                    Text(entry.day, format: .dateTime.weekday(.wide).month(.wide).day())
                        .font(.headline)
                        .padding(.top, 4)
                    ForEach(entry.events) { EventCard(event: $0, calendar: model.calendar) }
                }
            }
        }
    }

    @ViewBuilder
    private var grid: some View {
        let events = model.upcoming
        if model.isLoading && events.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else if events.isEmpty {
            ContentUnavailableView("No upcoming events", systemImage: "calendar")
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 10, alignment: .top)], spacing: 10) {
                ForEach(events) { EventTile(event: $0, calendar: model.calendar) }
            }
        }
    }

    @ViewBuilder
    private var row: some View {
        let events = model.upcoming
        if model.isLoading && events.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else if events.isEmpty {
            Text("No upcoming events").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(events) { EventTile(event: $0, calendar: model.calendar).frame(width: 220) }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            // The row runs to the screen's edges; its first tile lines up with the content.
            .padding(.horizontal, strip ? -4 : -12)
            .contentMargins(.horizontal, strip ? 4 : 12, for: .scrollContent)
        }
    }
}

/// The List/Grid/Row/Calendar switch: the layouts the page offers (`EventLayout.allowed`), as a segmented control.
struct EventLayoutPicker: View {
    @ObservedObject var model: EventsModel

    var body: some View {
        Picker(
            "Layout",
            selection: Binding(
                get: { model.layout },
                set: { model.layout = $0; Task { await model.reload() } })
        ) {
            ForEach(EventLayout.allowed(embedded: model.embedded)) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

/// A compact event card for the Grid and the Row: a picture if it has one, then the title, when and where.
struct EventTile: View {
    let event: FeedEvent
    let calendar: EventCalendar
    @Environment(\.appTheme) private var theme
    @Environment(\.openURL) private var openURL
    @Environment(\.openRoute) private var openRoute

    var body: some View {
        Button {
            if event.source.kind == .rellm {
                openRoute(.event(host: event.source.host, id: event.eventId))
            } else if let link = event.permalink {
                openURL(link)
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                if let media = event.media.first(where: { $0.kind == .image }), let url = media.previewURL ?? Optional(media.url) {
                    MediaImage(url: url) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFill()
                        default: theme.wash
                        }
                    }
                    .frame(height: 96)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                }
                Text(event.startsAt, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .font(.caption.weight(.semibold)).foregroundStyle(theme.accent)
                Text(event.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text(calendar.timeRange(event)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let location = event.location, !location.isEmpty {
                    Label(location, systemImage: "mappin.and.ellipse").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    AvatarView(url: event.author.avatarURL, name: event.author.name, size: 18)
                    Text(event.author.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(event.permalink == nil ? "" : "Opens the event")
    }
}

struct EventCard: View {
    let event: FeedEvent
    let calendar: EventCalendar
    @Environment(\.appTheme) private var theme
    @Environment(\.openRoute) private var openRoute

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).font(.headline)
                    Text(calendar.timeRange(event)).font(.subheadline).foregroundStyle(theme.accent)
                    if let location = event.location, !location.isEmpty {
                        Label(location, systemImage: "mappin.and.ellipse").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                SourceBadge(source: event.source)
            }
            if !event.content.isEmpty { RichBlocksView(blocks: event.content) }
            if !event.media.isEmpty { MediaGrid(media: event.media, sensitive: false) }
            HStack {
                AuthorRow(author: event.author)
                if event.goingCount + event.interestedCount > 0 {
                    Text("\(event.goingCount) going · \(event.interestedCount) interested").font(.caption).foregroundStyle(.secondary)
                }
            }
            if event.source.kind == .rellm {
                Button("Open event") { openRoute(.event(host: event.source.host, id: event.eventId)) }
                    .font(.subheadline.weight(.semibold))
            } else if let link = event.permalink {
                Link("Open event", destination: link).font(.subheadline.weight(.semibold))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture { if event.source.kind == .rellm { openRoute(.event(host: event.source.host, id: event.eventId)) } }
        .accessibilityElement(children: .contain)
    }
}

/// The Events tab.
struct EventsPage: View {
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()
    @Environment(\.barInset) private var barInset

    var body: some View {
        let model = holder.model(session: session)
        ScrollView {
            EventsContent(model: model).padding(.top, 8)
        }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable { await model.reload() }
        .onChange(of: session.book.feedContext) { _, _ in Task { await model.reload() } }
        .onChange(of: session.contentRevision) { _, _ in Task { await model.reload() } }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: EventsModel?
        func model(session: NativeSession) -> EventsModel {
            if let created { return created }
            let model = EventsModel(session: session)
            created = model
            return model
        }
    }
}
