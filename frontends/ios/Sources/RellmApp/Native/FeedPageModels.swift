import Combine
import SwiftUI

/// A feed of posts: the pager that merges every source, the window of it that is on screen, and the Countabilibar's
/// hide/show state. The view reads `visible`/`chips`; everything it does goes through the methods here.
@MainActor
final class PostsModel: ObservableObject {
    @Published private(set) var pager: FeedPager
    @Published private(set) var mode: FeedMode
    @Published private(set) var window = FeedWindow()
    @Published private(set) var bar = Countabilibar()
    /// What the page shows, in order (hidden authors/sources removed): recomputed whenever something changes.
    @Published private(set) var shown: [FeedPost] = []
    @Published private(set) var chips: [Countabilibar.SourceCount] = []
    @Published private(set) var isLoading = false
    @Published private(set) var hasLoaded = false
    /// What is in the search field. The feed follows it 311 ms after typing stops (`activeSearch`).
    @Published private(set) var searchText = ""
    /// "Posts Before": only posts from before this moment.
    @Published private(set) var before: Date?

    private let session: NativeSession
    /// The person whose page this is (nil: not a profile). Its linked Rellm profiles change while the page is open
    /// (`setFederated`), so it is not fixed.
    private(set) var filter: FeedAuthorFilter?
    /// What the feed on screen was asked with.
    private var activeSearch = ""
    private var searchTask: Task<Void, Never>?
    private var generation = 0
    /// How each source was read when it was last (re)started (`AccountBook.context(for:)`).
    private var contexts: [FeedSource: [String]] = [:]
    /// Bumped when one source starts over, so an answer asked for as someone else is dropped.
    private var epochs: [FeedSource: Int] = [:]
    private var task: Task<Void, Never>?
    private var catchUpTask: Task<Void, Never>?
    private var started = false
    private var modeChosen = false
    /// What the server says the feed starts as (kept even while "Following" is unavailable, so it applies after signing in).
    private var serverMode: FeedMode?
    /// What the server itself says the feed starts as, apart from the reader's own "Default Posts Feed" (`UserPreferences`).
    private var serverBase: FeedMode
    /// Whether the reader's "Default Posts Feed" decides where the feed starts (the Posts page and Home: yes; a person's profile: no).
    private let followsDefaultFeed: Bool
    private var observers: Set<AnyCancellable> = []

    init(session: NativeSession, mode: FeedMode = .recent, filter: FeedAuthorFilter? = nil, followsDefaultFeed: Bool = false) {
        self.session = session
        self.serverBase = mode
        self.followsDefaultFeed = followsDefaultFeed
        let start = followsDefaultFeed ? session.preferences.defaultFeed(server: mode) : mode
        self.mode = start
        self.serverMode = start
        self.filter = filter
        self.pager = FeedPager(sources: [], order: start.order)
        let prefs = session.preferences
        // The reader's own choices change what is on screen at once, without asking the servers again: a feed's posts are
        // filtered as they are shown, so the posts a Debug switch brings back were already loaded.
        Publishers.Merge(prefs.$showCustomNavPosts.dropFirst().map { _ in () }, prefs.$showSensitiveMediaPosts.dropFirst().map { _ in () })
            .merge(with: session.serverBrandings.objectWillChange.map { _ in () })
            .merge(with: session.$mainBranding.dropFirst().map { _ in () })
            .sink { [weak self] in Task { @MainActor [weak self] in self?.filterChanged() } }
            .store(in: &observers)
        if followsDefaultFeed {
            prefs.$postsSort.dropFirst().sink { [weak self] sort in
                Task { @MainActor [weak self] in self?.adoptDefault(user: sort) }
            }.store(in: &observers)
        }
    }

    /// What this feed leaves out (see `FeedPostFilter`): its servers' featured posts and sensitive federated media, as the Debug tab says.
    private var postFilter: FeedPostFilter { session.postFilter(hosts: sources.filter { $0.kind == .rellm }.map(\.host)) }

    /// The Rellm servers this feed found no branding of when it started (see `applyHold`).
    private var brandingAwaited: Set<String> = []

    /// A server whose branding is still being read for the first time can't have its featured posts left out yet: its source is
    /// *held* in the pager (loaded, but out of the merge) until the branding answers -- or fails, when its posts show as they are --
    /// so those posts never flash in and then vanish, and neither it nor its pages hold back the other sources.
    private func applyHold() {
        let store = session.serverBrandings
        let waiting = brandingAwaited.filter { store.branding(for: $0) == nil && !store.unreachable.contains($0) }
        let held = Set(pager.feeds.map(\.source).filter { $0.kind == .rellm && waiting.contains($0.host) })
        if held != pager.held { pager.held = held }
    }

    private func filterChanged() {
        guard started else { return }
        applyHold()
        bar.register(postFilter.apply(pager.everything()), sources: sources)
        recompute()
        startPump(initial: false)
    }

