import Foundation

/// Everything the app shows that a server's admin controls: name, logo, colors and navigation. All of it is read
/// from the server at launch (`GetServerConfiguration`), so a branding change never needs an app rebuild.
struct ServerBranding: Codable, Equatable, Sendable {
    /// The server's media IDs for its logo (see `ServerLogo` in `server_configuration.proto`).
    struct Logo: Codable, Equatable, Sendable {
        var squareMediaId: String?
        var squareMediaIdDark: String?
        var wideMediaId: String?
        var wideMediaIdDark: String?
    }

    var name: String?
    var shortName: String?
    var description: String?
    var logo = Logo()
    /// `ServerColors.primary` / `.navigation`: ARGB `uint32`s of which, as everywhere in Rellm, only the low 24 bits count.
    var primaryColor: UInt32?
    var navigationColor: UInt32?
    var tabs = NavigationTabs()
    /// The servers the admin recommends: federated Rellm servers, Mastodon instances and Bluesky AppViews.
    var federation = FederationDefaults()
    /// How wide the Events calendar starts out (`EventSettings.default_calendar_display_mode`); nil until a server has said.
    var calendarSpan: CalendarSpan?
    /// `EventSettings.show_started_or_long_events_by_default`: the Events filter (hide events that have started, or -- in the
    /// calendar -- long ones) starts *off* when true, *on* when false (a server that has said nothing: on).
    var showStartedOrLongEventsByDefault: Bool?
    /// `EventSettings.calendar_lookback_days`: how far back the "Upcoming Events" listing looks (nil: the web app's 14).
    var calendarLookbackDays: Int?
    /// `PostSettings.default_sort`: the feed the Posts page starts on (nil: Recent).
    var defaultPostsSort: DefaultPostsSort?
    /// `MediaSettings.hls_streaming_enabled`: the server also serves its videos as HLS (`VideoStream`). Nil until it has said.
    var streamsVideo: Bool?
    /// `ExternalCDNConfig.frontend_host`, lowercased: the public address the server says it has, which its push links name.
    var frontendHost: String?

    /// Whether the Events filter starts on: unless the server chose to show everything (a server that has said nothing: on).
    var hidesStartedOrLongEventsByDefault: Bool { !(showStartedOrLongEventsByDefault ?? false) }

    /// How the Posts feed starts out (`PostSettings.default_sort`; a server that has said nothing: Recent).
    var defaultFeedMode: FeedMode {
        switch defaultPostsSort {
        case .popular: return .popular
        case .following: return .following
        case .recent, nil: return .recent
        }
    }

    /// `DefaultPostsSort` (`server_configuration.proto`).
    enum DefaultPostsSort: Int, Codable, Equatable, Sendable {
        case recent = 0, popular = 1, following = 2
    }

    /// Used until a server has ever answered: Rellm's own defaults (`DEFAULT_PRIMARY_COLOR`/`DEFAULT_NAV_COLOR` in
    /// the backend's `logic/custom_css.rs`) and the default tab set.
    static let fallback = ServerBranding()

    static let defaultPrimaryColor: UInt32 = 0x424242
    static let defaultNavigationColor: UInt32 = 0xFFFFFF

