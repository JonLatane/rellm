import Foundation
import SwiftProtobuf

// What anyone -- signed in or not, admin or not -- may read about a server: exactly what the web app's Server Information page
// shows an anonymous visitor, no more. That page has five read-only tabs for such a reader -- About, Theme, Settings, Federation
// and CDN -- and `ServerInfoSummary` turns one `GetServerConfiguration` answer (+ `GetServiceVersion` + the admins) into those
// tabs' sections of rows with the web app's own headings and labels, so the native pages for every kind of reader draw the same
// facts and the logic stays testable on Linux. (The web app hides its Sign In & Contact, Market and Cluster tabs from non-admins,
// and so does this: nothing here says anything the web page doesn't. Left out of the Theme tab: the "Calculated Color Meta"
// breakdown and the custom CSS demo; left out of the CDN tab: its generated DNS setup steps.)

struct ServerInfoSummary: Equatable, Sendable {
    struct Row: Equatable, Sendable, Identifiable {
        var label: String
        var value: String
        /// Identifiers and hosts are drawn in a monospaced font and can be selected/copied.
        var isCode = false
        var id: String { label + "\u{1F}" + value }
    }

    struct Section: Equatable, Sendable, Identifiable {
        var id: String
        /// The web page's tab the section belongs to ("About", "Theme", "Settings", "Federation", "CDN").
        var tab: String
        /// The section's heading; empty for the description, which the web page shows without one.
        var title: String
        var rows: [Row]
        /// The server's own Markdown (description, policies), drawn instead of rows.
        var markdown: String?
        /// A square logo's media ID (the Theme tab's "Server Image"), for the page to draw.
        var imageMediaId: String?

        init(id: String, tab: String, title: String, rows: [Row] = [], markdown: String? = nil, imageMediaId: String? = nil) {
            self.id = id
            self.tab = tab
            self.title = title
            self.rows = rows
            self.markdown = markdown
            self.imageMediaId = imageMediaId
        }
    }

    /// The server's version (`GetServiceVersion`), nil when it could not be read.
    var version: String?
    var sections: [Section]

    static let tabs = ["About", "Theme", "Settings", "Federation", "CDN"]

    /// `admins` is the people the About tab lists as admins (nil: they could not be read).
    init(configuration: Rellm_ServerConfiguration, host: String, version: String?, admins: [String]?) {
        let info = configuration.serverInfo
        self.version = version.flatMap { $0.isEmpty ? nil : $0 }
        var sections: [Section] = []

        // About: name, short name, version, description, policies, admins.
        var about = [Row(label: "Name", value: info.hasName && !info.name.isEmpty ? info.name : host)]
        if info.hasShortName, !info.shortName.isEmpty { about.append(Row(label: "Short Name", value: info.shortName)) }
        if let version = self.version { about.append(Row(label: "Version", value: "v" + version, isCode: true)) }
        sections.append(Section(id: "about", tab: "About", title: "About", rows: about))
        if info.hasDescription_p, !info.description_p.isEmpty {
            sections.append(Section(id: "description", tab: "About", title: "", markdown: info.description_p))
        }
        if info.hasPrivacyPolicy, !info.privacyPolicy.isEmpty {
            sections.append(Section(id: "privacy-policy", tab: "About", title: "Privacy Policy", markdown: info.privacyPolicy))
        }
        if info.hasMediaPolicy, !info.mediaPolicy.isEmpty {
            sections.append(Section(id: "media-policy", tab: "About", title: "Media Policy", markdown: info.mediaPolicy))
        }
        let adminRows: [Row]
        if let admins {
            adminRows = admins.isEmpty ? [Row(label: "No admins found.", value: "")] : admins.map { Row(label: $0, value: "") }
        } else {
            adminRows = [Row(label: "Couldn't load admins.", value: "")]
        }
        sections.append(Section(id: "admins", tab: "About", title: "Admins", rows: adminRows))

        sections += Self.theme(configuration)
        sections += Self.settings(configuration)
        sections += Self.federation(configuration)
        sections.append(Self.cdn(configuration))
        self.sections = sections
    }

    func section(_ id: String) -> Section? { sections.first { $0.id == id } }

    // MARK: Theme

