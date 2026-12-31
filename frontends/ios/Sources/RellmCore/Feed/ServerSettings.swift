import Foundation
import SwiftProtobuf

// Editing a server's configuration -- everything the web app's Server Information page can change
// except the custom CSS. `ConfigureServer` replaces the whole configuration, so every save reads a
// fresh copy, changes only the part being edited and writes it back (the server keeps a write-only
// secret that comes back blank, e.g. a Mastodon app secret, when it is sent blank).

extension RellmDataSource {
    /// The server's whole configuration (an admin's copy carries the provider keys and cluster details).
    func serverConfiguration() async throws -> Rellm_ServerConfiguration {
        try await call("GetServerConfiguration", Google_Protobuf_Empty())
    }

    /// Reads the configuration afresh, lets `edit` change it, and saves it. The saved configuration comes back.
    @discardableResult
    func configureServer(_ edit: (inout Rellm_ServerConfiguration) -> Void) async throws -> Rellm_ServerConfiguration {
        var configuration = try await serverConfiguration()
        edit(&configuration)
        return try await call("ConfigureServer", configuration)
    }
}

// MARK: About

/// The About tab: the server's name, descriptions and policies. A blank text clears it.
struct ServerAboutDraft: Equatable, Sendable {
    var name = ""
    var shortName = ""
    var description = ""
    var privacyPolicy = ""
    var mediaPolicy = ""
    var disableCountabilibar = false

    init() {}

    init(_ configuration: Rellm_ServerConfiguration) {
        let info = configuration.serverInfo
        name = info.hasName ? info.name : ""
        shortName = info.hasShortName ? info.shortName : ""
        description = info.hasDescription_p ? info.description_p : ""
        privacyPolicy = info.hasPrivacyPolicy ? info.privacyPolicy : ""
        mediaPolicy = info.hasMediaPolicy ? info.mediaPolicy : ""
        disableCountabilibar = info.hasDisableCountabilibar ? info.disableCountabilibar : false
    }

    func apply(to configuration: inout Rellm_ServerConfiguration) {
        func text(_ value: String) -> String? {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : value
        }
        var info = configuration.serverInfo
        if let name = text(name) { info.name = name } else { info.clearName() }
        if let shortName = text(shortName) { info.shortName = shortName } else { info.clearShortName() }
        if let description = text(description) { info.description_p = description } else { info.clearDescription_p() }
        if let privacyPolicy = text(privacyPolicy) { info.privacyPolicy = privacyPolicy } else { info.clearPrivacyPolicy() }
        if let mediaPolicy = text(mediaPolicy) { info.mediaPolicy = mediaPolicy } else { info.clearMediaPolicy() }
        info.disableCountabilibar = disableCountabilibar
        configuration.serverInfo = info
    }
}

// MARK: Features (People, Groups, Posts, Events, Media)

enum FeatureKind: String, CaseIterable, Identifiable, Sendable {
    case people, groups, posts, events, media
    var id: String { rawValue }

    var label: String {
        switch self {
        case .people: "People"
        case .groups: "Groups"
        case .posts: "Posts"
        case .events: "Events"
        case .media: "Media"
        }
    }
}

/// The settings every feature has, plus the few only some have (they're ignored by the others).
struct FeatureDraft: Equatable, Sendable {
    var visible = true
    var defaultModeration: Rellm_Moderation = .unmoderated
    var defaultVisibility: Rellm_Visibility = .serverPublic
    var aliasSingular = ""
    var aliasPlural = ""
    // Posts and events.
    var enableReplies = true
    // Posts.
    var defaultSort: Rellm_DefaultPostsSort = .recent
    var anonymousStars = true
    // Events.
    var calendarLookbackDays = ""
    var calendarDisplayMode: Rellm_CalendarDisplayMode = .calendarDisplayWeek
    var showStartedOrLongEventsByDefault = false
    // Media.
    var defaultUserAllocationBytes: UInt64 = 0
    var serverAllocationBytes: UInt64 = 0
    var blockCorsAnonymousMediaAccess = false
    var licensedMediaVisibleGlobally = false
    var hlsStreamingEnabled = false
    var disableLinkPreviewImages = false
    var preferMetadataForLinkPreviewImages = false

    init() {}

