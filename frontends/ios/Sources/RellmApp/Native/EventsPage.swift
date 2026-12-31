import SwiftUI

/// Events in the web app's four layouts -- List (a column of cards under a heading per day), Grid (wrapping tiles),
/// Row (one scrolling row of tiles) and Calendar (a month, week or day that only ever draws the calendar itself --
/// `EventsCalendarView`; a tapped event opens a preview overlay) -- with the Countabilibar over them. Embeddable (Home, profiles: `strip`): the caller supplies the scroll view, and the layouts offered are the
/// strip's (Row, Calendar), with a shorter calendar.
struct EventsContent: View {
    @ObservedObject var model: EventsModel
    var showControls = true
    /// An embedded copy: no Countabilibar, and a shorter calendar.
    var strip = false
    /// Whether this page shows its own Countabilibar (Home has one of its own over everything it shows).
    var showsBar = true
    /// Whether the events have a search box of their own (a strip never does; Home's is over everything it shows).
    var showsSearch = true
    @Environment(\.appTheme) private var theme
    @Environment(\.tabIsFront) private var tabIsFront
    @Environment(\.scenePhase) private var scenePhase
    /// (Told which layout it is following: changing it shows what is there already, at once.)
    @State private var arrivals = Arrivals()

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            if showControls {
                if showsSearch && !strip {
                    PageSearchField(text: Binding(get: { model.searchText }, set: { model.setSearch($0) }), prompt: "Search events")
                }
                HStack(spacing: 10) {
                    EventFilterToolbarButton(model: model)
                    layoutPicker
                    EventToolbarButtons(model: model)
                }
                CutoffRow(title: "Events After", date: model.endsAfter) { model.setEndsAfter($0) }
                if showsBar {
                    CountabilibarView(
                        chips: model.chips, hasHidden: model.bar.hasHidden,
                        toggleSource: { model.toggle(source: $0) }, toggleAuthor: { model.toggle(author: $0) },
                        showAll: { model.showAll() },
                        failures: model.failures)
                }
            }
            switch model.layout {
            case .list: list
            case .grid: grid
            case .row: row
            case .calendar:
                let _ = arrivals.note([], of: EventLayout.calendar.rawValue)
                EventsCalendarView(model: model, strip: strip)
            }
        }
        .padding(.horizontal, strip ? 0 : 12)
        .task { await model.loadIfNeeded() }
        // Coming back to it (another tab, the app from the background) asks again only for what is missing or stale.
        .onChange(of: tabIsFront && scenePhase == .active) { _, showing in
            if showing { Task { await model.loadIfNeeded() } }
        }
        // A list that is open as an event starts shouldn't keep it (the filter leaves started events out).
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                model.tick()
            }
        }
    }

    /// The layout switch. Also used on its own by the Home strip's header.
    var layoutPicker: some View {
        EventLayoutPicker(model: model)
    }

    // MARK: List, Grid, Row

    @ViewBuilder
    private var list: some View {
        let days = model.agenda
        let rows = days.flatMap { entry in [Self.key(entry.day)] + entry.events.map { Self.key(entry.day, $0) } }
        let _ = arrivals.note(rows, of: EventLayout.list.rawValue)
        if model.isLoading && days.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else if days.isEmpty {
            ContentUnavailableView(model.isSearching ? "No matching events" : "No upcoming events", systemImage: model.isSearching ? "magnifyingglass" : "calendar")
        } else {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(days, id: \.day) { entry in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(entry.day, format: .dateTime.weekday(.wide).month(.wide).day())
                            .font(.headline)
                            .padding(.top, 4)
                            .arriving(arrivals, Self.key(entry.day))
                        ForEach(entry.events) {
                            EventCard(event: $0, calendar: model.calendar).mediaScope("day:\(entry.day.timeIntervalSince1970)")
                                .arriving(arrivals, Self.key(entry.day, $0))
                        }
                    }
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
            }
            .animatedReorder(rows)
        }
    }

    /// What a day, or an event on it (one of several days is there once for each), is followed by as rows arrive.
    private static func key(_ day: Date, _ event: FeedEvent? = nil) -> String { "\(day.timeIntervalSince1970)|\(event?.id ?? "")" }

    @ViewBuilder
    private var grid: some View {
        let events = model.upcoming
        let _ = arrivals.note(events.map(\.id), of: EventLayout.grid.rawValue)
        if model.isLoading && events.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else if events.isEmpty {
            ContentUnavailableView(model.isSearching ? "No matching events" : "No upcoming events", systemImage: model.isSearching ? "magnifyingglass" : "calendar")
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 10, alignment: .top)], spacing: 10) {
                ForEach(events) { EventTile(event: $0, calendar: model.calendar).arriving(arrivals, $0.id) }
            }
            .animatedReorder(events.map(\.id))
        }
    }

    @ViewBuilder
    private var row: some View {
        let events = model.upcoming
        let _ = arrivals.note(events.map(\.id), of: EventLayout.row.rawValue)
        if model.isLoading && events.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else if events.isEmpty {
            Text("No upcoming events").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(events) { EventTile(event: $0, calendar: model.calendar).frame(width: 220).arriving(arrivals, $0.id, axis: .horizontal) }
                }
                .scrollTargetLayout()
                .animatedReorder(events.map(\.id))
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
                set: { model.chooseLayout($0) })
        ) {
            ForEach(EventLayout.allowed(embedded: model.embedded)) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .blocksTabSwipe()
    }
}

