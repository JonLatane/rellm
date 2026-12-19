import SwiftProtobuf
import XCTest

@testable import RellmCore

final class ServerSettingsTests: XCTestCase {
    func testAboutBlankClearsAndKeepsOtherInfo() {
        var config = Rellm_ServerConfiguration()
        config.serverInfo.name = "Old"
        config.serverInfo.shortName = "O"
        config.serverInfo.privacyPolicy = "p"
        var draft = ServerAboutDraft(config)
        XCTAssertEqual(draft.name, "Old")
        draft.name = "New"
        draft.shortName = "  "
        draft.apply(to: &config)
        XCTAssertEqual(config.serverInfo.name, "New")
        XCTAssertFalse(config.serverInfo.hasShortName)
        XCTAssertEqual(config.serverInfo.privacyPolicy, "p")
    }

    func testFeatureEditsOnlyThatFeature() {
        var config = Rellm_ServerConfiguration()
        config.postSettings.visible = true
        config.eventSettings.visible = true
        var draft = FeatureDraft(config, kind: .events)
        draft.visible = false
        draft.aliasSingular = " Gathering "
        draft.calendarLookbackDays = "14"
        draft.apply(to: &config, kind: .events)
        XCTAssertFalse(config.eventSettings.visible)
        XCTAssertEqual(config.eventSettings.aliasSingular, "Gathering")
        XCTAssertEqual(config.eventSettings.calendarLookbackDays, 14)
        XCTAssertTrue(config.postSettings.visible)
        draft.calendarLookbackDays = "x"
        draft.apply(to: &config, kind: .events)
        XCTAssertFalse(config.eventSettings.hasCalendarLookbackDays)
    }

    func testMediaDraftLeavesServerComputedUsageAlone() {
        var config = Rellm_ServerConfiguration()
        config.mediaSettings.serverMediaUsageBytes = 99
        var draft = FeatureDraft(config, kind: .media)
        draft.serverAllocationBytes = 5 << 30
        draft.apply(to: &config, kind: .media)
        XCTAssertEqual(config.mediaSettings.serverMediaAllocationBytes, 5 << 30)
        XCTAssertEqual(config.mediaSettings.serverMediaUsageBytes, 99)
    }

    func testByteUnitsAreBinary() {
        XCTAssertEqual(ByteUnit.megabytes.bytes(forText: "512"), 512 << 20)
        XCTAssertEqual(ByteUnit.gigabytes.bytes(forText: "1.5"), 3 << 29)
        XCTAssertNil(ByteUnit.gigabytes.bytes(forText: "-1"))
        XCTAssertNil(ByteUnit.gigabytes.bytes(forText: "lots"))
        let shown = ByteUnit.display(3 << 30)
        XCTAssertEqual(shown.text, "3")
        XCTAssertEqual(shown.unit, .gigabytes)
        XCTAssertEqual(ByteUnit.display(512 << 20).unit, .megabytes)
    }

    func testColorHexRoundTrip() {
        XCTAssertEqual(ServerColorValue.argb(fromHex: "#1a2B3c"), 0xFF1A2B3C)
        XCTAssertEqual(ServerColorValue.argb(fromHex: "fff"), 0xFFFFFFFF)
        XCTAssertNil(ServerColorValue.argb(fromHex: "#12"))
        XCTAssertEqual(ServerColorValue.hex(fromArgb: 0xFF1A2B3C), "#1a2b3c")
        var colors = Rellm_ServerColors()
        ServerColorField.admin.set(0xFF000001, in: &colors)
        XCTAssertEqual(ServerColorField.admin.argb(in: colors), 0xFF000001)
        ServerColorField.admin.set(nil, in: &colors)
        XCTAssertNil(ServerColorField.admin.argb(in: colors))
    }

    func testPermissionSetsAreIndependent() {
        var config = Rellm_ServerConfiguration()
        PermissionSet.anonymous.set([.viewPosts], in: &config)
        PermissionSet.basic.set([.createPosts], in: &config)
        XCTAssertEqual(PermissionSet.anonymous.permissions(in: config), [.viewPosts])
        XCTAssertEqual(PermissionSet.standard.permissions(in: config), [])
        XCTAssertEqual(Rellm_Permission.viewUsers.label, "View Users")
    }

