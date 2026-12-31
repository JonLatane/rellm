import SwiftUI

/// One event's page: its details, each occasion (when a series), RSVPs, and -- for its author or an admin -- everything
/// about it that can be changed.
@MainActor
final class EventDetailModel: ObservableObject {
    enum State { case loading, loaded, failed(String), gone }

    @Published private(set) var state: State = .loading
    @Published private(set) var detail: EventDetail?
    @Published private(set) var viewer: Viewer?
    @Published private(set) var rsvps: RsvpSummary?
    @Published var selectedOccasionId: String?
    @Published private(set) var busy = false
    @Published var actionError: String?
    let host: String
    let eventId: String
    /// The occasion the link named (its own post's ID, or the occasion's), when the page was opened on one date of a series by a
    /// post link: only the *first* selection uses it, the event itself is asked for by `eventId`.
    let linkedOccasionId: String?
    private let session: NativeSession
    private var started = false
    /// An event the opener already read, for the account it was read as: the first load uses it instead of asking again.
    private var preloaded: (detail: EventDetail, accountId: String?)?
    /// The account (`RellmAccount.id`, nil when signed out) the event on screen was loaded for: what it holds of the reader's
    /// own answer belongs to that account alone.
    private(set) var loadedAccountId: String?

    init(session: NativeSession, host: String, eventId: String, linkedOccasionId: String? = nil,
         preloaded: (detail: EventDetail, accountId: String?)? = nil) {
        self.session = session
        self.host = host
        self.eventId = eventId
        self.linkedOccasionId = linkedOccasionId
        self.preloaded = preloaded
    }

    var account: RellmAccount? { session.book.activeRellmAccount(on: host) }

    /// The link to share or open in the browser: the shown date's own (`/event/<occasion post id>`, which the web app opens on that
    /// date) -- even when this reader sees only one date, since the recipient may see more -- so they land on the same date.
    var shareLink: URL? {
        guard let detail, let link = detail.permalink else { return nil }
        guard let occasion, occasion.editablePost.id != detail.id,
            var parts = URLComponents(url: link, resolvingAgainstBaseURL: false) else { return link }
        parts.path = "/event/\(occasion.editablePost.id)"
        return parts.url ?? link
    }

    var occasion: OccasionDetail? {
        guard let detail else { return nil }
        return detail.occasions.first { $0.id == selectedOccasionId } ?? detail.occasions.first
    }

    var canEdit: Bool { detail.map { viewer?.canEdit(authorId: $0.editable.authorId) ?? false } ?? false }

    /// `publicOnly`: read as a guest -- the repeat of a load that found its account's session over; every later load is the account's.
    func load(force: Bool = false, publicOnly: Bool = false) async {
        if started && !force { return }
        started = true
        if detail == nil { state = .loading }
        let loadingFor = account?.id
        // Who the reads are made as (never an account with `anonymous`: a pinned account that can't act is an error, not a guest).
        let pin = publicOnly ? nil : loadingFor
        guard let data = session.dataSource(host: host, account: pin, anonymous: pin == nil) else {
            state = .failed("That server's address isn't valid.")
            return
        }
        async let who = session.viewer(host: host)
        do {
            // (The link's ID may name one occasion's post; once the event is known, it is asked for by its own ID.)
            let fetched: EventDetail?
            if let pre = preloaded, detail == nil, pre.accountId == pin {
                fetched = pre.detail
            } else {
                fetched = try await data.eventDetail(eventId: detail?.id ?? eventId)
            }
            preloaded = nil
            // The reader switched accounts while this was loading: it is the old account's view (and its private note), and a
            // load for the account now in use has replaced or will replace it. Asked for here, not left to the RSVP form's own
            // reload: before the first answer arrives that form isn't on screen, and the page would wait for it forever.
            guard loadingFor == account?.id else {
                await load(force: true)
                return
            }
            loadedAccountId = pin
            if let loaded = fetched {
                detail = loaded
                state = .loaded
                if selectedOccasionId == nil || !loaded.occasions.contains(where: { $0.id == selectedOccasionId }) {
                    // The date the link names (a web event URL can be one occasion's), else the next one that hasn't ended, else the first.
                    // (A web event link names an occasion by its own *post's* ID -- the Elm `findOccasion`.)
                    let wanted = linkedOccasionId ?? eventId
                    if selectedOccasionId == nil, let named = loaded.occasions.first(where: { $0.editablePost.id == wanted || $0.id == wanted }) {
                        selectedOccasionId = named.id
                    } else {
                        let now = Date()
                        selectedOccasionId = (loaded.occasions.first { $0.endsAt >= now } ?? loaded.occasions.first)?.id
                    }
                }
            } else {
                detail = nil
                state = .gone
            }
        } catch AccountError.sessionEnded where pin != nil {
            await session.reload()
            await load(force: true, publicOnly: account?.id == loadingFor)
            return
        } catch {
            guard loadingFor == account?.id else { await load(force: true); return }
            if detail == nil { state = .failed(FeedFailure.message(for: error)) }
        }
        let loadedViewer = await who
        guard loadingFor == account?.id else {
            await load(force: true)
            return
        }
        viewer = loadedViewer
        await loadRsvps()
        await session.reload()
    }

