import SwiftUI
import UIKit

/// The signed-in side of the app: the account book (Rellm, Mastodon and Bluesky accounts, in the Keychain), and the
/// services the pages read through. One per app, shared by every page.
@MainActor
final class NativeSession: ObservableObject {
    let endpoint: ServerEndpoint
    let accounts: AccountService
    let rpc: RellmRPC
    let loader: FeedLoader

    /// A snapshot of the accounts: refreshed after anything that can change them (`reload()`).
    @Published private(set) var book = AccountBook()
    @Published private(set) var isLoaded = false
    /// Secure storage couldn't be read or written, so what is signed in may not survive a relaunch.
    @Published private(set) var storageProblem = false
    /// Tokens for private media, kept fresh while the app is in use (`refreshMediaAuthorization`).
    @Published private(set) var mediaAuthorizer = MediaAuthorizer()
    private var mediaTask: Task<Void, Never>?
    /// Bumped whenever the account list changes, so a refresh that started before the change can't publish its (now
    /// possibly signed-out account's) tokens afterwards.
    private var mediaEpoch = 0
    /// Which account each published token (by server key) was minted for.
    private var mediaTokenAccounts: [String: String] = [:]
    private var pendingFederation: FederationDefaults?
    /// The Accounts panel (the floating sheet over the page) is open.
    @Published var accountsOpen = false
    /// What the composer sheet is open for, if it is.
    @Published var composer: ComposerRequest?
    /// Bumped when the reader creates or deletes something, so the feeds on screen load again.
    @Published private(set) var contentRevision = 0
    /// Posts the reader has starred (kept on this device; the server only counts stars).
    @Published private(set) var starred = StarredPosts()
    /// The reader's messages and tag approvals (the badge on the bar; the Messages page).
    let inbox: InboxModel
    /// Buying through the App Store, and giving what was bought to its server.
    private(set) lazy var purchases = AppStorePurchases(session: self, defaults: defaults)
    /// Bumped when a purchase completes outside the Market page (a renewal, an Ask to Buy approval), so it loads again.
    @Published private(set) var marketRevision = 0
    private let defaults: UserDefaults
    private var viewers: [String: Viewer] = [:]
    private static let starredKey = "rellm.starred.v1"