    /// The server's name for display; `fallbackName` (the white-label app name) when it has none.
    func displayName(fallback fallbackName: String) -> String {
        for candidate in [name, shortName] {
            if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return fallbackName
    }

    /// The server's short name (the splash screen shows it); its full name, then `fallbackName`, when it has none.
    func shortDisplayName(fallback fallbackName: String) -> String {
        for candidate in [shortName, name] {
            if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return fallbackName
    }

    var primary: RGBColor { RGBColor(argb: primaryColor ?? Self.defaultPrimaryColor) }
    var navigation: RGBColor { RGBColor(argb: navigationColor ?? Self.defaultNavigationColor) }

    /// The Elm app's `UI.ServerTheme.fromColorMetas` for this server's colors in one appearance: the single place the app turns
    /// branding into colors, so links, tints and fills follow the web app's rules (anchor, contrast, accent...) and nothing derives its own.
    func serverTheme(dark: Bool) -> ServerTheme {
        ServerTheme(
            primary: ColorMeta(argb: primaryColor ?? Self.defaultPrimaryColor),
            nav: ColorMeta(argb: navigationColor ?? Self.defaultNavigationColor), darkMode: dark)
    }

    /// The square logo's media ID for the given appearance, falling back to the other appearance's.
    func squareLogoMediaId(dark: Bool) -> String? {
        let preferred = dark ? logo.squareMediaIdDark : logo.squareMediaId
        let other = dark ? logo.squareMediaId : logo.squareMediaIdDark
        return [preferred, other].compactMap { $0 }.first { !$0.isEmpty }
    }
}

// MARK: - Navigation

/// The server's navigation (`CustomNavigationTabSet`).
struct NavigationTabs: Codable, Equatable, Sendable {
    /// Empty means "the server didn't customize": the default Events/Posts/People/About set.
    var tabs: [NavigationTab] = []
    /// What the Home tab shows, when the server customized it (`CustomNavigationTabSet.home`).
    var home: HomeConfig?

    /// The tabs to show, after the always-present Home tab.
    var effectiveTabs: [NavigationTab] {
        tabs.isEmpty ? NavigationTab.defaults : tabs
    }
}

/// The app's predefined pages (`NavigationTab` enum in `server_configuration.proto`).
enum PredefinedPage: Int, Codable, Sendable {
    case home = 0
    case events = 10
    case posts = 11
    case people = 12
    case about = 15
    case market = 16
    case media = 17
    case video = 18
    case audio = 19
    case images = 20

    /// The reserved URL path the Elm web app serves the page at.
    var defaultPath: String {
        switch self {
        case .home: return ""
        case .events: return "events"
        case .posts: return "posts"
        case .people: return "people"
        case .about: return "about"
        case .market: return "market"
        case .media: return "media"
        case .video: return "video"
        case .audio: return "audio"
        case .images: return "images"
        }
    }

    var defaultTitle: String {
        switch self {
        case .home: return "Home"
        case .events: return "Events"
        case .posts: return "Posts"
        case .people: return "People"
        case .about: return "About"
        case .market: return "Market"
        case .media: return "Media"
        case .video: return "Video"
        case .audio: return "Audio"
        case .images: return "Images"
        }
    }

    /// The tab's icon when the server gives it none (an SF Symbol).
    var systemImage: String {
        switch self {
        case .home: return "house"
        case .events: return "calendar"
        case .posts: return "text.bubble"
        case .people: return "person.2"
        case .about: return "info.circle"
        case .market: return "cart"
        case .media: return "photo.on.rectangle"
        case .video: return "play.rectangle"
        case .audio: return "music.note"
        case .images: return "photo"
        }
    }
}

/// One tab of the server's navigation (`CustomNavigationTab`).
struct NavigationTab: Codable, Equatable, Sendable, Identifiable {
    enum Target: Codable, Equatable, Sendable {
        case page(PredefinedPage)
        /// A specific post, reachable at `path`.
        case post(String)
        /// A user's profile; `path` is their username.
        case profile
    }

    var target: Target
    var path: String
    var title: String?
    var emoji: String?
    var iconMediaId: String?

    var id: String { "tab:" + webPath }

    /// The URL path (with leading slash) the tab's web page lives at.
    var webPath: String {
        if !path.isEmpty { return "/" + path }
        if case .page(let page) = target { return "/" + page.defaultPath }
        return "/"
    }

    var resolvedTitle: String {
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { return title }
        switch target {
        case .page(let page):
            return page.defaultTitle
        case .post, .profile:
            let words = path.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
            return words.isEmpty ? "Page" : words.prefix(1).uppercased() + words.dropFirst()
        }
    }

    /// An SF Symbol to fall back on while (or if) a custom icon isn't available.
    var systemImage: String {
        switch target {
        case .page(let page): return page.systemImage
        case .post: return "doc.text"
        case .profile: return "person.crop.circle"
        }
    }

    /// The Apple symbol a tab's emoji icon stands in for, when it is a plain "info" glyph (an About tab is usually given a bare
    /// "i", or the "ℹ" emoji, which a bare "i" or a blue box would draw poorly): the "i in a circle" every Apple app uses.
    /// `nil` for any other emoji, which is drawn as itself.
    var emojiSymbol: String? {
        guard let emoji else { return nil }
        // (Only the emoji/text presentation selectors and spaces are no part of which glyph it is: a combining accent is,
        // so "i" + U+0301 -- an accented i -- is not the plain "i".)
        let glyph = emoji.unicodeScalars.filter { $0.value != 0xFE0E && $0.value != 0xFE0F && !$0.properties.isWhitespace }
        let text = String(String.UnicodeScalarView(glyph))
        return ["i", "I", "\u{2139}", "\u{24D8}", "\u{1F6C8}"].contains(text) ? "info.circle" : nil
    }

    /// The default Events/Posts/People/About set -- `CustomNavigationTabSet.tabs` unset.
    static let defaults: [NavigationTab] = [.events, .posts, .people, .about].map {
        NavigationTab(target: .page($0), path: $0.defaultPath)
    }
}

// MARK: - Decoding `ServerConfiguration`

extension ServerBranding {
    /// Reads the branding out of a serialized `ServerConfiguration` message.
    ///
    /// Field numbers (`protos/server_configuration.proto`): `ServerConfiguration.server_info = 1`,
    /// `.federation_info = 2`, `.custom_tabs = 19`; `ServerInfo.name = 1`, `.short_name = 2`, `.description = 3`, `.logo = 5`,
    /// `.colors = 7`; `ServerColors.primary = 1`, `.navigation = 2`; `CustomNavigationTabSet.tabs = 2`.
    static func decode(serverConfiguration bytes: [UInt8]) throws -> ServerBranding {
        var branding = ServerBranding()
        var reader = ProtoReader(bytes)
        while let field = try reader.next() {
            switch field.number {
            case 1:
                if let info = field.value.message { try branding.merge(serverInfo: info) }
            case 2:
                // The recommendations are optional: a malformed block costs only them, never the branding.
                if let info = field.value.message { branding.federation = (try? FederationDefaults.decode(federationInfo: info)) ?? FederationDefaults() }
            case 19:
                if let tabs = field.value.message { branding.tabs = try NavigationTabs.decode(tabSet: tabs) }
            case 90:
                // `ServerConfiguration.external_cdn_config = 90`, `ExternalCDNConfig.frontend_host = 1`. Costs only itself if malformed.
                if let cdn = field.value.message { branding.frontendHost = try? Self.decodeFrontendHost(cdn) }
            case 22:
                // `PostSettings.default_sort = 7` (absent: RECENT, the proto's zero value). Costs only itself if malformed.
                if let settings = field.value.message { branding.defaultPostsSort = (try? Self.decodeDefaultPostsSort(settings)) ?? .recent }
            case 23:
                // `EventSettings.calendar_lookback_days = 7`, `.default_calendar_display_mode = 8` (absent: WEEK, the proto's zero
                // value), `.show_started_or_long_events_by_default = 9`.
                if let settings = field.value.message {
                    branding.calendarSpan = (try? Self.decodeCalendarSpan(settings)) ?? .week
                    branding.mergeEventSettings(settings)
                }
            case 24:
                // `MediaSettings.hls_streaming_enabled = 22` (absent: false, the proto's zero value).
                if let settings = field.value.message { branding.streamsVideo = (try? Self.decodeStreamsVideo(settings)) ?? false }
            default:
                break
            }
        }
        return branding
    }

    private static func decodeFrontendHost(_ bytes: [UInt8]) throws -> String? {
        var reader = ProtoReader(bytes)
        while let field = try reader.next() {
            if field.number == 1, let raw = field.value.message {
                let host = String(decoding: raw, as: UTF8.self).lowercased()
                return host.isEmpty ? nil : host
            }
        }
        return nil
    }

    private static func decodeStreamsVideo(_ bytes: [UInt8]) throws -> Bool {
        var reader = ProtoReader(bytes)
        while let field = try reader.next() {
            if field.number == 22 { return (field.value.uint ?? 0) != 0 }
        }
        return false
    }

    private static func decodeDefaultPostsSort(_ bytes: [UInt8]) throws -> DefaultPostsSort {
        var reader = ProtoReader(bytes)
        while let field = try reader.next() {
            if field.number == 7 { return field.value.uint.flatMap { Int(exactly: $0) }.flatMap { DefaultPostsSort(rawValue: $0) } ?? .recent }
        }
        return .recent
    }

    /// The event settings other than the calendar's view. (A malformed block keeps what was read before it.)
    private mutating func mergeEventSettings(_ bytes: [UInt8]) {
        // The proto3 zero values -- a server that chose "show them" (`true`) sends the flag; one that chose "hide" sends nothing.
        showStartedOrLongEventsByDefault = false
        var reader = ProtoReader(bytes)
        while let field = try? reader.next() {
            switch field.number {
            case 7: calendarLookbackDays = field.value.uint.flatMap { Int(exactly: $0) }
            case 9: showStartedOrLongEventsByDefault = (field.value.uint ?? 0) != 0
            default: break
            }
        }
    }

    private static func decodeCalendarSpan(_ bytes: [UInt8]) throws -> CalendarSpan {
        var reader = ProtoReader(bytes)
        while let field = try reader.next() {
            if field.number == 8 { return field.value.uint.flatMap { Int(exactly: $0) }.flatMap { CalendarSpan(rawValue: $0) } ?? .week }
        }
        return .week
    }

    private mutating func merge(serverInfo bytes: [UInt8]) throws {
        var reader = ProtoReader(bytes)
        while let field = try reader.next() {
            switch field.number {
            case 1: name = field.value.string
            case 2: shortName = field.value.string
            case 3: description = field.value.string
            case 5:
                if let logoBytes = field.value.message { logo = try Self.decodeLogo(logoBytes) }
            case 7:
                if let colorBytes = field.value.message { try mergeColors(colorBytes) }
            default: break
            }
        }
    }

    private static func decodeLogo(_ bytes: [UInt8]) throws -> Logo {
        var logo = Logo()
        var reader = ProtoReader(bytes)
        while let field = try reader.next() {
            switch field.number {
            case 1: logo.squareMediaId = field.value.string
            case 2: logo.squareMediaIdDark = field.value.string
            case 3: logo.wideMediaId = field.value.string
            case 4: logo.wideMediaIdDark = field.value.string
            default: break
            }
        }
        return logo
    }

    private mutating func mergeColors(_ bytes: [UInt8]) throws {
        var reader = ProtoReader(bytes)
        while let field = try reader.next() {
            switch field.number {
            case 1: primaryColor = field.value.uint.map { UInt32(truncatingIfNeeded: $0) }
            case 2: navigationColor = field.value.uint.map { UInt32(truncatingIfNeeded: $0) }
            default: break
            }
        }
    }
}

extension NavigationTabs {
    fileprivate static func decode(tabSet bytes: [UInt8]) throws -> NavigationTabs {
        var result = NavigationTabs()
        var reader = ProtoReader(bytes)
        while let field = try reader.next() {
            if field.number == 1, let homeBytes = field.value.message {
                // A malformed home block costs only the customization, never the tabs.
                result.home = try? HomeConfig.decode(homeBytes)
            }
            if field.number == 2, let tabBytes = field.value.message, let tab = try NavigationTab.decode(tabBytes) {
                result.tabs.append(tab)
            }
        }
        return result
    }
}

extension NavigationTab {
    /// `CustomNavigationTab`: `tab = 1`, `post_id = 2`, `is_profile = 3` (the `target` oneof), `emoji_icon = 10`,
    /// `icon_media_id = 11`, `title = 12`, `path = 13`. A tab whose target this app doesn't know (a newer
    /// server's page) is dropped, not shown as a broken tab.
    fileprivate static func decode(_ bytes: [UInt8]) throws -> NavigationTab? {
        var target: Target?
        var path = ""
        var title: String?
        var emoji: String?
        var iconMediaId: String?
        var reader = ProtoReader(bytes)
        while let field = try reader.next() {
            switch field.number {
            case 1:
                // An enum is a varint; a negative or oversized value (from a hostile or broken server) must not trap in `Int(_:)`.
                target = field.value.uint.flatMap { Int(exactly: $0) }.flatMap { PredefinedPage(rawValue: $0) }.map(Target.page)
            case 2:
                if let postId = field.value.string { target = .post(postId) }
            case 3:
                if field.value.uint == 1 { target = .profile }
            case 10: emoji = field.value.string
            case 11: iconMediaId = field.value.string
            case 12: title = field.value.string
            case 13: path = field.value.string ?? ""
            default: break
            }
        }
        guard let target else { return nil }
        // A tab with no path can only be a predefined page at its reserved path -- except Home, which is `/`, is
        // always shown first by the app, and would be duplicated. A post or profile tab with no path has nowhere to go.
        if path.isEmpty {
            switch target {
            case .page(.home), .post, .profile: return nil
            case .page: break
            }
        }
        return NavigationTab(target: target, path: path, title: title, emoji: emoji, iconMediaId: iconMediaId)
    }
}

// MARK: - Federation defaults

/// The servers a Rellm server recommends (`FederationInfo`), which the app offers -- and, for the ones the admin
/// marks, adds -- at startup so a new reader sees the same feeds the web app shows. Secrets (a Mastodon app's
/// client secret) are never serialized to clients, and this keeps none of them.
struct FederationDefaults: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var host: String
        /// "Add it by default."
        var configured = false
        /// "Add it and show it alongside the main server by default."
        var pinned = false
        /// A Bluesky AppView's logo (an `https://` URL; the server's own image).
        var logoURL: String?

        /// Whether it is added at all: pinned implies configured.
        var added: Bool { configured || pinned }
    }