    func loadRsvps() async {
        guard let occasion, let data = session.dataSource(host: host) else { return }
        rsvps = try? await data.rsvps(occasionId: occasion.id)
    }

    func select(_ id: String) async {
        selectedOccasionId = id
        rsvps = nil
        await loadRsvps()
    }

    private func run(_ work: (RellmDataSource) async throws -> Void) async -> Bool {
        guard let account, let data = session.dataSource(host: host, account: account.id) else {
            actionError = "Sign in to do that."
            return false
        }
        busy = true
        actionError = nil
        defer { busy = false }
        do {
            try await work(data)
            return true
        } catch {
            actionError = WriteFailure.message(for: error)
            return false
        }
    }

    func rsvp(_ choice: RsvpChoice, guests: Int, note: String) async {
        guard let occasion else { return }
        // The answer (and the note and guest count the form started from) on screen belong to whoever was signed in when it
        // loaded. If the reader has switched accounts since, nothing is sent: it would put the old account's private note
        // under the new one. Reload for the account now in use instead.
        // Also when what is on screen was loaded for a different account (a snapshot with no answer in it may only mean the
        // new account's answer hasn't arrived yet, and saving then would blank its notes and guest count).
        if let account, loadedAccountId != account.id || occasion.myRsvp.map({ $0.userId != account.userId }) == true {
            await load(force: true)
            return
        }
        if await run({ _ = try await $0.setRsvp(occasionId: occasion.id, existing: occasion.myRsvp, choice: choice, guests: guests, privateNote: note) }) {
            session.contentChanged()
            await load(force: true)
        }
    }

    func removeRsvp() async {
        guard let mine = occasion?.myRsvp else { return }
        if await run({ try await $0.deleteRsvp(mine) }) {
            session.contentChanged()
            await load(force: true)
        }
    }

    func savePost(_ edited: EditablePost) async -> Bool {
        let done = await run { _ = try await $0.updatePost(edited) }
        if done {
            session.contentChanged()
            await load(force: true)
        }
        return done
    }

    func saveOccasion(_ occasion: OccasionDetail, startsAt: Date, endsAt: Date, timeZoneId: String, location: String) async -> Bool {
        guard let detail else { return false }
        let done = await run {
            _ = try await $0.updateOccasion(
                eventId: detail.id, occasionId: occasion.id, startsAt: startsAt, endsAt: endsAt, timeZoneId: timeZoneId, location: location)
        }
        if done {
            session.contentChanged()
            await load(force: true)
        }
        return done
    }

    func saveRsvpSettings(allows: Bool, anonymous: Bool, max: Int?) async -> Bool {
        guard let detail else { return false }
        let done = await run { _ = try await $0.updateEventDetails(eventId: detail.id, allowsRsvps: allows, allowsAnonymousRsvps: anonymous, maxAttendees: max) }
        if done {
            session.contentChanged()
            await load(force: true)
        }
        return done
    }

    func addOccasions(count: Int, every recurrence: RellmDataSource.Recurrence) async {
        guard let detail else { return }
        if await run({ _ = try await $0.addOccasions(to: detail, count: count, every: recurrence) }) {
            session.contentChanged()
            await load(force: true)
        }
    }

