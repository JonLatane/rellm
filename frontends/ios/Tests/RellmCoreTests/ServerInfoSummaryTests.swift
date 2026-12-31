import XCTest

@testable import RellmCore

/// `ServerInfoSummary` shows a non-admin exactly what the web app's Server Information page does: its About, Theme, Settings,
/// Federation and CDN tabs, with the web page's headings and labels.
final class ServerInfoSummaryTests: XCTestCase {
    private func summary(_ config: Rellm_ServerConfiguration = Rellm_ServerConfiguration(), version: String? = "1", admins: [String]? = []) -> ServerInfoSummary {
        ServerInfoSummary(configuration: config, host: "h.example", version: version, admins: admins)
    }

    private func values(_ section: ServerInfoSummary.Section?) -> [String: String] {
        Dictionary((section?.rows ?? []).map { ($0.label, $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    func testSectionsFollowTheWebPagesTabs() {
        let tabs = summary().sections.map(\.tab)
        XCTAssertEqual(tabs, tabs.sorted { ServerInfoSummary.tabs.firstIndex(of: $0)! < ServerInfoSummary.tabs.firstIndex(of: $1)! })
        XCTAssertEqual(Set(tabs), Set(ServerInfoSummary.tabs))
        XCTAssertEqual(summary().sections.first?.id, "about")
    }

    func testAboutShowsNameShortNameAndVersion() {
        var config = Rellm_ServerConfiguration()
        config.serverInfo.name = "Oak City"
        config.serverInfo.shortName = "Oak"
        let about = values(summary(config, version: "0.9.4-abc").section("about"))
        XCTAssertEqual(about["Name"], "Oak City")
        XCTAssertEqual(about["Short Name"], "Oak")
        XCTAssertEqual(about["Version"], "v0.9.4-abc")
        XCTAssertEqual(summary(config, version: "0.9.4-abc").version, "0.9.4-abc")
    }

    func testAnUnreadableVersionIsLeftOutAsOnTheWebPage() {
        let built = summary(version: nil)
        XCTAssertNil(built.version)
        XCTAssertNil(values(built.section("about"))["Version"])
        XCTAssertEqual(values(built.section("about"))["Name"], "h.example")
    }

    func testDescriptionAndPoliciesAreOnlyShownWhenSet() {
        var config = Rellm_ServerConfiguration()
        config.serverInfo.description_p = "About us"
        config.serverInfo.privacyPolicy = "Privacy"
        let built = summary(config)
        XCTAssertEqual(built.section("description")?.markdown, "About us")
        XCTAssertEqual(built.section("description")?.title, "")
        XCTAssertEqual(built.section("privacy-policy")?.markdown, "Privacy")
        XCTAssertNil(built.section("media-policy"))
        XCTAssertNil(summary().section("description"))
    }

    func testAdminsCanBeListedEmptyOrUnreadable() {
        XCTAssertEqual(summary(admins: ["Jon (@jon)"]).section("admins")?.rows.map(\.label), ["Jon (@jon)"])
        XCTAssertEqual(summary(admins: []).section("admins")?.rows.map(\.label), ["No admins found."])
        XCTAssertEqual(summary(admins: nil).section("admins")?.rows.map(\.label), ["Couldn't load admins."])
    }

    func testThemeShowsColorsAccentImageAndTabs() {
        var config = Rellm_ServerConfiguration()
        config.serverInfo.colors.primary = 0xFF1B_5E20
        config.serverInfo.colors.navigation = 0xFF42_4242
        config.serverInfo.logo.squareMediaID = "logo-1"
        var tab = Rellm_CustomNavigationTab()
        tab.tab = .postsTab
        tab.emojiIcon = "📰"
        tab.title = "News"
        config.customTabs.tabs = [tab]
        config.customTabs.tabStyle = .navigationTabIconAndTextRight
        let built = summary(config)
        let colors = values(built.section("theme-colors"))
        XCTAssertEqual(colors["Primary Color"], "#1b5e20")
        XCTAssertEqual(colors["Navigation Color"], "#424242")
        XCTAssertNotNil(colors["Calculated Accent Color"])
        XCTAssertEqual(built.section("theme-image")?.imageMediaId, "logo-1")
        let tabs = values(built.section("theme-tabs"))
        XCTAssertNotNil(tabs["Home"])
        XCTAssertNotNil(tabs["📰 News"])
        XCTAssertEqual(tabs["Tab Style"], "Icon + Text (Right)")
        XCTAssertEqual(values(built.section("theme-countabilibar"))["Enable Countabilibar"], "Yes")
    }

    func testThemeFallsBackToNeutralColorsDefaultTabsAndNoImage() {
        let built = summary()
        XCTAssertEqual(values(built.section("theme-colors"))["Primary Color"], "#424242")
        XCTAssertEqual(built.section("theme-image")?.rows.map(\.label), ["No server image set."])
        XCTAssertNil(built.section("theme-image")?.imageMediaId)
        let tabs = built.section("theme-tabs")?.rows.map(\.label) ?? []
        XCTAssertTrue(tabs.contains { $0.hasSuffix("Events") })
        XCTAssertEqual(values(built.section("theme-tabs"))["Tab Style"], "Icon + Text (Below)")
    }

    func testSettingsHavePermissionsSearchAndEveryFeatureInTheWebOrder() {
        var config = Rellm_ServerConfiguration()
        config.anonymousUserPermissions = [.viewPosts]
        let built = summary(config)
        XCTAssertEqual(built.section("permissions-anonymous")?.title, "Anonymous User Permissions")
        XCTAssertEqual(built.section("permissions-anonymous")?.rows.map(\.label), ["View Posts"])
        XCTAssertEqual(built.section("permissions-basic")?.rows.map(\.label), ["None."])
        XCTAssertEqual(values(built.section("search"))["Semantic Search"], "Yes")
        let featureTitles = built.sections.filter { $0.id.hasPrefix("feature-") }.map(\.title)
        XCTAssertEqual(featureTitles, ["People", "Media", "Posts", "Events", "Groups"])
    }

    func testFeatureRowsAreTheWebPagesFieldsForEachSet() {
        var config = Rellm_ServerConfiguration()
        config.postSettings.enableReplies = true
        config.postSettings.defaultSort = .popular
        config.eventSettings.calendarLookbackDays = 14
        config.eventSettings.defaultCalendarDisplayMode = .calendarDisplayMonth
        config.mediaSettings.hlsStreamingEnabled = true
        config.mediaSettings.serverMediaUsageCalculatedAt.seconds = 1_766_153_000
        let built = summary(config)
        let posts = values(built.section("feature-posts"))
        XCTAssertEqual(posts["Enable Replies"], "Yes")
        XCTAssertEqual(posts["Default Feed"], "Recently Popular Posts")
        XCTAssertEqual(posts["Count Stars Without an Account (Posts and Events)"], "Yes", "on unless it was turned off")
        XCTAssertEqual(posts["Alias (Singular)"], "—")
        XCTAssertNil(posts["Visible"])
        let events = values(built.section("feature-events"))
        XCTAssertEqual(events["Calendar Lookback (Days)"], "14")
        XCTAssertEqual(events["Default Calendar Display Mode"], "Month")
        XCTAssertNotNil(events["Show Started/Long Events by Default"])
        let media = values(built.section("feature-media"))
        XCTAssertEqual(media["HLS Video Streaming"], "Yes")
        XCTAssertEqual(media["Generate Link Preview Images"], "Yes")
        XCTAssertEqual(media["Server Media Usage Calculated At"], "2025-12-19 14:03 UTC")
        XCTAssertEqual(media["Server Object Storage Usage Calculated At"], "—")
        XCTAssertNil(media["Alias (Singular)"])
        XCTAssertNil(values(built.section("feature-people"))["Enable Replies"])
    }

    func testFederationListsServersFlagsAndAppIdsButNoSecrets() {
        var config = Rellm_ServerConfiguration()
        var federated = Rellm_FederatedServer()
        federated.host = "bull.example"
        federated.pinnedByDefault = true
        federated.configuredByDefault = true
        config.federationInfo.servers = [federated]
        var mastodon = Rellm_MastodonServer()
        mastodon.domain = "mastodon.social"
        mastodon.appID = "mast-789"
        mastodon.appSecret = "also-secret"
        config.federationInfo.mastodonServers = [mastodon]
        config.federationInfo.facebookAuthConfig.appID = "fb-123"
        config.federationInfo.facebookAuthConfig.appSecret = "must-not-show"
        let built = summary(config)
        XCTAssertEqual(values(built.section("federation-servers"))["bull.example"], "Added by Default, Enabled by Default")
        XCTAssertEqual(values(built.section("federation-mastodon"))["mastodon.social"], "App ID: mast-789")
        XCTAssertEqual(values(built.section("federation-facebook"))["App ID"], "fb-123")
        XCTAssertEqual(values(built.section("federation-x"))["Client ID"], "Not set.")
        XCTAssertEqual(built.section("federation-bluesky")?.rows.map(\.label), ["No Bluesky servers are configured."])
        let everything = built.sections.flatMap(\.rows).map { $0.label + $0.value }.joined(separator: "|")
        XCTAssertFalse(everything.contains("must-not-show"))
        XCTAssertFalse(everything.contains("also-secret"))
    }

    func testCdnIsTheFourRowsTheWebTabShows() {
        let none = values(summary().section("cdn"))
        XCTAssertEqual(none["External CDN HTTP Support"], "No")
        XCTAssertEqual(none["Frontend Host"], "—")
        var config = Rellm_ServerConfiguration()
        config.externalCdnConfig.frontendHost = "rellm.org"
        config.externalCdnConfig.backendHost = "backend.rellm.org"
        config.externalCdnConfig.cdnGrpc = true
        config.externalCdnConfig.secureMedia = true
        let built = summary(config).section("cdn")
        let cdn = values(built)
        XCTAssertEqual(cdn["External CDN HTTP Support"], "Yes")
        XCTAssertEqual(cdn["Frontend Host"], "rellm.org")
        XCTAssertEqual(cdn["Backend Host"], "backend.rellm.org")
        XCTAssertEqual(cdn["External CDN gRPC Support"], "Yes")
        XCTAssertEqual(built?.rows.count, 4)
    }

    func testNothingTheWebPageHidesFromNonAdminsIsShown() {
        var config = Rellm_ServerConfiguration()
        config.webPushConfig.publicVapidKey = "BPublicKey"
        config.marketSettings.enabled = true
        config.marketSettings.appleConfig.appleBundleID = "org.rellm.app"
        config.externalCdnConfig.secureMedia = true
        config.externalCdnConfig.mediaIpv4Allowlist = "10.0.0.0/8"
        let built = summary(config)
        let everything = built.sections.flatMap(\.rows).map { $0.label + $0.value }.joined(separator: "|")
        for hidden in ["BPublicKey", "org.rellm.app", "10.0.0.0/8", "VAPID", "Secure"] { XCTAssertFalse(everything.contains(hidden), hidden) }
        XCTAssertNil(built.section("market"))
        XCTAssertNil(built.section("sign-in"))
        XCTAssertNil(built.section("public-keys"))
    }

    func testVisibilityLabelsAreTheWebPagesIncludingLicensed() {
        XCTAssertEqual(ServerInfoSummary.visibilityText(.licensed), "Licensed")
        XCTAssertEqual(ServerInfoSummary.visibilityText(.serverPublic), "Server Public")
        XCTAssertEqual(ServerInfoSummary.visibilityText(.globalPublic), "Global Public")
        XCTAssertEqual(ServerInfoSummary.visibilityText(.unknown), "Unknown")
    }

    func testByteSizesFollowTheWebPagesFormat() {
        XCTAssertEqual(ServerInfoSummary.bytesText(0), "0 B")
        XCTAssertEqual(ServerInfoSummary.bytesText(1023), "1023 B")
        XCTAssertEqual(ServerInfoSummary.bytesText(1024), "1 KB")
        XCTAssertEqual(ServerInfoSummary.bytesText(1536), "1.5 KB")
        XCTAssertEqual(ServerInfoSummary.bytesText(500_000), "488.3 KB")
        XCTAssertEqual(ServerInfoSummary.bytesText(15 * 1024 * 1024), "15 MB")
        XCTAssertEqual(ServerInfoSummary.bytesText(3 << 29), "1.5 GB")
    }
}
