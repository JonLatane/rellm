import SwiftUI

/// What the open iPhone Duo (both halves of the screen, not split between two apps) uses for its navigation tabs.
enum DuoOpenLayout: String, CaseIterable, Identifiable {
    /// The bottom bar held upright, the side strip in landscape (how the Duo has always been).
    case bottomAndStrip
    /// The sidebar of an iPad or a Mac window, held either way.
    case sidebar
    var id: String { rawValue }
    var title: String {
        switch self {
        case .bottomAndStrip: return "Bottom Nav Portrait, Control Strip Landscape"
        case .sidebar: return "Sidebar Navigation"
        }
    }
}

/// How the tabs look in the iPhone Duo's control strip.
enum ControlStripStyle: String, CaseIterable, Identifiable {
    /// Each tab's title under its icon, in a column almost as wide as the strip.
    case textAndIcon
    /// Just the icons, in a column as wide as the back button and lined up with it, as other apps do on the Duo.
    case iconOnly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .textAndIcon: return "Text and Icon"
        case .iconOnly: return "Icon Only"
        }
    }
}

/// The reader's own settings, the Accounts panel's Settings and Debug tabs (the web app's `Shared.UserPreferences` and `DebugTab`).
///
/// Settings are kept on the device. The Debug switches are for this run of the app only and start off, as on the web.
@MainActor
final class UserPreferences: ObservableObject {
    private let defaults: UserDefaults
    private static let sortKey = "rellm.prefs.postsSort.v1"
    private static let calendarKey = "rellm.prefs.prefersCalendar.v1"
    private static let embedsKey = "rellm.prefs.disabledEmbeds.v1"
    private static let pushKey = "rellm.prefs.pushNotifications.v1"
    private static let groupEventsKey = "rellm.prefs.groupCrowdedEvents.v1"
    // (Earlier builds kept "detect Live Activities" under `...detectLiveActivities.v1` and `...liveActivityMode.v1`; that reading never
    // worked, so neither is read.)
    private static let detectLiveActivitiesKey = "rellm.prefs.detectLiveActivities.v2"
    private static let liveActivityGuidesKey = "rellm.prefs.liveActivityGuides.v1"
    private static let duoLayoutKey = "rellm.prefs.duoOpenLayout.v1"
    private static let controlStripKey = "rellm.prefs.controlStripStyle.v1"
    private static let scrubTabsKey = "rellm.prefs.scrubTabs.v1"
    private static let webSignInKey = "rellm.prefs.signInViaWebView.v1"
    private static let duoStripKey = "rellm.duo.stripWidth.v1"
    private static let demoAccountsKey = "rellm.prefs.demoAccounts.v1"
    private static let inAppBrowserKey = "rellm.prefs.inAppBrowser.v1"
    private static let closedHistoryKey = "rellm.prefs.closedTabHistory.v1"

    /// "In-App Browser" (starts off): a browser page after the last navigation tab, where web links open.
    @Published private(set) var inAppBrowser: Bool
    /// "In-App Browser History of Closed Tabs" (starts off): a closed tab's pages stay in the browser's History. Open tabs' history
    /// is kept either way.
    @Published private(set) var keepsClosedTabHistory: Bool
    /// "Default Posts Feed": the reader's own choice of the feed Posts starts on; nil (never chosen) follows the main server's
    /// `PostSettings.default_sort`.
    @Published private(set) var postsSort: FeedMode?
    /// Whether the Events page and Home's strip open as the calendar (the web app's `prefersCalendar`, which starts true): set
    /// whenever the reader switches into or out of the calendar on one of them.
    @Published private(set) var prefersCalendar: Bool
    /// Networks whose post links the reader doesn't want embedded ("Embed ... Links" switched off).
    @Published private(set) var disabledEmbeds: Set<EmbedNetwork>
    /// "Push Notifications": whether this device is registered with the servers of the accounts that are switched on (starts true; the
    /// system still asks permission the first time).
    @Published private(set) var pushEnabled: Bool

