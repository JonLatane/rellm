import Foundation
import SwiftProtobuf

// What anyone -- signed in or not, admin or not -- may read about a server: the web app's Server Information page shows an
// anonymous visitor its About, Theme, Settings, Federation and CDN tabs read-only, and the server also sends the public halves
// of its sign-in, Market and push settings (the secrets come back blank or are left out). `ServerInfoSummary` turns one
// `GetServerConfiguration` answer (+ `GetServiceVersion` + the admins) into plain sections of rows, so the native pages for
// every kind of reader draw the same facts and the logic stays testable on Linux.
//
// Order is deliberate: what a person most needs to know about *connecting* to a server (its version, its CDN, its navigation, its
// public keys and app IDs) comes first; the settings an admin can change follow, in the web app's tab order.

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
        var title: String
        /// A sentence about what the section is for (or a hint when it is empty).
        var footer: String?
        var rows: [Row]
    }

    /// Markdown shown under the sections: the server's own words.
    var description: String?
    var privacyPolicy: String?
    var mediaPolicy: String?
    /// The server's version (`GetServiceVersion`), nil when it could not be read.
    var version: String?
    var sections: [Section]

    init(configuration: Rellm_ServerConfiguration, host: String, version: String?, admins: [String] = []) {
        let info = configuration.serverInfo
        self.version = version.flatMap { $0.isEmpty ? nil : $0 }
        description = info.hasDescription_p && !info.description_p.isEmpty ? info.description_p : nil
        privacyPolicy = info.hasPrivacyPolicy && !info.privacyPolicy.isEmpty ? info.privacyPolicy : nil
        mediaPolicy = info.hasMediaPolicy && !info.mediaPolicy.isEmpty ? info.mediaPolicy : nil
        var sections: [Section] = []

        // Server: name, version, host.
        var server: [Row] = [Row(label: "Name", value: info.hasName && !info.name.isEmpty ? info.name : host)]
        if info.hasShortName, !info.shortName.isEmpty { server.append(Row(label: "Short name", value: info.shortName)) }
        server.append(Row(label: "Version", value: self.version.map { "v" + $0 } ?? "Unavailable", isCode: self.version != nil))
        server.append(Row(label: "Server", value: host, isCode: true))
        sections.append(Section(id: "server", title: "Server", footer: nil, rows: server))

        sections.append(Self.connection(configuration, host: host))
        sections.append(Self.navigation(configuration))
        sections.append(Self.publicKeys(configuration))
        sections.append(Self.signIn(configuration))
        sections.append(Self.market(configuration))
        if !admins.isEmpty {
            sections.append(Section(id: "admins", title: "Admins", footer: nil, rows: admins.map { Row(label: $0, value: "") }))
        }
        for kind in FeatureKind.allCases { sections.append(Self.feature(kind, configuration)) }
        sections.append(Self.search(configuration))
        for set in PermissionSet.allCases { sections.append(Self.permissions(set, configuration)) }
        sections.append(Self.federation(configuration))
        sections.append(Self.theme(configuration))
        self.sections = sections
    }

    func section(_ id: String) -> Section? { sections.first { $0.id == id } }

    // MARK: Connection and CDN

    private static func connection(_ configuration: Rellm_ServerConfiguration, host: String) -> Section {
        guard configuration.hasExternalCdnConfig,
              !configuration.externalCdnConfig.frontendHost.isEmpty || !configuration.externalCdnConfig.backendHost.isEmpty
        else {
            return Section(id: "cdn", title: "Connection and CDN",
                           footer: "This server isn't behind a CDN: apps and browsers talk to \(host) directly.",
                           rows: [Row(label: "CDN", value: "Not used")])
        }
        let cdn = CdnDraft(configuration)
        var rows = [
            Row(label: "CDN", value: "In front of this server"),
            Row(label: "Frontend host", value: cdn.frontendHost.isEmpty ? "—" : cdn.frontendHost, isCode: !cdn.frontendHost.isEmpty),
            Row(label: "Backend host", value: cdn.backendHost.isEmpty ? "—" : cdn.backendHost, isCode: !cdn.backendHost.isEmpty),
            Row(label: "gRPC through the CDN", value: yesNo(cdn.cdnGrpc)),
            Row(label: "Secure media", value: yesNo(cdn.secureMedia)),
        ]
        if !cdn.mediaIPv4Allowlist.isEmpty { rows.append(Row(label: "Media allowed from (IPv4)", value: cdn.mediaIPv4Allowlist, isCode: true)) }
        if !cdn.mediaIPv6Allowlist.isEmpty { rows.append(Row(label: "Media allowed from (IPv6)", value: cdn.mediaIPv6Allowlist, isCode: true)) }
        return Section(id: "cdn", title: "Connection and CDN",
                       footer: "The frontend host is the address people visit; the backend host is where the server really runs. Apps ask the frontend host at /backend_host which backend to use.",
                       rows: rows)
    }

    // MARK: Navigation

    private static func navigation(_ configuration: Rellm_ServerConfiguration) -> Section {
        let nav = NavigationDraft(configuration)
        var rows = [Row(label: "Tab style", value: nav.style.label)]
        switch nav.homeTarget {
        case .home: rows.append(Row(label: "Home page", value: "Home feed"))
        case .page(let page): rows.append(Row(label: "Home page", value: page.label))
        case .post: rows.append(Row(label: "Home page", value: "A post", isCode: false))
        }
        for tab in nav.tabs {
            let name: String
            let destination: String
            switch tab.target {
            case .page(let page):
                name = tab.title.isEmpty ? page.label : tab.title
                destination = tab.path.isEmpty ? page.defaultPath : tab.path
            case .post(let id):
                name = tab.title.isEmpty ? "A post" : tab.title
                destination = tab.path.isEmpty ? "post " + id : tab.path
            case .profile:
                name = tab.title.isEmpty ? "Profile" : tab.title
                destination = tab.path
            }
            let icon = tab.usesImage ? "🖼" : tab.emoji
            rows.append(Row(label: icon.isEmpty ? name : icon + " " + name, value: destination.isEmpty ? "" : "/" + destination.trimmingCharacters(in: CharacterSet(charactersIn: "/")), isCode: true))
        }
        return Section(id: "navigation", title: "Navigation",
                       footer: nav.isCustomized ? "This server has its own set of tabs." : "This server shows the default tabs.",
                       rows: rows)
    }

    // MARK: Public keys and app IDs

    private static func publicKeys(_ configuration: Rellm_ServerConfiguration) -> Section {
        var rows: [Row] = []
        if configuration.hasWebPushConfig, !configuration.webPushConfig.publicVapidKey.isEmpty {
            rows.append(Row(label: "Web Push public key (VAPID)", value: configuration.webPushConfig.publicVapidKey, isCode: true))
        }
        let federation = configuration.federationInfo
        if federation.hasFacebookAuthConfig, !federation.facebookAuthConfig.appID.isEmpty {
            rows.append(Row(label: "Facebook app ID", value: federation.facebookAuthConfig.appID, isCode: true))
        }
        if federation.hasXTwitterAuthConfig, !federation.xTwitterAuthConfig.clientID.isEmpty {
            rows.append(Row(label: "X (Twitter) client ID", value: federation.xTwitterAuthConfig.clientID, isCode: true))
        }
        for mastodon in federation.mastodonServers where !mastodon.appID.isEmpty {
            rows.append(Row(label: "Mastodon app ID · \(mastodon.domain)", value: mastodon.appID, isCode: true))
        }
        let market = configuration.marketSettings
        if market.hasAppleConfig, !market.appleConfig.appleBundleID.isEmpty {
            rows.append(Row(label: "App Store bundle ID", value: market.appleConfig.appleBundleID, isCode: true))
        }
        return Section(id: "public-keys", title: "Public keys and app IDs",
                       footer: rows.isEmpty
                           ? "This server publishes no public keys or app IDs."
                           : "Identifiers that are meant to be public. The matching secrets and private keys never leave the server.",
                       rows: rows)
    }

    // MARK: Sign-in and contact (the public half)

    private static func signIn(_ configuration: Rellm_ServerConfiguration) -> Section {
        var rows: [Row] = []
        let features = configuration.authenticationFeatures
        for feature in Rellm_AuthenticationFeature.choosable where features.contains(feature) {
            rows.append(Row(label: feature.label, value: "On"))
        }
        if features.isEmpty { rows.append(Row(label: "Sign-in", value: "Password")) }
        rows.append(Row(label: "Private accounts", value: configuration.privateUserStrategy.label))
        let protocols = configuration.supportedContactProtocols
        rows.append(Row(label: "Text messages (SMS)", value: yesNo(protocols.contains(.tel))))
        rows.append(Row(label: "Email", value: yesNo(protocols.contains(.mailto))))
        if !configuration.availableVerificationApis.isEmpty {
            rows.append(Row(label: "Phone verification", value: configuration.availableVerificationApis.map(\.label).joined(separator: ", ")))
        }
        if !configuration.availableEmailApis.isEmpty {
            rows.append(Row(label: "Email delivery", value: configuration.availableEmailApis.map(\.label).joined(separator: ", ")))
        }
        return Section(id: "sign-in", title: "Sign-in and contact",
                       footer: "How people can create accounts and sign in here.", rows: rows)
    }

    // MARK: Market

    private static func market(_ configuration: Rellm_ServerConfiguration) -> Section {
        let market = configuration.marketSettings
        return Section(id: "market", title: "Market", footer: nil, rows: [
            Row(label: "Market", value: market.enabled ? "Open" : "Closed"),
            Row(label: "Card payments (Stripe)", value: market.stripeConfigured ? "Available" : "Not set up"),
            Row(label: "App Store purchases", value: market.appleConfigured ? "Available" : "Not set up"),
        ])
    }

    // MARK: Features

    private static func feature(_ kind: FeatureKind, _ configuration: Rellm_ServerConfiguration) -> Section {
        let draft = FeatureDraft(configuration, kind: kind)
        var rows = [
            Row(label: "Shown in the app", value: yesNo(draft.visible)),
            Row(label: "New content: moderation", value: moderationText(draft.defaultModeration)),
            Row(label: "New content: visibility", value: visibilityText(draft.defaultVisibility)),
        ]
        if kind != .media {
            rows.append(Row(label: "Name (singular)", value: draft.aliasSingular.isEmpty ? "—" : draft.aliasSingular))
            rows.append(Row(label: "Name (plural)", value: draft.aliasPlural.isEmpty ? "—" : draft.aliasPlural))
        }
        if kind == .posts || kind == .events { rows.append(Row(label: "Replies", value: yesNo(draft.enableReplies))) }
        if kind == .posts { rows.append(Row(label: "Default feed", value: sortText(draft.defaultSort))) }
        if kind == .events {
            rows.append(Row(label: "Calendar lookback (days)", value: draft.calendarLookbackDays.isEmpty ? "—" : draft.calendarLookbackDays))
            rows.append(Row(label: "Default calendar view", value: calendarText(draft.calendarDisplayMode)))
            rows.append(Row(label: "Started/long events shown by default", value: yesNo(draft.showStartedOrLongEventsByDefault)))
        }
        if kind == .media {
            rows.append(Row(label: "Storage per user", value: bytesText(draft.defaultUserAllocationBytes)))
            rows.append(Row(label: "Storage for the server", value: bytesText(draft.serverAllocationBytes)))
            let media = configuration.mediaSettings
            rows.append(Row(label: "Media in use", value: bytesText(media.serverMediaUsageBytes)))
            rows.append(Row(label: "Object storage in use", value: bytesText(media.serverObjectStorageUsageBytes)))
            rows.append(Row(label: "HLS video streaming", value: yesNo(draft.hlsStreamingEnabled)))
            rows.append(Row(label: "Licensed media visible to everyone", value: yesNo(draft.licensedMediaVisibleGlobally)))
            rows.append(Row(label: "Anonymous cross-origin media blocked", value: yesNo(draft.blockCorsAnonymousMediaAccess)))
            rows.append(Row(label: "Link preview images", value: yesNo(!draft.disableLinkPreviewImages)))
            rows.append(Row(label: "Prefer a page's own preview image", value: yesNo(draft.preferMetadataForLinkPreviewImages)))
        }
        return Section(id: "feature-" + kind.rawValue, title: kind.label, footer: nil, rows: rows)
    }

    private static func search(_ configuration: Rellm_ServerConfiguration) -> Section {
        let search = configuration.searchSettings
        var rows = [Row(label: "Semantic search", value: search.semanticSearchEnabled ? (search.embeddingServiceAvailable ? "On" : "On, but no embedding service is running") : "Off")]
        if !search.embeddingModel.isEmpty {
            let name = search.availableModels.first { $0.id == search.embeddingModel }?.name ?? search.embeddingModel
            rows.append(Row(label: "Embedding model", value: name))
        }
        return Section(id: "search", title: "Search", footer: nil, rows: rows)
    }

    private static func permissions(_ set: PermissionSet, _ configuration: Rellm_ServerConfiguration) -> Section {
        let list = set.permissions(in: configuration)
        return Section(id: "permissions-" + set.rawValue, title: set.label, footer: nil,
                       rows: list.isEmpty ? [Row(label: "None", value: "")] : list.map { Row(label: $0.label, value: "") })
    }

    // MARK: Federation

    private static func federation(_ configuration: Rellm_ServerConfiguration) -> Section {
        let draft = FederationDraft(configuration)
        func flags(_ host: FederatedHostDraft) -> String {
            [host.configuredByDefault ? "added by default" : nil, host.pinnedByDefault ? "enabled by default" : nil]
                .compactMap { $0 }.joined(separator: ", ")
        }
        var rows: [Row] = []
        for host in draft.servers { rows.append(Row(label: "Rellm · " + host.host, value: flags(host), isCode: false)) }
        for host in draft.mastodon { rows.append(Row(label: "Mastodon · " + host.host, value: flags(host))) }
        for host in draft.bluesky { rows.append(Row(label: "Bluesky · " + host.host, value: flags(host))) }
        rows.append(Row(label: "Federated sign-in to http://localhost", value: yesNo(draft.allowLocalhostAuth)))
        return Section(id: "federation", title: "Federation",
                       footer: "Servers this one federates with, and which of them apps add or switch on by default.", rows: rows)
    }

    // MARK: Theme

    private static func theme(_ configuration: Rellm_ServerConfiguration) -> Section {
        let info = configuration.serverInfo
        var rows: [Row] = []
        for field in ServerColorField.allCases {
            if let argb = field.argb(in: info.colors) { rows.append(Row(label: field.label + " color", value: ServerColorValue.hex(fromArgb: argb), isCode: true)) }
        }
        for slot in LogoSlot.allCases where slot.mediaId(in: info.logo) != nil {
            rows.append(Row(label: slot.label + " logo", value: "Set"))
        }
        rows.append(Row(label: "Countabilibar", value: yesNo(!(info.hasDisableCountabilibar && info.disableCountabilibar))))
        return Section(id: "theme", title: "Theme", footer: nil, rows: rows)
    }

    // MARK: Words

    static func yesNo(_ value: Bool) -> String { value ? "Yes" : "No" }

    static func moderationText(_ moderation: Rellm_Moderation) -> String {
        switch moderation {
        case .unmoderated: "Unmoderated"
        case .pending: "Held for approval"
        case .approved: "Approved"
        case .rejected: "Rejected"
        default: "Unmoderated"
        }
    }

    static func visibilityText(_ visibility: Rellm_Visibility) -> String {
        switch visibility {
        case .private: "Private"
        case .limited: "Limited"
        case .serverPublic: "Server public"
        case .globalPublic: "Global public"
        default: "Server public"
        }
    }

    static func sortText(_ sort: Rellm_DefaultPostsSort) -> String {
        switch sort {
        case .popular: "Popular"
        case .following: "Following"
        default: "Recent"
        }
    }

    static func calendarText(_ mode: Rellm_CalendarDisplayMode) -> String {
        switch mode {
        case .calendarDisplayDay: "Day"
        case .calendarDisplayMonth: "Month"
        default: "Week"
        }
    }

    static func bytesText(_ bytes: UInt64) -> String {
        let shown = ByteUnit.display(bytes)
        return "\(shown.text) \(shown.unit.rawValue)"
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
