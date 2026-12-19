package org.rellm.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/**
 * The Elm SPA's `UI.ServerTheme` is the one definition of a server's colors; this holds the Kotlin port to the *same table* as
 * `frontends/elm-spa/tests/ServerThemeTests.elm` (and iOS's `ServerThemeParityTests`), whose expectations were checked against
 * the Elm code itself. Change one and the other two must change with it.
 */
class ServerThemeParityTests {
    private data class MetaRow(val hex: String, val text: String, val dark: String, val light: String, val isDark: Boolean)
    private class ThemeRow(val primary: String, val nav: String, val dark: Boolean, val expected: Map<String, String>)

    private val metas = listOf(
        MetaRow("#424242", "#ffffff", "#424242", "#898989", false),
        MetaRow("#ffffff", "#000000", "#686868", "#ffffff", true),
        MetaRow("#1e3d66", "#ffffff", "#1e3d66", "#4a98fc", false),
        MetaRow("#2e86ab", "#ffffff", "#2e86ab", "#37a1cd", false),
        MetaRow("#a23b72", "#ffffff", "#a23b72", "#ff66c5", false),
        MetaRow("#ffd700", "#000000", "#826e00", "#ffd700", true),
        MetaRow("#00b200", "#ffffff", "#00b200", "#01d601", false),
        MetaRow("#808080", "#000000", "#666666", "#808080", true),
        MetaRow("#000000", "#ffffff", "#000000", "#959595", false),
        MetaRow("#f5c542", "#000000", "#9d7e2a", "#f5c542", true),
        MetaRow("#7a7a7a", "#ffffff", "#7a7a7a", "#929292", false),
        MetaRow("#fffaf0", "#000000", "#686662", "#fffaf0", true),
    )