    /// What the feed really asks for under the search and the cutoff (`FeedMode.effective`).
    private var effectiveMode: FeedMode { mode.effective(search: activeSearch, before: before) }
    var isSearching: Bool { !activeSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// The sort picker is moot while a search or a cutoff decides the order.
    var sortApplies: Bool { !isSearching && before == nil }

    var visible: [FeedPost] { window.visible(shown) }
    var sources: [FeedSource] { pager.feeds.map(\.source) }
    var failures: [(source: FeedSource, message: String)] { pager.failures }
    var hasMore: Bool { !pager.isFinished || window.remaining(shown) > 0 }
    /// Following needs someone signed in on a Rellm server (or a Mastodon/Bluesky account).
    var followingAvailable: Bool { session.book.rellm.contains { $0.enabled && !$0.needsPassword } || !session.book.enabledMastodon.isEmpty || !session.book.enabledBluesky.isEmpty }

    // MARK: Loading

    /// Starts over: the sources are re-read from the account book (an account may have been added since).
    /// The first load, once the page is on screen (and not again when it comes back).
    func startIfNeeded() {
        if !started { reload() }
    }

    /// A profile page's linked Rellm profiles (`FederatedProfiles.authors`) changed: the feed reads them along with the person's own.
    func setFederated(_ authors: [FederatedRellmAuthor]) {
        guard var current = filter, current.federated != authors else { return }
        current.federated = authors
        filter = current
        if started { reload() }
    }

    /// For `refreshable`: reloads and waits, so the spinner stays until the posts are in.
    func refresh() async {
        reload()
        try? await Task.sleep(for: .milliseconds(200))
        while isLoading && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(150)) }
    }

    func reload() {
        started = true
        // "Following" needs an account; if the last one went away, fall back rather than show an empty list for good.
        if mode == .following && !followingAvailable { mode = .recent }
        // ... and the server's own choice of Following, which waited for an account, starts once there is one (unless the reader chose).
        if !modeChosen, let serverMode, serverMode == .following, followingAvailable, mode != .following { mode = .following }
        generation += 1
        task?.cancel()
        let sources = FeedLoader.sources(book: session.book, mainHost: session.mainHost, mode: effectiveMode, filter: filter)
        contexts = session.book.contexts(sources)
        pager = FeedPager(sources: sources, order: mode.order(search: activeSearch, before: before))
        pager.ignored = bar.hiddenSources
        let store = session.serverBrandings
        brandingAwaited = Set(sources.filter { $0.kind == .rellm }.map(\.host).filter { store.branding(for: $0) == nil })
        applyHold()
        window.reset()
        hasLoaded = false
        recompute()
        startPump(initial: true)
    }

    /// Accounts or servers changed: only the sources now read differently start over (and those that came or went); what
    /// the others have loaded stays on screen.
    func accountsChanged() {
        guard started else { return }
        // A sort that just lost (or gained) the account it needs is another feed altogether.
        if (mode == .following && !followingAvailable)
            || (!modeChosen && serverMode == .following && followingAvailable && mode != .following) {
            return reload()
        }
        let sources = FeedLoader.sources(book: session.book, mainHost: session.mainHost, mode: effectiveMode, filter: filter)
        let now = session.book.contexts(sources)
        let changed = Set(sources.filter { contexts[$0] != now[$0] })
        let removed = Set(self.sources).subtracting(sources)
        contexts = now
        guard !changed.isEmpty || !removed.isEmpty else { return }
        for source in changed.union(removed) { epochs[source, default: 0] += 1 }
        pager.resync(sources: sources, resetting: changed)
        let store = session.serverBrandings
        let added = changed.filter { $0.kind == .rellm && store.branding(for: $0.host) == nil }.map(\.host)
        brandingAwaited.formUnion(added)
        applyHold()
        if !added.isEmpty { Task { await store.refresh(added) } }
        bar.register(postFilter.apply(pager.everything()), sources: sources)
        recompute()
        let gen = generation
        for source in sources where changed.contains(source) && !pager.ignored.contains(source) {
            pager.begin(source)
            isLoading = true
            Task { [weak self] in
                await self?.loadPage(source, gen)
                // (A source still short of how far the list had got asks for its next page.)
                self?.startPump(initial: false)
            }
        }
        startPump(initial: false)
    }

    /// The search field changed: the feed follows 311 ms after typing stops (and a field that is cleared acts at once).
    func setSearch(_ text: String) {
        guard text != searchText else { return }
        searchText = text
        searchTask?.cancel()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            applySearch()
            return
        }
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(311))
            guard !Task.isCancelled else { return }
            self?.applySearch()
        }
    }

    private func applySearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != activeSearch else { return }
        activeSearch = trimmed
        reload()
    }

    /// "Posts Before": the date and time to show posts from before, or nil for the newest.
    func setBefore(_ date: Date?) {
        guard date != before else { return }
        before = date
        reload()
    }

    func setMode(_ newMode: FeedMode) {
        guard newMode != mode, newMode != .following || followingAvailable else { return }
        modeChosen = true
        mode = newMode
        reload()
    }

    /// How the server says its feed starts (`PostSettings.default_sort`), until the reader has picked a sort of their own.
    /// "Following" needs someone signed in to follow from, so without one the feed starts Recent.
    func applyServerDefault(_ serverMode: FeedMode) {
        serverBase = serverMode
        adoptDefault(user: session.preferences.postsSort)
    }

    /// The feed the page starts on -- the reader's "Default Posts Feed" over the server's choice -- until the reader picks a sort here.
    private func adoptDefault(user: FeedMode?) {
        guard !modeChosen else { return }
        let serverMode = followsDefaultFeed ? (user ?? serverBase) : serverBase
        self.serverMode = serverMode
        let wanted = serverMode == .following && !followingAvailable ? FeedMode.recent : serverMode
        guard wanted != mode else { return }
        mode = wanted
        if started { reload() }
    }

    /// The feed the export button offers: the main server's, or one user's.
    var exportTarget: FeedExportTarget? { FeedExportTarget.of(filter: filter, mainHost: session.mainHost) }

    /// The reader scrolled near the end of `post`'s row: show more, and fetch more if that runs low.
    func onAppear(of post: FeedPost) {
        guard let index = visible.firstIndex(where: { $0.id == post.id }), index >= visible.count - 5 else { return }
        if window.remaining(shown) > 0 {
            window.revealMore()
            recompute()
        }
        startPump(initial: false)
    }

    private func startPump(initial: Bool) {
        guard task == nil || initial else { return }
        let gen = generation
        task = Task { [weak self] in
            await self?.pump(generation: gen, initial: initial)
            if let self, self.generation == gen { self.task = nil }
        }
    }

    private func pump(generation gen: Int, initial: Bool) async {
        isLoading = true
        // (A source that started over on its own may still be on its way.)
        defer { if generation == gen { isLoading = pager.isLoading } }
        if initial {
            // The featured posts a server keeps out of its feeds come from its branding (`FeedPostFilter`). Asking never delays the
            // first pages (a server the app has no copy of is held meanwhile, `applyHold`); one it has is asked again in the background.
            let hosts = sources.filter { $0.kind == .rellm }.map(\.host)
            let store = session.serverBrandings
            Task { await store.refresh(hosts) }
            await loadFirstPages(gen)
        }
        while !Task.isCancelled, generation == gen {
            // A source checked again that was never asked is loaded even with a full window: it has nothing to show yet.
            guard let source = pager.sourceToLoadNext(),
                window.wantsMoreLoaded(shown) || !pager.hasStarted(source) || pager.isCatchingUp(source)
            else { break }
            await loadPage(source, gen)
        }
        if generation == gen {
            hasLoaded = true
            recompute()
        }
    }

    private func loadFirstPages(_ gen: Int) async {
        let active = sources.filter { !pager.ignored.contains($0) }
        let loader = session.loader
        let mode = self.effectiveMode
        let search = activeSearch
        let before = self.before
        let filter = self.filter
        for source in active { pager.begin(source) }
        let asked = epochs
        await withTaskGroup(of: (FeedSource, Result<FeedLoader.Page, Error>).self) { group in
            for source in active {
                group.addTask {
                    do {
                        return (source, .success(try await loader.page(source: source, mode: mode, cursor: nil, filter: filter, search: search, before: before)))
                    } catch {
                        return (source, .failure(error))
                    }
                }
            }
            for await (source, result) in group {
                await self.apply(source, result, replacing: true, generation: gen, epoch: asked[source, default: 0])
            }
        }
        await session.reload()
    }

    private func loadPage(_ source: FeedSource, _ gen: Int) async {
        guard gen == generation, let index = pager.index(of: source) else { return }
        let epoch = epochs[source, default: 0]
        let started = pager.feeds[index].started
        let cursor = started ? pager.feeds[index].next : nil
        pager.begin(source)
        let result: Result<FeedLoader.Page, Error>
        do {
            result = .success(
                try await session.loader.page(
                    source: source, mode: effectiveMode, cursor: cursor, filter: filter,
                    search: activeSearch, before: before))
        } catch {
            result = .failure(error)
        }
        apply(source, result, replacing: cursor == nil, generation: gen, epoch: epoch)
        await session.reload()
    }

    private func apply(
        _ source: FeedSource, _ result: Result<FeedLoader.Page, Error>, replacing: Bool, generation gen: Int, epoch: Int
    ) {
        guard gen == generation, epoch == epochs[source, default: 0] else { return }
        switch result {
        case .success(let page): pager.land(source, posts: page.posts, next: page.next, replacing: replacing, unfinishedAuthors: page.unfinishedAuthors)
        case .failure(let error):
            if error is CancellationError { pager.fail(source, message: "Cancelled") } else { pager.fail(source, message: FeedFailure.message(for: error)) }
        }
        bar.register(postFilter.apply(pager.everything()), sources: sources)
        if task == nil { isLoading = pager.isLoading }
        recompute()
    }

    private func recompute() {
        let filter = postFilter
        shown = bar.filtered(filter.apply(pager.safe()))
        chips = bar.counts(for: filter.apply(pager.everything()), sources: sources)
    }

    // MARK: Countabilibar

    func toggle(source: FeedSource) {
        bar.toggle(source)
        pager.ignored = bar.hiddenSources
        if !bar.isHidden(source) && !pager.hasStarted(source) { pager.joining.insert(source) }
        recompute()
        catchUp()
    }

    /// Fetches what a change of the checkboxes left short, after a moment: unchecking and checking again asks for nothing.
    private func catchUp() {
        catchUpTask?.cancel()
        catchUpTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.startPump(initial: false)
        }
    }

    /// Makes `source` hidden or shown (a no-op if it already is): what a shared bar (Home's) uses, so two pages never end up
    /// with the opposite state of one chip.
    func setHidden(_ hidden: Bool, source: FeedSource) {
        if bar.isHidden(source) != hidden { toggle(source: source) }
    }

    func setHidden(_ hidden: Bool, author: FeedAuthor) {
        if bar.isHidden(author) != hidden { toggle(author: author) }
    }

    func toggle(author: FeedAuthor) {
        bar.toggle(author)
        recompute()
        catchUp()
    }

    func showAll() {
        let returning = bar.hiddenSources
        bar.showAll()
        pager.ignored = []
        for source in returning where !pager.hasStarted(source) { pager.joining.insert(source) }
        recompute()
        catchUp()
    }
}

