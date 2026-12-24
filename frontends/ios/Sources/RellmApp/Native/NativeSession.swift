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
    /// The accounts are the made-up ones of the App Store screenshot job (`DemoAccounts`): nothing is sent for them, and the Accounts
    /// panel says so.
    let isDemo: Bool

    /// A snapshot of the accounts: refreshed after anything that can change them (`reload()`).
    @Published private(set) var book = AccountBook() {
        didSet {
            DestinationTrust.shared.set(book.approvedRellmServers(main: endpoint.host))
            // The reader's own Mastodon instances and Bluesky PDS may sit on their network too (`PrivateAddressGuard`).
            DestinationTrust.shared.setNetworkHosts(book.approvedNetworkHosts)
        }
    }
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
    /// Accounts whose private media is on screen (or playing) although they aren't their server's active account: their own
    /// tokens are kept fresh too, by account ID. A count per account, since My Media and the player can both hold one.
    private var pinnedMediaAccounts: [String: Int] = [:]
    @Published private(set) var accountMediaTokens: [String: String] = [:]
    private var pendingFederation: FederationDefaults?
    /// The Accounts panel (the floating sheet over the page) is open.
    @Published var accountsOpen = false { didSet { if accountsOpen && !oldValue { noteNavigation() } } }
    /// Which of the popovers that drop from the top bar (Messages, Starred) is open, if one is.
    @Published var panel: TopPanelKind? { didSet { if panel != nil && panel != oldValue { noteNavigation() } } }
    /// The Events calendar's preview overlays (a tapped event and its neighbors), over the whole app; ones tapped through to a page wait, hidden.
    @Published var eventPreviews = PageOverlays<EventPreview>() { didSet { if eventPreviews.isShowing && !oldValue.isShowing { noteNavigation() } } }
    /// Counts the places the reader has gone (a tab, a page, a panel, a sheet): what waits to open something on its own -- a
    /// tapped notification -- gives way once it changes. Not published: nothing is drawn from it.
    private(set) var navigationMoves = 0
    func noteNavigation() { navigationMoves += 1 }
    /// A page for the selected tab to push (what a popover's "maximize" or a tap inside it asks for).
    @Published var pendingRoute: AppRoute? {
        didSet {
            pendingFromNotification = false
            if pendingRoute != nil { noteNavigation() }
        }
    }
    /// `pendingRoute` is a tapped notification's: a conversation goes straight over the page the reader is on, so back returns there.
    private(set) var pendingFromNotification = false
    func showTappedNotification(_ route: AppRoute?) {
        pendingRoute = route
        pendingFromNotification = route != nil
    }
    /// Told when accounts were signed in or out or switched on or off, and once the saved ones are loaded (push registration follows them).
    var onAccountsChanged: (() -> Void)?
    /// The policy prompt on screen: an account whose server's policies changed (`PolicyPrompt` shows it).
    @Published private(set) var policyUpdate: PolicyUpdate?
    /// Why the last "Accept and Continue" didn't go through, shown on the prompt; and whether one is being sent.
    @Published private(set) var policyError: String?
    @Published private(set) var isAcceptingPolicies = false
    private var policyCheck = 0
    /// What the composer sheet is open for, if it is.
    @Published var composer: ComposerRequest? { didSet { if composer != nil { noteNavigation() } } }
    /// Bumped when the reader creates or deletes something, so the feeds on screen load again.
    @Published private(set) var contentRevision = 0
    /// Posts the reader has starred (kept on this device; the server only counts stars).
    @Published private(set) var starred = StarredPosts()
    /// The reader's messages and tag approvals (the badge on the bar; the Messages page).
    let inbox: InboxModel
    /// The Starred page's data -- on this device and kept on connected Mastodon/Bluesky accounts. Held here, not by the page, so
    /// the server stars are counted (the star button's second badge) before the panel is ever opened, as the web app does.
    private(set) lazy var starredModel = StarredModel(session: self)
    /// The reader's own settings (the Accounts panel's Settings and Debug tabs): which feed Posts starts on, which networks' links
    /// embed, and the Debug switches.
    let preferences: UserPreferences
    /// What the app's own server looks like and features (set by `AppModel` whenever it changes): its custom tabs' posts are left out
    /// of its feed.
    @Published var mainBranding = ServerBranding.fallback
    /// What the other servers look like (the Accounts panel's chips).
    let serverBrandings = ServerBrandingStore()
    /// Mastodon instances' logos (Bluesky's butterfly is drawn in the app).
    let networkLogos = NetworkLogoStore()
    /// Buying through the App Store, and giving what was bought to its server.
    private(set) lazy var purchases = AppStorePurchases(session: self, defaults: defaults)
    /// Bumped when a purchase completes outside the Market page (a renewal, an Ask to Buy approval), so it loads again.
    @Published private(set) var marketRevision = 0
    /// A sign-in through the server's own web page that the in-app web view (the Debug-enabled "Sign in Via Webview") is showing: the
    /// Accounts panel has a web tab while this is set. Never set for the ordinary sign-in, which goes to the system browser.
    @Published var webSignIn: BrowserSignInRequest?
    /// What the last browser sign-in came to when it went wrong (shown in the Accounts panel).
    @Published var accountsNotice: String?
    /// Bumped when a browser (or web view) sign-in adds its account, so the Accounts panel closes its add-account form.
    @Published var browserSignIns = 0
    private let defaults: UserDefaults
    /// (Published: a page that shows something only to admins -- the Sessions page's Admin tab -- redraws when a lookup lands.)
    @Published private var viewers: [String: Viewer] = [:]
    /// Bumped by every `refreshAdminState`, so a lookup that finishes after the accounts changed again publishes nothing.
    private var adminRefreshGeneration = 0
    private static let starredKey = "rellm.starred.v1"

    init(endpoint: ServerEndpoint, store: any SecretStore = KeychainSecretStore(), defaults: UserDefaults = .standard, demo: Bool = false) {
        self.endpoint = endpoint
        self.isDemo = demo
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.starredKey), let saved = try? JSONDecoder().decode(StarredPosts.self, from: data) {
            starred = saved
        }
        inbox = InboxModel()
        preferences = UserPreferences(defaults: defaults)
        let rpc = RellmRPC()
        self.rpc = rpc
        #if targetEnvironment(macCatalyst)
            let device = "Mac"
        #else
            let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
        // The device *kind*, never its name (people name their phones after themselves).
        // (The browser sign-in's one-time key waits in its own Keychain item while the browser is away: never in the account book.)
        accounts = AccountService(
            store: store, browserPending: KeychainSecretStore(service: (Bundle.main.bundleIdentifier ?? "org.rellm.app") + ".browser-signin"),
            rpc: rpc, deviceName: "Rellm app on \(device)", demo: demo)
        loader = FeedLoader(accounts: accounts, rpc: rpc, mainHost: endpoint.host)
        inbox.attach(self)
        DestinationTrust.shared.set([endpoint.host])
    }

    func start() async {
        await accounts.load()
        book = await accounts.book
        storageProblem = await accounts.storageProblem
        isLoaded = true
        // (Demo accounts have no sessions: nothing below is asked of any server for them, and none of it is wanted in a screenshot.)
        guard !isDemo else { return }
        onAccountsChanged?()
        Task { [weak self] in await self?.checkPolicies() }
        Task { [weak self] in await self?.keepSessionsAlive() }
        inbox.startPolling()
        inbox.syncStreams()
        // Transactions that finished while the app was closed (or outside a purchase) are handed to their servers.
        purchases.start()
        // What the server recommended before the accounts finished loading is taken up now.
        if let pending = pendingFederation {
            pendingFederation = nil
            await importFederation(pending)
        }
        Task { [weak self] in await self?.refreshAdminState() }
        // Not awaited: an unreachable saved server must not hold the app on the splash screen.
        Task { [weak self] in await self?.refreshMediaAuthorization() }
        // The connected Mastodon/Bluesky accounts' stars are counted now, for the star button's second badge.
        Task { [weak self] in await self?.starredModel.loadServer() }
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
        // Pinned accounts' tokens refresh alongside the shared ones, so neither waits on the other's slowest server.
        async let pinned: Void = refreshPinnedMediaTokens(book: latest, epoch: epoch)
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
        await pinned
    }

    /// Keeps `accountMediaTokens` for the pinned accounts that are still signed in and enabled. Each token is published as it
    /// arrives (a slow or unreachable server holds up only itself), merged into what is published *now* so accounts pinned or
    /// released while the tokens were in flight aren't undone by an older snapshot.
    private func refreshPinnedMediaTokens(book: AccountBook, epoch: Int) async {
        let ids = pinnedMediaAccounts.keys.filter { id in book.rellm.contains { $0.id == id && $0.enabled && !$0.needsPassword } }
        let accounts = self.accounts
        // Tokens of accounts no longer pinned or signed in go at once.
        let kept = accountMediaTokens.filter { ids.contains($0.key) }
        if kept != accountMediaTokens { accountMediaTokens = kept }
        await withTaskGroup(of: (String, String)?.self) { group in
            for id in ids {
                group.addTask {
                    guard let token = try? await accounts.accessToken(for: id) else { return nil }
                    return (id, token)
                }
            }
            for await result in group {
                guard epoch == mediaEpoch, let (id, token) = result, pinnedMediaAccounts[id] != nil else { continue }
                // A refused refresh ends the account's session (it then needs its password): no token is published for it.
                guard await accounts.book.rellm.contains(where: { $0.id == id && $0.enabled && !$0.needsPassword }),
                    epoch == mediaEpoch, pinnedMediaAccounts[id] != nil
                else { continue }
                if accountMediaTokens[id] != token { accountMediaTokens[id] = token }
            }
        }
        // An account whose session ended while its token was being refreshed: its old token stops being sent.
        guard epoch == mediaEpoch else { return }
        let signedIn = Set(await accounts.book.rellm.filter { $0.enabled && !$0.needsPassword }.map(\.id))
        let stale = accountMediaTokens.filter { !signedIn.contains($0.key) }
        if !stale.isEmpty, epoch == mediaEpoch { accountMediaTokens = accountMediaTokens.filter { signedIn.contains($0.key) } }
    }

    /// Starts keeping `account`'s own media token fresh (My Media for it is open, or it is playing).
    func pinMediaAccount(_ id: String) {
        pinnedMediaAccounts[id, default: 0] += 1
        Task { [weak self] in await self?.refreshMediaAuthorization() }
    }

    func unpinMediaAccount(_ id: String) {
        guard let count = pinnedMediaAccounts[id] else { return }
        if count <= 1 {
            pinnedMediaAccounts[id] = nil
            if accountMediaTokens[id] != nil { accountMediaTokens[id] = nil }
        } else {
            pinnedMediaAccounts[id] = count - 1
        }
    }

    /// The media tokens to draw/play `account`'s private media with: the session's, with that server's token swapped for the
    /// account's own when it isn't the server's active account (the app keeps one shared token per server otherwise). Until
    /// that token has been minted the server's token is left out rather than a wrong account's sent.
    func mediaAuthorizer(for account: RellmAccount) -> MediaAuthorizer {
        let key = MediaAuthorizer.key(host: account.host)
        // The shared token is this account's only when it was minted for it: right after an account switch it can still be
        // the previous account's, or the UI's book can lag the one a refresh used.
        if book.activeRellmAccount(on: account.host)?.id == account.id, mediaTokenAccounts[key] == account.id { return mediaAuthorizer }
        var tokens = mediaAuthorizer.tokens
        tokens[key] = accountMediaTokens[account.id]
        return MediaAuthorizer(tokens: tokens.compactMapValues { $0 })
    }

    /// `mediaAuthorizer(for:)` for every pinned account, by account ID (what the player uses).
    var pinnedAccountAuthorizers: [String: MediaAuthorizer] {
        var result: [String: MediaAuthorizer] = [:]
        for id in pinnedMediaAccounts.keys {
            if let account = book.rellm.first(where: { $0.id == id }) { result[id] = mediaAuthorizer(for: account) }
        }
        return result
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
        guard !defaults.isEmpty, !isDemo else { return }
        guard isLoaded else {
            pendingFederation = defaults
            return
        }
        let main = endpoint.host
        await accounts.update { $0.apply(defaults, main: main) }
        await reload()
    }

    /// Counts `reload()` calls: of two that overlap, only the later one publishes, so an older snapshot of the account book that
    /// resumes last can't put a name, picture or session the book has since changed back.
    private var reloadTicket = 0

    func reload() async {
        reloadTicket += 1
        let ticket = reloadTicket
        let latest = await accounts.book
        guard ticket == reloadTicket else { return }
        let accountsChanged = latest.feedContext != book.feedContext
        // A new session under an account that is otherwise unchanged (signed in again): push registrations belong to the session that made
        // them, so they are made again, whatever else did or didn't change.
        let sessionsChanged = latest.rellm.map { [$0.id, $0.refreshToken] } != book.rellm.map { [$0.id, $0.refreshToken] }
        // Inside an animation, so what shows the book -- the Accounts panel's chips and rows (reordered with the arrows or by
        // dragging, added, removed, switched on and off) and the avatars on the Accounts button -- slides and fades instead of jumping.
        if latest != book { withAnimation(Motion.smooth) { book = latest } }
        let problem = await accounts.storageProblem
        if problem != storageProblem { storageProblem = problem }
        // An account signed in, out, switched on or off opens or closes its inbox stream.
        inbox.syncStreams()
        // Signing in/out or disabling an account changes whose private media can be shown.
        if accountsChanged {
            mediaEpoch += 1
            pruneMediaTokens(for: latest)  // a signed-out account's token stops being sent *now*
            Task { [weak self] in await self?.refreshMediaAuthorization() }
            // A connected Mastodon/Bluesky account switched on, off or signed out changes the server stars.
            Task { [weak self] in await self?.starredModel.loadServer() }
            Task { [weak self] in await self?.refreshAdminState() }
            onAccountsChanged?()
        } else if sessionsChanged {
            onAccountsChanged?()
        }
        if accountsChanged || sessionsChanged { Task { [weak self] in await self?.checkPolicies() } }
    }

    /// Asks each signed-in account's server whether it has policies to accept (at launch, when the app comes back and when the
    /// accounts change). A prompt already up stays while its account is still signed in and on.
    /// Renews sessions that have gone unused (`AccountService.keepSessionsAlive`), at launch and on returning to the app.
    func keepSessionsAlive() async {
        guard isLoaded, !isDemo else { return }
        await accounts.keepSessionsAlive()
        await reload()
    }

    func checkPolicies() async {
        guard isLoaded, !isDemo else { return }
        if let shown = policyUpdate,
           book.rellm.contains(where: { $0.id == shown.accountId && $0.enabled && !$0.needsPassword })
        { return }
        policyUpdate = nil
        policyError = nil
        policyCheck += 1
        let ticket = policyCheck
        let update = await accounts.pendingPolicyUpdate()
        guard ticket == policyCheck else { return }
        policyUpdate = update
    }

    /// "Accept and Continue". The prompt stays up until the server has the acceptance: a failure says so on it, and one because
    /// the policy changed again puts the new text up.
    func acceptPolicies(_ update: PolicyUpdate) async {
        guard !isAcceptingPolicies else { return }
        isAcceptingPolicies = true
        defer { isAcceptingPolicies = false }
        policyError = nil
        do {
            try await accounts.acceptPolicies(update)
            // Only the prompt this answer was given on: another account's may have taken its place.
            if policyUpdate == update { policyUpdate = nil }
        } catch {
            var fresh: PolicyUpdate?
            var nothingLeft = false
            if (error as? RPCError)?.message == "policy_changed" {
                do {
                    fresh = try await accounts.policyUpdate(accountId: update.accountId)
                    nothingLeft = fresh == nil  // the policy was removed
                } catch {}
            }
            // (The prompt may have gone meanwhile: the account was switched off or removed.)
            if policyUpdate == update {
                if let fresh {
                    policyUpdate = fresh
                } else if nothingLeft {
                    policyUpdate = nil
                } else {
                    policyError = "Couldn't save your answer. Check your connection and try again."
                }
            }
        }
        // (A session found to be over while asking takes the prompt down.)
        await reload()
        await checkPolicies()
    }

    /// "Turn Off Account": it stays signed in, and is asked again when switched back on.
    func declinePolicies(_ update: PolicyUpdate) async {
        // Not while an acceptance is on its way: the server may still record it.
        guard !isAcceptingPolicies else { return }
        policyUpdate = nil
        policyError = nil
        await accounts.setEnabled(false, accountId: update.accountId)
        await reload()
        await checkPolicies()
    }

    /// Where "Share" and "Open in browser" send a post: a Rellm post's own page, and a Mastodon or Bluesky post's page on *this app's
    /// Rellm site* (which links on to the network), not the network's own server.
    func webLink(for post: FeedPost) -> URL? {
        if let path = RellmWebLinks.postPath(source: post.source, id: post.sourceId), let url = endpoint.url(path: path) { return url }
        return post.permalink
    }

    /// The same for a profile: a Mastodon or Bluesky one on this app's Rellm site, a Rellm user's on `fallback` (their own server's page).
    func webLink(forProfile ref: ProfileRef?, fallback: URL?) -> URL? {
        if let ref, let path = RellmWebLinks.profilePath(ref), let url = endpoint.url(path: path) { return url }
        return fallback
    }

    /// What a feed of these Rellm servers (and any Mastodon/Bluesky source) leaves out right now.
    func postFilter(hosts: [String]) -> FeedPostFilter {
        preferences.feedFilter(hosts: hosts, mainHost: mainHost, mainBranding: mainBranding, brandings: serverBrandings)
    }

    /// Whether any enabled, signed-in Rellm account is an admin of its server (what the Debug tab appears for, as `hasAdminAccount`
    /// on the web). Looked up per account (remembered, so only a new account is asked); a lookup that fails keeps what was known.
    func refreshAdminState() async {
        adminRefreshGeneration += 1
        let generation = adminRefreshGeneration
        let eligible = book.rellm.filter { $0.enabled && !$0.needsPassword }
        // An account that signed out, was switched off or lost its session is forgotten, so signing in again (where the server may
        // have changed the account's role meanwhile) asks the server afresh instead of trusting the old answer.
        let eligibleIds = Set(eligible.map(\.id))
        viewers = viewers.filter { eligibleIds.contains($0.key) }
        var isAdmin = false
        for account in eligible {
            if let known = viewers[account.id] {
                isAdmin = isAdmin || known.isAdmin
            } else if let data = dataSource(host: account.host, account: account.id), let viewer = try? await data.viewer() {
                // A newer refresh has begun since (the accounts changed while this was asking): its answer is the one that counts.
                guard generation == adminRefreshGeneration else { return }
                viewers[account.id] = viewer
                isAdmin = isAdmin || viewer.isAdmin
            }
            guard generation == adminRefreshGeneration else { return }
        }
        preferences.setHasAdminAccount(isAdmin)
    }

    /// The server said this account is no longer an admin: forget what was learned and ask again, so the Admin tab goes (or moves to
    /// another admin account).
    func forgetAdminStatus(of account: RellmAccount) async {
        viewers[account.id] = nil
        await refreshAdminState()
    }

    /// Whether the account is an admin of its server, as `refreshAdminState` last learned (false until it has).
    func isAdmin(accountId: String) -> Bool { viewers[accountId]?.isAdmin == true }

    /// A purchase was completed or changed: the Market page and the Accounts panel's subscriptions load again.
    func marketChanged() {
        marketRevision += 1
    }

    var mainHost: String { endpoint.host }

    /// Whether any account is signed in *and in use*: what the Accounts button's label follows ("Accounts", else "Login"), as the
    /// web app's does -- accounts that are all switched off, or whose sessions ended, read as nobody being logged in.
    var isLoggedIn: Bool { !book.menuAccounts.isEmpty }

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

    /// The accounts My Media can show: every signed-in one (a server's non-active accounts get their own media token while
    /// they are shown, `pinMediaAccount`).
    var mediaAccounts: [RellmAccount] { rellmAccounts }

    /// `account`: act as that account only (My Media, its own storage and subscriptions); otherwise as the server's
    /// active one, or anonymously.
    func dataSource(host: String?, account: String? = nil, anonymous: Bool = false) -> RellmDataSource? {
        guard let endpoint = host.flatMap({ ServerEndpoint($0) }) ?? Optional(self.endpoint) else { return nil }
        var data = RellmDataSource(endpoint: endpoint, rpc: rpc, accounts: accounts, accountId: account)
        data.anonymous = anonymous
        return data
    }

    /// Whether the app may contact `host` on its own account (`DestinationPolicy`): a public name, or one of the servers the reader
    /// has approved -- the app's own and those they added or signed in to that are on, at that port; a server only the
    /// recommendations added doesn't count, however it is pinned.
    func mayContact(host: String) -> Bool { DestinationPolicy.allows(host, trusted: book.approvedRellmServers(main: endpoint.host)) }  // judges what `ServerEndpoint` makes of it

    /// Like `dataSource(host:)` for a host that came from someone else's data: nil unless it is a server address, never the main
    /// server in its place, and nil for a private or local address the reader hasn't configured themselves, so a profile can't
    /// make the app call a service on the reader's network.
    func strictDataSource(host: String) -> RellmDataSource? {
        guard let endpoint = ServerEndpoint(host), mayContact(host: endpoint.host) else { return nil }
        return RellmDataSource(endpoint: endpoint, rpc: rpc, accounts: accounts)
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

    /// Where a tapped notification leads: its conversation, as the account it was sent to (`NotificationTarget.account`), else
    /// Messages. Nil while an inbox that could still say whose it is hasn't loaded, unless `settled`.
    func route(forNotification link: String?, settled: Bool = false) -> AppRoute? {
        guard let link, let target = NotificationTarget(link: link) else { return .messages }
        let accounts = rellmAccounts
        let frontendHost = { (account: RellmAccount) in self.serverBrandings.branding(for: account.host)?.frontendHost }
        let account = target.account(among: accounts, host: \.host, userId: \.userId, frontendHost: frontendHost) { account in
            switch target.conversation {
            case .messages(let groupId): return inbox.snapshots[account.id]?.threads.contains { $0.id == groupId } == true
            case .subscription(let id, let admin): return inbox.thread(id, accountId: account.id, admin: admin) != nil
            }
        }
        guard let account else {
            let loading = accounts.contains { inbox.snapshots[$0.id] == nil && !inbox.failed.contains($0.id) }
            // (Or a server hasn't yet been asked what its public address is.)
            let unasked = accounts.contains { $0.host.lowercased() != target.host && !serverBrandings.hasAsked($0.host) }
            return (loading || unasked) && !settled ? nil : .messages
        }
        switch target.conversation {
        case .messages(let groupId): return .messageThread(accountId: account.id, threadId: groupId)
        case .subscription(let id, let admin): return .fulfillmentThread(accountId: account.id, threadId: id, admin: admin)
        }
    }

    /// Tells the feeds on screen to load again.
    func contentChanged() { contentRevision += 1 }

    /// Reads a Mastodon / Bluesky post by its ID (what the Starred list does for a post starred on this device).
    var federatedPosts: FederatedPostLoader { FederatedPostLoader(accounts: accounts) }

    func isStarred(host: String, postId: String) -> Bool { starred.isStarred(host: host, postId: postId) }

    func isStarred(source: FeedSource, postId: String, address: String? = nil) -> Bool {
        starred.isStarred(source: source, postId: postId, address: address)
    }

    private func saveStarred(_ next: StarredPosts) {
        starred = next
        if let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: Self.starredKey) }
    }

    /// Stars or unstars a Rellm post: remembered on this device at once, and counted on its server (best effort -- starring
    /// needs no account, and a failure to count doesn't undo the reader's own star).
    func toggleStar(host: String, postId: String) async -> Int? {
        var next = starred
        let nowStarred = next.toggle(host: host, postId: postId)
        saveStarred(next)
        guard let source = dataSource(host: host) else { return nil }
        return try? await source.setStarred(postId: postId, starred: nowStarred)
    }

    /// Stars (or, with `false`, unstars) a Mastodon or Bluesky post *on this device* -- a bookmark that needs no account and
    /// leaves the network's own count alone (`StarredModel.toggleFederatedStar` also favourites/likes it through a connected
    /// account).
    func setDeviceStar(_ starring: Bool, source: FeedSource, postId: String, address: String? = nil) {
        var next = starred
        guard next.set(starring, source: source, postId: postId, address: address) else { return }
        saveStarred(next)
    }
}