    private val themes = listOf(
        ThemeRow("#1e3d66", "#f5c542", false, mapOf(
            "primaryColor" to "#1e3d66",
            "primaryTextColor" to "#ffffff",
            "primaryDarkColor" to "#1e3d66",
            "primaryLightColor" to "#4a98fc",
            "primaryBgColor" to "#4a98fc",
            "primaryAnchorColor" to "#1e3d66",
            "primaryContrastColor" to "#1e3d66",
            "navColor" to "#f5c542",
            "navTextColor" to "#000000",
            "navDarkColor" to "#9d7e2a",
            "navLightColor" to "#f5c542",
            "navBgColor" to "#9d7e2a",
            "navAnchorColor" to "#9d7e2a",
            "navContrastColor" to "#f5c542",
            "accentColor" to "#f5c542",
            "accentTextColor" to "#000000",
            "accentDarkColor" to "#9d7e2a",
            "accentLightColor" to "#f5c542",
            "accentBgColor" to "#9d7e2a",
            "accentAnchorColor" to "#9d7e2a",
            "accentContrastColor" to "#f5c542"
        )),
        ThemeRow("#1e3d66", "#f5c542", true, mapOf(
            "primaryColor" to "#1e3d66",
            "primaryTextColor" to "#ffffff",
            "primaryDarkColor" to "#1e3d66",
            "primaryLightColor" to "#4a98fc",
            "primaryBgColor" to "#1e3d66",
            "primaryAnchorColor" to "#4a98fc",
            "primaryContrastColor" to "#1e3d66",
            "navColor" to "#f5c542",
            "navTextColor" to "#000000",
            "navDarkColor" to "#9d7e2a",
            "navLightColor" to "#f5c542",
            "navBgColor" to "#f5c542",
            "navAnchorColor" to "#f5c542",
            "navContrastColor" to "#f5c542",
            "accentColor" to "#f5c542",
            "accentTextColor" to "#000000",
            "accentDarkColor" to "#9d7e2a",
            "accentLightColor" to "#f5c542",
            "accentBgColor" to "#f5c542",
            "accentAnchorColor" to "#f5c542",
            "accentContrastColor" to "#f5c542"
        )),
        ThemeRow("#424242", "#ffffff", false, mapOf(
            "primaryColor" to "#424242",
            "primaryTextColor" to "#ffffff",
            "primaryDarkColor" to "#424242",
            "primaryLightColor" to "#898989",
            "primaryBgColor" to "#898989",
            "primaryAnchorColor" to "#424242",
            "primaryContrastColor" to "#424242",
            "navColor" to "#ffffff",
            "navTextColor" to "#000000",
            "navDarkColor" to "#686868",
            "navLightColor" to "#ffffff",
            "navBgColor" to "#686868",
            "navAnchorColor" to "#686868",
            "navContrastColor" to "#686868",
            "accentColor" to "#ffffff",
            "accentTextColor" to "#000000",
            "accentDarkColor" to "#686868",
            "accentLightColor" to "#ffffff",
            "accentBgColor" to "#686868",
            "accentAnchorColor" to "#686868",
            "accentContrastColor" to "#686868"
        )),
        ThemeRow("#424242", "#ffffff", true, mapOf(
            "primaryColor" to "#424242",
            "primaryTextColor" to "#ffffff",
            "primaryDarkColor" to "#424242",
            "primaryLightColor" to "#898989",
            "primaryBgColor" to "#424242",
            "primaryAnchorColor" to "#898989",
            "primaryContrastColor" to "#898989",
            "navColor" to "#ffffff",
            "navTextColor" to "#000000",
            "navDarkColor" to "#686868",
            "navLightColor" to "#ffffff",
            "navBgColor" to "#ffffff",
            "navAnchorColor" to "#ffffff",
            "navContrastColor" to "#ffffff",
            "accentColor" to "#ffffff",
            "accentTextColor" to "#000000",
            "accentDarkColor" to "#686868",
            "accentLightColor" to "#ffffff",
            "accentBgColor" to "#ffffff",
            "accentAnchorColor" to "#ffffff",
            "accentContrastColor" to "#ffffff"
        )),
        ThemeRow("#2e86ab", "#a23b72", false, mapOf(
            "primaryColor" to "#2e86ab",
            "primaryTextColor" to "#ffffff",
            "primaryDarkColor" to "#2e86ab",
            "primaryLightColor" to "#37a1cd",
            "primaryBgColor" to "#37a1cd",
            "primaryAnchorColor" to "#2e86ab",
            "primaryContrastColor" to "#2e86ab",
            "navColor" to "#a23b72",
            "navTextColor" to "#ffffff",
            "navDarkColor" to "#a23b72",
            "navLightColor" to "#ff66c5",
            "navBgColor" to "#a23b72",
            "navAnchorColor" to "#a23b72",
            "navContrastColor" to "#a23b72",
            "accentColor" to "#a23b72",
            "accentTextColor" to "#ffffff",
            "accentDarkColor" to "#a23b72",
            "accentLightColor" to "#ff66c5",
            "accentBgColor" to "#a23b72",
            "accentAnchorColor" to "#a23b72",
            "accentContrastColor" to "#a23b72"
        )),
        ThemeRow("#2e86ab", "#a23b72", true, mapOf(
            "primaryColor" to "#2e86ab",
            "primaryTextColor" to "#ffffff",
            "primaryDarkColor" to "#2e86ab",
            "primaryLightColor" to "#37a1cd",
            "primaryBgColor" to "#2e86ab",
            "primaryAnchorColor" to "#37a1cd",
            "primaryContrastColor" to "#2e86ab",
            "navColor" to "#a23b72",
            "navTextColor" to "#ffffff",
            "navDarkColor" to "#a23b72",
            "navLightColor" to "#ff66c5",
            "navBgColor" to "#ff66c5",
            "navAnchorColor" to "#ff66c5",
            "navContrastColor" to "#a23b72",
            "accentColor" to "#a23b72",
            "accentTextColor" to "#ffffff",
            "accentDarkColor" to "#a23b72",
            "accentLightColor" to "#ff66c5",
            "accentBgColor" to "#ff66c5",
            "accentAnchorColor" to "#ff66c5",
            "accentContrastColor" to "#a23b72"
        )),
        ThemeRow("#ffd700", "#424242", false, mapOf(
            "primaryColor" to "#ffd700",
            "primaryTextColor" to "#000000",
            "primaryDarkColor" to "#826e00",
            "primaryLightColor" to "#ffd700",
            "primaryBgColor" to "#ffd700",
            "primaryAnchorColor" to "#826e00",
            "primaryContrastColor" to "#ffd700",
            "navColor" to "#424242",
            "navTextColor" to "#ffffff",
            "navDarkColor" to "#424242",
            "navLightColor" to "#898989",
            "navBgColor" to "#424242",
            "navAnchorColor" to "#424242",
            "navContrastColor" to "#424242",
            "accentColor" to "#ffd700",
            "accentTextColor" to "#000000",
            "accentDarkColor" to "#826e00",
            "accentLightColor" to "#ffd700",
            "accentBgColor" to "#ffd700",
            "accentAnchorColor" to "#826e00",
            "accentContrastColor" to "#ffd700"
        )),
        ThemeRow("#ffd700", "#424242", true, mapOf(
            "primaryColor" to "#ffd700",
            "primaryTextColor" to "#000000",
            "primaryDarkColor" to "#826e00",
            "primaryLightColor" to "#ffd700",
            "primaryBgColor" to "#826e00",
            "primaryAnchorColor" to "#ffd700",
            "primaryContrastColor" to "#ffd700",
            "navColor" to "#424242",
            "navTextColor" to "#ffffff",
            "navDarkColor" to "#424242",
            "navLightColor" to "#898989",
            "navBgColor" to "#898989",
            "navAnchorColor" to "#898989",
            "navContrastColor" to "#898989",
            "accentColor" to "#ffd700",
            "accentTextColor" to "#000000",
            "accentDarkColor" to "#826e00",
            "accentLightColor" to "#ffd700",
            "accentBgColor" to "#826e00",
            "accentAnchorColor" to "#ffd700",
            "accentContrastColor" to "#ffd700"
        )),
        ThemeRow("#00b200", "#fffaf0", false, mapOf(
            "primaryColor" to "#00b200",
            "primaryTextColor" to "#ffffff",
            "primaryDarkColor" to "#00b200",
            "primaryLightColor" to "#01d601",
            "primaryBgColor" to "#01d601",
            "primaryAnchorColor" to "#00b200",
            "primaryContrastColor" to "#00b200",
            "navColor" to "#fffaf0",
            "navTextColor" to "#000000",
            "navDarkColor" to "#686662",
            "navLightColor" to "#fffaf0",
            "navBgColor" to "#686662",
            "navAnchorColor" to "#686662",
            "navContrastColor" to "#686662",
            "accentColor" to "#00b200",
            "accentTextColor" to "#ffffff",
            "accentDarkColor" to "#00b200",
            "accentLightColor" to "#01d601",
            "accentBgColor" to "#01d601",
            "accentAnchorColor" to "#00b200",
            "accentContrastColor" to "#00b200"
        )),
        ThemeRow("#00b200", "#fffaf0", true, mapOf(
            "primaryColor" to "#00b200",
            "primaryTextColor" to "#ffffff",
            "primaryDarkColor" to "#00b200",
            "primaryLightColor" to "#01d601",
            "primaryBgColor" to "#00b200",
            "primaryAnchorColor" to "#01d601",
            "primaryContrastColor" to "#00b200",
            "navColor" to "#fffaf0",
            "navTextColor" to "#000000",
            "navDarkColor" to "#686662",
            "navLightColor" to "#fffaf0",
            "navBgColor" to "#fffaf0",
            "navAnchorColor" to "#fffaf0",
            "navContrastColor" to "#fffaf0",
            "accentColor" to "#00b200",
            "accentTextColor" to "#ffffff",
            "accentDarkColor" to "#00b200",
            "accentLightColor" to "#01d601",
            "accentBgColor" to "#00b200",
            "accentAnchorColor" to "#01d601",
            "accentContrastColor" to "#00b200"
        )),
        ThemeRow("#808080", "#000000", false, mapOf(
            "primaryColor" to "#808080",
            "primaryTextColor" to "#000000",
            "primaryDarkColor" to "#666666",
            "primaryLightColor" to "#808080",
            "primaryBgColor" to "#808080",
            "primaryAnchorColor" to "#666666",
            "primaryContrastColor" to "#666666",
            "navColor" to "#000000",
            "navTextColor" to "#ffffff",
            "navDarkColor" to "#000000",
            "navLightColor" to "#959595",
            "navBgColor" to "#000000",
            "navAnchorColor" to "#000000",
            "navContrastColor" to "#000000",
            "accentColor" to "#000000",
            "accentTextColor" to "#ffffff",
            "accentDarkColor" to "#000000",
            "accentLightColor" to "#959595",
            "accentBgColor" to "#000000",
            "accentAnchorColor" to "#000000",
            "accentContrastColor" to "#000000"
        )),
        ThemeRow("#808080", "#000000", true, mapOf(
            "primaryColor" to "#808080",
            "primaryTextColor" to "#000000",
            "primaryDarkColor" to "#666666",
            "primaryLightColor" to "#808080",
            "primaryBgColor" to "#666666",
            "primaryAnchorColor" to "#808080",
            "primaryContrastColor" to "#808080",
            "navColor" to "#000000",
            "navTextColor" to "#ffffff",
            "navDarkColor" to "#000000",
            "navLightColor" to "#959595",
            "navBgColor" to "#959595",
            "navAnchorColor" to "#959595",
            "navContrastColor" to "#959595",
            "accentColor" to "#000000",
            "accentTextColor" to "#ffffff",
            "accentDarkColor" to "#000000",
            "accentLightColor" to "#959595",
            "accentBgColor" to "#959595",
            "accentAnchorColor" to "#959595",
            "accentContrastColor" to "#959595"
        )),
    )