    private static func theme(_ configuration: Rellm_ServerConfiguration) -> [Section] {
        let info = configuration.serverInfo
        let primaryArgb = ServerColorField.primary.argb(in: info.colors)
        let navArgb = ServerColorField.navigation.argb(in: info.colors)
        let primary = primaryArgb.map { ColorMeta(argb: $0) } ?? .neutral
        let nav = navArgb.map { ColorMeta(argb: $0) } ?? .neutral
        let accent = ServerTheme(primary: primary, nav: nav, darkMode: false).accentColor

        let square = LogoSlot.square.mediaId(in: info.logo)
        var sections = [
            Section(id: "theme-image", tab: "Theme", title: "Server Image",
                    rows: square == nil ? [Row(label: "No server image set.", value: "")] : [], imageMediaId: square),
            Section(id: "theme-colors", tab: "Theme", title: "Colors", rows: [
                Row(label: "Primary Color", value: primaryArgb.map(ServerColorValue.hex(fromArgb:)) ?? primary.color, isCode: true),
                Row(label: "Navigation Color", value: navArgb.map(ServerColorValue.hex(fromArgb:)) ?? nav.color, isCode: true),
                Row(label: "Calculated Accent Color", value: accent, isCode: true),
            ]),
        ]

        // Navigation Tabs: Home, then each tab's icon and title (the server's own, else the page's name), then the tab style.
        let draft = NavigationDraft(configuration)
        var tabs = [Row(label: "Home", value: "")]
        for tab in draft.tabs {
            let title: String
            switch tab.target {
            case .page(let page): title = tab.title.isEmpty ? page.label : tab.title
            case .post: title = tab.title.isEmpty ? "Post" : tab.title
            case .profile: title = tab.title.isEmpty ? "Profile" : tab.title
            }
            let icon = tab.usesImage ? "🖼" : tab.emoji
            tabs.append(Row(label: icon.isEmpty ? title : icon + " " + title, value: ""))
        }
        tabs.append(Row(label: "Tab Style", value: tabStyleText(draft.style)))
        sections.append(Section(id: "theme-tabs", tab: "Theme", title: "Navigation Tabs", rows: tabs))
        sections.append(Section(id: "theme-countabilibar", tab: "Theme", title: "Countabilibar", rows: [
            Row(label: "Enable Countabilibar", value: yesNo(!(info.hasDisableCountabilibar && info.disableCountabilibar))),
        ]))
        return sections
    }

    // MARK: Settings

    private static func settings(_ configuration: Rellm_ServerConfiguration) -> [Section] {
        var sections: [Section] = []
        for set in PermissionSet.allCases {
            let list = set.permissions(in: configuration)
            sections.append(Section(id: "permissions-" + set.rawValue, tab: "Settings", title: Self.permissionTitle(set),
                                    rows: list.isEmpty ? [Row(label: "None.", value: "")] : list.map { Row(label: $0.label, value: "") }))
        }

        // Search: the switch, the model and the notes the web page prints under them.
        let search = configuration.searchSettings
        let hasSearch = configuration.hasSearchSettings
        let enabled = hasSearch ? search.semanticSearchEnabled : true
        let selected = search.availableModels.first { $0.id == search.embeddingModel }
        let modelName = selected?.name ?? (search.embeddingModel.isEmpty ? "—" : search.embeddingModel)
        var searchRows = [Row(label: "Semantic Search", value: yesNo(enabled)), Row(label: "Embedding Model", value: modelName)]
        if let selected {
            searchRows.append(Row(label: "\(selected.description_p) (\(selected.downloadMegabytes) MB download, ~\(selected.memoryMegabytes) MB RAM, \(selected.multilingual ? "multilingual" : "English only").)", value: ""))
        }
        searchRows.append(Row(label: search.embeddingServiceAvailable
            ? "The model is run by this cluster's embedding service, one model for every server in the cluster, so it can't be chosen here."
            : "No embedding service is configured for this server, so search is plain full-text until the embeddings service is deployed.", value: ""))
        sections.append(Section(id: "search", tab: "Settings", title: "Search", rows: searchRows))

        for kind in [FeatureKind.people, .media, .posts, .events, .groups] { sections.append(feature(kind, configuration)) }
        return sections
    }