    init(_ configuration: Rellm_ServerConfiguration, kind: FeatureKind) {
        func common(visible: Bool, moderation: Rellm_Moderation, visibility: Rellm_Visibility, singular: String?, plural: String?) {
            self.visible = visible
            defaultModeration = moderation
            defaultVisibility = visibility
            aliasSingular = singular ?? ""
            aliasPlural = plural ?? ""
        }
        switch kind {
        case .people:
            let s = configuration.peopleSettings
            common(visible: s.visible, moderation: s.defaultModeration, visibility: s.defaultVisibility,
                   singular: s.hasAliasSingular ? s.aliasSingular : nil, plural: s.hasAliasPlural ? s.aliasPlural : nil)
        case .groups:
            let s = configuration.groupSettings
            common(visible: s.visible, moderation: s.defaultModeration, visibility: s.defaultVisibility,
                   singular: s.hasAliasSingular ? s.aliasSingular : nil, plural: s.hasAliasPlural ? s.aliasPlural : nil)
        case .posts:
            let s = configuration.postSettings
            common(visible: s.visible, moderation: s.defaultModeration, visibility: s.defaultVisibility,
                   singular: s.hasAliasSingular ? s.aliasSingular : nil, plural: s.hasAliasPlural ? s.aliasPlural : nil)
            enableReplies = s.hasEnableReplies ? s.enableReplies : true
            defaultSort = s.defaultSort
            anonymousStars = s.hasUnauthenticatedStarCountsEnabled ? s.unauthenticatedStarCountsEnabled : true
        case .events:
            let s = configuration.eventSettings
            common(visible: s.visible, moderation: s.defaultModeration, visibility: s.defaultVisibility,
                   singular: s.hasAliasSingular ? s.aliasSingular : nil, plural: s.hasAliasPlural ? s.aliasPlural : nil)
            enableReplies = s.hasEnableReplies ? s.enableReplies : true
            calendarLookbackDays = s.hasCalendarLookbackDays ? String(s.calendarLookbackDays) : ""
            calendarDisplayMode = s.defaultCalendarDisplayMode
            showStartedOrLongEventsByDefault = s.showStartedOrLongEventsByDefault
        case .media:
            let s = configuration.mediaSettings
            visible = s.visible
            defaultModeration = s.defaultModeration
            defaultVisibility = s.defaultVisibility
            defaultUserAllocationBytes = s.defaultUserMediaAllocationBytes
            serverAllocationBytes = s.serverMediaAllocationBytes
            blockCorsAnonymousMediaAccess = s.blockCorsAnonymousMediaAccess
            licensedMediaVisibleGlobally = s.licensedMediaVisibleGlobally
            hlsStreamingEnabled = s.hlsStreamingEnabled
            disableLinkPreviewImages = s.disableLinkPreviewImages
            preferMetadataForLinkPreviewImages = s.preferMetadataForLinkPreviewImages
        }
    }

