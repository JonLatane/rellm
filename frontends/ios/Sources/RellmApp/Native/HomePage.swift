import SwiftUI

/// The Home tab, as the web app builds it from the server's `CustomHomePage`: posts the admin pinned (collapsible) at the
/// top, then -- by default -- an Events strip (a row or a short calendar) over the Posts feed. Each strip has a
/// "maximize" button to the tab that shows it full size. A server can instead make Home its Events, its Posts, or one post.
struct HomePage: View {
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var app: AppModel
    @StateObject private var holder = Holder()
    @AppStorage("home.pinnedPostsCollapsed") private var pinnedCollapsed = false
    /// One search box over everything Home shows (the events strip and the posts), as the web app's.
    @State private var searchText = ""
    @Environment(\.barInset) private var barInset
    @Environment(\.appTheme) private var theme

    var body: some View {
        let config = app.branding.tabs.home ?? HomeConfig()
        let models = holder.models(
            session: session, config: config, span: app.branding.calendarSpan, branding: app.branding)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if config.searchable {
                    PageSearchField(text: $searchText, prompt: config.target == .events ? "Search events" : "Search posts and events")
                        .padding(.horizontal, 12)
                }
                if !config.pinnedPostIds.isEmpty {
                    PinnedPostsSection(ids: config.pinnedPostIds, model: models.pinned, collapsed: $pinnedCollapsed)
                }
                if config.showsEventsStrip {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: "Events", maximizes: .events, leading: AnyView(EventFilterToolbarButton(model: models.strip))) {
                            EventLayoutPicker(model: models.strip).frame(width: 150)
                            // Last before "maximize", where the Posts header's subscribe button is.
                            EventToolbarButtons(model: models.strip)
                        }
                        EventsContent(model: models.strip, showControls: false, strip: true)
                            .padding(.horizontal, 12)
                    }
                }
                switch config.target {
                case .feed, .posts:
                    VStack(alignment: .leading, spacing: 8) {
                        if config.target == .feed {
                            HomePostsHeader(model: models.posts)
                        }
                        PostsFeedContent(model: models.posts, showControls: config.target != .feed, showsBar: false, showsSearch: false)
                    }
                case .events:
                    EventsContent(model: models.events, showsBar: false, showsSearch: false)
                case .post(let id):
                    SinglePostContent(postId: id).padding(.horizontal, 12)
                }
            }
            .padding(.top, 8)
            .coordinateSpace(name: EventsCalendarView.pageSpace)
        }
        .reportsScroll()
        // One Countabilibar for everything Home shows (the events strip and the posts), in the top bar, as the web app's.
        .topBarAccessory(id: "home-\(config.target)-\(config.showsEventsStrip)") {
            HomeCountabilibar(posts: models.posts, strip: models.strip, events: models.events, config: config)
        }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable {
            async let pinned: Void = models.pinned.load(ids: config.pinnedPostIds, session: session)
            async let strip: Void = models.strip.reload()
            if config.target == .events { await models.events.reload() } else { await models.posts.refresh() }
            _ = await (pinned, strip)
        }
        // Branding can change under a Home that is already showing (the cached copy first, then the live one): the strip
        // follows what the server now starts it as, and keeps a reader's own choice when the change is unrelated.
        .onChange(of: StripDefaults(asRow: config.stripAsRow, span: config.stripCalendarSpan, configured: config != HomeConfig())) { old, new in
            models.strip.applyServerDefaults(layout: Holder.stripLayout(config, session), span: new.span)
        }
        .task(id: config.pinnedPostIds) { await models.pinned.load(ids: config.pinnedPostIds, session: session) }
        // What the server says its feeds start as (the cached copy first, then the live one): the events filter and the sort.
        .onChange(of: app.branding.hidesStartedOrLongEventsByDefault) { _, hides in
            models.strip.applyFilterDefault(hides)
            models.events.applyFilterDefault(hides)
        }
        .onChange(of: app.branding.defaultFeedMode) { _, mode in models.posts.applyServerDefault(mode) }
        // The server says how wide its calendar starts (the cached copy first, then the live one).
        // (Recorded even while Home shows something else, but only fetched while it is the Events: a hidden page shouldn't.)
        .onChange(of: app.branding.calendarSpan) { _, span in
            if let span {
                models.events.applyServerDefaults(layout: models.events.layout, span: span, reloading: config.target == .events)
            }
        }
        // Home turning into the Events (the server changed its target): load it for the span it now starts as.
        .onChange(of: config.target) { _, target in
            if target == .events { Task { await models.events.loadIfNeeded() } }
            // The combined feed has no "Posts Before" row, so a cutoff set while Home was the Posts page must not stay applied.
            if target == .feed { models.posts.setBefore(nil) }
            forwardSearch(searchText, to: models, config: config)
        }
        // The one search box drives every list Home shows (each waits for the typing to settle on its own).
        // (Only the lists on screen: a hidden one would send its searches to every server for nothing.)
        .onChange(of: searchText) { _, text in forwardSearch(text, to: models, config: config) }
        // A list that appears later (live branding turning the strip on) takes the query already typed.
        .onChange(of: config.showsEventsStrip) { _, _ in forwardSearch(searchText, to: models, config: config) }
        .onChange(of: session.contentRevision) { _, _ in
            models.posts.reload()
            Task { if config.showsEventsStrip { await models.strip.reload() } }
        }
        .onChange(of: session.book.feedContext) { _, _ in
            models.posts.accountsChanged()
            Task {
                // The strip only runs when it is shown, and the full Events page only when Home is the Events.
                if config.showsEventsStrip { await models.strip.accountsChanged() }
                if config.target == .events { await models.events.accountsChanged() }
            }
        }
        // The pinned posts are the app's own server's.
        .onChange(of: session.book.context(for: FeedSource(kind: .rellm, host: session.mainHost))) { _, _ in
            Task { await models.pinned.load(ids: config.pinnedPostIds, session: session) }
        }
    }

    /// Hands the search to the lists Home shows now: the posts (the feed or Posts target), the strip (when shown) and the full
    /// Events (the Events target).
    private func forwardSearch(_ text: String, to models: Holder.Models, config: HomeConfig) {
        switch config.target {
        case .events: models.events.setSearch(text)
        case .feed, .posts: models.posts.setSearch(text)
        case .post: break
        }
        if config.showsEventsStrip { models.strip.setSearch(text) }
    }

    @MainActor
    final class Holder: ObservableObject {
        struct Models {
            let posts: PostsModel
            /// The strip over the feed (a row or a short calendar).
            let strip: EventsModel
            /// The full Events page, when the server makes Home its Events.
            let events: EventsModel
            let pinned: PinnedPostsModel
        }
        /// What the Home strip opens as, as the web app's `Home_`: the server's own choice (row or calendar) once it has configured
        /// Home at all, else what the reader last used -- the calendar until they leave it.
        static func stripLayout(_ config: HomeConfig, _ session: NativeSession) -> EventLayout {
            if config != HomeConfig() { return config.stripAsRow ? .row : .calendar }
            return EventLayout.initial(embedded: true, prefersCalendar: session.preferences.prefersCalendar)
        }

        private var created: Models?
        func models(session: NativeSession, config: HomeConfig, span: CalendarSpan?, branding: ServerBranding) -> Models {
            if let created { return created }
            let hides = branding.hidesStartedOrLongEventsByDefault
            let made = Models(
                posts: PostsModel(session: session, mode: branding.defaultFeedMode, followsDefaultFeed: true),
                strip: EventsModel(
                    session: session, embedded: true, syncsCalendarPreference: true, layout: Self.stripLayout(config, session),
                    span: config.stripCalendarSpan, hidesStartedOrLong: hides),
                // The full Events page starts as wide as the server says its calendar does, as the Events tab.
                events: EventsModel(session: session, syncsCalendarPreference: true, span: span, hidesStartedOrLong: hides),
                pinned: PinnedPostsModel())
            created = made
            return made
        }
    }
}

