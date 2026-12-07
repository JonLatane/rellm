import XCTest

@testable import RellmCore

final class ServerBrandingTests: XCTestCase {
    func testDecodesNameLogoAndColorsAndSkipsUnknownFields() throws {
        let bytes = PB.serverConfiguration(
            primary: 0xFF11_2233, navigation: 0x00FF_EEDD, squareLogo: "logo-id", darkLogo: "dark-id")
        let branding = try ServerBranding.decode(serverConfiguration: bytes)
        XCTAssertEqual(branding.name, "Rellm")
        XCTAssertEqual(branding.shortName, "short")
        XCTAssertEqual(branding.description, "A description")
        XCTAssertEqual(branding.logo.squareMediaId, "logo-id")
        XCTAssertEqual(branding.logo.squareMediaIdDark, "dark-id")
        XCTAssertEqual(branding.primary.hex, "#112233")  // the alpha byte is ignored
        XCTAssertEqual(branding.navigation.hex, "#ffeedd")
        XCTAssertTrue(branding.tabs.tabs.isEmpty)
    }

    func testUnsetColorsFallBackToTheServersDefaults() throws {
        let branding = try ServerBranding.decode(serverConfiguration: PB.serverConfiguration())
        XCTAssertNil(branding.primaryColor)
        XCTAssertEqual(branding.primary.hex, "#424242")
        XCTAssertEqual(branding.navigation.hex, "#ffffff")
    }

    func testEmptyConfigurationDecodes() throws {
        let branding = try ServerBranding.decode(serverConfiguration: [])
        XCTAssertEqual(branding, .fallback)
        XCTAssertEqual(branding.displayName(fallback: "My App"), "My App")
    }

    func testDisplayNamePrefersNameThenShortName() {
        var branding = ServerBranding()
        branding.shortName = " Short "
        XCTAssertEqual(branding.displayName(fallback: "App"), "Short")
        branding.name = "Full Name"
        XCTAssertEqual(branding.displayName(fallback: "App"), "Full Name")
        branding.name = "   "
        branding.shortName = ""
        XCTAssertEqual(branding.displayName(fallback: "App"), "App")
    }

    func testShortDisplayNamePrefersShortNameThenNameThenFallback() {
        var branding = ServerBranding()
        XCTAssertEqual(branding.shortDisplayName(fallback: "App"), "App")
        branding.name = "Full Name"
        XCTAssertEqual(branding.shortDisplayName(fallback: "App"), "Full Name")
        branding.shortName = " Short "
        XCTAssertEqual(branding.shortDisplayName(fallback: "App"), "Short")
        branding.shortName = "  "
        XCTAssertEqual(branding.shortDisplayName(fallback: "App"), "Full Name")
    }

    func testLogoChoosesByAppearanceAndFallsBackToTheOther() {
        var branding = ServerBranding()
        branding.logo.squareMediaId = "light"
        XCTAssertEqual(branding.squareLogoMediaId(dark: false), "light")
        XCTAssertEqual(branding.squareLogoMediaId(dark: true), "light")
        branding.logo.squareMediaIdDark = "dark"
        XCTAssertEqual(branding.squareLogoMediaId(dark: true), "dark")
        branding.logo.squareMediaId = ""
        XCTAssertEqual(branding.squareLogoMediaId(dark: false), "dark")
    }

    func testDefaultTabsWhenServerCustomizesNothing() {
        let tabs = NavigationTabs()
        XCTAssertEqual(tabs.effectiveTabs.map(\.webPath), ["/events", "/posts", "/people", "/about"])
        XCTAssertEqual(tabs.effectiveTabs.map(\.resolvedTitle), ["Events", "Posts", "People", "About"])
    }

    func testDecodesCustomTabs() throws {
        let bytes = PB.serverConfiguration(tabs: [
            PB.tab(page: 10, emoji: "🎪", title: "Gigs", path: "gigs"),
            PB.tab(postId: "abc123", iconMediaId: "icon-1", path: "weddings-and-more"),
            PB.tab(profile: true, path: "jon"),
            PB.tab(page: 16, path: ""),
            PB.tab(page: 99, path: "from-the-future"),  // a page this app doesn't know: dropped
            PB.tab(page: 0, path: ""),  // Home: the app always shows it first anyway
            PB.tab(postId: "orphan", path: ""),  // nowhere to go
        ])
        let tabs = try ServerBranding.decode(serverConfiguration: bytes).tabs.effectiveTabs
        XCTAssertEqual(tabs.map(\.webPath), ["/gigs", "/weddings-and-more", "/jon", "/market"])
        XCTAssertEqual(tabs[0].target, .page(.events))
        XCTAssertEqual(tabs[0].emoji, "🎪")
        XCTAssertEqual(tabs[0].resolvedTitle, "Gigs")
        XCTAssertEqual(tabs[1].target, .post("abc123"))
        XCTAssertEqual(tabs[1].iconMediaId, "icon-1")
        XCTAssertEqual(tabs[1].resolvedTitle, "Weddings and more")
        XCTAssertEqual(tabs[2].target, .profile)
        XCTAssertEqual(tabs[3].resolvedTitle, "Market")
        XCTAssertEqual(Set(tabs.map(\.id)).count, tabs.count)
    }

    func testOutOfRangeEnumValuesDropTheTabInsteadOfTrapping() throws {
        // -1 as a protobuf enum is a 10-byte varint (UInt64.max); 2^63 doesn't fit an Int either.
        let bytes = PB.serverConfiguration(tabs: [
            PB.uint(1, UInt64.max) + PB.string(13, "negative"),
            PB.uint(1, UInt64(Int.max) + 1) + PB.string(13, "huge"),
            PB.tab(page: 11, path: "posts"),
        ])
        let tabs = try ServerBranding.decode(serverConfiguration: bytes).tabs.effectiveTabs
        XCTAssertEqual(tabs.map(\.webPath), ["/posts"])
    }

    func testTruncatedConfigurationThrows() {
        let bytes = PB.serverConfiguration(primary: 0xFF11_2233)
        XCTAssertThrowsError(try ServerBranding.decode(serverConfiguration: Array(bytes.prefix(12))))
    }

    func testCodableRoundTrip() throws {
        let bytes = PB.serverConfiguration(
            primary: 0x112233, navigation: 0xFFFFFF, squareLogo: "a",
            tabs: [PB.tab(page: 11, path: "posts"), PB.tab(postId: "p", path: "x")])
        let branding = try ServerBranding.decode(serverConfiguration: bytes)
        let data = try JSONEncoder().encode(branding)
        XCTAssertEqual(try JSONDecoder().decode(ServerBranding.self, from: data), branding)
    }
}