    private static func feature(_ kind: FeatureKind, _ configuration: Rellm_ServerConfiguration) -> Section {
        let draft = FeatureDraft(configuration, kind: kind)
        var rows = [
            Row(label: "Moderation", value: moderationText(draft.defaultModeration)),
            Row(label: "Visibility", value: visibilityText(draft.defaultVisibility)),
        ]
        if kind != .media {
            rows.append(Row(label: "Alias (Singular)", value: draft.aliasSingular.isEmpty ? "—" : draft.aliasSingular))
            rows.append(Row(label: "Alias (Plural)", value: draft.aliasPlural.isEmpty ? "—" : draft.aliasPlural))
        }
        if kind == .posts || kind == .events { rows.append(Row(label: "Enable Replies", value: yesNo(draft.enableReplies))) }
        if kind == .posts {
            rows.append(Row(label: "Default Feed", value: sortText(draft.defaultSort)))
            rows.append(Row(label: "Count Stars Without an Account (Posts and Events)", value: yesNo(draft.anonymousStars)))
        }
        if kind == .events {
            rows.append(Row(label: "Calendar Lookback (Days)", value: draft.calendarLookbackDays.isEmpty ? "—" : draft.calendarLookbackDays))
            rows.append(Row(label: "Default Calendar Display Mode", value: calendarText(draft.calendarDisplayMode)))
            rows.append(Row(label: "Show Started/Long Events by Default", value: yesNo(draft.showStartedOrLongEventsByDefault)))
        }
        if kind == .media {
            let media = configuration.mediaSettings
            rows.append(Row(label: "Licensed Media Visible Globally", value: yesNo(draft.licensedMediaVisibleGlobally)))
            rows.append(Row(label: "Block CORS Anonymous Media Access", value: yesNo(draft.blockCorsAnonymousMediaAccess)))
            rows.append(Row(label: "HLS Video Streaming", value: yesNo(draft.hlsStreamingEnabled)))
            rows.append(Row(label: "Generate Link Preview Images", value: yesNo(!draft.disableLinkPreviewImages)))
            rows.append(Row(label: "Prefer Metadata for Link Preview Images", value: yesNo(draft.preferMetadataForLinkPreviewImages)))
            rows.append(Row(label: "Default User Media Allocation", value: bytesText(draft.defaultUserAllocationBytes)))
            rows.append(Row(label: "Server Media Allocation", value: bytesText(draft.serverAllocationBytes)))
            rows.append(Row(label: "Server Media Usage", value: bytesText(media.serverMediaUsageBytes)))
            rows.append(Row(label: "Server Media Usage Calculated At",
                            value: media.hasServerMediaUsageCalculatedAt ? momentText(media.serverMediaUsageCalculatedAt.seconds) : "—"))
            rows.append(Row(label: "Server Object Storage Usage", value: bytesText(media.serverObjectStorageUsageBytes)))
            rows.append(Row(label: "Server Object Storage Usage Calculated At",
                            value: media.hasServerObjectStorageUsageCalculatedAt ? momentText(media.serverObjectStorageUsageCalculatedAt.seconds) : "—"))
        }
        return Section(id: "feature-" + kind.rawValue, tab: "Settings", title: kind.label, rows: rows)
    }

    // MARK: Federation

    private static func federation(_ configuration: Rellm_ServerConfiguration) -> [Section] {
        let draft = FederationDraft(configuration)
        func flags(_ host: FederatedHostDraft) -> [String] {
            [host.configuredByDefault ? "Added by Default" : nil, host.pinnedByDefault ? "Enabled by Default" : nil].compactMap { $0 }
        }
        let servers = draft.servers.isEmpty
            ? [Row(label: "This server doesn't federate with any other servers.", value: "")]
            : draft.servers.map { Row(label: $0.host, value: flags($0).isEmpty ? "—" : flags($0).joined(separator: ", "), isCode: false) }
        let mastodon = draft.mastodon.isEmpty
            ? [Row(label: "No Mastodon instances are configured.", value: "")]
            : draft.mastodon.map { host in
                Row(label: host.host, value: ([host.appId.isEmpty ? "App ID not set" : "App ID: " + host.appId] + flags(host)).joined(separator: ", "))
            }
        let bluesky = draft.bluesky.isEmpty
            ? [Row(label: "No Bluesky servers are configured.", value: "")]
            : draft.bluesky.map { Row(label: $0.host, value: flags($0).isEmpty ? "—" : flags($0).joined(separator: ", ")) }
        return [
            Section(id: "federation-servers", tab: "Federation", title: "Federated Servers", rows: servers),
            Section(id: "federation-developer", tab: "Federation", title: "Developer Access", rows: [
                Row(label: "Allow federated sign-in to http://localhost", value: yesNo(draft.allowLocalhostAuth)),
            ]),
            Section(id: "federation-mastodon", tab: "Federation", title: "Mastodon Servers", rows: mastodon),
            Section(id: "federation-bluesky", tab: "Federation", title: "Bluesky Servers", rows: bluesky),
            Section(id: "federation-facebook", tab: "Federation", title: "Facebook Authentication Configuration", rows: [
                Row(label: "App ID", value: draft.facebookAppId.isEmpty ? "Not set." : draft.facebookAppId, isCode: !draft.facebookAppId.isEmpty),
            ]),
            Section(id: "federation-x", tab: "Federation", title: "X (Twitter) Authentication Configuration", rows: [
                Row(label: "Client ID", value: draft.xClientId.isEmpty ? "Not set." : draft.xClientId, isCode: !draft.xClientId.isEmpty),
            ]),
        ]
    }