    func testCdnWithNoHostsIsRemoved() {
        var config = Rellm_ServerConfiguration()
        var draft = CdnDraft()
        draft.frontendHost = "rellm.org"
        draft.backendHost = "backend.rellm.org"
        draft.mediaIPv4Allowlist = "10.0.0.0/8"
        draft.apply(to: &config)
        XCTAssertEqual(config.externalCdnConfig.backendHost, "backend.rellm.org")
        XCTAssertEqual(CdnDraft(config), draft)
        var cleared = CdnDraft()
        cleared.apply(to: &config)
        XCTAssertFalse(config.hasExternalCdnConfig)
    }

    func testNavigationRoundTripKeepsPinnedPostsAndPaths() {
        var config = Rellm_ServerConfiguration()
        var set = Rellm_CustomNavigationTabSet()
        set.tabStyle = .navigationTabTextOnly
        var home = Rellm_CustomHomePage()
        home.tab = .homeTab
        home.pinnedPostIds = ["p1"]
        set.home = home
        var tab = Rellm_CustomNavigationTab()
        tab.tab = .eventsTab
        tab.emojiIcon = "📅"
        tab.path = "/events"
        set.tabs = [tab]
        config.customTabs = set

        var draft = NavigationDraft(config)
        XCTAssertEqual(draft.tabs.count, 1)
        draft.tabs[0].title = "Calendar"
        draft.tabs.append(NavigationTabDraft(target: .page(.aboutTab)))
        draft.showEventsStrip = true
        draft.apply(to: &config)
        XCTAssertEqual(config.customTabs.home.pinnedPostIds, ["p1"])
        XCTAssertTrue(config.customTabs.home.showEventsStrip)
        XCTAssertEqual(config.customTabs.tabs.map(\.path), ["/events", "about"])
        XCTAssertEqual(config.customTabs.tabs[0].title, "Calendar")
        XCTAssertEqual(config.customTabs.tabs[0].emojiIcon, "📅")
        XCTAssertEqual(config.customTabs.tabStyle, .navigationTabTextOnly)
    }

    func testFederationDropsBlankAndDuplicateHostsAndKeepsBlankSecrets() {
        var config = Rellm_ServerConfiguration()
        var draft = FederationDraft()
        draft.servers = [FederatedHostDraft(host: " Example.com "), FederatedHostDraft(host: "example.com"), FederatedHostDraft(host: "")]
        draft.mastodon = [FederatedHostDraft(host: "mastodon.social", appId: "id")]
        draft.facebookAppId = "fb"
        draft.apply(to: &config)
        XCTAssertEqual(config.federationInfo.servers.map(\.host), ["example.com"])
        XCTAssertEqual(config.federationInfo.mastodonServers[0].appSecret, "", "blank = the server keeps its stored secret")
        XCTAssertEqual(config.federationInfo.facebookAuthConfig.appID, "fb")
        draft.facebookAppId = ""
        draft.apply(to: &config)
        XCTAssertFalse(config.federationInfo.hasFacebookAuthConfig)
    }

    func testConfigureServerReadsFreshThenWritesTheWholeConfiguration() async throws {
        let fake = FakeRellm()
        let rpc = RellmRPC(transport: fake)
        let accounts = AccountService(store: InMemorySecretStore(), rpc: rpc)
        let source = RellmDataSource(endpoint: ServerEndpoint("rellm.org")!, rpc: rpc, accounts: accounts)
        var stored = Rellm_ServerConfiguration()
        stored.serverInfo.name = "Stored"
        stored.marketSettings.enabled = true
        let snapshot = stored
        fake.on("GetServerConfiguration") { _ in snapshot }
        fake.on("ConfigureServer") { call in (try? Rellm_ServerConfiguration(serializedBytes: call.body)) ?? Rellm_ServerConfiguration() }

        var draft = ServerAboutDraft(stored)
        draft.name = "Renamed"
        let saved = try await source.configureServer { draft.apply(to: &$0) }
        XCTAssertEqual(saved.serverInfo.name, "Renamed")
        let sent = try Rellm_ServerConfiguration(serializedBytes: fake.calls("ConfigureServer")[0].body)
        XCTAssertTrue(sent.marketSettings.enabled, "what this edit didn't touch is sent back as it was read")
    }
}

