import XCTest

@testable import RellmCore

final class ColorTests: XCTestCase {
    func testArgbUsesLow24BitsOnly() {
        XCTAssertEqual(RGBColor(argb: 0xFF80_4020).hex, "#804020")
        XCTAssertEqual(RGBColor(argb: 0x0080_4020).hex, "#804020")
    }

    func testContrastExtremes() {
        XCTAssertEqual(RGBColor.black.contrast(with: .white), 21, accuracy: 0.001)
        XCTAssertEqual(RGBColor.white.contrast(with: .white), 1, accuracy: 0.001)
    }

    func testReadableForeground() {
        XCTAssertEqual(RGBColor(argb: 0x111111).readableForeground, .white)
        XCTAssertEqual(RGBColor(argb: 0xEEEEEE).readableForeground, .black)
    }

    func testTextOnPrimaryIsBlackOrWhiteNeverTheNavigationColor() {
        var branding = ServerBranding()
        branding.primaryColor = 0x1B3A57  // dark blue
        branding.navigationColor = 0xF5C542  // a readable gold: still not used
        let palette = BrandPalette(branding: branding, dark: false)
        XCTAssertEqual(palette.primary.hex, "#1b3a57")
        XCTAssertEqual(palette.onPrimary, .white)

        branding.primaryColor = 0xFAFAFA
        branding.navigationColor = 0xFFFFFF
        XCTAssertEqual(BrandPalette(branding: branding, dark: false).onPrimary, .black)
        branding.primaryColor = 0xFFD700  // bright yellow
        XCTAssertEqual(BrandPalette(branding: branding, dark: true).onPrimary, .black)
    }

    func testTextOnPrimaryFollowsColorMetaNotWCAGContrast() {
        // A mid gray: WCAG contrast slightly prefers black, but ColorMeta (the web app's rule: luma <= 0.5 takes white) says white.
        var branding = ServerBranding()
        branding.primaryColor = 0x7A7A7A
        XCTAssertEqual(RGBColor(argb: 0x7A7A7A).readableForeground, .black)
        XCTAssertEqual(ColorMeta(argb: 0x7A7A7A).textColor, "#ffffff")
        XCTAssertEqual(BrandPalette(branding: branding, dark: false).onPrimary, .white)
    }

    func testTextOnPrimaryFallsBackWhenColorMetaChoiceIsUnreadable() {
        // A vivid green: ColorMeta says white (luma <= 0.5), but white is under 3:1 on it and black is far better.
        var branding = ServerBranding()
        branding.primaryColor = 0x00B200
        let green = RGBColor(argb: 0x00B200)
        XCTAssertEqual(ColorMeta(argb: 0x00B200).textColor, "#ffffff")
        XCTAssertLessThan(green.contrast(with: .white), BrandPalette.minimumContrast)
        XCTAssertEqual(BrandPalette(branding: branding, dark: false).onPrimary, .black)
    }

    func testDefaultServerColorsGiveReadableTintInBothAppearances() {
        let branding = ServerBranding()  // #424242 primary, white navigation
        let light = BrandPalette(branding: branding, dark: false)
        let dark = BrandPalette(branding: branding, dark: true)
        XCTAssertGreaterThanOrEqual(light.tint.contrast(with: .white), BrandPalette.minimumContrast)
        XCTAssertGreaterThanOrEqual(dark.tint.contrast(with: .darkBackground), BrandPalette.minimumContrast)
    }

    func testTheSelectedTabWearsTheNavigationColor() {
        var branding = ServerBranding()
        branding.primaryColor = 0x001F3F
        branding.navigationColor = 0xD2691E
        for dark in [false, true] {
            let palette = BrandPalette(branding: branding, dark: dark)
            XCTAssertEqual(palette.nav.hex, "#d2691e")
            XCTAssertGreaterThanOrEqual(palette.nav.contrast(with: palette.onNav), BrandPalette.minimumContrast)
            XCTAssertEqual(palette.navTint.hex, branding.serverTheme(dark: dark).navAnchorColor)
            XCTAssertGreaterThanOrEqual(palette.navOnPrimary.contrast(with: palette.primary), BrandPalette.minimumContrast)
        }
    }

    func testANavigationColorLikeThePageStillMarksTheSelectedTab() {
        for (color, dark) in [(UInt32(0xFFFFFF), false), (UInt32(0), true)] {
            var branding = ServerBranding()
            branding.navigationColor = color
            let palette = BrandPalette(branding: branding, dark: dark)
            XCTAssertEqual(palette.nav, palette.navTint)
            XCTAssertGreaterThanOrEqual(palette.nav.contrast(with: dark ? .darkBackground : .white), BrandPalette.minimumContrast)
            XCTAssertGreaterThanOrEqual(palette.nav.contrast(with: palette.onNav), BrandPalette.minimumContrast)
        }
    }

    func testTintIsThePrimaryAnchorColorNotTheRawPrimary() {
        // A pale yellow: dark enough to read on white only in its darkened variant, but fine as it is on the dark page.
        var branding = ServerBranding()
        branding.primaryColor = 0xFFF3B0
        branding.navigationColor = 0xFFFFFF
        let light = BrandPalette(branding: branding, dark: false).tint
        XCTAssertEqual(light.hex, "#827c5a")
        XCTAssertGreaterThanOrEqual(light.contrast(with: .white), BrandPalette.minimumContrast)
        XCTAssertEqual(BrandPalette(branding: branding, dark: true).tint.hex, "#fff3b0")
    }

    func testSaturatedDarkPrimaryIsLightenedOnTheDarkPage() {
        // Bull City-style navy: a saturated color that ColorMeta's `primaryContrastColor` keeps as it is (a *fill*), which is
        // unreadable as a link on the dark page (contrast 1.6:1). Links wear the anchor: the lighter variant in dark mode.
        var branding = ServerBranding()
        branding.primaryColor = 0x1E3D66
        branding.navigationColor = 0xF5C542
        let light = BrandPalette(branding: branding, dark: false).tint
        let dark = BrandPalette(branding: branding, dark: true).tint
        XCTAssertEqual(light.hex, "#1e3d66")
        XCTAssertEqual(dark.hex, "#4a98fc")
        XCTAssertGreaterThanOrEqual(dark.contrast(with: .darkBackground), BrandPalette.minimumContrast)
        XCTAssertEqual(branding.serverTheme(dark: true).primaryContrastColor, "#1e3d66")
        XCTAssertEqual(branding.serverTheme(dark: true).primaryAnchorColor, dark.hex)
    }

    func testRGBColorFromHex() {
        XCTAssertEqual(RGBColor(hex: "#4a98fc").hex, "#4a98fc")
        XCTAssertEqual(RGBColor(hex: "#000000"), .black)
    }
}