/// What `EventsModel` keeps of the calendar's pages between redraws (a class, so a getter can fill it in).
@MainActor
final class CalendarPageCache {
    struct Key: Equatable {
        var version: Int
        var month: Date
        var span: CalendarSpan
        var jump: EventsModel.Jump?
        var today: Date
        var lanes: Int
    }
    var byDay: [Date: [FeedEvent]] = [:]
    var byDayVersion = -1
    var months: [[[CalendarDay]]]?
    var monthsKey: Key?
    var days: [CalendarDay]?
    var daysKey: Key?
    var grids: [TimeGridDay]?
    var gridsKey: Key?
}

/// Events, a month at a time, for the calendar and the agenda.
@MainActor
final class EventsModel: ObservableObject {
    @Published private(set) var events: [FeedEvent] = [] {
        didSet {
            eventsVersion &+= 1
            eventSources = Set(events.map(\.source))
        }
    }
    /// Bumped whenever `events` changes: what the calendar's cached pages (`pageCache`) were worked out from.
    private var eventsVersion = 0
    /// The servers `events` come from, kept up to date as they change (the calendar looks its colors up on every redraw).
    private(set) var eventSources: Set<FeedSource> = []
    /// The calendar's pages, kept between redraws: only new events, another page or a new day makes new ones. Every redraw used
    /// to sort all the events and spread them over the days once per page.
    private let pageCache = CalendarPageCache()
    /// What the calendar is anchored at: the first of the month, of the week, or the day, by `span`.
    @Published private(set) var month: Date
    /// How much the calendar shows at once: a month (the Events tab), or -- in a strip -- the week the server chose.
    @Published private(set) var span: CalendarSpan
    @Published var selectedDay: Date?
    @Published var layout: EventLayout
    @Published private(set) var bar = Countabilibar()
    @Published private(set) var chips: [Countabilibar.SourceCount] = []
    @Published private(set) var isLoading = false
    @Published private(set) var failedHosts: [String] = []
    /// Why each of `failedHosts` failed, as its chip says it ("Private address: add it to read it", "Offline"...).
    @Published private(set) var failureMessages: [String: String] = [:]
    /// The chips' failures: each failed server with what went wrong.
    var failures: [(source: FeedSource, message: String)] {
        failedHosts.map { (FeedSource(kind: .rellm, host: $0), failureMessages[$0] ?? "Couldn't load") }
    }
    /// What is in the search field; the events follow it 311 ms after typing stops (`activeSearch`).
    @Published private(set) var searchText = ""
    /// "Events After": show what is still going on after this moment (instead of now).
    @Published private(set) var endsAfter: Date?
    /// The filter ("▽" on the web): leaves out the events that have already started (in the calendar: the ones that last more
    /// than a day). It starts as the server says (`EventSettings.show_started_or_long_events_by_default`) until the reader
    /// picks one; it never applies to an "Events After" date, where there is no "already started".
    @Published private(set) var hidesStartedOrLong: Bool
    /// Whether anything loaded is something the filter could hide: when not, there is nothing to offer a button for.
    @Published private(set) var canFilter = false
    private var filterChosen = false
    private var activeSearch = ""
    private var searchTask: Task<Void, Never>?

