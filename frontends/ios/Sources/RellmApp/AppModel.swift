import Foundation
import SwiftUI
import UIKit
import os

/// One entry of the native tab bar.
struct AppTabItem: Identifiable {
    let id: String
    let title: String
    /// What the tab shows: `nil` for Home, else the server's page / pinned post / profile.
    let target: NavigationTab.Target?
    /// The tab's path on the web (`/events`, `/` for Home): where "Open in browser" goes for a page the app doesn't have.
    let path: String
    /// Fallback icon (an SF Symbol) when there's no custom image.
    let systemImage: String
    /// A custom icon: the server's logo (Home), an emoji, or an uploaded image.
    let image: UIImage?
    /// The same for dark mode, where the server has a separate (dark) logo.
    let darkImage: UIImage?

    /// The in-app browser's place after the server's tabs: not in their scrolling strip (it has a button of its own), but a page
    /// like theirs for swiping and scrubbing. (No server tab has this ID.)
    static let browserID = "rellm.in-app-browser"
    static var browser: AppTabItem {
        AppTabItem(id: browserID, title: "Browser", target: nil, path: "", systemImage: "globe", image: nil, darkImage: nil)
    }

    /// The Messages and Starred screens' places, after the browser: pages like the browser's, there only while being shown.
    static func screenID(_ screen: AppScreen) -> String { "rellm.\(screen.rawValue)" }
    static func screen(_ screen: AppScreen) -> AppTabItem {
        switch screen {
        case .messages:
            AppTabItem(id: screenID(screen), title: "Messages", target: nil, path: "/messages", systemImage: "envelope", image: nil, darkImage: nil)
        case .starred:
            AppTabItem(id: screenID(screen), title: "Starred", target: nil, path: "/", systemImage: "star", image: nil, darkImage: nil)
        }
    }

    /// The screen whose page has this ID (nil: a server tab's, or the browser's).
    static func screen(id: String) -> AppScreen? { AppScreen.allCases.first { screenID($0) == id } }
}

/// App-wide state: which server this is, and what that server says it looks like.
///
/// Branding is loaded in three layers so the app never waits on the network to look right:
/// 1. the brand bundled at build time (name, logo, default server) -- always there;
/// 2. what the server said last time (`BrandingCache`) -- there from the second launch on;
/// 3. what the server says right now (`GetServerConfiguration`), fetched at every launch and whenever the app
///    returns to the foreground after a while -- applied live, no rebuild or App Store update involved.
@MainActor
final class AppModel: ObservableObject {
    enum Phase { case splash, ready }

