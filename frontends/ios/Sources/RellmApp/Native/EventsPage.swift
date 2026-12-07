import SwiftUI

/// Events as a month calendar (tap a day to see its events) or an agenda of what's coming, with the Countabilibar
/// over it. Embeddable (Home, profiles): the caller supplies the scroll view.
struct EventsContent: View {
    @ObservedObject var model: EventsModel
    var showControls = true
    @Environment(\.appTheme) private var theme

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            if showControls {
                Picker("Layout", selection: Binding(get: { model.layout }, set: { model.layout = $0; Task { await model.reload() } })) {
                    ForEach(EventsModel.Layout.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                CountabilibarView(
                    chips: model.chips, hasHidden: model.bar.hasHidden,
                    toggleSource: { model.toggle(source: $0) }, toggleAuthor: { model.toggle(author: $0) },
                    showAll: { Task { await model.showAllAndReload() } },
                    failures: model.failedHosts.map { (FeedSource(kind: .rellm, host: $0), "Couldn't load") })
            }
            switch model.layout {
            case .calendar: calendar
            case .agenda: agenda
            }
        }
        .padding(.horizontal, 12)
        .task { await model.loadIfNeeded() }
    }

    // MARK: Calendar

    private var calendar: some View {
        VStack(spacing: 8) {
            HStack {
                Button { model.shift(by: -1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Previous month")
                Spacer()
                Text(model.month, format: .dateTime.month(.wide).year()).font(.headline)
                Spacer()
                Button { model.shift(by: 1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Next month")
            }
            .padding(.horizontal, 4)
            HStack(spacing: 0) {
                ForEach(Array(model.calendar.weekdaySymbols().enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            let weeks = model.weeks
            VStack(spacing: 4) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    HStack(spacing: 4) {
                        ForEach(week) { day in dayCell(day) }
                    }
                }
            }
            Button("Today") { model.goToToday() }.font(.subheadline).buttonStyle(.bordered)
            if model.isLoading { ProgressView() }
            selectedDayEvents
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
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(day.date, format: .dateTime.weekday(.wide).month().day()))
        .accessibilityValue(day.events.isEmpty ? "No events" : "\(day.events.count) events")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var selectedDayEvents: some View {
        if let selected = model.selectedDay {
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

    // MARK: Agenda

    @ViewBuilder
    private var agenda: some View {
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
}

struct EventCard: View {
    let event: FeedEvent
    let calendar: EventCalendar
    @Environment(\.appTheme) private var theme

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
            if let link = event.permalink {
                Link("Open event", destination: link).font(.subheadline.weight(.semibold))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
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
        .onChange(of: session.book.rellm.map(\.id)) { _, _ in Task { await model.reload() } }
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