    let calendar: EventCalendar
    private let session: NativeSession
    private(set) var filter: FeedAuthorFilter?
    /// What each server has sent, and how much of time that is all of (`EventCache`): only what isn't in hand is asked for.
    private var caches: [CacheKey: EventCache] = [:]
    /// The stretches being asked for now, so stepping back and forth quickly doesn't ask twice.
    private var pending: [CacheKey: [Range<Date>]] = [:]
    private var generation = 0
    /// How each server's cached events were read (`AccountBook.context(for:)`).
    private var contexts: [FeedSource: [String]] = [:]
    /// Bumped when one server starts over, so an answer asked for as someone else is dropped.
    private var epochs: [FeedSource: Int] = [:]

    private struct CacheKey: Hashable {
        var source: FeedSource
        var search: String
    }

    /// An embedded copy (Home, a profile) is a strip: it offers the row and the calendar.
    let embedded: Bool
    /// Whether the reader's switching into or out of the calendar is remembered (`UserPreferences.prefersCalendar`): the Events
    /// page and Home's copies do (a profile's strip only reads it).
    private let syncsCalendarPreference: Bool

    init(
        session: NativeSession, filter: FeedAuthorFilter? = nil, embedded: Bool = false, syncsCalendarPreference: Bool = false, layout: EventLayout? = nil,
        span: CalendarSpan? = nil, hidesStartedOrLong: Bool = true, calendar: EventCalendar = EventCalendar(), now: Date = Date()
    ) {
        self.hidesStartedOrLong = hidesStartedOrLong
        self.session = session
        self.embedded = embedded
        self.syncsCalendarPreference = syncsCalendarPreference
        self.layout = layout ?? EventLayout.initial(embedded: embedded, prefersCalendar: session.preferences.prefersCalendar)
        // The Events tab shows a month; an embedded strip a week, unless the server said otherwise.
        let startSpan = span ?? (embedded ? .week : .month)
        self.span = startSpan
        self.filter = filter
        self.calendar = calendar
        self.month = calendar.anchor(for: now, span: startSpan)
    }

    /// A "Today" that is further than one page away: the page on that side of the calendar shows the destination (not the
    /// neighbor), so the slide there is one shift however far away it is.
    struct Jump: Equatable { var direction: Int; var anchor: Date }
    @Published private(set) var jump: Jump?

    var weeks: [[CalendarDay]] { calendar.weeks(of: month, events: events, now: Date()) }
    /// The three pages a swipe moves through -- the span before the one shown, the one shown, the one after (or the
    /// destination of a jump) -- as the anchors of each. (`reload` loads all of them.)
    var pageAnchors: [Date] {
        var before = calendar.shifted(month, span: span, by: -1)
        var after = calendar.shifted(month, span: span, by: 1)
        if let jump { if jump.direction < 0 { before = jump.anchor } else { after = jump.anchor } }
        return [before, month, after]
    }
    /// The month as the three pages' weeks.
    var monthPages: [[[CalendarDay]]] {
        let now = Date()
        let key = pageKey(now: now, lanes: 0)
        if let cached = pageCache.months, pageCache.monthsKey == key { return cached }
        let byDay = eventsByDay()
        let pages = pageAnchors.map { calendar.weeks(of: $0, byDay: byDay, now: now) }
        pageCache.months = pages
        pageCache.monthsKey = key
        return pages
    }
    /// The days of a week or a day span (`weeks` is the month).
    var spanDays: [CalendarDay] { calendar.days(of: month, span: span, byDay: eventsByDay(), now: Date()) }
    /// The days of the week (or the day) with the one before and the one after it (21 days, or 3), for the calendar to pan
    /// across; the middle ones are what is shown.
    var panDays: [CalendarDay] {
        let now = Date()
        let key = pageKey(now: now, lanes: 0)
        if let cached = pageCache.days, pageCache.daysKey == key { return cached }
        let byDay = eventsByDay()
        let days = pageAnchors.flatMap { calendar.days(of: $0, span: span, byDay: byDay, now: now) }
        pageCache.days = days
        pageCache.daysKey = key
        return days
    }
    /// `panDays` laid out for the hours (`EventCalendar.timeGridDay`): where each event sits, side by side with the ones it
    /// overlaps -- or, with `groupingAbove` (the "Group Crowded Events" setting), grouped where more than that many would have to.
    func panGrids(groupingAbove maxLanes: Int?) -> [TimeGridDay] {
        let key = pageKey(now: Date(), lanes: maxLanes ?? -1)
        if let cached = pageCache.grids, pageCache.gridsKey == key { return cached }
        let grids = panDays.map { calendar.timeGridDay($0.date, events: $0.events, groupingAbove: maxLanes) }
        pageCache.grids = grids
        pageCache.gridsKey = key
        return grids
    }
    /// Which events fall on which day, once per change of `events`.
    private func eventsByDay() -> [Date: [FeedEvent]] {
        if pageCache.byDayVersion == eventsVersion { return pageCache.byDay }
        let byDay = calendar.eventsByDay(events)
        pageCache.byDay = byDay
        pageCache.byDayVersion = eventsVersion
        return byDay
    }
    private func pageKey(now: Date, lanes: Int) -> CalendarPageCache.Key {
        CalendarPageCache.Key(version: eventsVersion, month: month, span: span, jump: jump, today: calendar.calendar.startOfDay(for: now), lanes: lanes)
    }
    /// What is coming (soonest first), for the list, grid and row.
    var upcoming: [FeedEvent] { calendar.upcoming(events, now: referenceDate) }
    /// The same grouped by day, for the list.
    var agenda: [(day: Date, events: [FeedEvent])] { calendar.agenda(upcoming, from: referenceDate) }
    /// What "upcoming" is measured from: now, or the "Events After" date.
    private var referenceDate: Date { endsAfter ?? Date() }
    var isSearching: Bool { !activeSearch.isEmpty }
    var sources: [FeedSource] {
        if let filter { return filter.rellmHosts.map { FeedSource(kind: .rellm, host: $0) } }
        // Servers the reader switched off (the recommended ones that aren't pinned) don't show events.
        return session.activeRellmServers.map { FeedSource(kind: .rellm, host: $0) }
    }