    /// Writes this draft into one feature's settings. Usage figures the server computes are left alone.
    func apply(to configuration: inout Rellm_ServerConfiguration, kind: FeatureKind) {
        func alias(_ value: String) -> String? {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        switch kind {
        case .people:
            var s = configuration.peopleSettings
            s.visible = visible
            s.defaultModeration = defaultModeration
            s.defaultVisibility = defaultVisibility
            if let a = alias(aliasSingular) { s.aliasSingular = a } else { s.clearAliasSingular() }
            if let a = alias(aliasPlural) { s.aliasPlural = a } else { s.clearAliasPlural() }
            configuration.peopleSettings = s
        case .groups:
            var s = configuration.groupSettings
            s.visible = visible
            s.defaultModeration = defaultModeration
            s.defaultVisibility = defaultVisibility
            if let a = alias(aliasSingular) { s.aliasSingular = a } else { s.clearAliasSingular() }
            if let a = alias(aliasPlural) { s.aliasPlural = a } else { s.clearAliasPlural() }
            configuration.groupSettings = s
        case .posts:
            var s = configuration.postSettings
            s.visible = visible
            s.defaultModeration = defaultModeration
            s.defaultVisibility = defaultVisibility
            if let a = alias(aliasSingular) { s.aliasSingular = a } else { s.clearAliasSingular() }
            if let a = alias(aliasPlural) { s.aliasPlural = a } else { s.clearAliasPlural() }
            s.enableReplies = enableReplies
            s.defaultSort = defaultSort
            s.unauthenticatedStarCountsEnabled = anonymousStars
            configuration.postSettings = s
        case .events:
            var s = configuration.eventSettings
            s.visible = visible
            s.defaultModeration = defaultModeration
            s.defaultVisibility = defaultVisibility
            if let a = alias(aliasSingular) { s.aliasSingular = a } else { s.clearAliasSingular() }
            if let a = alias(aliasPlural) { s.aliasPlural = a } else { s.clearAliasPlural() }
            s.enableReplies = enableReplies
            if let days = UInt32(calendarLookbackDays.trimmingCharacters(in: .whitespaces)) {
                s.calendarLookbackDays = days
            } else {
                s.clearCalendarLookbackDays()
            }
            s.defaultCalendarDisplayMode = calendarDisplayMode
            s.showStartedOrLongEventsByDefault = showStartedOrLongEventsByDefault
            configuration.eventSettings = s
        case .media:
            var s = configuration.mediaSettings
            s.visible = visible
            s.defaultModeration = defaultModeration
            s.defaultVisibility = defaultVisibility
            s.defaultUserMediaAllocationBytes = defaultUserAllocationBytes
            s.serverMediaAllocationBytes = serverAllocationBytes
            s.blockCorsAnonymousMediaAccess = blockCorsAnonymousMediaAccess
            s.licensedMediaVisibleGlobally = licensedMediaVisibleGlobally
            s.hlsStreamingEnabled = hlsStreamingEnabled
            s.disableLinkPreviewImages = disableLinkPreviewImages
            s.preferMetadataForLinkPreviewImages = preferMetadataForLinkPreviewImages
            configuration.mediaSettings = s
        }
    }
}

/// A byte size typed as a number and a unit. "MB"/"GB" are binary (1024-based), as everywhere in the apps.
enum ByteUnit: String, CaseIterable, Identifiable, Sendable {
    case kilobytes = "KB"
    case megabytes = "MB"
    case gigabytes = "GB"
    var id: String { rawValue }

    var bytes: UInt64 {
        switch self {
        case .kilobytes: return 1 << 10
        case .megabytes: return 1 << 20
        case .gigabytes: return 1 << 30
        }
    }

    /// The bytes for a typed amount (decimals allowed); nil when it isn't a non-negative number.
    func bytes(forText text: String) -> UInt64? {
        let normalized = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized), value >= 0, value.isFinite else { return nil }
        // Larger than a 64-bit byte count can hold would trap in the conversion below: refuse it as not a size.
        let total = (value * Double(bytes)).rounded()
        guard total < 1.8e19 else { return nil }
        return UInt64(total)
    }

    /// The largest unit that shows a whole-looking number: 3 GB, 512 MB, 1.5 GB.
    static func display(_ bytes: UInt64) -> (text: String, unit: ByteUnit) {
        let unit: ByteUnit = bytes >= ByteUnit.gigabytes.bytes ? .gigabytes : .megabytes
        let value = Double(bytes) / Double(unit.bytes)
        let text = value == value.rounded() ? String(Int(value)) : String(format: "%.2f", value)
        return (text, unit)
    }
}

// MARK: Permissions

/// The three permission sets a server hands out by default.
enum PermissionSet: String, CaseIterable, Identifiable, Sendable {
    case anonymous, standard, basic
    var id: String { rawValue }

    var label: String {
        switch self {
        case .anonymous: "Signed-out visitors"
        case .standard: "New accounts"
        case .basic: "Basic users"
        }
    }

    func permissions(in configuration: Rellm_ServerConfiguration) -> [Rellm_Permission] {
        switch self {
        case .anonymous: configuration.anonymousUserPermissions
        case .standard: configuration.defaultUserPermissions
        case .basic: configuration.basicUserPermissions
        }
    }

    func set(_ permissions: [Rellm_Permission], in configuration: inout Rellm_ServerConfiguration) {
        switch self {
        case .anonymous: configuration.anonymousUserPermissions = permissions
        case .standard: configuration.defaultUserPermissions = permissions
        case .basic: configuration.basicUserPermissions = permissions
        }
    }
}