/// Home's Posts heading, one row as the Elm app's: the sort dropdown stands in for the title, then the subscribe button and
/// "maximize". It observes the posts model itself (Home's body doesn't), so the heading and the menu follow the feed.
/// (The "Posts Before" cutoff lives on the Posts tab.)
struct HomePostsHeader: View {
    @ObservedObject var model: PostsModel

    var body: some View {
        SectionHeader(
            title: "Posts", maximizes: .posts, leading: nil,
            heading: AnyView(
                FeedModeMenu(mode: model.mode, followingAvailable: model.followingAvailable) { model.setMode($0) }
                    .disabled(!model.sortApplies)
                    .opacity(model.sortApplies ? 1 : 0.45))
        ) {
            if let target = model.exportTarget { PostsExportButton(target: target) }
        }
    }
}

/// The Countabilibar at the top of Home: the sources and authors of everything Home shows -- the events strip and the posts feed
/// (or, when the server makes Home its Events or Posts, just that) -- counted together; unchecking one hides it from all of them.
struct HomeCountabilibar: View {
    @ObservedObject var posts: PostsModel
    @ObservedObject var strip: EventsModel
    @ObservedObject var events: EventsModel
    let config: HomeConfig

    private var usesPosts: Bool { config.target == .feed || config.target == .posts }
    private var usesEvents: Bool { config.target == .events }