    @Test
    fun colorMetaMatchesElm() {
        for (row in metas) {
            val meta = ColorMeta.fromHex(row.hex)
            assertEquals(row.hex, meta.color, row.hex)
            assertEquals(row.text, meta.textColor, row.hex)
            assertEquals(row.dark, meta.darkColor, row.hex)
            assertEquals(row.light, meta.lightColor, row.hex)
            assertEquals(row.isDark, meta.isDark, row.hex)
        }
    }

    @Test
    fun serverThemeMatchesElmFieldForField() {
        for (row in themes) {
            val theme = ServerTheme(ColorMeta.fromHex(row.primary), ColorMeta.fromHex(row.nav), row.dark)
            val actual = mapOf(
                "primaryColor" to theme.primaryColor,
                "primaryTextColor" to theme.primaryTextColor,
                "primaryDarkColor" to theme.primaryDarkColor,
                "primaryLightColor" to theme.primaryLightColor,
                "primaryBgColor" to theme.primaryBgColor,
                "primaryAnchorColor" to theme.primaryAnchorColor,
                "primaryContrastColor" to theme.primaryContrastColor,
                "navColor" to theme.navColor,
                "navTextColor" to theme.navTextColor,
                "navDarkColor" to theme.navDarkColor,
                "navLightColor" to theme.navLightColor,
                "navBgColor" to theme.navBgColor,
                "navAnchorColor" to theme.navAnchorColor,
                "navContrastColor" to theme.navContrastColor,
                "accentColor" to theme.accentColor,
                "accentTextColor" to theme.accentTextColor,
                "accentDarkColor" to theme.accentDarkColor,
                "accentLightColor" to theme.accentLightColor,
                "accentBgColor" to theme.accentBgColor,
                "accentAnchorColor" to theme.accentAnchorColor,
                "accentContrastColor" to theme.accentContrastColor
            )
            assertEquals(row.expected, actual, "${row.primary} / ${row.nav} ${if (row.dark) "dark" else "light"}")
        }
    }