extension Rellm_Permission {
    /// Every permission an admin can hand out, in the order the server's list has them.
    static let grantable: [Rellm_Permission] = [
        .viewUsers, .publishUsersLocally, .publishUsersGlobally, .moderateUsers, .followUsers, .grantBasicPermissions,
        .viewGroups, .createGroups, .publishGroupsLocally, .publishGroupsGlobally, .moderateGroups, .joinGroups, .inviteGroupMembers,
        .viewPosts, .createPosts, .publishPostsLocally, .publishPostsGlobally, .moderatePosts, .replyToPosts, .editPostTitlesAndLinks,
        .viewEvents, .createEvents, .publishEventsLocally, .publishEventsGlobally, .moderateEvents, .rsvpToEvents,
        .viewMedia, .createMedia, .publishMediaLocally, .publishMediaGlobally, .moderateMedia,
        .readPersonalMessages, .readAllSystemMessages, .createAiProviders,
        .syncEventsFromIcs, .syncPostsFromRss, .syncPostsFromAtom,
        .syncEventsToFacebook, .syncPostsToFacebook, .syncEventsToInstagram, .syncPostsToInstagram,
        .syncEventsToMastodon, .syncPostsToMastodon, .syncEventsToBluesky, .syncPostsToBluesky,
        .syncEventsToXTwitter, .syncPostsToXTwitter, .syncEventsToThreads, .syncPostsToThreads,
        .business, .runBots, .admin, .viewPrivateContactMethods, .editClusterSettings, .editServerMediaAllocation, .viewServerLogs,
    ]