/// A compact event card for the Grid and the Row: a picture if it has one, then the title, when and where.
struct EventTile: View {
    let event: FeedEvent
    let calendar: EventCalendar
    @Environment(\.openURL) private var openURL
    @Environment(\.mediaScope) private var location
    @Environment(\.openRoute) private var openRoute

    var body: some View {
        // Drawn in the colors of the server the event is on, whichever server's app shows it.
        SourceStyled(source: event.source) { style in tile(style) }
    }

    private func tile(_ style: SourceStyle) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // A video plays right here, as in a post. (Not in the tile's button: a button can't sit inside another.)
            if case .video? = picture?.kind, let picture {
                InlineVideoPlayer(
                    item: MediaItem(attachment: picture, source: event.source), hostKey: "\(location)|eventTile/\(event.id)", alt: picture.alt)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            details(style)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .sourceCard(style, radius: 14)
        .unverifiedWarning(for: event.author)
        // (Beside the tile's button, not in it, as well.)
        .overlay(alignment: .bottomTrailing) {
            if let export = EventExportButton(event: event, compact: true) { export.padding(6) }
        }
        .accessibilityElement(children: .contain)
    }

    /// The event's first photo or video.
    private var picture: FeedMedia? { event.media.first { $0.kind == .image || ($0.kind == .video && !$0.isLooping) } }