    // MARK: CDN

    private static func cdn(_ configuration: Rellm_ServerConfiguration) -> Section {
        let hasCdn = configuration.hasExternalCdnConfig
        let cdn = CdnDraft(configuration)
        return Section(id: "cdn", tab: "CDN", title: "CDN", rows: [
            Row(label: "External CDN HTTP Support", value: yesNo(hasCdn)),
            Row(label: "Frontend Host", value: hasCdn && !cdn.frontendHost.isEmpty ? cdn.frontendHost : "—", isCode: hasCdn && !cdn.frontendHost.isEmpty),
            Row(label: "Backend Host", value: hasCdn && !cdn.backendHost.isEmpty ? cdn.backendHost : "—", isCode: hasCdn && !cdn.backendHost.isEmpty),
            Row(label: "External CDN gRPC Support", value: yesNo(hasCdn && cdn.cdnGrpc)),
        ])
    }

    // MARK: Words

    static func yesNo(_ value: Bool) -> String { value ? "Yes" : "No" }

    static func permissionTitle(_ set: PermissionSet) -> String {
        switch set {
        case .anonymous: "Anonymous User Permissions"
        case .standard: "Default User Permissions"
        case .basic: "Basic User Permissions"
        }
    }

    /// The Theme tab's wording for the tab style.
    static func tabStyleText(_ style: Rellm_NavigationTabStyle) -> String {
        switch style {
        case .navigationTabTextOnly: "Text Only"
        case .navigationTabIconAndTextBelow: "Icon + Text (Below)"
        case .navigationTabIconAndTextRight: "Icon + Text (Right)"
        default: "Icon Only"
        }
    }

    static func moderationText(_ moderation: Rellm_Moderation) -> String {
        switch moderation {
        case .unmoderated: "Unmoderated"
        case .pending: "Pending"
        case .approved: "Approved"
        case .rejected: "Rejected"
        default: "Unknown"
        }
    }

    static func visibilityText(_ visibility: Rellm_Visibility) -> String {
        switch visibility {
        case .private: "Private"
        case .limited: "Limited"
        case .serverPublic: "Server Public"
        case .globalPublic: "Global Public"
        case .direct: "Direct"
        case .licensed: "Licensed"
        default: "Unknown"
        }
    }

    static func sortText(_ sort: Rellm_DefaultPostsSort) -> String {
        switch sort {
        case .popular: "Recently Popular Posts"
        case .following: "Following Posts"
        default: "Recent Posts"
        }
    }

    static func calendarText(_ mode: Rellm_CalendarDisplayMode) -> String {
        switch mode {
        case .calendarDisplayDay: "Day"
        case .calendarDisplayMonth: "Month"
        default: "Week"
        }
    }

    /// The web page's `ByteFormat.formatBytes`: "512 B", "12.4 KB", "1 MB", "1.5 GB" -- binary units, one decimal, a whole number without ".0".
    static func bytesText(_ bytes: UInt64) -> String {
        let units: [(name: String, size: UInt64)] = [("GB", 1 << 30), ("MB", 1 << 20), ("KB", 1 << 10)]
        guard let unit = units.first(where: { bytes >= $0.size }) else { return "\(bytes) B" }
        let tenths = (Double(bytes) / Double(unit.size) * 10).rounded()
        let whole = tenths / 10
        let text = tenths.truncatingRemainder(dividingBy: 10) == 0 ? String(Int(whole)) : String(format: "%.1f", whole)
        return "\(text) \(unit.name)"
    }

    /// "2026-12-19 14:03 UTC" -- UTC, so the same facts read the same everywhere (the web page prints the reader's local time).
    static func momentText(_ seconds: Int64) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(seconds)))
        return String(format: "%04ld-%02ld-%02ld %02ld:%02ld UTC", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
    }
}

extension RellmDataSource {
    /// The server's version (`GetServiceVersion`); public.
    func serviceVersion() async throws -> String {
        let response: Rellm_GetServiceVersionResponse = try await call("GetServiceVersion", Google_Protobuf_Empty())
        return response.version
    }

    /// The admins in the first page of the server's people, as the web app's About tab lists them: "Real Name (@username)".
    func serverAdminNames() async throws -> [String] {
        let response: Rellm_GetUsersResponse = try await call("GetUsers", Rellm_GetUsersRequest())
        return response.users.filter { $0.permissions.contains(.admin) }.map { user in
            user.realName.isEmpty ? "@" + user.username : "\(user.realName) (@\(user.username))"
        }
    }
}