    /// "viewUsers" -> "View Users".
    var label: String {
        let raw = String(describing: self)
        var words = ""
        for character in raw {
            if character.isUppercase, !words.isEmpty { words.append(" ") }
            words.append(character)
        }
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

// MARK: Colors

/// The server's five theme colors.
enum ServerColorField: String, CaseIterable, Identifiable, Sendable {
    case primary, navigation, author, admin, moderator
    var id: String { rawValue }
    var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    func argb(in colors: Rellm_ServerColors) -> UInt32? {
        switch self {
        case .primary: colors.hasPrimary ? colors.primary : nil
        case .navigation: colors.hasNavigation ? colors.navigation : nil
        case .author: colors.hasAuthor ? colors.author : nil
        case .admin: colors.hasAdmin ? colors.admin : nil
        case .moderator: colors.hasModerator ? colors.moderator : nil
        }
    }

    func set(_ argb: UInt32?, in colors: inout Rellm_ServerColors) {
        switch self {
        case .primary: if let argb { colors.primary = argb } else { colors.clearPrimary() }
        case .navigation: if let argb { colors.navigation = argb } else { colors.clearNavigation() }
        case .author: if let argb { colors.author = argb } else { colors.clearAuthor() }
        case .admin: if let argb { colors.admin = argb } else { colors.clearAdmin() }
        case .moderator: if let argb { colors.moderator = argb } else { colors.clearModerator() }
        }
    }
}

enum ServerColorValue {
    /// The opaque ARGB the server stores for `#rrggbb` (as the Elm app's `argbFromHex`); nil if it isn't a color.
    static func argb(fromHex hex: String) -> UInt32? {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, let rgb = UInt32(digits, radix: 16) else { return nil }
        return 0xFF00_0000 | rgb
    }

    static func hex(fromArgb argb: UInt32) -> String {
        String(format: "#%02x%02x%02x", (argb >> 16) & 0xFF, (argb >> 8) & 0xFF, argb & 0xFF)
    }
}

// MARK: Navigation

extension Rellm_NavigationTab {
    /// The built-in pages a navigation tab can open (Home is always there, so it isn't one of them).
    static let choosable: [Rellm_NavigationTab] = [
        .eventsTab, .postsTab, .peopleTab, .aboutTab, .marketTab, .mediaTab, .videoTab, .audioTab, .imagesTab,
    ]

    /// What the Home tab can show instead of the home page: the server accepts only these (or a post).
    static let homeChoices: [Rellm_NavigationTab] = [.homeTab, .eventsTab, .postsTab]

    var label: String {
        switch self {
        case .homeTab: "Home"
        case .eventsTab: "Events"
        case .postsTab: "Posts"
        case .peopleTab: "People"
        case .aboutTab: "About"
        case .marketTab: "Market"
        case .mediaTab: "Media"
        case .videoTab: "Video"
        case .audioTab: "Audio"
        case .imagesTab: "Images"
        default: "Page"
        }
    }

    /// The path the web app gives the tab by default: a bare segment (`events`), as the server requires.
    var defaultPath: String {
        switch self {
        case .eventsTab: "events"
        case .postsTab: "posts"
        case .peopleTab: "people"
        case .aboutTab: "about"
        case .marketTab: "market"
        case .mediaTab: "media"
        case .videoTab: "video"
        case .audioTab: "audio"
        case .imagesTab: "images"
        default: ""
        }
    }

    /// The emoji the web app gives a built-in tab by default.
    var defaultEmoji: String {
        switch self {
        case .eventsTab: "📅"
        case .postsTab: "📝"
        case .peopleTab: "👥"
        case .aboutTab: "i"
        case .marketTab: "🛒"
        case .mediaTab: "🎨"
        case .videoTab: "🎥"
        case .audioTab: "🎵"
        case .imagesTab: "🖼️"
        default: ""
        }
    }

    /// The tabs a server shows until its admin customizes them (the web app's `defaultTabs`).
    static let defaultTabSet: [Rellm_NavigationTab] = [.eventsTab, .postsTab, .mediaTab, .videoTab, .audioTab, .peopleTab, .marketTab, .aboutTab]
}

extension Rellm_NavigationTabStyle {
    static let choosable: [Rellm_NavigationTabStyle] = [
        .navigationTabIconOnly, .navigationTabTextOnly, .navigationTabIconAndTextBelow, .navigationTabIconAndTextRight,
    ]

    var label: String {
        switch self {
        case .navigationTabIconOnly: "Icons only"
        case .navigationTabTextOnly: "Text only"
        case .navigationTabIconAndTextBelow: "Icons with text below"
        case .navigationTabIconAndTextRight: "Icons with text beside"
        default: "Icons only"
        }
    }
}

/// One row in the navigation editor: a tab that opens a built-in page, a post or the viewer's profile.
struct NavigationTabDraft: Identifiable, Equatable, Sendable {
    enum Target: Equatable, Sendable {
        case page(Rellm_NavigationTab)
        case post(String)
        case profile
    }

    let id: UUID
    var target: Target
    var emoji: String
    /// A media icon this editor doesn't change (kept as it was while no emoji is set).
    var iconMediaId: String?
    var title: String
    var path: String

    init(id: UUID = UUID(), target: Target, emoji: String = "", iconMediaId: String? = nil, title: String = "", path: String = "") {
        self.id = id
        self.target = target
        self.emoji = emoji
        self.iconMediaId = iconMediaId
        self.title = title
        self.path = path
    }

    /// Whether the tab shows an image from My Media rather than an emoji (an emoji, if there is one, always wins -- as in the
    /// proto, whose icon is a `oneof`).
    var usesImage: Bool { emoji.trimmingCharacters(in: .whitespaces).isEmpty && iconMediaId != nil }

    /// The tab's icon becomes the picked image: its emoji is dropped, since the two are alternatives.
    mutating func chooseImage(_ mediaId: String) {
        iconMediaId = mediaId
        emoji = ""
    }

    /// Back to an emoji icon (the page's own, for a built-in page; none for a post or the profile, which the person types).
    mutating func useEmoji() {
        iconMediaId = nil
        if case .page(let page) = target { emoji = page.defaultEmoji } else { emoji = "" }
    }

    init(_ tab: Rellm_CustomNavigationTab) {
        let target: Target
        switch tab.target {
        case .tab(let page): target = .page(page)
        case .postID(let id): target = .post(id)
        case .isProfile: target = .profile
        case nil: target = .page(.homeTab)
        }
        var emoji = ""
        var media: String?
        switch tab.icon {
        case .emojiIcon(let value): emoji = value
        case .iconMediaID(let value): media = value
        case nil: break
        }
        self.init(target: target, emoji: emoji, iconMediaId: media, title: tab.hasTitle ? tab.title : "", path: tab.path)
    }

    var proto: Rellm_CustomNavigationTab {
        var tab = Rellm_CustomNavigationTab()
        switch target {
        case .page(let page): tab.tab = page
        case .post(let id): tab.postID = id
        case .profile: tab.isProfile = true
        }
        let emoji = emoji.trimmingCharacters(in: .whitespaces)
        if !emoji.isEmpty {
            tab.emojiIcon = emoji
        } else if let iconMediaId {
            tab.iconMediaID = iconMediaId
        }
        let title = title.trimmingCharacters(in: .whitespaces)
        if !title.isEmpty { tab.title = title }
        let path = path.trimmingCharacters(in: .whitespaces)
        if !path.isEmpty {
            tab.path = path
        } else if case .page(let page) = target {
            tab.path = page.defaultPath
        }
        return tab
    }
}

/// The Theme tab's navigation: tab style, home page and the tabs. Branding colors are separate.
struct NavigationDraft: Equatable, Sendable {
    var style: Rellm_NavigationTabStyle = .navigationTabIconAndTextBelow
    var tabs: [NavigationTabDraft] = []
    var homeTarget: HomeTarget = .home
    var homePostId = ""
    var showEventsStrip = false
    var eventsStripAsRow = false
    var eventsStripMode: Rellm_CalendarDisplayMode = .calendarDisplayWeek
    /// Pinned posts and anything else about the home page this editor doesn't show stay as they were.
    var preservedHome: Rellm_CustomHomePage?
    /// Whether the server has its own tab set (otherwise it follows the defaults).
    var isCustomized = false

    enum HomeTarget: Equatable, Sendable {
        case home
        case page(Rellm_NavigationTab)
        case post
    }

    init() {}

    init(_ configuration: Rellm_ServerConfiguration) {
        guard configuration.hasCustomTabs else {
            // Nothing customized yet: start from the tabs the server shows (saving an *empty* list would remove every tab).
            tabs = Rellm_NavigationTab.defaultTabSet.map {
                NavigationTabDraft(target: .page($0), emoji: $0.defaultEmoji, path: $0.defaultPath)
            }
            return
        }
        let set = configuration.customTabs
        isCustomized = true
        style = set.tabStyle
        tabs = set.tabs.map(NavigationTabDraft.init)
        if set.hasHome {
            preservedHome = set.home
            switch set.home.target {
            case .tab(let page): homeTarget = page == .homeTab ? .home : .page(page)
            case .postID(let id):
                homeTarget = .post
                homePostId = id
            case nil: homeTarget = .home
            }
            showEventsStrip = set.home.showEventsStrip
            eventsStripAsRow = set.home.defaultEventsStripToRow
            eventsStripMode = set.home.defaultEventsStripCalendarDisplayMode
        }
    }

    func apply(to configuration: inout Rellm_ServerConfiguration) {
        var set = Rellm_CustomNavigationTabSet()
        set.tabStyle = style
        set.tabs = tabs.map(\.proto)
        var home = preservedHome ?? Rellm_CustomHomePage()
        switch homeTarget {
        case .home: home.tab = .homeTab
        case .page(let page): home.tab = page
        case .post:
            let id = homePostId.trimmingCharacters(in: .whitespaces)
            if id.isEmpty { home.tab = .homeTab } else { home.postID = id }
        }
        home.showEventsStrip = showEventsStrip
        home.defaultEventsStripToRow = eventsStripAsRow
        home.defaultEventsStripCalendarDisplayMode = eventsStripMode
        set.home = home
        configuration.customTabs = set
    }
}

// MARK: Sign-in and contact

extension Rellm_AuthenticationFeature {
    static let choosable: [Rellm_AuthenticationFeature] = [
        .createAccountWithPassword, .createAccountWithSms, .createAccountWithEmail,
        .loginWithPassword, .loginWithSms, .loginWithEmail,
    ]

    var label: String {
        switch self {
        case .createAccountWithPassword: "Create account with a password"
        case .createAccountWithSms: "Create account with a text message"
        case .createAccountWithEmail: "Create account with email"
        case .loginWithPassword: "Sign in with a password"
        case .loginWithSms: "Sign in with a text message"
        case .loginWithEmail: "Sign in with email"
        default: "Unknown"
        }
    }
}

extension Rellm_PrivateUserStrategy {
    static let choosable: [Rellm_PrivateUserStrategy] = [.accountIsFrozen, .limitedCreepiness, .letMeCreepOnPpl]

    var label: String {
        switch self {
        case .accountIsFrozen: "Private accounts are frozen"
        case .limitedCreepiness: "Limited visibility for private accounts"
        case .letMeCreepOnPpl: "Private accounts stay visible to people who can see their content"
        default: "Private accounts are frozen"
        }
    }
}

extension Rellm_ContactVerificationAPI {
    var label: String {
        switch self {
        case .twilio: "Twilio"
        case .bird: "Bird"
        case .telnyx: "Telnyx"
        default: "Unknown"
        }
    }
}

extension Rellm_EmailVerificationAPI {
    var label: String {
        switch self {
        case .postmark: "Postmark"
        case .sendgrid: "SendGrid"
        case .mailgun: "Mailgun"
        case .stalwart: "Stalwart"
        default: "Unknown"
        }
    }
}

// MARK: CDN

struct CdnDraft: Equatable, Sendable {
    var frontendHost = ""
    var backendHost = ""
    var secureMedia = false
    var mediaIPv4Allowlist = ""
    var mediaIPv6Allowlist = ""
    var cdnGrpc = false

    init() {}

    init(_ configuration: Rellm_ServerConfiguration) {
        guard configuration.hasExternalCdnConfig else { return }
        let cdn = configuration.externalCdnConfig
        frontendHost = cdn.frontendHost
        backendHost = cdn.backendHost
        secureMedia = cdn.secureMedia
        mediaIPv4Allowlist = cdn.hasMediaIpv4Allowlist ? cdn.mediaIpv4Allowlist : ""
        mediaIPv6Allowlist = cdn.hasMediaIpv6Allowlist ? cdn.mediaIpv6Allowlist : ""
        cdnGrpc = cdn.cdnGrpc
    }

    /// Both hosts blank removes the CDN configuration.
    func apply(to configuration: inout Rellm_ServerConfiguration) {
        let frontend = frontendHost.trimmingCharacters(in: .whitespaces)
        let backend = backendHost.trimmingCharacters(in: .whitespaces)
        guard !frontend.isEmpty || !backend.isEmpty else {
            configuration.clearExternalCdnConfig()
            return
        }
        var cdn = Rellm_ExternalCDNConfig()
        cdn.frontendHost = frontend
        cdn.backendHost = backend
        cdn.secureMedia = secureMedia
        cdn.cdnGrpc = cdnGrpc
        let v4 = mediaIPv4Allowlist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !v4.isEmpty { cdn.mediaIpv4Allowlist = v4 }
        let v6 = mediaIPv6Allowlist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !v6.isEmpty { cdn.mediaIpv6Allowlist = v6 }
        configuration.externalCdnConfig = cdn
    }
}

// MARK: Cluster

struct ClusterDraft: Equatable, Sendable {
    var namespaceId = ""
    var conductorHost = ""
    var sharedSecret = ""

    init() {}

    init(_ configuration: Rellm_ServerConfiguration) {
        guard configuration.hasClusterResources else { return }
        namespaceId = configuration.clusterResources.namespaceID
        conductorHost = configuration.clusterResources.conductorHost
        sharedSecret = configuration.clusterResources.clusterSharedSecret
    }

    /// The conductor's live state isn't sent back; the server owns it.
    func apply(to configuration: inout Rellm_ServerConfiguration) {
        var cluster = configuration.hasClusterResources ? configuration.clusterResources : Rellm_ClusterResources()
        cluster.namespaceID = namespaceId.trimmingCharacters(in: .whitespaces)
        cluster.conductorHost = conductorHost.trimmingCharacters(in: .whitespaces)
        cluster.clusterSharedSecret = sharedSecret
        cluster.clearConductorState()
        configuration.clusterResources = cluster
    }
}

// MARK: Federation

/// A host the server federates with, with the two switches every kind of federated server has.
struct FederatedHostDraft: Identifiable, Equatable, Sendable {
    let id = UUID()
    var host = ""
    var configuredByDefault = false
    var pinnedByDefault = false
    /// Mastodon only: the app registered on that server (the secret is write-only; blank keeps the stored one).
    var appId = ""
    var appSecret = ""
    /// Bluesky only.
    var logoUrl = ""
}

struct FederationDraft: Equatable, Sendable {
    var servers: [FederatedHostDraft] = []
    var mastodon: [FederatedHostDraft] = []
    var bluesky: [FederatedHostDraft] = []
    var allowLocalhostAuth = false
    var facebookAppId = ""
    var facebookAppSecret = ""
    var xClientId = ""
    var xClientSecret = ""

    init() {}

    init(_ configuration: Rellm_ServerConfiguration) {
        let info = configuration.federationInfo
        servers = info.servers.map {
            FederatedHostDraft(host: $0.host, configuredByDefault: $0.configuredByDefault, pinnedByDefault: $0.pinnedByDefault)
        }
        mastodon = info.mastodonServers.map {
            FederatedHostDraft(host: $0.domain, configuredByDefault: $0.configuredByDefault, pinnedByDefault: $0.pinnedByDefault, appId: $0.appID)
        }
        bluesky = info.blueskyServers.map {
            FederatedHostDraft(host: $0.host, configuredByDefault: $0.configuredByDefault, pinnedByDefault: $0.pinnedByDefault, logoUrl: $0.hasLogoURL ? $0.logoURL : "")
        }
        allowLocalhostAuth = info.hasUnsecureLocalhostFederatedAuthEnabled && info.unsecureLocalhostFederatedAuthEnabled
        facebookAppId = info.hasFacebookAuthConfig ? info.facebookAuthConfig.appID : ""
        xClientId = info.hasXTwitterAuthConfig ? info.xTwitterAuthConfig.clientID : ""
    }

    func apply(to configuration: inout Rellm_ServerConfiguration) {
        func cleaned(_ drafts: [FederatedHostDraft]) -> [FederatedHostDraft] {
            var seen = Set<String>()
            return drafts.compactMap { draft in
                var draft = draft
                draft.host = draft.host.trimmingCharacters(in: .whitespaces).lowercased()
                guard !draft.host.isEmpty, seen.insert(draft.host).inserted else { return nil }
                return draft
            }
        }
        var info = configuration.federationInfo
        info.servers = cleaned(servers).map { draft in
            var server = Rellm_FederatedServer()
            server.host = draft.host
            if draft.configuredByDefault { server.configuredByDefault = true }
            if draft.pinnedByDefault { server.pinnedByDefault = true }
            return server
        }
        info.mastodonServers = cleaned(mastodon).map { draft in
            var server = Rellm_MastodonServer()
            server.domain = draft.host
            server.appID = draft.appId
            server.appSecret = draft.appSecret // blank: the server keeps the one it has for this domain
            if draft.configuredByDefault { server.configuredByDefault = true }
            if draft.pinnedByDefault { server.pinnedByDefault = true }
            return server
        }
        info.blueskyServers = cleaned(bluesky).map { draft in
            var server = Rellm_BlueskyServer()
            server.host = draft.host
            if draft.configuredByDefault { server.configuredByDefault = true }
            if draft.pinnedByDefault { server.pinnedByDefault = true }
            let logo = draft.logoUrl.trimmingCharacters(in: .whitespaces)
            if !logo.isEmpty { server.logoURL = logo }
            return server
        }
        info.unsecureLocalhostFederatedAuthEnabled = allowLocalhostAuth
        let facebookId = facebookAppId.trimmingCharacters(in: .whitespaces)
        if facebookId.isEmpty {
            info.clearFacebookAuthConfig()
        } else {
            var facebook = Rellm_FacebookAuthConfig()
            facebook.appID = facebookId
            facebook.appSecret = facebookAppSecret // blank keeps the stored secret
            info.facebookAuthConfig = facebook
        }
        let xId = xClientId.trimmingCharacters(in: .whitespaces)
        if xId.isEmpty {
            info.clearXTwitterAuthConfig()
        } else {
            var x = Rellm_XTwitterAuthConfig()
            x.clientID = xId
            x.clientSecret = xClientSecret // blank keeps the stored secret
            info.xTwitterAuthConfig = x
        }
        configuration.federationInfo = info
    }
}

// MARK: Logo

/// The four images a server's logo can have (the web app picks each from the admin's media).
enum LogoSlot: String, CaseIterable, Identifiable, Sendable {
    case square, squareDark, wide, wideDark
    var id: String { rawValue }

    /// The wide logos are wordmarks: their preview is drawn wider.
    var isWide: Bool { self == .wide || self == .wideDark }

    var label: String {
        switch self {
        case .square: "Square"
        case .squareDark: "Square (dark)"
        case .wide: "Wide"
        case .wideDark: "Wide (dark)"
        }
    }

    func mediaId(in logo: Rellm_ServerLogo) -> String? {
        switch self {
        case .square: logo.hasSquareMediaID ? logo.squareMediaID : nil
        case .squareDark: logo.hasSquareMediaIDDark ? logo.squareMediaIDDark : nil
        case .wide: logo.hasWideMediaID ? logo.wideMediaID : nil
        case .wideDark: logo.hasWideMediaIDDark ? logo.wideMediaIDDark : nil
        }
    }

    func set(_ mediaId: String?, in logo: inout Rellm_ServerLogo) {
        switch self {
        case .square: if let mediaId { logo.squareMediaID = mediaId } else { logo.clearSquareMediaID() }
        case .squareDark: if let mediaId { logo.squareMediaIDDark = mediaId } else { logo.clearSquareMediaIDDark() }
        case .wide: if let mediaId { logo.wideMediaID = mediaId } else { logo.clearWideMediaID() }
        case .wideDark: if let mediaId { logo.wideMediaIDDark = mediaId } else { logo.clearWideMediaIDDark() }
        }
    }
}
