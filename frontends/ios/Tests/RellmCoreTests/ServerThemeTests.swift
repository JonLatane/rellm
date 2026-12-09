import XCTest

@testable import RellmCore

final class ServerThemeTests: XCTestCase {
    func testHexRoundTripAndMalformedInput() {
        XCTAssertEqual(HexRGB(hex: "#1a2B3c"), HexRGB(r: 0x1a, g: 0x2b, b: 0x3c))
        XCTAssertEqual(HexRGB(r: 1, g: 2, b: 255).hex, "#0102ff")
        XCTAssertEqual(HexRGB(hex: "nope"), HexRGB(r: 0, g: 0, b: 0))
        XCTAssertEqual(HexRGB(hex: "#12"), HexRGB(r: 0x12, g: 0, b: 0))  // like Elm's String.slice
    }

    func testArgbIgnoresAlphaChannel() {
        XCTAssertEqual(ColorMeta(argb: 0xFF42_4242).color, "#424242")
        XCTAssertEqual(ColorMeta(argb: 0x0042_4242).color, "#424242")
    }

    func testShadeScalesEveryChannelAndKeepsHue() {
        XCTAssertEqual(ColorShading.shade("#ff0000", percent: -20), "#cc0000")
        XCTAssertEqual(ColorShading.shade("#ffff00", percent: -20), "#cccc00")
        // 20% lighter, clamped to 255.
        XCTAssertEqual(ColorShading.shade("#c8c8c8", percent: 20), "#f0f0f0")
        XCTAssertEqual(ColorShading.shade("#ffffff", percent: 20), "#ffffff")
    }

    func testShadeNudgesByOneWhenRoundingWouldChangeNothing() {
        // 2 * 0.8 = 1.6 rounds to 2, the same as the input: nudged to 1. 0 can't go lower.
        XCTAssertEqual(ColorShading.shade("#020202", percent: -20), "#010101")
        XCTAssertEqual(ColorShading.shade("#000000", percent: -20), "#000000")
        // 2 * 1.2 = 2.4 rounds to 2: nudged up to 3.
        XCTAssertEqual(ColorShading.shade("#020202", percent: 20), "#030303")
    }

    func testDarkBrandColorPairsWithWhiteTextAndKeepsItselfAsDarkColor() {
        let meta = ColorMeta(hex: "#424242")
        XCTAssertFalse(meta.isDark)
        XCTAssertEqual(meta.textColor, "#ffffff")
        XCTAssertEqual(meta.darkColor, "#424242")
        // Lightened by 20% steps until luma >= 0.5.
        XCTAssertGreaterThanOrEqual(HexRGB(hex: meta.lightColor).luma, 0.5)
        XCTAssertEqual(meta.color, "#424242")
    }

    func testLightBrandColorPairsWithBlackTextAndGetsADarkVariant() {
        let meta = ColorMeta(hex: "#ffd700")
        XCTAssertTrue(meta.isDark)  // Elm's name for "light enough for black text"
        XCTAssertEqual(meta.textColor, "#000000")
        XCTAssertEqual(meta.lightColor, "#ffd700")
        XCTAssertLessThanOrEqual(HexRGB(hex: meta.darkColor).luma, 0.5)
        // Hue is preserved: still gold (r > g > b), not brown-gray.
        let dark = HexRGB(hex: meta.darkColor)
        XCTAssertGreaterThan(dark.r, dark.g)
        XCTAssertGreaterThan(dark.g, dark.b)
        XCTAssertGreaterThan(ColorMeta(hex: meta.darkColor).saturation, 0.9)
    }

    func testSearchTerminatesOnBlackAndWhite() {
        XCTAssertEqual(ColorMeta(hex: "#000000").lightColor.count, 7)
        XCTAssertEqual(ColorMeta(hex: "#ffffff").darkColor.count, 7)
        XCTAssertLessThanOrEqual(HexRGB(hex: ColorMeta(hex: "#ffffff").darkColor).luma, 0.5)
        XCTAssertGreaterThanOrEqual(HexRGB(hex: ColorMeta(hex: "#000000").lightColor).luma, 0.5)
    }