    /// "Group Crowded Events" (the stack button beside the Events filter): in the calendar's week and day, many events at about the same time are one block that opens into a
    /// row of their cards, and a crowded all-day strip shows its first few with a "+N" that opens the rest (starts true). Off, every
    /// event is its own block, side by side however many there are.
    @Published private(set) var groupsCrowdedEvents: Bool

    /// Debug "Detect Live Activities", iPhone Duo only (starts true): size the side strip's navigation column from the status area the
    /// system reports (the status bar's frame and the iOS 27.1 occlusion regions, `StatusAreaProbe`), so it leaves room for Live Activities
    /// only while they are showing (checked on a Duo). Off: it always leaves room for two. Kept on the device like the other settings, and
    /// not reset when the admin goes.
    @Published private(set) var detectsLiveActivities: Bool
    /// Debug "Live Activity Guides" (starts false; the old "Check" mode): draw guide lines across the page (`StatusGuides`) showing what the
    /// system reports and what detection would do with it, for checking on a Duo with a Live Activity showing. Independent of the
    /// detection switch; drawn only while an admin account is signed in. Kept on the device.
    @Published private(set) var showsLiveActivityGuides: Bool

    /// Debug "Drag Between Tabs" (starts true): pressing, holding and sliding along the bottom bar or the Duo's control strip scrubs
    /// between tabs (`TabScrub`). It can't be tried without a device, so it ships on, with this switch to turn it off if it
    /// misbehaves. Kept on the device like `detectsLiveActivities`, and not reset when the admin goes.
    @Published private(set) var scrubsTabs: Bool

    /// Debug "Demo Accounts" (starts false): the next launch uses the made-up accounts of `DemoAccounts` in place of the Keychain's
    /// (`AppModel` reads it through `demoAccountsRequested` before anything else, since the account book is chosen once per launch --
    /// so a change applies when the app is next started). Kept on the device.
    @Published private(set) var demoAccounts: Bool
    /// What `demoAccounts` was when this launch began: the launch *is* a demo (set from Debug, not by the screenshot job) while it is true,
    /// so the Debug tab stays for turning it off even though the made-up accounts are nobody's admin.
    let demoAtLaunch: Bool

    /// Debug "Sign in Via Webview" (starts false, kept on the device): the add-account form also offers to show the server's own
    /// sign-in page inside the app (a web tab in the Accounts panel) instead of only sending the reader to their browser. Entering a
    /// password in a web view is a bad idea in any app, so it is off until an admin asks for it, and says so where it is switched on.
    @Published private(set) var signsInViaWebView: Bool

    /// iPhone Duo, "Open Non-Split Navigation Tabs": the open display's navigation when one app has all of it (split between two apps it
    /// always gets the strip). Takes effect at once.
    @Published private(set) var duoOpenLayout: DuoOpenLayout
    /// iPhone Duo, "Control Strip Navigation Style" (starts as icons only). Takes effect at once.
    @Published private(set) var controlStripStyle: ControlStripStyle
    /// How wide the Duo's side strip is, as last seen (an inset of at least `NavBarMetrics.sideStripMinInset`): nil until the app has
    /// run on a Duo with the strip showing. It is how the app knows it is on a Duo when it has no strip of its own to see -- the half of a
    /// split screen away from the system's strip has no inset -- and how wide a strip to draw there.
    @Published private(set) var duoStripWidth: CGFloat?

