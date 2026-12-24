import Foundation

/// How a feed is ordered: newest first, or by each source's own ranking (Popular, text search), with recency
/// breaking ties. A port of `Components.Pages.PostsPage.Paging`'s `Order`.
enum FeedOrder: Sendable { case recency, rank }

/// What one source (a Rellm server, a Mastodon timeline, Bluesky) has handed over so far, and what to ask it for next.
struct SourceFeed: Equatable, Sendable {
    var source: FeedSource
    var posts: [FeedPost] = []
    /// The cursor for the next page (a Rellm page number, Mastodon `max_id`/`offset`, Bluesky `cursor`); nil = nothing more.
    var next: String?
    /// Whether the first page has been asked for. A source with `started == false` has not been heard from, so it
    /// holds nothing back (there is nothing of it to be out of order with).
    var started = false
    var loading = false
    /// A localized failure to show on that source's chip; the feed keeps going without it.
    var failure: String?
    /// When one response merges several accounts that are paged separately (a profile and the profiles it links, all on one
    /// server), the ids of the accounts that still have pages to give; nil for a source that is one stream. The source's
    /// frontier is then how far the *newest-reaching* of those has got, not its oldest post overall: a finished or far-back
    /// account's old post must not let another account's next page land above what is already shown.
    var unfinishedAuthors: [String]?

    var hasMore: Bool { started && next != nil && failure == nil }
    var isLoaded: Bool { started && !loading }
}

/// Merges the posts of several sources into one list that never reorders what the reader has already seen.
///
/// Each source is paged separately and is ahead of the others by a different amount, and a source with pages left
/// may owe a post older than anything it has delivered. Showing another source's older post above it would put the
/// list out of order the moment that page lands, so only the posts no unfinished source could still precede are
/// shown -- the *frontier* of `Components.Pages.PostsPage.Paging`. A source with nothing left never holds the list back.
struct FeedPager: Equatable, Sendable {
    var feeds: [SourceFeed]
    var order: FeedOrder = .recency
    /// Sources the reader unchecked in the Countabilibar: not shown, not loaded, and they never hold the list back.
    var ignored: Set<FeedSource> = []
    /// Sources whose posts must wait for something outside the feed (a Rellm server's branding, which says which of its posts it
    /// features): they are still loaded -- the first page -- but, like an `ignored` one, take no part in what is safe to show or what
    /// to fetch next, so they neither blank the other sources nor get paged while their posts can't be shown. Letting go of one
    /// (`held` shrinks) puts it back in the merge.
    var held: Set<FeedSource> = []
    /// Sources checked again before anything of theirs was ever asked for: they are loaded next, and until their first
    /// page lands they don't blank what the others have shown.
    var joining: Set<FeedSource> = []
    /// How far down the list reached (in the sources that were kept) when a source started over: until its new pages get that
    /// far, it holds nothing back, so the posts already shown stay.
    private struct CatchUp: Equatable, Sendable {
        var millis: Double
        var rank: Int
        var pages = 0
    }
    private var catchUps: [FeedSource: CatchUp] = [:]
    /// A source still short of its mark after this many pages is no longer loaded ahead of the reader: only as they scroll.
    static let catchUpPages = 10
    private var active: [SourceFeed] { feeds.filter { !ignored.contains($0.source) && !held.contains($0.source) } }

    /// `FeedPost.id`s that are the same post twice (a Rellm post quoted twice, ...) are shown once.
    var deduplicate = true

    init(sources: [FeedSource], order: FeedOrder = .recency) {
        self.feeds = sources.map { SourceFeed(source: $0) }
        self.order = order
    }

    // MARK: Updating

    func index(of source: FeedSource) -> Int? { feeds.firstIndex { $0.source == source } }

    mutating func begin(_ source: FeedSource) {
        guard let i = index(of: source) else { return }
        feeds[i].loading = true
        feeds[i].failure = nil
    }

    /// Records a page. `replacing` starts the source over (a refresh).
    mutating func land(_ source: FeedSource, posts: [FeedPost], next: String?, replacing: Bool = false, unfinishedAuthors: [String]? = nil) {
        guard let i = index(of: source) else { return }
        if replacing { feeds[i].posts = [] }
        catchUps[source]?.pages += 1
        var known = Set(feeds[i].posts.map(\.id))
        feeds[i].posts += posts.filter { known.insert($0.id).inserted }
        feeds[i].next = next
        feeds[i].unfinishedAuthors = unfinishedAuthors
        feeds[i].started = true
        feeds[i].loading = false
        feeds[i].failure = nil
    }