    @Test
    fun linkOnPrimaryFillUsesTheNavVariantThatContrastsWithTheFill() {
        val gold = ColorMeta.fromHex("#ffd700")
        val navy = ColorMeta.fromHex("#1e3d66")
        assertEquals(navy.darkColor, ServerTheme(gold, navy, false).linkOnPrimaryColor)
        assertEquals(navy.lightColor, ServerTheme(navy, navy, false).linkOnPrimaryColor)
    }

    @Test
    fun translucentWashesAreCssHexWithAlpha() {
        val dark = ServerTheme(ColorMeta.fromHex("#1e3d66"), ColorMeta.fromHex("#f5c542"), true)
        val light = ServerTheme(ColorMeta.fromHex("#1e3d66"), ColorMeta.fromHex("#f5c542"), false)
        assertEquals("#1e3d66F0", dark.transparentPrimaryColor)
        assertEquals("#000A" to "#000D", dark.transparentBackgroundColor to dark.barelyTransparentBackgroundColor)
        assertEquals("#FFFA" to "#FFFD", light.transparentBackgroundColor to light.barelyTransparentBackgroundColor)
    }

    @Test
    fun tintIsThePrimaryAnchorNotTheRawPrimary() {
        // Bull City-style navy: a saturated color `primaryContrastColor` keeps as is (a *fill*), unreadable as a link on the dark page.
        val branding = ServerBranding(primaryColor = 0xFF1E3D66L, navigationColor = 0xFFF5C542L)
        assertEquals("#1e3d66", BrandPalette.of(branding, dark = false).tint.hex)
        val dark = BrandPalette.of(branding, dark = true).tint
        assertEquals("#4a98fc", dark.hex)
        assertEquals(branding.serverTheme(true).primaryAnchorColor, dark.hex)
        assertEquals("#1e3d66", branding.serverTheme(true).primaryContrastColor)
        assertTrue(dark.contrast(RGBColor.DARK_BACKGROUND) >= BrandPalette.MINIMUM_CONTRAST)
    }