    private var usesStrip: Bool { config.showsEventsStrip }

    /// The chips of every page Home shows, merged.
    private var chips: [Countabilibar.SourceCount] {
        var lists: [[Countabilibar.SourceCount]] = []
        if usesPosts { lists.append(posts.chips) }
        if usesStrip { lists.append(strip.chips) }
        if usesEvents { lists.append(events.chips) }
        return Countabilibar.SourceCount.merged(lists)
    }

    private var hasHidden: Bool {
        (usesPosts && posts.bar.hasHidden) || (usesStrip && strip.bar.hasHidden) || (usesEvents && events.bar.hasHidden)
    }

    private var failures: [(source: FeedSource, message: String)] {
        var all: [(source: FeedSource, message: String)] = usesPosts ? posts.failures : []
        // The strip and the full Events page can both fail on the same server: list it once.
        var hosts: [String] = []
        // A reason worth saying ("Private address: add it to read it", "Offline") is said; anything else stays "Couldn't load events".
        // Each host's reason comes from the model it is listed for, never from one that isn't showing.
        func line(_ host: String, _ reasons: [String: String]) -> (source: FeedSource, message: String) {
            let reason = reasons[host].flatMap { $0 == "Couldn't load" ? nil : $0 }
            return (source: FeedSource(kind: .rellm, host: host), message: reason ?? "Couldn't load events")
        }
        // A calendar lists its own failures under itself; the bar speaks for the other layouts.
        if usesStrip && strip.layout != .calendar {
            for host in strip.failedHosts where !hosts.contains(host) { hosts.append(host); all.append(line(host, strip.failureMessages)) }
        }
        if usesEvents && events.layout != .calendar {
            for host in events.failedHosts where !hosts.contains(host) { hosts.append(host); all.append(line(host, events.failureMessages)) }
        }
        return all
    }

    var body: some View {
        CountabilibarView(
            chips: chips, hasHidden: hasHidden,
            toggleSource: { source in
                // Hidden anywhere reads as hidden, so one tap shows it everywhere (or hides it everywhere).
                let hide = !(chips.first { $0.source == source }?.isHidden ?? false)
                if usesPosts { posts.setHidden(hide, source: source) }
                if usesStrip { strip.setHidden(hide, source: source) }
                if usesEvents { events.setHidden(hide, source: source) }
            },
            toggleAuthor: { author in
                let current = chips.first { $0.source == author.source }?.authors.first { $0.author.id == author.id }?.isHidden ?? false
                if usesPosts { posts.setHidden(!current, author: author) }
                if usesStrip { strip.setHidden(!current, author: author) }
                if usesEvents { events.setHidden(!current, author: author) }
            },
            showAll: {
                if usesPosts { posts.showAll() }
                if usesStrip { strip.showAll() }
                if usesEvents { events.showAll() }
            },
            failures: failures, inset: CountabilibarView.inBar)
    }
}

/// What the server says the Home events strip starts as.
private struct StripDefaults: Equatable {
    var asRow: Bool
    var span: CalendarSpan
    /// Whether the server has configured Home at all (then it, not the reader's last layout, decides the strip: `Holder.stripLayout`).
    var configured: Bool
}

/// The posts an admin pinned to Home (`pinned_post_ids`), loaded one `GetPosts` each, in the admin's order.
@MainActor
final class PinnedPostsModel: ObservableObject {
    @Published private(set) var posts: [FeedPost] = []
    @Published private(set) var isLoading = false
    private var generation = 0