    /// How long the branded splash is shown at minimum, so it never just flashes.
    private static let minimumSplash: Duration = .milliseconds(900)
    /// How long a *first-ever* launch waits for the server before showing the app with default branding.
    private static let firstLaunchPatience: Duration = .seconds(4)
    /// Foregrounding the app refreshes the branding if it is older than this.
    private static let staleAfter: TimeInterval = 15 * 60

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "rellm", category: "branding")

    let configuration: AppConfiguration
    let endpoint: ServerEndpoint

    @Published private(set) var phase: Phase = .splash
    @Published private(set) var branding: ServerBranding {
        didSet { session.mainBranding = branding }
    }
    /// The server's square logos (`[false]` light, `[true]` dark), when loaded.
    @Published private(set) var logos: [Bool: UIImage] = [:]
    @Published private(set) var tabItems: [AppTabItem] = []
    /// Tabs for pages the server's navigation has none for (a link to `/audio` on a site with no Audio tab), kept for the session:
    /// at most `TabLink.maxDynamicTabs`, dropped once the server has a tab of its own for the page.
    @Published private(set) var dynamicTabs: [NavigationTab] = []
    /// The tab a link asked to show (`RootView` selects it and clears this).
    @Published var requestedTab: String?
    /// Bumped for a tab when a link to its page asks for it: the tab drops the pages pushed over its first one (`TabPage`), so the link shows the page itself.
    @Published var tabResets: [String: Int] = [:]
    /// The accounts and what the pages read through (see `NativeSession`).
    let session: NativeSession
    /// The in-app browser's tabs and web views (used only while "In-App Browser" is on).
    let browser: BrowserModel

    private let client: RellmServerClient
    private let cache: BrandingCache
    private let hadCachedBranding: Bool
    private var started = false
    private var isRefreshing = false
    private var firstAttemptFinished = false
    private var lastSuccessfulRefresh: Date?
    private var logoIds: [Bool: String] = [:]
    /// Uploaded tab icons by media ID.
    private var uploadedIcons: [String: UIImage] = [:]

    init(
        configuration: AppConfiguration = AppConfiguration(),
        client: RellmServerClient = RellmServerClient(),
        cache: BrandingCache? = nil
    ) {
        var endpoint = configuration.endpoint
        // (Made-up accounts replace the Keychain for the whole run -- the screenshot job's `-RellmScreenshotDemo`, or the Debug tab's
        // "Demo Accounts" -- `ScreenshotMode`, `DemoAccounts`.)
        var demo = ScreenshotMode.demoAccounts || UserPreferences.demoAccountsRequested()
        var store: any SecretStore = demo ? DemoAccounts.store(mainHost: endpoint.host) : KeychainSecretStore()
        var defaults = UserDefaults.standard
        var cache = cache
        var link: URL?
        #if DEBUG
            // The UI tests' made-up world replaces the server, the accounts, the settings and the branding cache.
            if let world = CannedMode.start() {
                (endpoint, store, defaults, demo) = (world.endpoint, world.store, world.defaults, false)
                cache = BrandingCache(directory: world.cacheDirectory)
                link = world.route
            }
        #endif
        self.configuration = configuration
        self.endpoint = endpoint
        self.client = client
        self.browser = BrowserModel(defaults: defaults)
        self.session = NativeSession(endpoint: endpoint, store: store, defaults: defaults, demo: demo)
        let brandingCache =
            cache
            ?? BrandingCache(
                directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("Rellm", isDirectory: true))
        self.cache = brandingCache

        let cached = brandingCache.load(for: endpoint)
        self.hadCachedBranding = cached != nil
        self.branding = cached ?? .fallback
        session.mainBranding = branding
        applyCachedImages()
        rebuildTabItems()
        pendingURL = link
    }

    // MARK: Derived

    /// The server's name, or the white-label app name before it has ever answered.
    var displayName: String { branding.displayName(fallback: configuration.appName) }

    /// The server's short name, which the splash screen shows (its full name, then the app name, if it has none).
    var shortName: String { branding.shortDisplayName(fallback: configuration.appName) }

    func palette(dark: Bool) -> BrandPalette { BrandPalette(branding: branding, dark: dark) }

    func logo(dark: Bool) -> UIImage? { logos[dark] ?? logos[!dark] }

    // MARK: Launch

    /// Runs the splash: paints right away from cache/bundle, refreshes from the server, then reveals the app.
    func start() async {
        guard !started else { return }
        started = true

        let minimum = Task { try? await Task.sleep(for: Self.minimumSplash) }
        Task { await self.refresh() }
        // The accounts come out of the Keychain before the pages that read them appear.
        await session.start()

        if !hadCachedBranding {
            // First launch on this device: give the server a moment, so even the first screen is branded.
            let deadline = ContinuousClock.now + Self.firstLaunchPatience
            while !firstAttemptFinished && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        await minimum.value
        withAnimation(.easeOut(duration: 0.4)) { phase = .ready }
        // A link that launched the app waited for the accounts (which servers the reader has) and the first screen.
        if let url = pendingURL {
            pendingURL = nil
            open(url)
        }
    }

    // MARK: Links

    /// A link the system handed to the app (a universal link: `https://<server>/post/<id>`, `/event/<id>`, `/messages`).
    private var pendingURL: URL?

    /// Opens a link the system handed to the app: in the app when it is a post, event, mention or the Messages page of one
    /// of the reader's servers, else in the browser. A link that arrives while the app is still starting waits for it.
    func open(_ url: URL) {
        guard phase == .ready else {
            pendingURL = url
            return
        }
        // The answer of a sign-in through the server's own web page (`/auth/app/<payload>` on this app's own host).
        if let payload = BrowserSignInLink.payload(of: url, host: session.mainHost) {
            closeOverlays()
            Task { await session.completeBrowserSignIn(payload: payload) }
            return
        }
        if let route = session.route(for: url) {
            // Everything laid over the pages goes, so the destination isn't pushed underneath the Accounts card or a calendar preview.
            closeOverlays()
            session.pendingRoute = route
            return
        }
        // One of the server's top-level pages (`/events`, `/audio`, the home page): its tab, a dynamic one when the server has none.
        if showTab(for: url) { return }
        if openInBrowser(url) { return }
        // (Not the app's own scheme, and an https address the app can't open itself goes where the system would have sent it.)
        guard url.scheme == "https" || url.scheme == "http" else { return }
        UIApplication.shared.open(url)
    }

    /// Opens a web link in the in-app browser, when it is on; `false` leaves it to the system.
    func openInBrowser(_ url: URL) -> Bool {
        guard session.preferences.inAppBrowser, BrowserAddress.isWeb(url.absoluteString) else { return false }
        // (Managing App Store subscriptions is the system's.)
        guard url.host != "apps.apple.com" else { return false }
        // Under a sheet or cover the browser would open out of sight.
        let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        guard root?.presentedViewController == nil else { return false }
        closeOverlays()
        browser.open(url)
        requestedTab = AppTabItem.browserID
        return true
    }

    /// Everything laid over the pages goes (the Accounts card, a popover, a calendar preview). A preview waiting under a page stays.
    func closeOverlays() {
        withAnimation(Motion.panel) {
            session.panel = nil
            session.accountsOpen = false
            session.eventPreviews.removeShown()
        }
    }

    /// The tab a link to one of the server's pages leads to (`TabLink`), if it is one.
    func tabLink(for url: URL) -> TabLink.Resolution? {
        // Only the app's own server: `branding.tabs` are its navigation, so another server's /events or /audio is not one of these tabs.
        TabLink.resolve(url: url, knownHosts: [session.mainHost], tabs: branding.tabs)
    }

    /// Shows the tab a link to one of the server's pages leads to: selects the server's own tab, or adds (and selects) a dynamic one
    /// named after the address. `false` when the link isn't one of them.
    @discardableResult
    func showTab(for url: URL) -> Bool {
        guard let resolution = tabLink(for: url) else { return false }
        closeOverlays()
        let id: String
        switch resolution {
        case .home:
            id = "home"
        case .existing(let tab):
            id = tab.id
        case .dynamic(let tab):
            dynamicTabs = TabLink.adding(tab, to: dynamicTabs)
            rebuildTabItems()
            id = tab.id
        }
        tabResets[id, default: 0] += 1
        requestedTab = id
        return true
    }

    /// Called when the app comes to the foreground.
    func refreshIfStale() async {
        guard phase == .ready else { return }
        if let last = lastSuccessfulRefresh, Date().timeIntervalSince(last) < Self.staleAfter { return }
        await refresh()
    }

    /// Fetches the branding now (after an admin changed the server's settings in the app).
    func refreshNow() async { await refresh() }

    private func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            firstAttemptFinished = true
        }
        do {
            // The app's own server is approved (`DestinationTrust` always holds it); a backend it names is approved for the reader's
            // network only as any approved server's is (`RellmServerClient.mayUsePrivateAddresses`).
            let fresh = try await client.fetchBranding(for: endpoint)
            lastSuccessfulRefresh = Date()
            cache.save(fresh, for: endpoint)
            if fresh != branding {
                branding = fresh
                rebuildTabItems()
            }
            await session.importFederation(fresh.federation)
            await refreshImages()
        } catch {
            // Offline or the server is having a moment: keep what we have (cache or defaults) and try again
            // the next time the app is foregrounded. Only the error's kind is logged: `String(describing:)` of a
            // `URLError` carries the failing URL.
            let nsError = error as NSError
            Self.log.error("branding refresh failed: \(nsError.domain, privacy: .public) \(nsError.code)")
            // The recommendations from the last successful launch are taken up all the same (each server is imported once).
            await session.importFederation(branding.federation)
        }
    }

    // MARK: Images

    private func applyCachedImages() {
        for dark in [false, true] {
            guard let id = branding.squareLogoMediaId(dark: dark) else { continue }
            if let data = cache.loadImageData(key: "logo-\(id)"), let image = UIImage(data: data) {
                logos[dark] = image
                logoIds[dark] = id
            }
        }
        for tab in branding.tabs.effectiveTabs {
            if let id = tab.iconMediaId, let data = cache.loadImageData(key: "icon-\(id)"), let image = UIImage(data: data) {
                uploadedIcons[id] = TabIconRenderer.squared(image)
            }
        }
    }

    private func refreshImages() async {
        var changed = false
        for dark in [false, true] {
            guard let id = branding.squareLogoMediaId(dark: dark) else {
                if logos.removeValue(forKey: dark) != nil { changed = true }
                logoIds[dark] = nil
                continue
            }
            if logoIds[dark] == id, logos[dark] != nil { continue }
            // `large` is a raster conversion even of an SVG upload; a bare ID may be an original UIImage can't draw.
            if let image = await loadImage(key: "logo-\(id)", mediaId: id, size: "large") {
                logos[dark] = image
                logoIds[dark] = id
                changed = true
            }
        }
        for tab in branding.tabs.effectiveTabs where tab.emoji == nil {
            guard let id = tab.iconMediaId, uploadedIcons[id] == nil else { continue }
            if let image = await loadImage(key: "icon-\(id)", mediaId: id, size: "small") {
                uploadedIcons[id] = TabIconRenderer.squared(image)
                changed = true
            }
        }
        if changed { rebuildTabItems() }
    }

    /// Cache first, then the network (saving what it returns). `nil` when the image can't be had or drawn.
    private func loadImage(key: String, mediaId: String, size: String) async -> UIImage? {
        if let data = cache.loadImageData(key: key), let image = UIImage(data: data) { return image }
        guard let url = endpoint.mediaURL(id: mediaId, size: size),
            let data = await client.fetchImage(url), let image = UIImage(data: data)
        else { return nil }
        cache.saveImageData(data, key: key)
        return image
    }

    // MARK: Tabs

    private func rebuildTabItems() {
        var items = [
            AppTabItem(
                id: "home", title: "Home", target: nil, path: "/", systemImage: "house",
                image: logo(dark: false).map(TabIconRenderer.logo),
                darkImage: logo(dark: true).map(TabIconRenderer.logo))
        ]
        var seen: Set<String> = ["home"]
        // The ones a link asked for, after the server's own (which take over once the server has a tab for the page).
        dynamicTabs = TabLink.stillNeeded(dynamicTabs, tabs: branding.tabs)
        for tab in branding.tabs.effectiveTabs + dynamicTabs where seen.insert(tab.id).inserted {
            let image: UIImage?
            var symbol = tab.systemImage
            if let infoSymbol = tab.emojiSymbol {
                // A bare "i" (an About tab's) is the Apple "i in a circle" symbol, not a letter.
                symbol = infoSymbol
                image = nil
            } else if let emoji = tab.emoji, !emoji.isEmpty {
                image = TabIconRenderer.emoji(emoji)
            } else {
                image = tab.iconMediaId.flatMap { uploadedIcons[$0] }
            }
            items.append(
                AppTabItem(
                    id: tab.id, title: tab.resolvedTitle, target: tab.target, path: tab.webPath, systemImage: symbol, image: image,
                    darkImage: nil))
        }
        tabItems = items
    }
}