    var servers: [Entry] = []
    var mastodon: [Entry] = []
    var bluesky: [Entry] = []

    var isEmpty: Bool { servers.isEmpty && mastodon.isEmpty && bluesky.isEmpty }

    /// `FederationInfo`: `servers = 1` (`FederatedServer`: `host = 1`, `configured_by_default = 2`,
    /// `pinned_by_default = 3`), `mastodon_servers = 4` (`MastodonServer`: `domain = 1`, `configured_by_default = 4`,
    /// `pinned_by_default = 5`), `bluesky_servers = 6` (`BlueskyServer`: `host = 1`, `configured_by_default = 2`,
    /// `pinned_by_default = 3`, `logo_url = 4`). Entries with no usable host are dropped, as are repeats.
    static func decode(federationInfo bytes: [UInt8]) throws -> FederationDefaults {
        var result = FederationDefaults()
        var reader = ProtoReader(bytes)
        while let field = try reader.next() {
            guard let entryBytes = field.value.message else { continue }
            switch field.number {
            case 1: if let e = try entry(entryBytes, hostField: 1, configured: 2, pinned: 3, logo: nil) { result.servers.append(e) }
            case 4: if let e = try entry(entryBytes, hostField: 1, configured: 4, pinned: 5, logo: nil) { result.mastodon.append(e) }
            case 6: if let e = try entry(entryBytes, hostField: 1, configured: 2, pinned: 3, logo: 4) { result.bluesky.append(e) }
            default: break
            }
        }
        result.servers = unique(result.servers)
        result.mastodon = unique(result.mastodon)
        result.bluesky = unique(result.bluesky)
        return result
    }

