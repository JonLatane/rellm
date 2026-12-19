import XCTest

@testable import RellmCore

/// The Elm SPA's `UI.ServerTheme` is the one definition of a server's colors; this holds the Swift port to the *same table* as
/// `frontends/elm-spa/tests/ServerThemeTests.elm` (and Android's `ServerThemeParityTests`), whose expectations were checked against
/// the Elm code itself. Change one and the other two must change with it.
final class ServerThemeParityTests: XCTestCase {
    private static let metas: [(hex: String, text: String, dark: String, light: String, isDark: Bool)] = [
        ("#424242", "#ffffff", "#424242", "#898989", false),
        ("#ffffff", "#000000", "#686868", "#ffffff", true),
        ("#1e3d66", "#ffffff", "#1e3d66", "#4a98fc", false),
        ("#2e86ab", "#ffffff", "#2e86ab", "#37a1cd", false),
        ("#a23b72", "#ffffff", "#a23b72", "#ff66c5", false),
        ("#ffd700", "#000000", "#826e00", "#ffd700", true),
        ("#00b200", "#ffffff", "#00b200", "#01d601", false),
        ("#808080", "#000000", "#666666", "#808080", true),
        ("#000000", "#ffffff", "#000000", "#959595", false),
        ("#f5c542", "#000000", "#9d7e2a", "#f5c542", true),
        ("#7a7a7a", "#ffffff", "#7a7a7a", "#929292", false),
        ("#fffaf0", "#000000", "#686662", "#fffaf0", true),
    ]