    init(endpoint: ServerEndpoint, store: any SecretStore = KeychainSecretStore(), defaults: UserDefaults = .standard) {
        self.endpoint = endpoint
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.starredKey), let saved = try? JSONDecoder().decode(StarredPosts.self, from: data) {
            starred = saved
        }
        inbox = InboxModel()
        let rpc = RellmRPC()
        self.rpc = rpc
        #if targetEnvironment(macCatalyst)
            let device = "Mac"
        #else
            let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
        // The device *kind*, never its name (people name their phones after themselves).
        accounts = AccountService(store: store, rpc: rpc, deviceName: "Rellm app on \(device)")
        loader = FeedLoader(accounts: accounts, rpc: rpc, mainHost: endpoint.host)
        inbox.attach(self)
    }

    func start() async {
        await accounts.load()
        book = await accounts.book
        storageProblem = await accounts.storageProblem
        isLoaded = true
        inbox.startPolling()
        // Transactions that finished while the app was closed (or outside a purchase) are handed to their servers.
        purchases.start()
        // What the server recommended before the accounts finished loading is taken up now.
        if let pending = pendingFederation {
            pendingFederation = nil
            await importFederation(pending)
        }
        // Not awaited: an unreachable saved server must not hold the app on the splash screen.
        Task { [weak self] in await self?.refreshMediaAuthorization() }
        // Access tokens last 15 minutes and `accessToken(for:)` returns the saved one until its last minute, then mints a new one:
        // checking twice a minute can't step over that window (and a check that mints nothing makes no request).
        mediaTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await self?.refreshMediaAuthorization()
            }
        }
    }

    /// Reads (minting if needed) the access token of each server's active account, for `MediaAuthorizer`. Servers are asked
    /// at the same time and each token is published as it arrives, so a slow or unreachable server holds up only itself.
    func refreshMediaAuthorization() async {
        let epoch = mediaEpoch
        let latest = await accounts.book
        guard epoch == mediaEpoch else { return }
        pruneMediaTokens(for: latest)
        var wanted: [(key: String, accountId: String)] = []
        var seen = Set<String>()
        for host in latest.rellm.map(\.host) {
            let key = MediaAuthorizer.key(host: host)
            if seen.insert(key).inserted, let active = latest.activeRellmAccount(on: host) { wanted.append((key, active.id)) }
        }
        let accounts = self.accounts
        await withTaskGroup(of: (String, String, String)?.self) { group in
            for item in wanted {
                group.addTask {
                    guard let token = try? await accounts.accessToken(for: item.accountId) else { return nil }
                    return (item.key, item.accountId, token)
                }
            }
            for await result in group {
                // The accounts changed while this was in flight: what that change started is what counts.
                guard let (key, accountId, token) = result, epoch == mediaEpoch else { continue }
                var tokens = mediaAuthorizer.tokens
                tokens[key] = token
                mediaTokenAccounts[key] = accountId
                if tokens != mediaAuthorizer.tokens { mediaAuthorizer = MediaAuthorizer(tokens: tokens) }
            }
        }
    }

    /// Stops sending a token the moment the account it belongs to is no longer a server's active one (signed out, disabled,
    /// swapped for another on the same server). Tokens of untouched servers stay.
    private func pruneMediaTokens(for book: AccountBook) {
        var active: [String: String] = [:]
        for account in book.rellm {
            let key = MediaAuthorizer.key(host: account.host)
            if active[key] == nil, let current = book.activeRellmAccount(on: account.host) { active[key] = current.id }
        }
        let kept = mediaAuthorizer.tokens.filter { active[$0.key] != nil && mediaTokenAccounts[$0.key] == active[$0.key] }
        mediaTokenAccounts = mediaTokenAccounts.filter { kept[$0.key] != nil }
        if kept.count != mediaAuthorizer.tokens.count { mediaAuthorizer = MediaAuthorizer(tokens: kept) }
    }

    /// Takes up the servers the main server recommends (federated Rellm servers, Mastodon instances, a Bluesky AppView),
    /// once each: one the reader removes later isn't added back, a newly recommended one still arrives.
    func importFederation(_ defaults: FederationDefaults) async {
        guard !defaults.isEmpty else { return }
        guard isLoaded else {
            pendingFederation = defaults
            return
        }
        let main = endpoint.host
        await accounts.update { $0.apply(defaults, main: main) }
        await reload()
    }

    func reload() async {
        let latest = await accounts.book
        let accountsChanged = latest.feedContext != book.feedContext
        if latest != book { book = latest }
        let problem = await accounts.storageProblem
        if problem != storageProblem { storageProblem = problem }
        // Signing in/out or disabling an account changes whose private media can be shown.
        if accountsChanged {
            mediaEpoch += 1
            pruneMediaTokens(for: latest)  // a signed-out account's token stops being sent *now*
            Task { [weak self] in await self?.refreshMediaAuthorization() }
        }
    }

    /// A purchase was completed or changed: the Market page and the Accounts panel's subscriptions load again.
    func marketChanged() {
        marketRevision += 1
    }

    var mainHost: String { endpoint.host }

    /// Someone is signed in to a Rellm server.
    var isSignedIn: Bool { book.rellm.contains { $0.enabled && !$0.needsPassword } }

    /// Every Rellm server the app reads from, the app's own first.
    var rellmServers: [String] { book.rellmServers(main: endpoint.host) }

    /// The Rellm servers whose content shows: the app's own, and the others the reader hasn't switched off.
    var activeRellmServers: [String] {
        rellmServers.filter { $0 == endpoint.host || !book.isPaused(FeedSource(kind: .rellm, host: $0)) }
    }

    /// The signed-in, enabled Rellm accounts (each can be used to act on its server).
    var rellmAccounts: [RellmAccount] { book.rellm.filter { $0.enabled && !$0.needsPassword } }

    /// The accounts My Media can show: one per server -- the one whose token draws that server's private media (the app
    /// keeps one media token per server).
    var mediaAccounts: [RellmAccount] {
        rellmAccounts.filter { book.activeRellmAccount(on: $0.host)?.id == $0.id }
    }

    /// `account`: act as that account only (My Media, its own storage and subscriptions); otherwise as the server's
    /// active one, or anonymously.
    func dataSource(host: String?, account: String? = nil) -> RellmDataSource? {
        guard let endpoint = host.flatMap({ ServerEndpoint($0) }) ?? Optional(self.endpoint) else { return nil }
        return RellmDataSource(endpoint: endpoint, rpc: rpc, accounts: accounts, accountId: account)
    }

    // MARK: Acting as the reader

    /// Who the signed-in account on `host` is, as the server sees it (what decides which edit buttons show). Remembered per
    /// account; `refresh` asks again (after an edit that could change it).
    func viewer(host: String, refresh: Bool = false) async -> Viewer? {
        guard let account = book.activeRellmAccount(on: host) else { return nil }
        if !refresh, let known = viewers[account.id] { return known }
        guard let data = dataSource(host: host, account: account.id), let viewer = try? await data.viewer() else { return viewers[account.id] }
        viewers[account.id] = viewer
        return viewer
    }

    /// Every Rellm server's host, for telling which links the app can open itself.
    var knownHosts: Set<String> { Set(rellmServers) }

    func route(for url: URL) -> AppRoute? { AppRoute(url: url, knownHosts: knownHosts) }

    /// Tells the feeds on screen to load again.
    func contentChanged() { contentRevision += 1 }

    func isStarred(host: String, postId: String) -> Bool { starred.isStarred(host: host, postId: postId) }

    /// Stars or unstars a Rellm post: remembered on this device at once, and counted on its server (best effort -- starring
    /// needs no account, and a failure to count doesn't undo the reader's own star).
    func toggleStar(host: String, postId: String) async -> Int? {
        var next = starred
        let nowStarred = next.toggle(host: host, postId: postId)
        starred = next
        if let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: Self.starredKey) }
        guard let source = dataSource(host: host) else { return nil }
        return try? await source.setStarred(postId: postId, starred: nowStarred)
    }
}