    private var started = false

    /// The page is on screen (again): what is missing or has gone stale is asked for.
    func loadIfNeeded() async { await load() }

    /// Accounts or servers changed: only what is now read differently is dropped and asked for again (`load` does both).
    func accountsChanged() async { await load() }

    /// Forgets what was read from each server that is now read differently (or no longer at all), and only that.
    private func syncContexts() {
        let now = session.book.contexts(sources)
        let changed = Set(contexts.keys).union(now.keys).filter { contexts[$0] != now[$0] }
        contexts = now
        guard !changed.isEmpty else { return }
        for source in changed {
            epochs[source, default: 0] += 1
            failedHosts.removeAll { $0 == source.host }
            failureMessages[source.host] = nil
        }
        caches = caches.filter { !changed.contains($0.key.source) }
        pending = pending.filter { !changed.contains($0.key.source) }
    }

    func showAll() {
        bar.showAll()
        recompute()
        Task { await load() }
    }

    /// A profile page's linked Rellm profiles (`FederatedProfiles.authors`) changed: their events are read along with the person's.
    func setFederated(_ authors: [FederatedRellmAuthor]) async {
        guard var current = filter, current.federated != authors else { return }
        current.federated = authors
        filter = current
        caches = [:]
        if started { await reload() }
    }

    /// Something changed (a pull to refresh, an RSVP, something created or deleted): everything is asked for again. What is on
    /// screen stays until the answers land, unless who is reading a server changed.
    func reload() async {
        generation += 1
        pending = [:]
        syncContexts()
        for key in caches.keys { caches[key]?.expire() }
        failedHosts = []
        failureMessages = [:]
        await load()
    }

    /// Asks each shown server for what the page (or the calendar page at `anchor`) needs and isn't in hand.
    private func load(around anchor: Date? = nil) async {
        started = true
        syncContexts()
        let gen = generation
        let askedEpochs = epochs
        let search = activeSearch
        let need = anchor.map { pagesRange(around: $0) } ?? neededRange
        let asked = Date()
        var asks: [(source: FeedSource, range: Range<Date>)] = []
        // A hidden server isn't asked, but what it already sent stays (so turning it back on is instant).
        for source in sources where bar.shouldFetch(source) {
            let key = CacheKey(source: source, search: search)
            let expected = (caches[key] ?? EventCache()).assuming(pending[key] ?? [], near: need, now: asked)
            guard let range = expected.rangeToFetch(for: need, margin: margin, now: asked) else { continue }
            asks.append((source, range))
            pending[key, default: []].append(range)
            failedHosts.removeAll { $0 == source.host }
            failureMessages[source.host] = nil
        }
        recompute()
        isLoading = !pending.isEmpty
        guard !asks.isEmpty else { return }
        while !asks.isEmpty {
            var again: [(source: FeedSource, range: Range<Date>)] = []
            await fetch(asks, search: search) { source, range, outcome in
                guard gen == generation, askedEpochs[source] == epochs[source] else { return }
                let key = CacheKey(source: source, search: search)
                if let i = pending[key]?.firstIndex(of: range) { pending[key]?.remove(at: i) }
                if pending[key]?.isEmpty == true { pending[key] = nil }
                switch outcome {
                case .success(let answer):
                    caches[key, default: EventCache()].merge(answer.events, asked: range, coveredUntil: answer.coveredUntil, at: asked)
                    // Cut short before what is on screen (which may have moved while this was out).
                    let wanted = anchor == nil ? neededRange : need
                    if let retry = EventCache.visibleRetry(asked: range, coveredUntil: answer.coveredUntil, need: wanted),
                        !(pending[key] ?? []).contains(retry)
                    {
                        pending[key, default: []].append(retry)
                        again.append((source, retry))
                    }
                case .failure(let error):
                    if !(error is CancellationError) && !Task.isCancelled {
                        failedHosts.append(source.host)
                        failureMessages[source.host] = FeedFailure.message(for: error)
                    }
                }
                recompute()
                isLoading = !pending.isEmpty
            }
            guard gen == generation else { return }
            asks = again
        }
        guard gen == generation else { return }
        await session.reload()
    }

    /// How much more than is drawn to ask for, so that the next steps need nothing.
    private var margin: TimeInterval {
        let day: TimeInterval = 86_400
        guard layout.showsMonth else { return 7 * day }
        switch span {
        case .month: return 62 * day
        case .week: return 28 * day
        case .day: return 14 * day
        }
    }

    /// What has to be in hand to draw the page: the calendar's three pages, or what is coming.
    private var neededRange: Range<Date> {
        if layout.showsMonth { return pagesRange(around: month) }
        let from = referenceDate
        return from.addingTimeInterval(-86_400)..<from.addingTimeInterval(86_400 * Double(EventLayout.upcomingDays))
    }

    /// The calendar's three pages around `anchor`, as one range.
    private func pagesRange(around anchor: Date) -> Range<Date> {
        let before = calendar.range(of: calendar.shifted(anchor, span: span, by: -1), span: span)
        let after = calendar.range(of: calendar.shifted(anchor, span: span, by: 1), span: span)
        return before.lowerBound..<after.upperBound
    }

