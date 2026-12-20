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
    // worked, so neither is read: the switch starts Off again under a new key.)
    private static let detectLiveActivitiesKey = "rellm.prefs.detectLiveActivities.v2"
    private static let liveActivityGuidesKey = "rellm.prefs.liveActivityGuides.v1"
    private static let duoLayoutKey = "rellm.prefs.duoOpenLayout.v1"
    private static let scrubTabsKey = "rellm.prefs.scrubTabs.v1"
    private static let duoStripKey = "rellm.duo.stripWidth.v1"
    private static let recoverPreviewKey = "rellm.prefs.recoversStuckPreview.v1"
    private static let liftAccountsKey = "rellm.prefs.liftAccountsAboveKeyboard.v1"
    private static let fitAccountsCardKey = "rellm.prefs.fitAccountsCardToWidth.v1"
    private static let calendarOpensAtStartsKey = "rellm.prefs.calendarOpensAtStarts.v1"
    private static let previewClearsStripKey = "rellm.prefs.eventPreviewClearsStrip.v1"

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

    /// "Group Crowded Events": in the calendar's week and day, many events at about the same time are one block that opens into a
    /// row of their cards, and a crowded all-day strip shows its first few with a "+N" that opens the rest (starts true). Off, every
    /// event is its own block, side by side however many there are.
    @Published private(set) var groupsCrowdedEvents: Bool

    /// Debug "Detect Live Activities", iPhone Duo only (starts false): size the side strip's navigation column from the status area the
    /// system reports (the status bar's frame and the iOS 27.1 occlusion regions, `StatusAreaProbe`), so it leaves room for Live Activities
    /// only while they are showing. Off: it always leaves room for two. Kept on the device like the other settings, and not reset when
    /// the admin goes: it is a working default, not a switch to leave on.
    @Published private(set) var detectsLiveActivities: Bool
    /// Debug "Live Activity Guides" (starts true; the old "Check" mode): draw guide lines across the page (`StatusGuides`) showing what the
    /// system reports and what detection would do with it, to check on a Duo with a Live Activity showing whether the reading includes
    /// it. Independent of the detection switch; drawn only while an admin account is signed in. Kept on the device.
    @Published private(set) var showsLiveActivityGuides: Bool

    /// Debug "Drag Between Tabs" (starts true): pressing, holding and sliding along the bottom bar or the Duo's control strip scrubs
    /// between tabs (`TabScrub`). It can't be tried without a device, so it ships on, with this switch to turn it off if it
    /// misbehaves. Kept on the device like `detectsLiveActivities`, and not reset when the admin goes.
    @Published private(set) var scrubsTabs: Bool

    /// Debug "Recover Stuck Event Preview" (starts true): the Events calendar's preview, pulled down to dismiss, can end up faded out and
    /// still open; with this on its pull-down has safety nets (see `EventPreviewOverlay.settlePull`). Off: the earlier behavior. Kept on
    /// the device, a working default like `detectsLiveActivities`.
    @Published private(set) var recoversStuckPreview: Bool
    /// Debug "Lift Accounts Panel Above Keyboard" (starts true): while the keyboard is up the Accounts card sits right above it and may
    /// reach past the top of the screen -- never shorter than its header, tabs and the add-account form -- so the form's fields are
    /// always in view. Off: the old layout, which squeezes the card into the room above the keyboard. Kept on the device, a working
    /// default like `detectsLiveActivities`.
    @Published private(set) var liftsAccountsAboveKeyboard: Bool
    /// Debug "Fit Accounts Panel to Screen Width" (starts true): the Accounts card is never wider than the room the pages have (their width
    /// less its margins), so on the iPhone Duo's closed screen in portrait, or in a split screen, it no longer reaches over the navigation
    /// strip with its server chips. Off: the earlier layout, a card up to 400 pt wide whatever the room. Kept on the device, a working
    /// default like `detectsLiveActivities`.
    @Published private(set) var fitsAccountsCardToWidth: Bool
    /// Debug "Calendar Opens at Events That Start" (starts true): the week and day hours open at the earliest event that *starts* in the
    /// days shown, not at the top of a column an event from the day before only carries on into -- so an event from 7 PM to 7 PM the next
    /// day shows its 7 PM start as well as its second day. Off: the earlier behavior (open at the earliest block of any kind). Kept on
    /// the device, a working default like `detectsLiveActivities`.
    @Published private(set) var calendarOpensAtStarts: Bool
    /// Debug "Keep Event Preview Clear of Side Strip" (starts true): the calendar's event preview (a tapped event, or a group of them) is laid
    /// out in the room the pages have, so on the iPhone Duo its cards and navigation row -- close button included -- stay beside the
    /// system's side strip (or the split screen's navigation column) instead of running under it. Off: the earlier layout, which spanned
    /// the whole screen. Kept on the device, a working default like `detectsLiveActivities`.
    @Published private(set) var previewClearsSideStrip: Bool

    /// "iPhone Duo: Open Non-Split Navigation Tabs": the open display's navigation when one app has all of it (split between two apps it
    /// always gets the strip). Takes effect at once.
    @Published private(set) var duoOpenLayout: DuoOpenLayout
    /// How wide the Duo's side strip is, as last seen (an inset of at least `NavBarMetrics.sideStripMinInset`): nil until the app has
    /// run on a Duo with the strip showing. It is how the app knows it is on a Duo when it has no strip of its own to see -- the half of a
    /// split screen away from the system's strip has no inset -- and how wide a strip to draw there.
    @Published private(set) var duoStripWidth: CGFloat?

    /// Debug: show the posts a server features through its own tabs, Home and pins (hidden from its feed by default).
    @Published private(set) var showCustomNavPosts = false
    /// Debug: show Mastodon/Bluesky posts flagged sensitive that carry media (hidden from feeds by default).
    @Published private(set) var showSensitiveMediaPosts = false
    /// Some enabled, signed-in Rellm account is an admin: the Debug tab appears.
    @Published private(set) var hasAdminAccount = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        prefersCalendar = defaults.object(forKey: Self.calendarKey) as? Bool ?? true
        postsSort = defaults.string(forKey: Self.sortKey).flatMap(FeedMode.init(rawValue:))
        let saved = (defaults.stringArray(forKey: Self.embedsKey) ?? []).compactMap(EmbedNetwork.init(rawValue:))
        disabledEmbeds = Set(saved)
        pushEnabled = defaults.object(forKey: Self.pushKey) as? Bool ?? true
        groupsCrowdedEvents = defaults.object(forKey: Self.groupEventsKey) as? Bool ?? true
        detectsLiveActivities = defaults.object(forKey: Self.detectLiveActivitiesKey) as? Bool ?? false
        showsLiveActivityGuides = defaults.object(forKey: Self.liveActivityGuidesKey) as? Bool ?? true
        recoversStuckPreview = defaults.object(forKey: Self.recoverPreviewKey) as? Bool ?? true
        liftsAccountsAboveKeyboard = defaults.object(forKey: Self.liftAccountsKey) as? Bool ?? true
        fitsAccountsCardToWidth = defaults.object(forKey: Self.fitAccountsCardKey) as? Bool ?? true
        calendarOpensAtStarts = defaults.object(forKey: Self.calendarOpensAtStartsKey) as? Bool ?? true
        previewClearsSideStrip = defaults.object(forKey: Self.previewClearsStripKey) as? Bool ?? true
        duoOpenLayout = defaults.string(forKey: Self.duoLayoutKey).flatMap(DuoOpenLayout.init(rawValue:)) ?? .bottomAndStrip
        scrubsTabs = defaults.object(forKey: Self.scrubTabsKey) as? Bool ?? true
        duoStripWidth = (defaults.object(forKey: Self.duoStripKey) as? Double).map { CGFloat($0) }
    }

    func setDuoOpenLayout(_ layout: DuoOpenLayout) {
        guard layout != duoOpenLayout else { return }
        duoOpenLayout = layout
        defaults.set(layout.rawValue, forKey: Self.duoLayoutKey)
    }

    /// The window had a side strip this wide (see `duoStripWidth`).
    func rememberDuoStrip(width: CGFloat) {
        guard width >= NavBarMetrics.sideStripMinInset, abs(width - (duoStripWidth ?? 0)) > 0.5 else { return }
        duoStripWidth = width
        defaults.set(Double(width), forKey: Self.duoStripKey)
    }

    func setRecoversStuckPreview(_ on: Bool) {
        guard on != recoversStuckPreview else { return }
        recoversStuckPreview = on
        defaults.set(on, forKey: Self.recoverPreviewKey)
    }

    func setCalendarOpensAtStarts(_ on: Bool) {
        guard on != calendarOpensAtStarts else { return }
        calendarOpensAtStarts = on
        defaults.set(on, forKey: Self.calendarOpensAtStartsKey)
    }

    func setPreviewClearsSideStrip(_ on: Bool) {
        guard on != previewClearsSideStrip else { return }
        previewClearsSideStrip = on
        defaults.set(on, forKey: Self.previewClearsStripKey)
    }

    func setLiftsAccountsAboveKeyboard(_ on: Bool) {
        guard on != liftsAccountsAboveKeyboard else { return }
        liftsAccountsAboveKeyboard = on
        defaults.set(on, forKey: Self.liftAccountsKey)
    }

    func setFitsAccountsCardToWidth(_ on: Bool) {
        guard on != fitsAccountsCardToWidth else { return }
        fitsAccountsCardToWidth = on
        defaults.set(on, forKey: Self.fitAccountsCardKey)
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
