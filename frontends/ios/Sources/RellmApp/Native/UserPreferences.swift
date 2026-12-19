import SwiftUI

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
    private static let liveActivitiesKey = "rellm.prefs.detectLiveActivities.v1"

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

    /// Debug Settings (admins), iPhone Duo only: size the side strip's navigation column from the status area the system reports, so it
    /// leaves room for Live Activities only while they are showing (starts true). Off, the column always leaves room for two. Kept
    /// on the device like the other settings, and not reset when the admin goes: it is a working default, not a switch to leave on.
    @Published private(set) var detectsLiveActivities: Bool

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
        detectsLiveActivities = defaults.object(forKey: Self.liveActivitiesKey) as? Bool ?? true
    }

    func setDetectsLiveActivities(_ on: Bool) {
        guard on != detectsLiveActivities else { return }
        detectsLiveActivities = on
        defaults.set(on, forKey: Self.liveActivitiesKey)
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
