import XCTest

@testable import RellmCore

final class ServerInfoSummaryTests: XCTestCase {
    private func values(_ section: ServerInfoSummary.Section?) -> [String: String] {
        Dictionary((section?.rows ?? []).map { ($0.label, $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    func testVersionAndHostAreFirst() {
        var config = Rellm_ServerConfiguration()
        config.serverInfo.name = "Oak City"
        let summary = ServerInfoSummary(configuration: config, host: "oak.example", version: "0.9.4-abc")
        XCTAssertEqual(summary.sections.first?.id, "server")
        let server = values(summary.section("server"))
        XCTAssertEqual(server["Name"], "Oak City")
        XCTAssertEqual(server["Version"], "v0.9.4-abc")
        XCTAssertEqual(server["Server"], "oak.example")
        XCTAssertEqual(summary.version, "0.9.4-abc")
    }

    func testUnreadableVersionIsSaidNotHidden() {
        let summary = ServerInfoSummary(configuration: Rellm_ServerConfiguration(), host: "h.example", version: nil)
        XCTAssertNil(summary.version)
        XCTAssertEqual(values(summary.section("server"))["Version"], "Unavailable")
        XCTAssertEqual(values(summary.section("server"))["Name"], "h.example")
    }

    func testCdnComesRightAfterTheServerAndSaysWhenThereIsNone() {
        let none = ServerInfoSummary(configuration: Rellm_ServerConfiguration(), host: "h.example", version: "1")
        XCTAssertEqual(none.sections[1].id, "cdn")
        XCTAssertEqual(values(none.section("cdn"))["CDN"], "Not used")

        var config = Rellm_ServerConfiguration()
        config.externalCdnConfig.frontendHost = "rellm.org"
        config.externalCdnConfig.backendHost = "backend.rellm.org"
        config.externalCdnConfig.cdnGrpc = true
        let cdn = values(ServerInfoSummary(configuration: config, host: "backend.rellm.org", version: "1").section("cdn"))
        XCTAssertEqual(cdn["Frontend host"], "rellm.org")
        XCTAssertEqual(cdn["Backend host"], "backend.rellm.org")
        XCTAssertEqual(cdn["gRPC through the CDN"], "Yes")
        XCTAssertEqual(cdn["Secure media"], "No")
    }

    func testDefaultNavigationIsListedAndSaysItIsTheDefault() {
        let navigation = ServerInfoSummary(configuration: Rellm_ServerConfiguration(), host: "h", version: "1").section("navigation")
        XCTAssertEqual(navigation?.footer, "This server shows the default tabs.")
        XCTAssertTrue(navigation?.rows.contains { $0.label.hasSuffix("Events") && $0.value == "/events" } ?? false)
    }

    func testCustomNavigationShowsTitlesAndPaths() {
        var config = Rellm_ServerConfiguration()
        var tab = Rellm_CustomNavigationTab()
        tab.tab = .postsTab
        tab.emojiIcon = "📰"
        tab.title = "News"
        tab.path = "news"
        config.customTabs.tabs = [tab]
        let navigation = ServerInfoSummary(configuration: config, host: "h", version: "1").section("navigation")
        XCTAssertEqual(navigation?.footer, "This server has its own set of tabs.")
        XCTAssertTrue(navigation?.rows.contains { $0.label == "📰 News" && $0.value == "/news" } ?? false)
    }

    func testPublicKeysAndAppIdsAreShownButNotSecrets() {
        var config = Rellm_ServerConfiguration()
        config.webPushConfig.publicVapidKey = "BPublicKey"
        config.federationInfo.facebookAuthConfig.appID = "fb-123"
        config.federationInfo.facebookAuthConfig.appSecret = "must-not-show"
        config.federationInfo.xTwitterAuthConfig.clientID = "x-456"
        var mastodon = Rellm_MastodonServer()
        mastodon.domain = "mastodon.social"
        mastodon.appID = "mast-789"
        mastodon.appSecret = "also-secret"
        config.federationInfo.mastodonServers = [mastodon]
        config.marketSettings.appleConfig.appleBundleID = "org.rellm.app"
        let summary = ServerInfoSummary(configuration: config, host: "h", version: "1")
        let keys = values(summary.section("public-keys"))
        XCTAssertEqual(keys["Web Push public key (VAPID)"], "BPublicKey")
        XCTAssertEqual(keys["Facebook app ID"], "fb-123")
        XCTAssertEqual(keys["X (Twitter) client ID"], "x-456")
        XCTAssertEqual(keys["Mastodon app ID · mastodon.social"], "mast-789")
        XCTAssertEqual(keys["App Store bundle ID"], "org.rellm.app")
        let everything = summary.sections.flatMap(\.rows).map(\.value).joined(separator: "|")
        XCTAssertFalse(everything.contains("must-not-show"))
        XCTAssertFalse(everything.contains("also-secret"))
    }

    func testNoKeysSaysSo() {
        let keys = ServerInfoSummary(configuration: Rellm_ServerConfiguration(), host: "h", version: "1").section("public-keys")
        XCTAssertEqual(keys?.rows.count, 0)
        XCTAssertEqual(keys?.footer, "This server publishes no public keys or app IDs.")
    }

    func testSettingsPermissionsAndFederationAreAllThere() {
        var config = Rellm_ServerConfiguration()
        config.postSettings.enableReplies = false
        config.anonymousUserPermissions = [.viewPosts]
        var federated = Rellm_FederatedServer()
        federated.host = "bull.example"
        federated.pinnedByDefault = true
        config.federationInfo.servers = [federated]
        config.marketSettings.enabled = true
        let summary = ServerInfoSummary(configuration: config, host: "h", version: "1")
        XCTAssertEqual(values(summary.section("feature-posts"))["Replies"], "No")
        XCTAssertNotNil(summary.section("feature-media"))
        XCTAssertNotNil(summary.section("search"))
        XCTAssertEqual(summary.section("permissions-anonymous")?.rows.map(\.label), ["View Posts"])
        XCTAssertEqual(values(summary.section("federation"))["Rellm · bull.example"], "enabled by default")
        XCTAssertEqual(values(summary.section("market"))["Market"], "Open")
    }

    func testAdminsAndPoliciesCarryThrough() {
        var config = Rellm_ServerConfiguration()
        config.serverInfo.description_p = "About us"
        config.serverInfo.privacyPolicy = "Privacy"
        let summary = ServerInfoSummary(configuration: config, host: "h", version: "1", admins: ["Jon (@jon)"])
        XCTAssertEqual(summary.description, "About us")
        XCTAssertEqual(summary.privacyPolicy, "Privacy")
        XCTAssertNil(summary.mediaPolicy)
        XCTAssertEqual(summary.section("admins")?.rows.map(\.label), ["Jon (@jon)"])
        XCTAssertNil(ServerInfoSummary(configuration: config, host: "h", version: "1").section("admins"))
    }
}