    /// Asks each server for its stretch of events, handing each one's answer over as it arrives.
    private func fetch(
        _ asks: [(source: FeedSource, range: Range<Date>)], search: String,
        onResult: (FeedSource, Range<Date>, Result<RellmDataSource.EventsResult, Error>) -> Void
    ) async {
        let session = self.session
        let filter = self.filter
        await withTaskGroup(of: (FeedSource, Range<Date>, Result<RellmDataSource.EventsResult, Error>).self) { group in
            for (source, range) in asks {
                group.addTask {
                    guard let data = await session.dataSource(host: source.host) else { return (source, range, .failure(RellmClientError.emptyResponse)) }
                    var request = RellmDataSource.EventsRequest()
                    request.endsAfter = range.lowerBound
                    request.startsBefore = range.upperBound
                    request.searchText = search
                    // (A profile and its linked profiles on this server: one request each, merged.)
                    do {
                        return (source, range, .success(try await data.eventsListing(request, authors: filter?.rellmUserIds(on: source.host) ?? [])))
                    } catch {
                        return (source, range, .failure(error))
                    }
                }
            }
            for await (source, range, result) in group { onResult(source, range, result) }
        }
    }

    /// Loads the page at `anchor` (a far-away "Today") so the calendar can slide there with its events in place.
    func preload(around anchor: Date) async {
        guard layout.showsMonth else { return }
        await load(around: anchor)
    }

    /// The calendar is about to slide to `anchor`, `direction` (-1/1) away.
    func beginJump(to anchor: Date, direction: Int) { jump = Jump(direction: direction, anchor: anchor) }

    /// The slide to the jump's destination has finished: the calendar is there.
    func finishJump(selecting day: Date? = nil) {
        guard let jump else { return }
        self.jump = nil
        month = jump.anchor
        selectedDay = day
        recompute()
        Task { await load() }
    }

    func selectToday() { selectedDay = calendar.calendar.startOfDay(for: Date()) }

    /// The search field changed: the events follow 311 ms after typing stops (a cleared field acts at once).
    func setSearch(_ text: String) {
        guard text != searchText else { return }
        searchText = text
        searchTask?.cancel()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            applySearch()
            return
        }
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(311))
            guard !Task.isCancelled else { return }
            self?.applySearch()
        }
    }

    private func applySearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != activeSearch else { return }
        activeSearch = trimmed
        caches = caches.filter { $0.key.search.isEmpty || $0.key.search == trimmed }
        failedHosts = []
        failureMessages = [:]
        refresh()
    }

    /// Shows what is in hand for the page as it is now, and asks for the rest.
    private func refresh() {
        recompute()
        Task { await load() }
    }

    /// "Events After": what is still going on after `date`; nil goes back to now. The calendar moves to that date's month.
    func setEndsAfter(_ date: Date?) {
        guard date != endsAfter else { return }
        endsAfter = date
        if let date {
            month = calendar.anchor(for: date, span: span)
            selectedDay = nil
        }
        refresh()
    }

    func shift(by months: Int) {
        month = calendar.shifted(month, span: span, by: months)
        selectedDay = nil
        refresh()
    }

    /// The week moves by `days` (a swipe settling on a day, or a week on): the events already loaded stay on screen.
    func moveCalendar(byDays days: Int) {
        guard days != 0 else { return }
        month = calendar.calendar.date(byAdding: .day, value: days, to: month) ?? month
        selectedDay = nil
        refresh()
    }

    /// The feed the export button offers: the main server's, or one user's.
    var exportTarget: FeedExportTarget? { FeedExportTarget.of(filter: filter, mainHost: session.mainHost) }

    /// What the filter button says it does (the web app's tooltip).
    var filterLabel: String {
        if layout.showsMonth {
            return hidesStartedOrLong ? "Showing events that are under 24 hours" : "Hide events that are 24+ hours"
        }
        return hidesStartedOrLong ? "Showing only events that haven't started" : "Hide events that have already started"
    }

    /// A moment has passed: in a list layout an event may since have started, which the filter then leaves out (and with it the
    /// filter's button and the counts). Calendars and "Events After" lists don't depend on the time.
    func tick() {
        guard !layout.showsMonth, endsAfter == nil, hidesStartedOrLong || canFilter else { return }
        recompute()
    }

    /// The reader switched the filter.
    func toggleFilter() {
        filterChosen = true
        hidesStartedOrLong.toggle()
        recompute()
    }

    /// The server's choice for the filter, until the reader has made theirs.
    func applyFilterDefault(_ hides: Bool) {
        guard !filterChosen, hides != hidesStartedOrLong else { return }
        hidesStartedOrLong = hides
        recompute()
    }

    /// The calendar's day view for `date` (what tapping a day's number, or a week's column header, does).
    func showDay(_ date: Date) {
        span = .day
        month = calendar.anchor(for: date, span: .day)
        selectedDay = nil
        refresh()
    }

    func goToToday() {
        month = calendar.anchor(for: Date(), span: span)
        selectedDay = calendar.calendar.startOfDay(for: Date())
        refresh()
    }

    /// The server changed what its Home strip starts as (its layout or calendar size): follow it. A reader's own choice
    /// since is theirs until the server's changes again.
    /// `reloading: false` only records the default (a model that isn't on screen mustn't fetch); whoever shows it next loads it.
    func applyServerDefaults(layout newLayout: EventLayout, span newSpan: CalendarSpan, reloading: Bool = true) {
        let changed = newLayout != layout || newSpan != span
        layout = newLayout
        if newSpan != span {
            span = newSpan
            month = calendar.anchor(for: Date(), span: newSpan)
            // The grid moved to today: a day picked before it may lie outside it, and the agenda would show that day.
            selectedDay = nil
        }
        if changed && reloading { refresh() }
    }

    /// The reader picked a layout: it applies now, and -- on the pages that remember it -- going into the calendar (or out of it)
    /// is what the Events page and Home open as next time.
    func chooseLayout(_ new: EventLayout) {
        guard new != layout else { return }
        let wasCalendar = layout == .calendar
        layout = new
        if syncsCalendarPreference && wasCalendar != (new == .calendar) { session.preferences.setPrefersCalendar(new == .calendar) }
        refresh()
    }

    /// Switches between a month and a week (the strip's calendar), keeping the day on screen.
    func setSpan(_ new: CalendarSpan) {
        guard new != span else { return }
        let now = Date()
        let focus = selectedDay ?? (calendar.range(of: month, span: span).contains(now) ? now : month)
        span = new
        month = calendar.anchor(for: focus, span: new)
        refresh()
    }

    /// Checkboxes only change what is shown, at once; a server checked again is asked only for what isn't in hand.
    func toggle(source: FeedSource) {
        bar.toggle(source)
        refresh()
    }

    func toggle(author: FeedAuthor) {
        bar.toggle(author)
        recompute()
    }

    func setHidden(_ hidden: Bool, source: FeedSource) {
        if bar.isHidden(source) != hidden { toggle(source: source) }
    }

    func setHidden(_ hidden: Bool, author: FeedAuthor) {
        if bar.isHidden(author) != hidden { toggle(author: author) }
    }

    func recompute() {
        var range = neededRange
        // (The destination of a far "Today" is drawn beside the page on screen.)
        if layout.showsMonth, let jump {
            let page = calendar.range(of: jump.anchor, span: span)
            range = min(range.lowerBound, page.lowerBound)..<max(range.upperBound, page.upperBound)
        }
        let all = sources.flatMap { caches[CacheKey(source: $0, search: activeSearch)]?.events ?? [] }.filter { event in
            // "Events After" leaves out what had ended by then.
            if let endsAfter, event.endsAt <= endsAfter { return false }
            return event.endsAt > range.lowerBound && event.startsAt < range.upperBound
        }
        // The filter has no meaning against an "Events After" date.
        let now = Date()
        let inCalendar = layout.showsMonth
        let filterable = endsAfter == nil
        canFilter = filterable && all.contains { $0.isHiddenByFilter(calendar: inCalendar, now: now) }
        let kept = filterable && hidesStartedOrLong ? all.filter { !$0.isHiddenByFilter(calendar: inCalendar, now: now) } : all
        bar.register(all, sources: sources)
        // (Not republished when nothing changed -- a refresh that finds the same events -- so the calendar neither redraws nor
        // works its pages out again.)
        let shown = bar.filtered(kept)
        if shown != events { events = shown }
        // The counts are of what the page shows: with the pages either side loaded too, just the one on screen.
        if layout.showsMonth {
            let page = calendar.range(of: month, span: span)
            chips = bar.counts(for: kept.filter { $0.endsAt > page.lowerBound && $0.startsAt < page.upperBound }, sources: sources)
        } else {
            chips = bar.counts(for: kept, sources: sources)
        }
    }
}