    func deleteOccasion(_ id: String) async {
        guard let detail else { return }
        if await run({ _ = try await $0.deleteOccasion(id, from: detail) }) {
            selectedOccasionId = nil
            session.contentChanged()
            await load(force: true)
        }
    }

    func deleteEvent() async -> Bool {
        let id = detail?.id ?? eventId
        let done = await run { try await $0.deleteEvent(id: id) }
        if done { session.contentChanged() }
        return done
    }
}

struct EventDetailPage: View {
    let host: String
    let eventId: String
    var linkedOccasionId: String?
    var preloaded: (detail: EventDetail, accountId: String?)?
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()
    @Environment(\.barInset) private var barInset

    var body: some View {
        let model = holder.model(session: session, host: host, eventId: eventId, linkedOccasionId: linkedOccasionId, preloaded: preloaded)
        EventDetailContent(model: model)
            .sourceThemed(host: host)
            .contentMargins(.bottom, barInset, for: .scrollContent)
            .contentMargins(.bottom, barInset, for: .scrollIndicators)
            .barTitle("Event")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: "\(host)/\(eventId)") { await model.load() }
            .onChange(of: session.contentRevision) { _, _ in Task { await model.load(force: true) } }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: EventDetailModel?
        func model(session: NativeSession, host: String, eventId: String, linkedOccasionId: String?,
                   preloaded: (detail: EventDetail, accountId: String?)?) -> EventDetailModel {
            if let created, created.host == host, created.eventId == eventId { return created }
            let model = EventDetailModel(session: session, host: host, eventId: eventId, linkedOccasionId: linkedOccasionId, preloaded: preloaded)
            created = model
            return model
        }
    }
}

private struct EventDetailContent: View {
    @ObservedObject var model: EventDetailModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var editingPost: EditablePost?
    @State private var editingOccasion: OccasionDetail?
    @State private var editingRsvpSettings = false
    @State private var addingOccasions = false
    @State private var confirmDeleteEvent = false
    @State private var confirmDeleteOccasion = false