    func load(ids: [String], session: NativeSession) async {
        generation += 1
        let gen = generation
        guard !ids.isEmpty else {
            posts = []
            return
        }
        isLoading = true
        defer { if gen == generation { isLoading = false } }
        let source = session.dataSource(host: nil)
        var found: [String: FeedPost] = [:]
        await withTaskGroup(of: (String, FeedPost?).self) { group in
            for id in ids {
                group.addTask { (id, try? await source?.post(id: id)) }
            }
            for await (id, post) in group { found[id] = post }
        }
        guard gen == generation else { return }
        // A pinned post that can't be had (deleted, not visible to this reader) is just left out.
        posts = ids.compactMap { found[$0] }
    }
}

/// The pinned posts, under a heading that collapses them.
struct PinnedPostsSection: View {
    let ids: [String]
    @ObservedObject var model: PinnedPostsModel
    @Binding var collapsed: Bool
    @State private var arrivals = Arrivals()

    var body: some View {
        let _ = arrivals.note(model.posts.map(\.id))
        if model.posts.isEmpty && !model.isLoading {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Pinned", collapsed: $collapsed) {
                    Label("\(model.posts.count)", systemImage: "pin.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .opacity(model.posts.isEmpty ? 0 : 1)
                }
                if !collapsed {
                    if model.isLoading && model.posts.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    ForEach(model.posts) { PostCard(post: $0).padding(.horizontal, 12).mediaScope("pinned").arriving(arrivals, $0.id) }
                }
            }
            .animatedReorder(model.posts.map(\.id))
        }
    }
}

/// The About tab: the server's description, in full, then the "About Rellm" blurb.
struct AboutPage: View {
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var app: AppModel
    @Environment(\.barInset) private var barInset
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openRoute) private var openRoute
    @State private var isAdmin = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    if let logo = app.logo(dark: scheme == .dark) {
                        Image(uiImage: logo).resizable().scaledToFit().frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    Text(app.displayName).font(.title.weight(.bold))
                }
                let blocks = MarkdownParser(base: session.endpoint.url(path: "/")).parse(app.branding.description ?? "")
                if blocks.isEmpty {
                    Text("This server hasn't written a description yet.").foregroundStyle(.secondary)
                } else {
                    RichBlocksView(blocks: blocks)
                }
                Divider()
                Text(AboutRellm.title).font(.title2.weight(.bold))
                RichBlocksView(blocks: MarkdownParser(base: session.endpoint.url(path: "/")).parse(AboutRellm.markdown))
                Divider()
                if isAdmin {
                    Button { openRoute(.serverSettings(host: session.mainHost)) } label: {
                        Label("Server Settings", systemImage: "gearshape")
                    }
                    .buttonStyle(.bordered)
                }
                if let url = session.endpoint.url(path: "/") {
                    BrowserLink("Open \(session.mainHost) in browser", url: url)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .reportsScroll()
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .task { isAdmin = await session.viewer(host: session.mainHost)?.isAdmin ?? false }
    }
}

/// One post a server pinned as a tab.
struct PostTabPage: View {
    let postId: String
    @Environment(\.barInset) private var barInset

    var body: some View {
        ScrollView {
            SinglePostContent(postId: postId).padding(12)
        }
        .reportsScroll()
        .contentMargins(.bottom, barInset, for: .scrollContent)
    }
}

/// A post loaded by ID: what a tab (or the Home tab) that is "one post" shows. Not a scroll view itself.
struct SinglePostContent: View {
    let postId: String
    @EnvironmentObject private var session: NativeSession
    @State private var state: Load = .loading

    enum Load { case loading, loaded(FeedPost), failed }

    var body: some View {
        Group {
            switch state {
            case .loading: ProgressView().frame(maxWidth: .infinity).padding(40)
            case .failed:
                ContentUnavailableView {
                    Label("Couldn't load this page", systemImage: "doc.text")
                } actions: {
                    Button("Try Again") { Task { await load() } }
                }
            case .loaded(let post): PostCard(post: post).mediaScope("home-post")
            }
        }
        .task(id: postId) { await load() }
    }

    private func load() async {
        state = .loading
        do {
            if let post = try await session.dataSource(host: nil)?.post(id: postId) { state = .loaded(post) } else { state = .failed }
        } catch { state = .failed }
        await session.reload()
    }
}

/// A page the web app has but the app doesn't (yet): says so, and offers the website.
struct UnavailablePage: View {
    let title: String
    let path: String
    @EnvironmentObject private var session: NativeSession

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "safari")
        } description: {
            Text("This page isn't in the app yet. You can open it on the web.")
        } actions: {
            if let url = session.endpoint.url(path: path) { BrowserLink("Open in browser", url: url) }
        }
    }
}