    private static func entry(_ bytes: [UInt8], hostField: Int, configured: Int, pinned: Int, logo: Int?) throws -> Entry? {
        var entry = Entry(host: "")
        var reader = ProtoReader(bytes)
        while let field = try reader.next() {
            switch field.number {
            case hostField: entry.host = (field.value.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            case configured: entry.configured = field.value.uint == 1
            case pinned: entry.pinned = field.value.uint == 1
            case logo ?? -1:
                if let text = field.value.string, text.hasPrefix("https://") { entry.logoURL = text }
            default: break
            }
        }
        return ServerEndpoint(entry.host) == nil ? nil : entry
    }

    private static func unique(_ entries: [Entry]) -> [Entry] {
        var seen = Set<String>()
        return entries.filter { seen.insert($0.host).inserted }
    }
}

// MARK: - The Home tab

/// How wide a calendar strip looks (`CalendarDisplayMode`).
enum CalendarSpan: Int, Codable, Sendable {
    case week = 0
    case month = 1
    case day = 3
}

/// What the Home tab shows (`CustomHomePage`): what `/` renders, posts pinned above it, and whether (and how) the
/// Events strip sits over it.
struct HomeConfig: Codable, Equatable, Sendable {
    enum Target: Codable, Equatable, Sendable {
        /// The default: the Events strip over the Posts feed.
        case feed
        case events
        case posts
        /// One post instead of the feed.
        case post(String)
    }