    /// Debug "Sign into other hosts with username/password" (starts false, lasts until the app closes, as on the web): the add-account
    /// form offers a password or code for any server, not only the app's own (`PasswordSignIn`).
    @Published private(set) var passwordSignInOnOtherHosts = false
    /// Debug: show the posts a server features through its own tabs, Home and pins (hidden from its feed by default).
    @Published private(set) var showCustomNavPosts = false
    /// Debug: show Mastodon/Bluesky posts flagged sensitive that carry media (hidden from feeds by default).
    @Published private(set) var showSensitiveMediaPosts = false
    /// Some enabled, signed-in Rellm account is an admin: the Debug tab appears.
    @Published private(set) var hasAdminAccount = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        inAppBrowser = defaults.object(forKey: Self.inAppBrowserKey) as? Bool ?? false
        keepsClosedTabHistory = defaults.object(forKey: Self.closedHistoryKey) as? Bool ?? false
        prefersCalendar = defaults.object(forKey: Self.calendarKey) as? Bool ?? true
        postsSort = defaults.string(forKey: Self.sortKey).flatMap(FeedMode.init(rawValue:))
        let saved = (defaults.stringArray(forKey: Self.embedsKey) ?? []).compactMap(EmbedNetwork.init(rawValue:))
        disabledEmbeds = Set(saved)
        pushEnabled = defaults.object(forKey: Self.pushKey) as? Bool ?? true
        groupsCrowdedEvents = defaults.object(forKey: Self.groupEventsKey) as? Bool ?? true
        detectsLiveActivities = defaults.object(forKey: Self.detectLiveActivitiesKey) as? Bool ?? true
        showsLiveActivityGuides = defaults.object(forKey: Self.liveActivityGuidesKey) as? Bool ?? false
        duoOpenLayout = defaults.string(forKey: Self.duoLayoutKey).flatMap(DuoOpenLayout.init(rawValue:)) ?? .bottomAndStrip
        controlStripStyle = defaults.string(forKey: Self.controlStripKey).flatMap(ControlStripStyle.init(rawValue:)) ?? .iconOnly
        scrubsTabs = defaults.object(forKey: Self.scrubTabsKey) as? Bool ?? true
        signsInViaWebView = defaults.object(forKey: Self.webSignInKey) as? Bool ?? false
        duoStripWidth = (defaults.object(forKey: Self.duoStripKey) as? Double).map { CGFloat($0) }
        let demo = Self.demoAccountsRequested(defaults)
        demoAccounts = demo
        demoAtLaunch = demo
    }

    /// Whether the Debug tab's "Demo Accounts" is on: read at launch, before the account book is opened.
    static func demoAccountsRequested(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: demoAccountsKey) as? Bool ?? false
    }

    func setInAppBrowser(_ on: Bool) {
        guard on != inAppBrowser else { return }
        inAppBrowser = on
        defaults.set(on, forKey: Self.inAppBrowserKey)
    }

    func setKeepsClosedTabHistory(_ on: Bool) {
        guard on != keepsClosedTabHistory else { return }
        keepsClosedTabHistory = on
        defaults.set(on, forKey: Self.closedHistoryKey)
    }

    func setDemoAccounts(_ on: Bool) {
        guard on != demoAccounts else { return }
        demoAccounts = on
        defaults.set(on, forKey: Self.demoAccountsKey)
    }

    /// The Debug tab shows for an admin, and for a launch that is on the made-up accounts by this setting (nobody there is an admin, and
    /// the switch that ends it lives on that tab).
    var showsDebugTab: Bool { hasAdminAccount || demoAccounts || demoAtLaunch }

    func setDuoOpenLayout(_ layout: DuoOpenLayout) {
        guard layout != duoOpenLayout else { return }
        duoOpenLayout = layout
        defaults.set(layout.rawValue, forKey: Self.duoLayoutKey)
    }

    func setControlStripStyle(_ style: ControlStripStyle) {
        guard style != controlStripStyle else { return }
        controlStripStyle = style
        defaults.set(style.rawValue, forKey: Self.controlStripKey)
    }

    /// The window had a side strip this wide (see `duoStripWidth`).
    func rememberDuoStrip(width: CGFloat) {
        guard width >= NavBarMetrics.sideStripMinInset, abs(width - (duoStripWidth ?? 0)) > 0.5 else { return }
        duoStripWidth = width
        defaults.set(Double(width), forKey: Self.duoStripKey)
    }

    func setDetectsLiveActivities(_ on: Bool) {
        guard on != detectsLiveActivities else { return }
        detectsLiveActivities = on
        defaults.set(on, forKey: Self.detectLiveActivitiesKey)
    }

    func setShowsLiveActivityGuides(_ on: Bool) {
        guard on != showsLiveActivityGuides else { return }
        showsLiveActivityGuides = on
        defaults.set(on, forKey: Self.liveActivityGuidesKey)
    }

    func setScrubsTabs(_ on: Bool) {
        guard on != scrubsTabs else { return }
        scrubsTabs = on
        defaults.set(on, forKey: Self.scrubTabsKey)
    }

    func setPasswordSignInOnOtherHosts(_ on: Bool) {
        passwordSignInOnOtherHosts = on
    }

    func setSignsInViaWebView(_ on: Bool) {
        guard on != signsInViaWebView else { return }
        signsInViaWebView = on
        defaults.set(on, forKey: Self.webSignInKey)
    }

    func setGroupsCrowdedEvents(_ on: Bool) {
        guard on != groupsCrowdedEvents else { return }
        groupsCrowdedEvents = on
        defaults.set(on, forKey: Self.groupEventsKey)
    }

    func setPushEnabled(_ on: Bool) {
        guard on != pushEnabled else { return }
        pushEnabled = on
        defaults.set(on, forKey: Self.pushKey)
    }

    /// The feed Posts and Home start on: the reader's choice, else what the server says.
    func defaultFeed(server: FeedMode) -> FeedMode { postsSort ?? server }

    func setPostsSort(_ mode: FeedMode?) {
        guard mode != postsSort else { return }
        postsSort = mode
        if let mode { defaults.set(mode.rawValue, forKey: Self.sortKey) } else { defaults.removeObject(forKey: Self.sortKey) }
    }

    func setPrefersCalendar(_ on: Bool) {
        guard on != prefersCalendar else { return }
        prefersCalendar = on
        defaults.set(on, forKey: Self.calendarKey)
    }

    func embedsEnabled(_ network: EmbedNetwork) -> Bool { !disabledEmbeds.contains(network) }

    func setEmbeds(_ network: EmbedNetwork, enabled: Bool) {
        var next = disabledEmbeds
        if enabled { next.remove(network) } else { next.insert(network) }
        guard next != disabledEmbeds else { return }
        disabledEmbeds = next
        defaults.set(next.map(\.rawValue).sorted(), forKey: Self.embedsKey)
    }

    func setShowCustomNavPosts(_ on: Bool) { if on != showCustomNavPosts { showCustomNavPosts = on } }
    func setShowSensitiveMediaPosts(_ on: Bool) { if on != showSensitiveMediaPosts { showSensitiveMediaPosts = on } }

    func setHasAdminAccount(_ isAdmin: Bool) {
        guard isAdmin != hasAdminAccount else { return }
        hasAdminAccount = isAdmin
        // The Debug switches are an admin's tool: they don't stay on once there is no admin to turn them off.
        if !isAdmin {
            showCustomNavPosts = false
            showSensitiveMediaPosts = false
        }
    }

    /// What feeds leave out right now: `mainHost`'s own featured posts (and every other Rellm server's, from what the app knows of
    /// it) and sensitive Mastodon/Bluesky media posts, unless Debug says otherwise.
    func feedFilter(hosts: [String], mainHost: String, mainBranding: ServerBranding, brandings: ServerBrandingStore) -> FeedPostFilter {
        var filter = FeedPostFilter()
        filter.hidesSensitiveMedia = !showSensitiveMediaPosts
        guard !showCustomNavPosts else { return filter }
        for host in hosts {
            let branding = host == mainHost ? mainBranding : brandings.branding(for: host)
            if let ids = branding?.customNavPostIds, !ids.isEmpty { filter.hiddenPostIds[host] = ids }
        }
        return filter
    }
}