    private static let themes: [(primary: String, nav: String, dark: Bool, expected: [String: String])] = [
        ("#1e3d66", "#f5c542", false, ["primaryColor": "#1e3d66", "primaryTextColor": "#ffffff", "primaryDarkColor": "#1e3d66", "primaryLightColor": "#4a98fc", "primaryBgColor": "#4a98fc", "primaryAnchorColor": "#1e3d66", "primaryContrastColor": "#1e3d66", "navColor": "#f5c542", "navTextColor": "#000000", "navDarkColor": "#9d7e2a", "navLightColor": "#f5c542", "navBgColor": "#9d7e2a", "navAnchorColor": "#9d7e2a", "navContrastColor": "#f5c542", "accentColor": "#f5c542", "accentTextColor": "#000000", "accentDarkColor": "#9d7e2a", "accentLightColor": "#f5c542", "accentBgColor": "#9d7e2a", "accentAnchorColor": "#9d7e2a", "accentContrastColor": "#f5c542"]),
        ("#1e3d66", "#f5c542", true, ["primaryColor": "#1e3d66", "primaryTextColor": "#ffffff", "primaryDarkColor": "#1e3d66", "primaryLightColor": "#4a98fc", "primaryBgColor": "#1e3d66", "primaryAnchorColor": "#4a98fc", "primaryContrastColor": "#1e3d66", "navColor": "#f5c542", "navTextColor": "#000000", "navDarkColor": "#9d7e2a", "navLightColor": "#f5c542", "navBgColor": "#f5c542", "navAnchorColor": "#f5c542", "navContrastColor": "#f5c542", "accentColor": "#f5c542", "accentTextColor": "#000000", "accentDarkColor": "#9d7e2a", "accentLightColor": "#f5c542", "accentBgColor": "#f5c542", "accentAnchorColor": "#f5c542", "accentContrastColor": "#f5c542"]),
        ("#424242", "#ffffff", false, ["primaryColor": "#424242", "primaryTextColor": "#ffffff", "primaryDarkColor": "#424242", "primaryLightColor": "#898989", "primaryBgColor": "#898989", "primaryAnchorColor": "#424242", "primaryContrastColor": "#424242", "navColor": "#ffffff", "navTextColor": "#000000", "navDarkColor": "#686868", "navLightColor": "#ffffff", "navBgColor": "#686868", "navAnchorColor": "#686868", "navContrastColor": "#686868", "accentColor": "#ffffff", "accentTextColor": "#000000", "accentDarkColor": "#686868", "accentLightColor": "#ffffff", "accentBgColor": "#686868", "accentAnchorColor": "#686868", "accentContrastColor": "#686868"]),
        ("#424242", "#ffffff", true, ["primaryColor": "#424242", "primaryTextColor": "#ffffff", "primaryDarkColor": "#424242", "primaryLightColor": "#898989", "primaryBgColor": "#424242", "primaryAnchorColor": "#898989", "primaryContrastColor": "#898989", "navColor": "#ffffff", "navTextColor": "#000000", "navDarkColor": "#686868", "navLightColor": "#ffffff", "navBgColor": "#ffffff", "navAnchorColor": "#ffffff", "navContrastColor": "#ffffff", "accentColor": "#ffffff", "accentTextColor": "#000000", "accentDarkColor": "#686868", "accentLightColor": "#ffffff", "accentBgColor": "#ffffff", "accentAnchorColor": "#ffffff", "accentContrastColor": "#ffffff"]),
        ("#2e86ab", "#a23b72", false, ["primaryColor": "#2e86ab", "primaryTextColor": "#ffffff", "primaryDarkColor": "#2e86ab", "primaryLightColor": "#37a1cd", "primaryBgColor": "#37a1cd", "primaryAnchorColor": "#2e86ab", "primaryContrastColor": "#2e86ab", "navColor": "#a23b72", "navTextColor": "#ffffff", "navDarkColor": "#a23b72", "navLightColor": "#ff66c5", "navBgColor": "#a23b72", "navAnchorColor": "#a23b72", "navContrastColor": "#a23b72", "accentColor": "#a23b72", "accentTextColor": "#ffffff", "accentDarkColor": "#a23b72", "accentLightColor": "#ff66c5", "accentBgColor": "#a23b72", "accentAnchorColor": "#a23b72", "accentContrastColor": "#a23b72"]),
        ("#2e86ab", "#a23b72", true, ["primaryColor": "#2e86ab", "primaryTextColor": "#ffffff", "primaryDarkColor": "#2e86ab", "primaryLightColor": "#37a1cd", "primaryBgColor": "#2e86ab", "primaryAnchorColor": "#37a1cd", "primaryContrastColor": "#2e86ab", "navColor": "#a23b72", "navTextColor": "#ffffff", "navDarkColor": "#a23b72", "navLightColor": "#ff66c5", "navBgColor": "#ff66c5", "navAnchorColor": "#ff66c5", "navContrastColor": "#a23b72", "accentColor": "#a23b72", "accentTextColor": "#ffffff", "accentDarkColor": "#a23b72", "accentLightColor": "#ff66c5", "accentBgColor": "#ff66c5", "accentAnchorColor": "#ff66c5", "accentContrastColor": "#a23b72"]),
        ("#ffd700", "#424242", false, ["primaryColor": "#ffd700", "primaryTextColor": "#000000", "primaryDarkColor": "#826e00", "primaryLightColor": "#ffd700", "primaryBgColor": "#ffd700", "primaryAnchorColor": "#826e00", "primaryContrastColor": "#ffd700", "navColor": "#424242", "navTextColor": "#ffffff", "navDarkColor": "#424242", "navLightColor": "#898989", "navBgColor": "#424242", "navAnchorColor": "#424242", "navContrastColor": "#424242", "accentColor": "#ffd700", "accentTextColor": "#000000", "accentDarkColor": "#826e00", "accentLightColor": "#ffd700", "accentBgColor": "#ffd700", "accentAnchorColor": "#826e00", "accentContrastColor": "#ffd700"]),
        ("#ffd700", "#424242", true, ["primaryColor": "#ffd700", "primaryTextColor": "#000000", "primaryDarkColor": "#826e00", "primaryLightColor": "#ffd700", "primaryBgColor": "#826e00", "primaryAnchorColor": "#ffd700", "primaryContrastColor": "#ffd700", "navColor": "#424242", "navTextColor": "#ffffff", "navDarkColor": "#424242", "navLightColor": "#898989", "navBgColor": "#898989", "navAnchorColor": "#898989", "navContrastColor": "#898989", "accentColor": "#ffd700", "accentTextColor": "#000000", "accentDarkColor": "#826e00", "accentLightColor": "#ffd700", "accentBgColor": "#826e00", "accentAnchorColor": "#ffd700", "accentContrastColor": "#ffd700"]),
        ("#00b200", "#fffaf0", false, ["primaryColor": "#00b200", "primaryTextColor": "#ffffff", "primaryDarkColor": "#00b200", "primaryLightColor": "#01d601", "primaryBgColor": "#01d601", "primaryAnchorColor": "#00b200", "primaryContrastColor": "#00b200", "navColor": "#fffaf0", "navTextColor": "#000000", "navDarkColor": "#686662", "navLightColor": "#fffaf0", "navBgColor": "#686662", "navAnchorColor": "#686662", "navContrastColor": "#686662", "accentColor": "#00b200", "accentTextColor": "#ffffff", "accentDarkColor": "#00b200", "accentLightColor": "#01d601", "accentBgColor": "#01d601", "accentAnchorColor": "#00b200", "accentContrastColor": "#00b200"]),
        ("#00b200", "#fffaf0", true, ["primaryColor": "#00b200", "primaryTextColor": "#ffffff", "primaryDarkColor": "#00b200", "primaryLightColor": "#01d601", "primaryBgColor": "#00b200", "primaryAnchorColor": "#01d601", "primaryContrastColor": "#00b200", "navColor": "#fffaf0", "navTextColor": "#000000", "navDarkColor": "#686662", "navLightColor": "#fffaf0", "navBgColor": "#fffaf0", "navAnchorColor": "#fffaf0", "navContrastColor": "#fffaf0", "accentColor": "#00b200", "accentTextColor": "#ffffff", "accentDarkColor": "#00b200", "accentLightColor": "#01d601", "accentBgColor": "#00b200", "accentAnchorColor": "#01d601", "accentContrastColor": "#00b200"]),
        ("#808080", "#000000", false, ["primaryColor": "#808080", "primaryTextColor": "#000000", "primaryDarkColor": "#666666", "primaryLightColor": "#808080", "primaryBgColor": "#808080", "primaryAnchorColor": "#666666", "primaryContrastColor": "#666666", "navColor": "#000000", "navTextColor": "#ffffff", "navDarkColor": "#000000", "navLightColor": "#959595", "navBgColor": "#000000", "navAnchorColor": "#000000", "navContrastColor": "#000000", "accentColor": "#000000", "accentTextColor": "#ffffff", "accentDarkColor": "#000000", "accentLightColor": "#959595", "accentBgColor": "#000000", "accentAnchorColor": "#000000", "accentContrastColor": "#000000"]),
        ("#808080", "#000000", true, ["primaryColor": "#808080", "primaryTextColor": "#000000", "primaryDarkColor": "#666666", "primaryLightColor": "#808080", "primaryBgColor": "#666666", "primaryAnchorColor": "#808080", "primaryContrastColor": "#808080", "navColor": "#000000", "navTextColor": "#ffffff", "navDarkColor": "#000000", "navLightColor": "#959595", "navBgColor": "#959595", "navAnchorColor": "#959595", "navContrastColor": "#959595", "accentColor": "#000000", "accentTextColor": "#ffffff", "accentDarkColor": "#000000", "accentLightColor": "#959595", "accentBgColor": "#959595", "accentAnchorColor": "#959595", "accentContrastColor": "#959595"]),
    ]