    @Test
    fun textOnAnchorFillsReadsEvenWhereTheBackgroundDoesNot() {
        // Light-mode vivid green: Elm's anchor is the green itself (2.85:1 against the white page), so the page background is a poor
        // label on a filled control. Black reads; the pairing falls back to it.
        val green = ServerBranding(primaryColor = 0xFF00B200L, navigationColor = 0xFF424242L).serverTheme(dark = false)
        assertEquals("#00b200", green.primaryAnchorColor)
        assertEquals("#000000", green.onPrimaryAnchorColor)
        assertTrue(RGBColor.fromHex(green.primaryAnchorColor).contrast(RGBColor.fromHex(green.onPrimaryAnchorColor)) >= BrandPalette.MINIMUM_CONTRAST)
        // Where the page background reads, it stays Elm's pairing (navy's dark-mode anchor on the dark page).
        val navy = ServerBranding(primaryColor = 0xFF1E3D66L, navigationColor = 0xFFF5C542L).serverTheme(dark = true)
        assertEquals(navy.backgroundColor, navy.onPrimaryAnchorColor)
    }

    @Test
    fun countBadgesUseTheAccentNotThePrimaryTint() {
        // A pale primary beside a saturated navigation color: Elm's accent is the navigation color (`accentIsPrimary` is false), so a
        // badge filled with `accentAnchorColor` follows it while the primary tint (links) stays the primary's anchor.
        val branding = ServerBranding(primaryColor = 0xFFFFF3B0L, navigationColor = 0xFF1E3D66L)
        for (dark in listOf(false, true)) {
            val theme = branding.serverTheme(dark)
            assertTrue(!theme.accentIsPrimary)
            assertTrue(theme.accentAnchorColor != theme.primaryAnchorColor)
            for (fill in listOf(theme.accentAnchorColor to theme.onAccentAnchorColor, theme.primaryAnchorColor to theme.onPrimaryAnchorColor)) {
                assertTrue(RGBColor.fromHex(fill.first).contrast(RGBColor.fromHex(fill.second)) >= BrandPalette.MINIMUM_CONTRAST)
            }
        }
    }
}