    /// A failed page: the source keeps what it had, shows `message`, and stops holding the list back.
    mutating func fail(_ source: FeedSource, message: String) {
        guard let i = index(of: source) else { return }
        feeds[i].loading = false
        feeds[i].started = true
        feeds[i].failure = message
    }

    /// Whether the source has been asked for anything yet.
    func hasStarted(_ source: FeedSource) -> Bool { index(of: source).map { feeds[$0].started } ?? false }

    /// Changes the sources without starting the others over: those in `resetting` (and any new ones) start empty, those no
    /// longer listed are dropped, and the rest keep their posts and cursors. The fresh ones are `joining`, so what the others
    /// have shown stays up while they load.
    mutating func resync(sources: [FeedSource], resetting: Set<FeedSource>) {
        let kept = safe().filter { !resetting.contains($0.source) && sources.contains($0.source) }
        let ranks = Dictionary(uniqueKeysWithValues: active.flatMap(Self.ranked).map { ($0.post.id, $0.rank) })
        let mark = kept.map { $0.sortDate.timeIntervalSince1970 }.min().map { oldest in
            CatchUp(millis: oldest, rank: kept.map { ranks[$0.id] ?? 0 }.max() ?? 0)
        }
        catchUps = catchUps.filter { sources.contains($0.key) }
        let old = Dictionary(feeds.map { ($0.source, $0) }, uniquingKeysWith: { first, _ in first })
        feeds = sources.map { source in
            if !resetting.contains(source), let kept = old[source] { return kept }
            joining.insert(source)
            catchUps[source] = mark
            return SourceFeed(source: source)
        }
    }

    mutating func reset(order: FeedOrder? = nil) {
        if let order { self.order = order }
        joining = []
        catchUps = [:]
        for i in feeds.indices { feeds[i] = SourceFeed(source: feeds[i].source) }
    }

    // MARK: Reading

    /// A post's place in its source's own response: 0 for the first, growing.
    private static func ranked(_ feed: SourceFeed) -> [(post: FeedPost, rank: Int)] {
        feed.posts.enumerated().map { ($1, $0) }
    }

    /// How far one source's loaded posts reach (its last post's rank / oldest time), `nil` if it has none.
    private func frontier(of feed: SourceFeed) -> (rank: Int, millis: Double)? {
        guard !feed.posts.isEmpty else { return nil }
        let rank = feed.posts.count - 1
        if let authors = feed.unfinishedAuthors, !authors.isEmpty {
            // Each unfinished account owes posts older than its own oldest, so the list is only safe down to the *newest* of
            // those. One with nothing loaded (it failed, to be asked again) can't be placed, so it doesn't blank what the others
            // have shown; its posts land where they sort once it answers.
            var oldest: [String: Double] = [:]
            for post in feed.posts { oldest[post.author.id] = min(oldest[post.author.id] ?? .infinity, post.sortDate.timeIntervalSince1970) }
            if let bound = authors.compactMap({ oldest[$0] }).max() { return (rank, bound) }
        }
        return (rank, feed.posts.map { $0.sortDate.timeIntervalSince1970 }.min() ?? 0)
    }

    /// Whether a source that started over should be loaded now, however full the window is, to get back to where the list was.
    func isCatchingUp(_ source: FeedSource) -> Bool { index(of: source).map { isLoadedAhead(feeds[$0]) } ?? false }

    private func isLoadedAhead(_ feed: SourceFeed) -> Bool {
        isCatchingUp(feed) && (catchUps[feed.source]?.pages ?? 0) < Self.catchUpPages
    }

    private func isCatchingUp(_ feed: SourceFeed) -> Bool {
        guard let mark = catchUps[feed.source] else { return false }
        if !feed.started { return true }
        guard feed.hasMore else { return false }
        guard let reach = frontier(of: feed) else { return true }
        // (At the mark isn't past it: `safe` shows only posts strictly newer than a frontier.)
        return order == .recency ? reach.millis >= mark.millis : reach.rank < mark.rank
    }

    /// Frontiers of the sources that still have pages to give.
    private var openFrontiers: [(rank: Int, millis: Double)] {
        active.filter { $0.hasMore && !isCatchingUp($0) }.compactMap { frontier(of: $0) }
    }