    /// The rest of the tile, which opens the event.
    private func details(_ style: SourceStyle) -> some View {
        Button {
            guard !TabSwipeGuard.swallowsTap else { return }
            if event.source.kind == .rellm {
                openRoute(.event(host: event.source.host, id: event.eventId))
            } else if let link = event.permalink {
                openURL(link)
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                if let media = picture, media.kind == .image, let url = media.previewURL ?? Optional(media.url) {
                    MediaImage(url: url) { phase in
                        switch phase {
                        case .success(let image): image.filling()
                        default: style.theme.wash
                        }
                    }
                    .frame(height: 96)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                }
                Text(event.startsAt, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .font(.caption.weight(.semibold)).foregroundStyle(style.anchor)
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
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(event.permalink == nil ? "" : "Opens the event")
    }
}

struct EventCard: View {
    let event: FeedEvent
    let calendar: EventCalendar
    /// No fill of its own, only the server's faint tint and outline: the card is drawn over glass (the calendar's preview).
    var translucent = false
    @Environment(\.openRoute) private var openRoute

    var body: some View {
        SourceStyled(source: event.source) { style in card(style) }
    }

    private func card(_ style: SourceStyle) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).font(.headline)
                    Text(calendar.timeRange(event)).font(.subheadline).foregroundStyle(style.anchor)
                    if let location = event.location, !location.isEmpty {
                        Label(location, systemImage: "mappin.and.ellipse").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                SourceBadge(source: event.source)
            }
            if !event.content.isEmpty { RichBlocksView(blocks: event.content) }
            if !event.media.isEmpty { MediaGrid(media: event.media, sensitive: false, source: event.source, scope: "eventCard/\(event.id)") }
            HStack {
                AuthorRow(author: event.author)
                if event.goingCount + event.interestedCount > 0 {
                    Text("\(event.goingCount) going · \(event.interestedCount) interested").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                if event.source.kind == .rellm {
                    Button("Open event") { if !TabSwipeGuard.swallowsTap { openRoute(.event(host: event.source.host, id: event.eventId)) } }
                        .font(.subheadline.weight(.semibold))
                } else if let link = event.permalink {
                    Link("Open event", destination: link).font(.subheadline.weight(.semibold))
                }
                Spacer(minLength: 0)
                if let marked = event.markable { MarkButtons(item: marked).font(.subheadline) }
                if let export = EventExportButton(event: event) { export }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sourceCard(style, base: translucent ? Color.clear : Color(.secondarySystemBackground), radius: 16)
        .unverifiedWarning(for: event.author)
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture { if !TabSwipeGuard.swallowsTap, event.source.kind == .rellm { openRoute(.event(host: event.source.host, id: event.eventId)) } }
        .accessibilityElement(children: .contain)
    }
}

/// The Events tab's Countabilibar, as it stands in the top bar (it observes the model itself: the page does not).
struct EventsBarAccessory: View {
    @ObservedObject var model: EventsModel

    var body: some View {
        CountabilibarView(
            chips: model.chips, hasHidden: model.bar.hasHidden,
            toggleSource: { model.toggle(source: $0) }, toggleAuthor: { model.toggle(author: $0) },
            showAll: { model.showAll() },
            failures: model.failures,
            inset: CountabilibarView.inBar)
    }
}

/// The Events tab.
struct EventsPage: View {
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var app: AppModel
    @StateObject private var holder = Holder()
    @Environment(\.barInset) private var barInset

    var body: some View {
        let model = holder.model(session: session, span: app.branding.calendarSpan, hidesStarted: app.branding.hidesStartedOrLongEventsByDefault)
        ScrollView {
            EventsContent(model: model, showsBar: false).padding(.top, 8).coordinateSpace(name: EventsCalendarView.pageSpace)
        }
        .reportsScroll()
        // The Countabilibar is part of the top bar.
        .topBarAccessory(id: "events") { EventsBarAccessory(model: model) }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable { await model.reload() }
        .onChange(of: session.book.feedContext) { _, _ in Task { await model.accountsChanged() } }
        .onChange(of: session.contentRevision) { _, _ in Task { await model.reload() } }
        // The server says how wide its calendar starts (the cached copy first, then the live one).
        .onChange(of: app.branding.calendarSpan) { _, span in
            if let span { model.applyServerDefaults(layout: model.layout, span: span) }
        }
        // ... and whether it starts out leaving started/long events off the list.
        .onChange(of: app.branding.hidesStartedOrLongEventsByDefault) { _, hides in model.applyFilterDefault(hides) }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: EventsModel?
        func model(session: NativeSession, span: CalendarSpan?, hidesStarted: Bool) -> EventsModel {
            if let created { return created }
            let model = EventsModel(session: session, syncsCalendarPreference: true, span: span, hidesStartedOrLong: hidesStarted)
            created = model
            return model
        }
    }
}