    var target: Target = .feed
    /// Posts pinned to the top (`pinned_post_ids`), in the order the admin set.
    var pinnedPostIds: [String] = []
    /// Only meaningful for `.post`: the strip sits above that post.
    var showEventsStrip = false
    /// The strip opens as a row (else as a calendar).
    var stripAsRow = false
    var stripCalendarSpan: CalendarSpan = .week

    /// Whether the Events strip shows over the content: always for the default feed, never when the target already is
    /// Events or Posts, and as the admin chose over a single post.
    var showsEventsStrip: Bool {
        switch target {
        case .feed: return true
        case .events, .posts: return false
        case .post: return showEventsStrip
        }
    }

    /// Whether Home has a search box: it searches what Home lists (a single post has nothing to search, unless the events strip
    /// is over it).
    var searchable: Bool {
        if case .post = target { return showsEventsStrip }
        return true
    }

    /// `CustomHomePage`: `tab = 1`, `post_id = 2`, `pinned_post_ids = 3`, `show_events_strip = 4`,
    /// `default_events_strip_to_row = 5`, `default_events_strip_calendar_display_mode = 6`.
    static func decode(_ bytes: [UInt8]) throws -> HomeConfig {
        var home = HomeConfig()
        var reader = ProtoReader(bytes)
        while let field = try reader.next() {
            switch field.number {
            case 1:
                switch field.value.uint {
                case PredefinedPage.events.rawValue.asUInt64: home.target = .events
                case PredefinedPage.posts.rawValue.asUInt64: home.target = .posts
                default: home.target = .feed
                }
            case 2:
                if let id = field.value.string, !id.isEmpty { home.target = .post(id) }
            case 3:
                if let id = field.value.string, !id.isEmpty { home.pinnedPostIds.append(id) }
            case 4: home.showEventsStrip = field.value.uint == 1
            case 5: home.stripAsRow = field.value.uint == 1
            case 6: home.stripCalendarSpan = field.value.uint.flatMap { Int(exactly: $0) }.flatMap { CalendarSpan(rawValue: $0) } ?? .week
            default: break
            }
        }
        return home
    }
}

private extension Int {
    var asUInt64: UInt64 { UInt64(self) }
}