final class LogoSlotTests: XCTestCase {
    func testAServerWithNoCustomTabsStartsFromTheDefaultSetSoSavingDoesNotHideThem() {
        var config = Rellm_ServerConfiguration()
        var draft = NavigationDraft(config)
        XCTAssertFalse(draft.isCustomized)
        XCTAssertEqual(draft.tabs.count, Rellm_NavigationTab.defaultTabSet.count)
        draft.showEventsStrip = true
        draft.apply(to: &config)
        XCTAssertEqual(config.customTabs.tabs.count, Rellm_NavigationTab.defaultTabSet.count)
        XCTAssertTrue(config.customTabs.tabs.allSatisfy { !$0.path.isEmpty && !$0.path.hasPrefix("/") }, "the server wants bare slugs")
    }

    func testByteUnitRefusesAnAmountTooBigForAByteCountInsteadOfTrapping() {
        XCTAssertNil(ByteUnit.gigabytes.bytes(forText: "99999999999999999999"))
        XCTAssertNil(ByteUnit.megabytes.bytes(forText: "1e300"))
        XCTAssertNotNil(ByteUnit.gigabytes.bytes(forText: "1024"))
    }

    func testAContactChangeRecordsConsentOnlyWhenGiven() {
        var user = Rellm_User()
        var change = ProfileChange()
        change.email = .set(value: "a@b.co", visibility: .limited, useForSignIn: nil, consent: true)
        change.apply(to: &user)
        XCTAssertEqual(user.email.consentState, .contactConsentGranted)
        XCTAssertEqual(user.email.value, "mailto:a@b.co")
        change.email = .set(value: "a@b.co", visibility: .limited, useForSignIn: nil)
        change.apply(to: &user)
        XCTAssertEqual(user.email.consentState, .contactConsentGranted, "no answer leaves it as it was")
        change.email = .set(value: "a@b.co", visibility: .limited, useForSignIn: nil, consent: false)
        change.apply(to: &user)
        XCTAssertEqual(user.email.consentState, .contactConsentRevoked)
    }

    func testSlotsAreIndependent() {
        var logo = Rellm_ServerLogo()
        LogoSlot.wide.set("m1", in: &logo)
        LogoSlot.squareDark.set("m2", in: &logo)
        XCTAssertEqual(LogoSlot.wide.mediaId(in: logo), "m1")
        XCTAssertEqual(LogoSlot.squareDark.mediaId(in: logo), "m2")
        XCTAssertNil(LogoSlot.square.mediaId(in: logo))
        LogoSlot.wide.set(nil, in: &logo)
        XCTAssertNil(LogoSlot.wide.mediaId(in: logo))
        XCTAssertEqual(LogoSlot.squareDark.mediaId(in: logo), "m2")
    }

    // MARK: Tab icons from My Media

    func testChoosingAnImageForATabReplacesItsEmojiAndSavesAsAMediaIcon() {
        var tab = NavigationTabDraft(target: .page(.eventsTab), emoji: "📅", path: "/events")
        XCTAssertFalse(tab.usesImage)
        tab.chooseImage("m42")
        XCTAssertTrue(tab.usesImage)
        XCTAssertEqual(tab.emoji, "")
        XCTAssertEqual(tab.proto.icon, .iconMediaID("m42"))
    }

    func testUsingAnEmojiAgainDropsTheImageAndStartsFromThePagesOwnEmoji() {
        var tab = NavigationTabDraft(target: .page(.eventsTab), iconMediaId: "m42", path: "/events")
        XCTAssertTrue(tab.usesImage)
        tab.useEmoji()
        XCTAssertFalse(tab.usesImage)
        XCTAssertEqual(tab.emoji, Rellm_NavigationTab.eventsTab.defaultEmoji)
        XCTAssertEqual(tab.proto.icon, .emojiIcon(Rellm_NavigationTab.eventsTab.defaultEmoji))
        var post = NavigationTabDraft(target: .post("p"), iconMediaId: "m1")
        post.useEmoji()
        XCTAssertEqual(post.emoji, "", "a post or profile tab has no built-in emoji to fall back to")
    }

    func testATabImageSurvivesASaveAndReload() {
        var configuration = Rellm_ServerConfiguration()
        var draft = NavigationDraft()
        var tab = NavigationTabDraft(target: .page(.postsTab), path: "/posts")
        tab.chooseImage("pic")
        draft.tabs = [tab]
        draft.apply(to: &configuration)
        XCTAssertEqual(configuration.customTabs.tabs.first?.icon, .iconMediaID("pic"))
        let reloaded = NavigationDraft(configuration)
        XCTAssertEqual(reloaded.tabs.first?.iconMediaId, "pic")
        XCTAssertTrue(reloaded.tabs.first?.usesImage ?? false)
    }
}
