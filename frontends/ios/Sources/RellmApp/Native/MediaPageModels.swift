import SwiftUI

/// A list of media from every enabled Rellm server (or, for My Media, one account's own on its server): a kind of
/// media (video, audio, images, or all), a search, and pages loaded as the reader scrolls. All the paging and merging
/// rules are `MediaFeedState`'s (core, tested); this loads the pages.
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
    }

    func reload() async {
        generation += 1
        activeSearch = search
        activeKind = kind
        contexts = session.book.contexts(sources)
        inFlight = 0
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
        for source in changed.union(removed) { epochs[source, default: 0] += 1 }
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
        guard hasMore, !isLoading, items.suffix(6).contains(where: { $0.id == item.id }) else { return }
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
        let pending = state.pending.filter { only?.contains($0) ?? true }
        guard !pending.isEmpty else {
            hasLoaded = true
            publish()
            return
        }
        inFlight += 1
        isLoading = true
        let askedEpochs = epochs
        let request = RellmDataSource.MediaRequest(kind: activeKind, userId: owner?.userId, searchText: activeSearch, page: 0)
        let pages = pending.map { ($0, state.page(for: $0)) }
        let session = self.session
        let accountId = owner?.accountId
        // A request cancelled because the caller went away (the gallery closed or asked again) is not a server failure: its source
        // keeps its page cursor and failure state, so the next load simply retries it.
        var interrupted = false
        await withTaskGroup(of: (FeedSource, RellmDataSource.MediaPage?, Bool).self) { group in
            for (source, page) in pages {
                group.addTask {
                    var next = request
                    next.page = page
                    guard let data = await session.dataSource(host: source.host, account: accountId) else { return (source, nil, false) }
                    do {
                        return (source, try await data.media(next), false)
                    } catch {
                        let cancelled = Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
                        return (source, nil, cancelled)
                    }
                }
            }
            for await (source, result, cancelled) in group {
                guard gen == generation, askedEpochs[source] == epochs[source] else { continue }
                if cancelled { interrupted = true; continue }
                if let result { state.record(result.items, hasMore: result.hasMore, for: source) } else { state.fail(source) }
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

    private func publish() {
        // My Media lists what the *kind* chip says; a server may send more than was asked (a stale cache, an old server).
        items = state.items.filter { item in kind.map { item.kind == $0 } ?? true }
        hasMore = state.hasMore
        failedHosts = state.failedSources.map(\.host)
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

    func rename(_ item: MediaItem, name: String, description: String) async -> Bool {
        guard let data = session.dataSource(host: item.source.host, account: owner?.accountId) else { return false }
        do {
            _ = try await data.updateMedia(id: item.mediaId, name: name, description: description)
            await reload()
            return true
        } catch {
            return false
        }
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