    var body: some View {
        switch model.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Can't open event", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await model.load(force: true) } }
            }
        case .gone:
            ContentUnavailableView("This event isn't available", systemImage: "calendar.badge.exclamationmark", description: Text("It may have been deleted, or you may not be allowed to see it."))
        case .loaded:
            if let detail = model.detail { loaded(detail) }
        }
    }

    private func loaded(_ detail: EventDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header(detail)
                if detail.occasions.count > 1 { occasionPicker(detail) }
                if let occasion = model.occasion { when(occasion) }
                if detail.allowsRsvps, let occasion = model.occasion { RsvpSection(model: model, detail: detail, occasion: occasion) }
                if model.canEdit { ownerActions(detail) }
            }
            .padding(12)
        }
        .reportsScroll()
        .refreshable { await model.load(force: true) }
        .reportsError(model.actionError)
        // (What a sheet was refused is said in the sheet, and goes with it.)
        .sheet(item: $editingPost, onDismiss: { model.actionError = nil }) { edited in
            EditPostSheet(post: edited, title: "Edit Event", error: model.actionError) { await model.savePost($0) }
        }
        .sheet(item: $editingOccasion, onDismiss: { model.actionError = nil }) { occasion in
            OccasionEditSheet(model: model, occasion: occasion)
        }
        .sheet(isPresented: $editingRsvpSettings, onDismiss: { model.actionError = nil }) { RsvpSettingsSheet(model: model, detail: detail) }
        .sheet(isPresented: $addingOccasions, onDismiss: { model.actionError = nil }) { AddOccasionsSheet(model: model) }
    }

    private func header(_ detail: EventDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.occasion?.post.title ?? detail.post.title ?? "Event").font(.title2.weight(.bold))
            AuthorRow(author: detail.post.author, date: detail.post.createdAt, source: detail.post.source)
            if !detail.post.content.isEmpty { RichBlocksView(blocks: detail.post.content) }
            if !detail.post.media.isEmpty { MediaGrid(media: detail.post.media, sensitive: false, source: detail.post.source, scope: "eventPage/\(detail.post.id)") }
            if !detail.post.tags.isEmpty { TagsRow(tags: detail.post.tags) }
            // What the organizer wrote for this one date (its own post), when it has its own and says something: not the series
            // post again (an occasion without a post of its own stands in with the event's).
            if let own = model.occasion?.post, own.id != detail.post.id, !own.content.isEmpty || !own.media.isEmpty {
                Divider()
                if !own.content.isEmpty { RichBlocksView(blocks: own.content) }
                if !own.media.isEmpty { MediaGrid(media: own.media, sensitive: false, source: own.source, scope: "eventPage/\(own.id)") }
            }
            // (Wraps: four buttons are wider than a phone held upright.)
            FlowLayout(spacing: 8, lineSpacing: 8) {
                if let link = model.shareLink {
                    ShareLink(item: link) { Label("Share", systemImage: "square.and.arrow.up") }
                    BrowserLink("Open in Browser", url: link)
                }
                if let occasion = model.occasion { EventExportButton(host: model.host, detail: detail, occasion: occasion) }
            }
            .font(.subheadline)
            .buttonStyle(.bordered)
            // (Each date is starred by itself, by its own post.)
            let marked = (model.occasion?.post ?? detail.post).markable
            MarkButtons(item: marked).font(.subheadline)
            StarredByList(item: marked)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func occasionPicker(_ detail: EventDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(detail.occasions.count) occasions").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(detail.occasions) { occasion in
                        let selected = occasion.id == model.occasion?.id
                        Button { Task { await model.select(occasion.id) } } label: {
                            Text(occasion.startsAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                                .font(.subheadline)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(selected ? theme.accentAnchor : theme.wash, in: Capsule())
                                .foregroundStyle(selected ? theme.onAccentAnchor : Color.primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
    }

    private func when(_ occasion: OccasionDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(OccasionTime.range(occasion))
            } icon: {
                Image(systemName: "clock")
            }
            if !occasion.location.isEmpty {
                Label(occasion.location, systemImage: "mappin.and.ellipse")
            }
            if let zone = occasion.timeZoneId {
                Text(zone).font(.caption).foregroundStyle(.secondary)
            }
            if occasion.goingAttendees + occasion.interestedAttendees > 0 {
                Label("\(occasion.goingAttendees) going · \(occasion.interestedAttendees) interested", systemImage: "person.2")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ownerActions(_ detail: EventDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Manage").font(.headline)
            HStack {
                Button { editingPost = detail.editable } label: { Label("Edit Event", systemImage: "pencil") }
                if let occasion = model.occasion {
                    Button { editingOccasion = occasion } label: { Label("Time & Place", systemImage: "clock.badge") }
                }
            }
            HStack {
                Button { editingRsvpSettings = true } label: { Label("RSVP Settings", systemImage: "person.badge.clock") }
                Button { addingOccasions = true } label: { Label("Add More", systemImage: "calendar.badge.plus") }
            }
            // (Each confirmation is on its own button: the system points it at the view it is attached to.)
            HStack {
                if detail.occasions.count > 1 {
                    Button(role: .destructive) { confirmDeleteOccasion = true } label: { Label("Delete Occasion", systemImage: "calendar.badge.minus") }
                        .confirmationDialog("Delete this occasion?", isPresented: $confirmDeleteOccasion, titleVisibility: .visible) {
                            Button("Delete Occasion", role: .destructive) {
                                if let id = model.occasion?.id { Task { await model.deleteOccasion(id) } }
                            }
                        } message: {
                            Text("The event's other occasions stay.")
                        }
                }
                Button(role: .destructive) { confirmDeleteEvent = true } label: { Label("Delete Event", systemImage: "trash") }
                    .confirmationDialog("Delete this event?", isPresented: $confirmDeleteEvent, titleVisibility: .visible) {
                        Button("Delete Event", role: .destructive) { Task { if await model.deleteEvent() { dismiss() } } }
                    } message: {
                        Text("All of its occasions and RSVPs go too. This can't be undone.")
                    }
            }
            if model.busy { ProgressView() }
        }
        .font(.subheadline)
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Sat, Mar 9, 9:00 AM – 10:30 AM" in the zone the event happens in.
enum OccasionTime {
    static func range(_ occasion: OccasionDetail) -> String {
        let zone = occasion.timeZoneId.flatMap(TimeZone.init(identifier:)) ?? .current
        let day = Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: zone)
        let timeOnly = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: zone)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        if calendar.isDate(occasion.startsAt, inSameDayAs: occasion.endsAt) {
            return "\(occasion.startsAt.formatted(day)) – \(occasion.endsAt.formatted(timeOnly))"
        }
        return "\(occasion.startsAt.formatted(day)) – \(occasion.endsAt.formatted(day))"
    }
}

/// Going / interested / not going, with the people who answered.
private struct RsvpSection: View {
    @ObservedObject var model: EventDetailModel
    let detail: EventDetail
    let occasion: OccasionDetail
    @EnvironmentObject private var session: NativeSession
    @Environment(\.appTheme) private var theme
    /// How many people are coming, the reader included (the server needs at least one).
    @State private var guests = 1
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("RSVP").font(.headline)
            if model.account == nil {
                Button { withAnimation(Motion.panel) { session.accountsOpen = true } } label: { Label("Sign in to RSVP", systemImage: "person.crop.circle") }
                    .buttonStyle(.bordered)
            } else {
                HStack {
                    ForEach(RsvpChoice.allCases) { choice in
                        let selected = occasion.myRsvp?.choice == choice
                        Button {
                            Task { await model.rsvp(choice, guests: guests, note: note) }
                        } label: {
                            Text(choice.label).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 8)
                                .background(selected ? theme.accentAnchor : theme.wash, in: RoundedRectangle(cornerRadius: 10))
                                .foregroundStyle(selected ? theme.onAccentAnchor : Color.primary)
                        }
                        .buttonStyle(.plain)
                        .disabled(model.busy)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                Stepper(guests == 1 ? "Just me" : "\(guests) people", value: $guests, in: 1...20)
                TextField("Private note for the host (optional)", text: $note).textFieldStyle(.roundedBorder)
                if occasion.myRsvp != nil {
                    Button("Remove my RSVP", role: .destructive) { Task { await model.removeRsvp() } }.font(.subheadline)
                }
                if occasion.myRsvp?.requested == true {
                    Label("Waiting for the host to approve", systemImage: "hourglass").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let summary = model.rsvps {
                let going = summary.items.filter { $0.choice == .going && !$0.requested }
                let interested = summary.items.filter { $0.choice == .interested }
                if !going.isEmpty { people("Going", going) }
                if !interested.isEmpty { people("Interested", interested) }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .onAppear { sync() }
        // Another date has its own answer (and, with none yet, starts from just the reader again).
        .onChange(of: occasion.id) { _, _ in sync() }
        .onChange(of: occasion.myRsvp) { _, _ in sync() }
        // Another account on this server answers for itself: start its form clean and fetch its answer.
        .onChange(of: model.account?.id) { _, _ in
            note = ""
            guests = 1
            Task { await model.load(force: true) }
        }
    }

    private func sync() {
        guests = max(1, occasion.myRsvp?.guests ?? 1)
        note = occasion.myRsvp?.privateNote ?? ""
    }

    private func people(_ title: String, _ items: [RsvpItem]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(title) (\(items.count))").font(.subheadline.weight(.semibold))
            ForEach(items) { item in
                HStack(spacing: 8) {
                    AvatarView(url: item.avatarURL, name: item.name, size: 24)
                    Text(item.name)
                    if item.guests > 1 { Text("×\(item.guests)").foregroundStyle(.secondary) }
                    if !item.publicNote.isEmpty { Text("“\(item.publicNote)”").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                .font(.subheadline)
            }
        }
    }
}

/// Changes one occasion's start, end, zone and place.
private struct OccasionEditSheet: View {
    @ObservedObject var model: EventDetailModel
    let occasion: OccasionDetail
    @Environment(\.dismiss) private var dismiss
    @State private var startsAt: Date
    @State private var endsAt: Date
    @State private var zone: String
    @State private var location: String
    @State private var saving = false

    init(model: EventDetailModel, occasion: OccasionDetail) {
        self.model = model
        self.occasion = occasion
        _startsAt = State(initialValue: occasion.startsAt)
        _endsAt = State(initialValue: occasion.endsAt)
        _zone = State(initialValue: occasion.timeZoneId ?? TimeZone.current.identifier)
        _location = State(initialValue: occasion.location)
    }

    private var timeZone: TimeZone { TimeZone(identifier: zone) ?? .current }

    var body: some View {
        NavigationStack {
            Form {
                Section("When") {
                    // The pickers read and write times in the occasion's own zone, not the device's.
                    Group {
                        DatePicker("Starts", selection: Binding(get: { startsAt }, set: { move(to: $0) }))
                        DatePicker("Ends", selection: $endsAt, in: startsAt...)
                    }
                    .environment(\.timeZone, timeZone)
                    Picker("Time zone", selection: $zone) {
                        ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                }
                Section("Where") { TextField("Location", text: $location) }
            }
            .errorPopover(model.actionError)
            .navigationTitle("Time & Place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            if await model.saveOccasion(occasion, startsAt: startsAt, endsAt: endsAt, timeZoneId: zone, location: location) { dismiss() }
                            saving = false
                        }
                    }
                    .disabled(saving || endsAt < startsAt)
                }
            }
            // Choosing another zone keeps the clock time ("9:00 AM" stays 9:00 AM, now there), so the instant moves.
            .onChange(of: zone) { old, new in
                startsAt = Self.keepingClockTime(startsAt, from: old, to: new)
                endsAt = Self.keepingClockTime(endsAt, from: old, to: new)
            }
        }
    }

    /// The same wall-clock time (date and time of day) in another zone.
    static func keepingClockTime(_ date: Date, from old: String, to new: String) -> Date {
        guard let oldZone = TimeZone(identifier: old), let newZone = TimeZone(identifier: new) else { return date }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = oldZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        calendar.timeZone = newZone
        return calendar.date(from: parts) ?? date
    }

    private func move(to start: Date) {
        let length = endsAt.timeIntervalSince(startsAt)
        startsAt = start
        endsAt = start.addingTimeInterval(max(0, length))
    }
}

/// Whether the event takes RSVPs, from anyone, and how many.
private struct RsvpSettingsSheet: View {
    @ObservedObject var model: EventDetailModel
    let detail: EventDetail
    @Environment(\.dismiss) private var dismiss
    @State private var allows = true
    @State private var anonymous = false
    @State private var limited = false
    @State private var maximum = 50
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Allow RSVPs", isOn: $allows)
                    Toggle("Allow guests without an account", isOn: $anonymous).disabled(!allows)
                    Toggle("Limit attendance", isOn: $limited).disabled(!allows)
                    if limited { Stepper("At most \(maximum)", value: $maximum, in: 1...10_000) }
                }
            }
            .errorPopover(model.actionError)
            .navigationTitle("RSVP Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            if await model.saveRsvpSettings(allows: allows, anonymous: anonymous, max: limited ? maximum : nil) { dismiss() }
                            saving = false
                        }
                    }
                    .disabled(saving)
                }
            }
            .onAppear {
                allows = detail.allowsRsvps
                anonymous = detail.allowsAnonymousRsvps
                limited = detail.maxAttendees != nil
                maximum = detail.maxAttendees ?? 50
            }
        }
    }
}

/// Adds more occasions to a series: how many, and how far apart.
private struct AddOccasionsSheet: View {
    @ObservedObject var model: EventDetailModel
    @Environment(\.dismiss) private var dismiss
    @State private var count = 3
    @State private var recurrence: RellmDataSource.Recurrence = .week
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper("Add \(count) more", value: $count, in: 1...52)
                    Picker("Repeat", selection: $recurrence) {
                        ForEach(RellmDataSource.Recurrence.allCases) { Text($0.label).tag($0) }
                    }
                } footer: {
                    Text("Each new occasion has the same length and place as the last one.")
                }
            }
            .errorPopover(model.actionError)
            .navigationTitle("Add More")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        saving = true
                        Task {
                            await model.addOccasions(count: count, every: recurrence)
                            saving = false
                            if model.actionError == nil { dismiss() }
                        }
                    }
                    .disabled(saving)
                }
            }
        }
    }
}