/// People from every Rellm server in use, mixed into one list (a page at a time from each), searchable. The Countabilibar above
/// it counts them per server; unchecking a server hides its people.
@MainActor
final class UsersModel: ObservableObject {
    /// What is shown: the servers' people interleaved (the first of each, the second of each, ...), minus hidden servers'.
    @Published private(set) var users: [FeedUser] = []
    @Published private(set) var chips: [Countabilibar.SourceCount] = []
    @Published private(set) var bar = Countabilibar()
    @Published private(set) var isLoading = false
    /// Servers that didn't answer the last request.
    @Published private(set) var failedHosts: [String] = []
    /// Why each of `failedHosts` failed, as its chip says it ("Private address: add it to read it", "Offline"...).
    @Published private(set) var failureMessages: [String: String] = [:]
    /// The chips' failures: each failed server with what went wrong.
    var failures: [(source: FeedSource, message: String)] {
        failedHosts.map { (FeedSource(kind: .rellm, host: $0), failureMessages[$0] ?? "Couldn't load") }
    }
    @Published private(set) var hasMore = false
    @Published var search = ""

    /// Everything one server has sent so far for the current search.
    private struct Feed {
        var users: [FeedUser] = []
        var page = 0
        var hasMore = true
        var failed = false
        /// What the chip says about the failure.
        var failure: String?
        /// A request for the next page is out (so nothing asks again).
        var loading = false
        /// Who the reader was on that server when it was asked: what people are visible, and whom they are followed by, depends on it.
        var viewer: String
        /// Which request is out: an answer to an earlier one (the server was switched off and on meanwhile) isn't this feed's.
        var ticket = 0
    }
    private var lastTicket = 0
    /// The requests that are out, by the ticket of the feed each was reserved for. They belong to the *question* they were asked
    /// (this search, this set of servers and accounts), not to the view that happened to trigger them: a row scrolling away
    /// cancels its own `.task` but not these, and what changes the question cancels them (`cancelUnwanted`).
    private var requests: [Int: Task<Void, Never>] = [:]

    private let session: NativeSession
    private var feeds: [FeedSource: Feed] = [:]
    private var generation = 0
    /// What the loaded pages were asked with. Later pages must use the same, even if the field has changed since.
    private var activeSearch = ""
    /// What the loaded list was searched for (so a view knows whether the field has moved on).
    var loadedSearch: String { activeSearch }
    var failed: Bool { !failedHosts.isEmpty && users.isEmpty && !isLoading }

    init(session: NativeSession) { self.session = session }

    /// The servers whose people show: the app's own and the others the reader hasn't switched off.
    var sources: [FeedSource] { session.activeRellmServers.map { FeedSource(kind: .rellm, host: $0) } }

    /// Which account the reader is on `source` -- or none: what a feed was loaded as.
    private func viewer(on source: FeedSource) -> String { session.book.activeRellmAccount(on: source.host)?.id ?? Self.anonymous }
    private nonisolated static let anonymous = "anonymous"

    /// The servers in play and who the reader is on each: when it changes, what was loaded for it no longer fits.
    var context: [String] { sources.map { "\($0.host)=\(viewer(on: $0))" } }

    func reload() async {
        generation += 1
        activeSearch = search
        feeds = [:]
        cancelUnwanted()
        failedHosts = []
        failureMessages = [:]
        recompute()
        await load(sources.filter { bar.shouldFetch($0) })
    }

