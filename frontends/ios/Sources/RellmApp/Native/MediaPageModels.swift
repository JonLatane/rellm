import SwiftUI

/// A list of media from every enabled Rellm server (or, for My Media, one account's own on its server) and, for a page
/// of one kind, from the posts of the reader's Mastodon instances and Bluesky (`FederatedMedia`): a kind of media (video, audio, images,
/// or all), a search, and pages loaded as the reader scrolls. All the paging and merging rules are `MediaFeedState`'s (core,
/// tested); this loads the pages.
@MainActor
final class MediaModel: ObservableObject {
    /// Whose media this is: one account's, on its own server.
    struct Owner: Equatable {
        var host: String
        var userId: String
        var accountId: String
    }

    @Published private(set) var items: [MediaItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var hasLoaded = false
    @Published private(set) var hasMore = false
    @Published private(set) var failedHosts: [String] = []
    /// The Countabilibar: what each server and person has here, and which are unchecked (not on My Media).
    @Published private(set) var chips: [Countabilibar.SourceCount] = []
    @Published private(set) var bar = Countabilibar()
    @Published var search = ""
    /// Narrows My Media to one kind (the media pages themselves have a fixed one).
    @Published var kindFilter: MediaKind?

    let fixedKind: MediaKind?
    let owner: Owner?
    private let session: NativeSession
    private var state = MediaFeedState()
    private var generation = 0
    /// How each server was read when its pages were started (`AccountBook.context(for:)`), and a count bumped when one
    /// starts over, so an answer asked for as someone else is dropped.
    private var contexts: [FeedSource: [String]] = [:]
    private var epochs: [FeedSource: Int] = [:]
    private var inFlight = 0
    /// The sources being asked right now, each by which load: one is never asked for the same page twice.
    private var asking: [FeedSource: Int] = [:]
    private var loads = 0
    /// What the pages loaded so far were asked with: later pages must use the same, even if the fields have changed since.
    private var activeSearch = ""
    private var activeKind: MediaKind?

    init(session: NativeSession, kind: MediaKind? = nil, owner: Owner? = nil) {
        self.session = session
        self.fixedKind = kind
        self.owner = owner
    }

    var kind: MediaKind? { fixedKind ?? kindFilter }

    var sources: [FeedSource] {
        if let owner { return [FeedSource(kind: .rellm, host: owner.host)] }
        return session.activeRellmServers.map { FeedSource(kind: .rellm, host: $0) }
            + FeedLoader.mediaSources(book: session.book, mainHost: session.mainHost, kind: fixedKind)
    }

    func reload() async {
        generation += 1
        activeSearch = search
        activeKind = kind
        contexts = session.book.contexts(sources)
        inFlight = 0
        asking = [:]
        state.reset(sources: sources, ranked: !activeSearch.trimmingCharacters(in: .whitespaces).isEmpty)
        items = []
        hasLoaded = false
        failedHosts = []
        await loadPages()
    }

    /// Accounts or servers changed: only the servers now read differently start over; the others' media stays.
    func accountsChanged() async {
        if generation == 0 { return await reload() }
        let now = session.book.contexts(sources)
        let changed = Set(sources.filter { contexts[$0] != now[$0] })
        let removed = Set(contexts.keys).subtracting(now.keys)
        contexts = now
        guard !changed.isEmpty || !removed.isEmpty else { return }
        for source in changed.union(removed) {
            epochs[source, default: 0] += 1
            asking[source] = nil
        }
        state.resync(sources: sources, resetting: changed)
        publish()
        if !changed.isEmpty { await loadPages(only: changed) }
    }

    func loadIfNeeded() async {
        // Accounts may have changed while this list wasn't on screen.
        if hasLoaded { await accountsChanged() }
        // A load still winding down (its view went away and came back) is waited for, then the first load is retried if it was
        // interrupted -- otherwise the returning view would see "loading" with nothing running.
        while isLoading && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(60)) }
        if !hasLoaded && !isLoading && !Task.isCancelled { await reload() }
    }

    func loadMoreIfNeeded(after item: MediaItem) async {
        // (Not held up by a load still under way: `loadPages` leaves out what is already being asked.)
        guard hasMore, items.suffix(6).contains(where: { $0.id == item.id }) else { return }
        await loadPages()
    }

    func loadMore() async {
        guard hasMore, !isLoading else { return }
        await loadPages()
    }

    /// For a photo gallery that wants more: loads pages until one brings more images (a mixed list's next page may hold none) or
    /// there are no more, or one fails.
    func loadMoreImages() async {
        // A page already on its way is waited for (not dropped): it may bring nothing the gallery can use, and the demand stays.
        while isLoading && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(120)) }
        guard hasMore, !Task.isCancelled else { return }
        let before = items.filter { $0.kind == .image }.count
        while hasMore && !Task.isCancelled {
            await loadPages()
            if items.filter({ $0.kind == .image }).count > before || !failedHosts.isEmpty { break }
        }
    }

    private func loadPages(only: Set<FeedSource>? = nil) async {
        let gen = generation
        let pending = state.pending.filter { (only?.contains($0) ?? true) && bar.shouldFetch($0) && asking[$0] == nil }
        guard !pending.isEmpty else {
            // (What is still on its way says so itself when it lands.)
            if inFlight == 0 { hasLoaded = true }
            publish()
            return
        }
        loads += 1
        let load = loads
        for source in pending { asking[source] = load }
        inFlight += 1
        isLoading = true
        let askedEpochs = epochs
        let request = RellmDataSource.MediaRequest(kind: activeKind, userId: owner?.userId, searchText: activeSearch, page: 0)
        let pages = pending.map { ($0, state.page(for: $0), state.cursor(for: $0)) }
        let session = self.session
        let loader = session.loader
        let accountId = owner?.accountId
        // A request cancelled because the caller went away (the gallery closed or asked again) is not a server failure: its source
        // keeps its page cursor and failure state, so the next load simply retries it.
        var interrupted = false
        await withTaskGroup(of: (FeedSource, Answer?, Bool).self) { group in
            for (source, page, cursor) in pages {
                group.addTask {
                    do {
                        if source.kind != .rellm {
                            let found = try await loader.mediaPage(source: source, kind: request.kind ?? .other, cursor: cursor, search: request.searchText ?? "")
                            return (source, .cursor(found.items, next: found.next), false)
                        }
                        var next = request
                        next.page = page
                        guard let data = await session.dataSource(host: source.host, account: accountId) else { return (source, nil, false) }
                        let found = try await data.media(next)
                        return (source, .page(found.items, hasMore: found.hasMore), false)
                    } catch {
                        let cancelled = Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
                        return (source, nil, cancelled)
                    }
                }
            }
            for await (source, result, cancelled) in group {
                guard gen == generation, askedEpochs[source] == epochs[source] else { continue }
                if asking[source] == load { asking[source] = nil }
                if cancelled { interrupted = true; continue }
                switch result {
                case .page(let items, let hasMore)?: state.record(items, hasMore: hasMore, for: source)
                case .cursor(let items, let next)?: state.record(items, next: next, for: source)
                case nil: state.fail(source)
                }
                // (Shown as each source answers: reading through a network's posts takes longer than a library's page.)
                publish()
            }
        }
        guard gen == generation else { return }
        inFlight -= 1
        isLoading = inFlight > 0
        if interrupted {
            // Keep what did arrive; the interrupted sources stay pending for the next call.
            publish()
            return
        }
        hasLoaded = true
        publish()
        await session.reload()
    }

    /// What a source answered with: a numbered page of a server's library, or what a network's posts had up to a cursor.
    private enum Answer: Sendable {
        case page([MediaItem], hasMore: Bool)
        case cursor([MediaItem], next: String?)
    }

    // MARK: Countabilibar

    func toggle(source: FeedSource) {
        bar.toggle(source)
        barChanged()
    }

    func toggle(author: FeedAuthor) {
        bar.toggle(author)
        barChanged()
    }

    func showAll() {
        bar.showAll()
        barChanged()
    }

    /// Only what is shown changes, except that a source checked again before it was ever read is read now.
    private func barChanged() {
        publish()
        let unread = Set(state.pending.filter { bar.shouldFetch($0) && state.page(for: $0) == 0 })
        if !unread.isEmpty { Task { await loadPages(only: unread) } }
    }

    private func publish() {
        // My Media lists what the *kind* chip says; a server may send more than was asked (a stale cache, an old server).
        let listed = state.items.filter { item in kind.map { item.kind == $0 } ?? true }
        items = listed.filter { !bar.isHidden($0) }
        hasMore = state.pending.contains { bar.shouldFetch($0) }
        failedHosts = state.failedSources.map(\.title)
        guard owner == nil else { return }
        let counted = listed.compactMap(CountedMedia.init)
        bar.register(counted, sources: sources)
        chips = bar.counts(for: counted, sources: sources)
    }

    func delete(_ item: MediaItem) async -> Bool {
        guard let data = session.dataSource(host: item.source.host, account: owner?.accountId) else { return false }
        do {
            try await data.deleteMedia(id: item.mediaId)
            // Everything after it moved up a place on the server, so the pages already loaded no longer line up with the
            // next offset: start the listing over (same search and kind).
            await reload()
            return true
        } catch {
            return false
        }
    }

    /// The editor changed an item: show it as it is now, in its place.
    func updated(_ item: MediaItem) {
        state.update(item)
        publish()
    }
}

/// The signed-in account's storage, subscriptions and AI models, loaded when the Accounts panel (or My Media) needs them.
@MainActor
final class AccountDetailsModel: ObservableObject {
    @Published private(set) var details: [String: AccountDetails] = [:]
    @Published private(set) var loading: Set<String> = []
    private let session: NativeSession

    init(session: NativeSession) { self.session = session }

    func load(_ account: RellmAccount) async {
        guard !loading.contains(account.id), let data = session.dataSource(host: account.host, account: account.id) else { return }
        loading.insert(account.id)
        let result = await data.accountDetails()
        loading.remove(account.id)
        details[account.id] = result
        await session.reload()
    }

    func forget(accountId: String) { details[accountId] = nil }
}