    func testSaturation() {
        XCTAssertEqual(HexRGB(r: 0, g: 0, b: 0).saturation, 0)
        XCTAssertEqual(HexRGB(r: 255, g: 255, b: 255).saturation, 0)
        XCTAssertEqual(HexRGB(r: 255, g: 0, b: 0).saturation, 1)
        XCTAssertEqual(HexRGB(r: 200, g: 100, b: 100).saturation, 0.5, accuracy: 0.0001)
    }

    func testAccentIsTheVibrantOneOnlyWhenMuchMoreSaturated() {
        let vividRed = ColorMeta(hex: "#ff0000")
        let gray = ColorMeta(hex: "#808080")
        XCTAssertTrue(ServerTheme(primary: vividRed, nav: gray, darkMode: false).accentIsPrimary)
        XCTAssertFalse(ServerTheme(primary: gray, nav: vividRed, darkMode: false).accentIsPrimary)
        // Equal saturation: the nav color.
        let theme = ServerTheme(primary: vividRed, nav: vividRed, darkMode: false)
        XCTAssertFalse(theme.accentIsPrimary)
        // A modest gap is not enough.
        let mild = ColorMeta(hex: "#cc6666")  // saturation 0.5
        XCTAssertFalse(ServerTheme(primary: vividRed, nav: mild, darkMode: false).accentIsPrimary)
    }

    func testBackgroundVariantsFollowTheAppearance() {
        let primary = ColorMeta(hex: "#ffd700")
        let nav = ColorMeta(hex: "#1e3a8a")
        let light = ServerTheme(primary: primary, nav: nav, darkMode: false)
        let dark = ServerTheme(primary: primary, nav: nav, darkMode: true)
        XCTAssertEqual(light.primaryBgColor, primary.lightColor)
        XCTAssertEqual(dark.primaryBgColor, primary.darkColor)
        XCTAssertEqual(light.navBgColor, nav.darkColor)
        XCTAssertEqual(dark.navBgColor, nav.lightColor)
        XCTAssertEqual(light.primaryAnchorColor, primary.darkColor)
        XCTAssertEqual(dark.primaryAnchorColor, primary.lightColor)
        XCTAssertEqual(light.backgroundColor, "#ffffff")
        XCTAssertEqual(dark.backgroundColor, "#16181d")
        XCTAssertEqual(light.textColor, "#1a1a1a")
        XCTAssertEqual(dark.textColor, "#eaeaea")
    }

    func testContrastColorIsTheRawColorOnlyWhenSaturated() {
        let saturated = ServerTheme(primary: ColorMeta(hex: "#ff0000"), nav: ColorMeta(hex: "#808080"), darkMode: false)
        XCTAssertEqual(saturated.primaryContrastColor, "#ff0000")
        XCTAssertEqual(saturated.navContrastColor, saturated.navAnchorColor)
        XCTAssertEqual(saturated.accentContrastColor, "#ff0000")
    }

    func testAccentBackgroundFollowsWhichColorIsTheAccent() {
        let red = ColorMeta(hex: "#ff0000")
        let gray = ColorMeta(hex: "#808080")
        let primaryAccent = ServerTheme(primary: red, nav: gray, darkMode: false)
        XCTAssertEqual(primaryAccent.accentBgColor, red.lightColor)
        XCTAssertEqual(ServerTheme(primary: red, nav: gray, darkMode: true).accentBgColor, red.darkColor)
        let navAccent = ServerTheme(primary: gray, nav: red, darkMode: false)
        XCTAssertEqual(navAccent.accentBgColor, red.darkColor)
        XCTAssertEqual(ServerTheme(primary: gray, nav: red, darkMode: true).accentBgColor, red.lightColor)
    }

    func testCardAlphasAreTheElmStylesheetsHexSuffixes() {
        // `border-color-primary-anchor-50` is anchor + "80"; `background-color-primary-5` is primary + "05".
        XCTAssertEqual(ServerTheme.cardBorderAlpha, 128.0 / 255, accuracy: 1e-9)
        XCTAssertEqual(ServerTheme.cardWashAlpha, 5.0 / 255, accuracy: 1e-9)
    }
}