    /// A server was switched off or on, or the reader signed in or out on one: drop what no longer fits, fetch what is new.
    func contextChanged() async {
        let current = Set(sources)
        feeds = feeds.filter { current.contains($0.key) && $0.value.viewer == viewer(on: $0.key) }
        cancelUnwanted()
        recompute()
        await load(sources.filter { bar.shouldFetch($0) && feeds[$0] == nil })
    }

    func loadMoreIfNeeded(after user: FeedUser) async {
        // (Not gated on `isLoading`: another server's page being in flight must not swallow this one's turn; `load` skips only the
        // servers that already have a request out.)
        guard hasMore, users.suffix(5).contains(where: { $0.listID == user.listID }) else { return }
        await load(sources.filter { bar.shouldFetch($0) && (feeds[$0]?.hasMore ?? false) })
    }

    func toggle(source: FeedSource) async {
        bar.toggle(source)
        recompute()
        // A server unchecked from the start has nothing yet: checking it fetches its first page.
        await load(sources.filter { bar.shouldFetch($0) && feeds[$0] == nil })
    }

    func showAll() async {
        bar.showAll()
        recompute()
        await load(sources.filter { feeds[$0] == nil })
    }

    /// Asks each of `wanted` (the ones not already being asked) for its next page, at once, and takes in what comes back.
    private func load(_ wanted: [FeedSource]) async {
        let gen = generation
        let search = activeSearch
        let session = self.session
        // Each is reserved before any waiting, so a second ask for the same server (a chip toggled meanwhile) is a no-op.
        var asked: [(source: FeedSource, page: Int, viewer: String, ticket: Int)] = []
        for source in wanted where feeds[source]?.loading != true {
            var feed = feeds[source] ?? Feed(viewer: viewer(on: source))
            lastTicket += 1
            feed.loading = true
            feed.ticket = lastTicket
            feeds[source] = feed
            asked.append((source, feed.page, feed.viewer, feed.ticket))
        }
        guard !asked.isEmpty else { return }
        recompute()
        // One small task per server, each taking in its own answer when it arrives -- not a task group collecting a tuple of
        // results. Opening People crashed in the Swift runtime as a task finished (`AsyncTask::completeFuture`, a pure-virtual
        // call: a task completing against freed or corrupted memory), starting with the build whose group child result became
        // a `Result<UsersResult, Error>` (#291); this keeps the machinery plain. (A mitigation, confirmed on a device to stop
        // the crash -- the tester didn't say which build; the cause was not reproduced outside the app.) A task keeps going if the view that awaits it is cancelled (a row
        // scrolling away); only a change of question cancels it (`cancelUnwanted`), and its answer is still checked against the
        // generation and ticket.
        var out: [Task<Void, Never>] = []
        for (source, page, viewer, ticket) in asked {
            let request = Task.detached { [weak self] in
                let result = await Self.fetchPage(session: session, source: source, page: page, viewer: viewer, search: search)
                await self?.take(result, from: source, page: page, ticket: ticket, generation: gen)
            }
            requests[ticket] = request
            out.append(request)
        }
        for request in out { await request.value }
        guard gen == generation else { return }
        await session.reload()
    }

    /// One page of one server's people, as the account the feed was reserved for (never whichever is active when the request goes
    /// out: if that session has ended the request fails rather than being answered as a guest).
    private nonisolated static func fetchPage(
        session: NativeSession, source: FeedSource, page: Int, viewer: String, search: String
    ) async -> Result<RellmDataSource.UsersResult, Error> {
        let guest = viewer == anonymous
        guard let data = await session.dataSource(host: source.host, account: guest ? nil : viewer, anonymous: guest) else {
            return .failure(RellmClientError.emptyResponse)
        }
        do { return .success(try await data.users(search: search, page: page)) } catch { return .failure(error) }
    }

    /// Cancels the requests whose answer would be dropped anyway: those of a feed that has gone (another search, a server switched
    /// off, someone else signed in). A cancelled request's failure is never recorded -- `take` finds no feed with its ticket.
    private func cancelUnwanted() {
        let wanted = Set(feeds.values.filter(\.loading).map(\.ticket))
        for (ticket, request) in requests where !wanted.contains(ticket) {
            request.cancel()
            requests[ticket] = nil
        }
    }

    /// An answer to a different question (another search, a server since switched off and on, someone else signed in) is dropped.
    private func take(
        _ result: Result<RellmDataSource.UsersResult, Error>, from source: FeedSource, page: Int, ticket: Int, generation gen: Int
    ) {
        requests[ticket] = nil
        guard gen == generation, var feed = feeds[source], feed.ticket == ticket, feed.viewer == viewer(on: source) else { return }
        feed.loading = false
        switch result {
        case .success(let result):
            // (Nobody appears twice, even if one page repeats them: the list is keyed by who they are.)
            var known = Set(feed.users.map(\.id))
            feed.users += result.users.filter { known.insert($0.id).inserted }
            feed.hasMore = result.hasMore
            feed.page = page + 1
            feed.failed = false
            feed.failure = nil
        case .failure(let error):
            feed.failed = true
            feed.failure = FeedFailure.message(for: error)
        }
        feeds[source] = feed
        recompute()
    }

    private func recompute() {
        let order = sources
        let loaded = order.map { feeds[$0]?.users ?? [] }
        // Round-robin, so no server's people all come first.
        var mixed: [FeedUser] = []
        for rank in 0..<(loaded.map(\.count).max() ?? 0) {
            for list in loaded where rank < list.count { mixed.append(list[rank]) }
        }
        users = bar.filtered(mixed)
        chips = bar.sourceCounts(for: mixed, sources: order)
        failedHosts = order.filter { feeds[$0]?.failed == true }.map(\.host)
        failureMessages = Dictionary(uniqueKeysWithValues: order.compactMap { source in feeds[source]?.failure.map { (source.host, $0) } })
        hasMore = order.contains { bar.shouldFetch($0) && (feeds[$0]?.hasMore ?? false) }
        isLoading = order.contains { feeds[$0]?.loading == true }
    }
}