    func testColorMetaMatchesElm() {
        for row in Self.metas {
            let meta = ColorMeta(hex: row.hex)
            XCTAssertEqual(meta.color, row.hex, row.hex)
            XCTAssertEqual(meta.textColor, row.text, row.hex)
            XCTAssertEqual(meta.darkColor, row.dark, row.hex)
            XCTAssertEqual(meta.lightColor, row.light, row.hex)
            XCTAssertEqual(meta.isDark, row.isDark, row.hex)
        }
    }

    func testServerThemeMatchesElmFieldForField() {
        for row in Self.themes {
            let theme = ServerTheme(primary: ColorMeta(hex: row.primary), nav: ColorMeta(hex: row.nav), darkMode: row.dark)
            let actual: [String: String] = [
                "primaryColor": theme.primaryColor,
                "primaryTextColor": theme.primaryTextColor,
                "primaryDarkColor": theme.primaryDarkColor,
                "primaryLightColor": theme.primaryLightColor,
                "primaryBgColor": theme.primaryBgColor,
                "primaryAnchorColor": theme.primaryAnchorColor,
                "primaryContrastColor": theme.primaryContrastColor,
                "navColor": theme.navColor,
                "navTextColor": theme.navTextColor,
                "navDarkColor": theme.navDarkColor,
                "navLightColor": theme.navLightColor,
                "navBgColor": theme.navBgColor,
                "navAnchorColor": theme.navAnchorColor,
                "navContrastColor": theme.navContrastColor,
                "accentColor": theme.accentColor,
                "accentTextColor": theme.accentTextColor,
                "accentDarkColor": theme.accentDarkColor,
                "accentLightColor": theme.accentLightColor,
                "accentBgColor": theme.accentBgColor,
                "accentAnchorColor": theme.accentAnchorColor,
                "accentContrastColor": theme.accentContrastColor
            ]
            XCTAssertEqual(actual, row.expected, "\(row.primary) / \(row.nav) \(row.dark ? "dark" : "light")")
        }
    }