    /// Every loaded post in display order, regardless of what is still to come.
    func sorted() -> [FeedPost] {
        var entries = active.flatMap(Self.ranked)
        switch order {
        case .recency:
            entries.sort { $0.post.sortDate != $1.post.sortDate ? $0.post.sortDate > $1.post.sortDate : $0.post.id < $1.post.id }
        case .rank:
            entries.sort {
                if $0.rank != $1.rank { return $0.rank < $1.rank }
                return $0.post.sortDate != $1.post.sortDate ? $0.post.sortDate > $1.post.sortDate : $0.post.id < $1.post.id
            }
        }
        var seen = Set<String>()
        return entries.map(\.post).filter { !deduplicate || seen.insert($0.id).inserted }
    }

    /// Every loaded post of every source, hidden ones included: what the Countabilibar counts.
    func everything() -> [FeedPost] {
        var copy = self
        copy.ignored = []
        return copy.sorted()
    }

    /// The posts that nothing unloaded can come before.
    func safe() -> [FeedPost] {
        let all = sorted()
        let frontiers = openFrontiers
        switch order {
        case .recency:
            // A source not heard from yet (or with pages left but nothing delivered) could precede anything.
            if active.contains(where: { (!$0.started && !joining.contains($0.source)) || ($0.hasMore && $0.posts.isEmpty && !isCatchingUp($0)) }) { return [] }
            guard let bound = frontiers.map(\.millis).max() else { return all }
            // Strictly newer: a post *at* the bound can tie (same instant) with one still to come, and the id breaks the tie.
            return all.filter { $0.sortDate.timeIntervalSince1970 > bound }
        case .rank:
            if active.contains(where: { (!$0.started && !joining.contains($0.source)) || ($0.hasMore && $0.posts.isEmpty && !isCatchingUp($0)) }) { return [] }
            guard let bound = frontiers.map(\.rank).min() else { return all }
            let ranks = Dictionary(uniqueKeysWithValues: active.flatMap(Self.ranked).map { ($0.post.id, $0.rank) })
            return all.filter { (ranks[$0.id] ?? 0) <= bound }
        }
    }

    /// The source whose next page is the next thing worth fetching: the one holding the safe list back. Sources that
    /// haven't started come first (they hold everything back).
    func sourceToLoadNext() -> FeedSource? {
        if let fresh = active.first(where: { !$0.started && !$0.loading }) { return fresh.source }
        let open = active.filter { $0.hasMore && !$0.loading }
        if let behind = open.first(where: { isLoadedAhead($0) }) { return behind.source }
        guard !open.isEmpty else { return nil }
        switch order {
        case .recency:
            // The list is safe down to the *newest* frontier, so the source that stops it there (not the one furthest
            // behind) is the one whose next page reveals more.
            return open.max { (frontier(of: $0)?.millis ?? 0) < (frontier(of: $1)?.millis ?? 0) }?.source
        case .rank:
            return open.min { $0.posts.count < $1.posts.count }?.source
        }
    }

    /// Every source is in and out of pages (or failed).
    /// (A held source isn't finished: it has pages the feed will take once it is let go.)
    var isFinished: Bool { feeds.filter { !ignored.contains($0.source) }.allSatisfy { $0.started && !$0.loading && !$0.hasMore } }
    var isLoading: Bool { feeds.contains { $0.loading } }
    var failures: [(source: FeedSource, message: String)] { feeds.compactMap { f in f.failure.map { (f.source, $0) } } }
    var loadedCount: Int { feeds.reduce(0) { $0 + $1.posts.count } }
}

/// The rendered slice of the safe posts -- how many to put on screen. `LazyVStack` renders lazily, but a few
/// hundred rows of rich text are still slow to *measure*, so the list grows by `step` as the reader nears the bottom.
struct FeedWindow: Equatable, Sendable {
    static let step = 25
    var shown = FeedWindow.step

    mutating func revealMore() { shown += Self.step }
    mutating func reset() { shown = Self.step }

    func visible(_ posts: [FeedPost]) -> [FeedPost] { Array(posts.prefix(shown)) }
    func remaining(_ posts: [FeedPost]) -> Int { max(0, posts.count - shown) }
    /// Time to fetch more from the sources: the reader is within one `step` of the end of what is loaded and safe.
    func wantsMoreLoaded(_ posts: [FeedPost]) -> Bool { posts.count - shown < Self.step }
}