    func testLinkOnPrimaryFillUsesTheNavVariantThatContrastsWithTheFill() {
        let gold = ColorMeta(hex: "#ffd700")
        let navy = ColorMeta(hex: "#1e3d66")
        XCTAssertEqual(ServerTheme(primary: gold, nav: navy, darkMode: false).linkOnPrimaryColor, navy.darkColor)
        XCTAssertEqual(ServerTheme(primary: navy, nav: navy, darkMode: false).linkOnPrimaryColor, navy.lightColor)
    }

    func testTranslucentWashesAreCSSHexWithAlpha() {
        let dark = ServerTheme(primary: ColorMeta(hex: "#1e3d66"), nav: ColorMeta(hex: "#f5c542"), darkMode: true)
        let light = ServerTheme(primary: ColorMeta(hex: "#1e3d66"), nav: ColorMeta(hex: "#f5c542"), darkMode: false)
        XCTAssertEqual(dark.transparentPrimaryColor, "#1e3d66F0")
        XCTAssertEqual([dark.transparentBackgroundColor, dark.barelyTransparentBackgroundColor], ["#000A", "#000D"])
        XCTAssertEqual([light.transparentBackgroundColor, light.barelyTransparentBackgroundColor], ["#FFFA", "#FFFD"])
    }

    func testTextOnAnchorFillsReadsEvenWhereTheBackgroundDoesNot() {
        // Light-mode vivid green: Elm's anchor is the green itself (2.85:1 against the white page), so the page background is a poor
        // label on a filled control. Black reads; the pairing falls back to it.
        let green = ServerTheme(primary: ColorMeta(hex: "#00b200"), nav: ColorMeta(hex: "#424242"), darkMode: false)
        XCTAssertEqual(green.primaryAnchorColor, "#00b200")
        XCTAssertEqual(green.onPrimaryAnchorColor, "#000000")
        XCTAssertGreaterThanOrEqual(RGBColor(hex: green.primaryAnchorColor).contrast(with: RGBColor(hex: green.onPrimaryAnchorColor)), BrandPalette.minimumContrast)
        // Where the page background reads, it stays Elm's pairing (navy's dark-mode anchor on the dark page).
        let navy = ServerTheme(primary: ColorMeta(hex: "#1e3d66"), nav: ColorMeta(hex: "#f5c542"), darkMode: true)
        XCTAssertEqual(navy.onPrimaryAnchorColor, navy.backgroundColor)
    }

    func testCountBadgesUseTheAccentNotThePrimaryTint() {
        // A pale primary beside a saturated navigation color: Elm's accent is the navigation color, so a fill of `accentAnchorColor`
        // follows it while the primary anchor (links) stays the primary's. Either fill gets a label that reads on it.
        for dark in [false, true] {
            let theme = ServerTheme(primary: ColorMeta(hex: "#fff3b0"), nav: ColorMeta(hex: "#1e3d66"), darkMode: dark)
            XCTAssertFalse(theme.accentIsPrimary)
            XCTAssertNotEqual(theme.accentAnchorColor, theme.primaryAnchorColor)
            for (fill, label) in [(theme.accentAnchorColor, theme.onAccentAnchorColor), (theme.primaryAnchorColor, theme.onPrimaryAnchorColor)] {
                XCTAssertGreaterThanOrEqual(RGBColor(hex: fill).contrast(with: RGBColor(hex: label)), BrandPalette.minimumContrast, "\(fill) / \(label) dark=\(dark)")
            }
        }
    }
}
