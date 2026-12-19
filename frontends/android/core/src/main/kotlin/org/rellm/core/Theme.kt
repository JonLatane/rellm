package org.rellm.core

import kotlinx.serialization.Serializable
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/** A color in sRGB, channels 0...1. */
@Serializable
data class RGBColor(val red: Double, val green: Double, val blue: Double) {
    /** From an ARGB `uint32` as Rellm stores colors: only the low 24 bits count. */
    constructor(argb: Long) : this(
        ((argb shr 16) and 0xFF) / 255.0, ((argb shr 8) and 0xFF) / 255.0, (argb and 0xFF) / 255.0,
    )

    val hex: String
        get() {
            fun byte(v: Double) = Math.round(min(max(v, 0.0), 1.0) * 255).toInt()
            return "#%02x%02x%02x".format(byte(red), byte(green), byte(blue))
        }

    /** WCAG relative luminance. */
    val luminance: Double
        get() {
            fun linear(c: Double) = if (c <= 0.03928) c / 12.92 else ((c + 0.055) / 1.055).pow(2.4)
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

    fun contrast(other: RGBColor): Double {
        val lighter = max(luminance, other.luminance)
        val darker = min(luminance, other.luminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    fun mixed(other: RGBColor, amount: Double): RGBColor {
        val t = min(max(amount, 0.0), 1.0)
        return RGBColor(red + (other.red - red) * t, green + (other.green - green) * t, blue + (other.blue - blue) * t)
    }

    /** Black or white, whichever reads better on this color. */
    val readableForeground: RGBColor get() = if (contrast(WHITE) >= contrast(BLACK)) WHITE else BLACK

    companion object {
        val WHITE = RGBColor(1.0, 1.0, 1.0)
        val BLACK = RGBColor(0.0, 0.0, 0.0)
        val DARK_BACKGROUND = RGBColor(0x16181DL)

        /** From `#rrggbb` (what `ServerTheme` produces). */
        fun fromHex(hex: String): RGBColor = HexRGB.parse(hex).let { RGBColor(it.r / 255.0, it.g / 255.0, it.b / 255.0) }
    }
}

/**
 * The colors the splash and everything tinted on the page use; `BrandPalette` in the iOS app. `tint` is the Elm app's
 * `primaryAnchorColor` -- the variant of the primary color that reads as text on the page (lighter in dark mode, darker in light
 * mode), the color of every link there -- never the raw primary, which for a saturated navy is unreadable on a dark page.
 */
data class BrandPalette(val primary: RGBColor, val onPrimary: RGBColor, val tint: RGBColor) {
    companion object {
        const val MINIMUM_CONTRAST = 3.0

        fun of(branding: ServerBranding, dark: Boolean): BrandPalette {
            val primary = branding.primary
            // The server's own rule (ColorMeta, as the web app's navbar text): a light color (luma > 0.5) takes black, else white,
            // unless that leaves it hard to read: then whichever of black/white reads better.
            val preferred = if (ColorMeta.fromHex(primary.hex).textColor == "#000000") RGBColor.BLACK else RGBColor.WHITE
            val onPrimary = if (primary.contrast(preferred) >= MINIMUM_CONTRAST) preferred else primary.readableForeground
            val tint = RGBColor.fromHex(branding.serverTheme(dark).primaryAnchorColor)
            return BrandPalette(primary, onPrimary, tint)
        }
    }
}

/** A color and the variants Rellm's web app derives from it (`ColorMeta`). Colors are `#rrggbb` strings, as in Elm. */
data class ColorMeta(
    val color: String, val textColor: String, val darkColor: String, val lightColor: String,
    val luma: Double, val saturation: Double, val isDark: Boolean,
) {
    companion object {
        val NEUTRAL = fromRgb(HexRGB(0x42, 0x42, 0x42))

        fun fromArgb(argb: Long) = fromRgb(HexRGB(((argb shr 16) and 0xFF).toInt(), ((argb shr 8) and 0xFF).toInt(), (argb and 0xFF).toInt()))

        fun fromHex(hex: String) = fromRgb(HexRGB.parse(hex))

        fun fromRgb(rgb: HexRGB): ColorMeta {
            val color = rgb.hex
            val luma = rgb.luma
            // Note the Elm naming: a *light* color (luma > 0.5) is `isDark = true`, it takes black text.
            val isDark = luma > 0.5
            return if (isDark) ColorMeta(color, "#000000", ColorShading.darken(color), color, luma, rgb.saturation, true)
            else ColorMeta(color, "#ffffff", color, ColorShading.lighten(color), luma, rgb.saturation, false)
        }
    }
}

data class HexRGB(val r: Int, val g: Int, val b: Int) {
    val hex: String get() = "#%02x%02x%02x".format(r, g, b)
    val luma: Double get() = 0.2126 * (r / 255.0) + 0.7152 * (g / 255.0) + 0.0722 * (b / 255.0)
    val saturation: Double
        get() {
            val high = max(r, max(g, b)).toDouble()
            if (high <= 0) return 0.0
            return (high - min(r, min(g, b))) / high
        }

    companion object {
        fun parse(hex: String): HexRGB {
            fun byte(offset: Int) = if (hex.length >= offset + 2) hex.substring(offset, offset + 2).toIntOrNull(16) ?: 0 else 0
            return HexRGB(byte(1), byte(3), byte(5))
        }
    }
}

/** Elm's `Color.Manipulate`-style shading, with the web app's rounding. */
object ColorShading {
    fun darken(color: String) = search(shade(color, -20), -20) { it <= 0.5 }
    fun lighten(color: String) = search(shade(color, 20), 20) { it >= 0.5 }

    private fun search(start: String, percent: Int, done: (Double) -> Boolean): String {
        var color = start
        var iterations = 0
        while (!done(HexRGB.parse(color).luma) && iterations <= 40) {
            val shaded = shade(color, percent)
            if (shaded == color) return color
            color = shaded
            iterations++
        }
        return color
    }

    fun shade(hex: String, percent: Int): String {
        val rgb = HexRGB.parse(hex)
        val multiplier = (100 + percent) / 100.0
        fun adjust(channel: Int): Int {
            val n = channel.toDouble()
            val result = n * multiplier
            var nudged = result
            if (elmRound(result) == elmRound(n)) {
                if (multiplier > 1) nudged = n + 1 else if (multiplier < 1) nudged = n - 1
            }
            return elmRound(min(max(nudged, 0.0), 255.0))
        }
        return HexRGB(adjust(rgb.r), adjust(rgb.g), adjust(rgb.b)).hex
    }

    private fun elmRound(value: Double): Int = floor(value + 0.5).toInt()
}

/** `UI.ServerTheme`: the colors a server's pages wear, in light or dark mode. A port of the web app's, step for step. */
data class ServerTheme(val primary: ColorMeta, val nav: ColorMeta, val darkMode: Boolean) {
    // Whichever is vibrant wins accent: the primary only when it is much more saturated than the nav color.
    val accentIsPrimary: Boolean = primary.saturation >= nav.saturation + 0.65
    val accent: ColorMeta = if (accentIsPrimary) primary else nav

    val textColor get() = if (darkMode) "#eaeaea" else "#1a1a1a"
    val backgroundColor get() = if (darkMode) "#16181d" else "#ffffff"
    val warningAnchorColor get() = if (darkMode) "#EBDF1C" else "#bf6d00"

    val primaryColor get() = primary.color
    val primaryTextColor get() = primary.textColor
    val primaryDarkColor get() = primary.darkColor
    val primaryLightColor get() = primary.lightColor
    val primaryLuma get() = primary.luma
    val primarySaturation get() = primary.saturation
    val primaryBgColor get() = if (darkMode) primary.darkColor else primary.lightColor
    /**
     * The color of every link (Elm: `a { color: primaryAnchorColor }`), switch and starred heart: the variant of the primary color
     * that reads as text on the page background -- the *lighter* one in dark mode, the *darker* one in light mode. A saturated primary
     * is *not* kept as it is here (see `primaryContrastColor`): Bull City's navy would be unreadable on the dark page.
     */
    val primaryAnchorColor get() = if (darkMode) primary.lightColor else primary.darkColor
    /** The raw color when saturated enough to read as itself, else the anchor: a *fill* (`background-color-nav-contrast`), not text on the page. */
    val primaryContrastColor get() = if (primary.saturation > 0.5) primary.color else primaryAnchorColor
    /**
     * The color of a link sitting *on* a `primaryColor` fill (Elm: `.background-color-primary:not(.navbar, .account-row) a`), where the
     * primary's own anchor wouldn't stand out: the nav color's dark variant on a light fill (`primaryLuma > 0.55`), its light variant otherwise.
     */
    val linkOnPrimaryColor get() = if (primary.luma > 0.55) nav.darkColor else nav.lightColor

    /**
     * Native addition (Elm has no such identifier): the text on a solid *anchor* fill -- a button, a count badge, a selected chip.
     * Elm pairs an anchor fill with `backgroundColor`, which reads on every anchor except where the anchor is itself near the page
     * color's lightness (a vivid green `#00b200` stays its own anchor in light mode, 2.85:1 against white), so this keeps the
     * background when it reads at [BrandPalette.MINIMUM_CONTRAST] and otherwise takes black or white, whichever reads better.
     */
    val onPrimaryAnchorColor get() = legibleOn(primaryAnchorColor)
    /** [onPrimaryAnchorColor] for an `accentAnchorColor` fill. */
    val onAccentAnchorColor get() = legibleOn(accentAnchorColor)

    private fun legibleOn(fill: String): String {
        val fillColor = RGBColor.fromHex(fill)
        val preferred = RGBColor.fromHex(backgroundColor)
        return (if (fillColor.contrast(preferred) >= BrandPalette.MINIMUM_CONTRAST) preferred else fillColor.readableForeground).hex
    }

    val navColor get() = nav.color
    val navTextColor get() = nav.textColor
    val navDarkColor get() = nav.darkColor
    val navLightColor get() = nav.lightColor
    val navLuma get() = nav.luma
    val navSaturation get() = nav.saturation
    val navBgColor get() = if (darkMode) nav.lightColor else nav.darkColor
    val navAnchorColor get() = if (darkMode) nav.lightColor else nav.darkColor
    val navContrastColor get() = if (nav.saturation > 0.5) nav.color else navAnchorColor

    val accentColor get() = accent.color
    val accentTextColor get() = accent.textColor
    val accentDarkColor get() = accent.darkColor
    val accentLightColor get() = accent.lightColor
    val accentLuma get() = accent.luma
    val accentSaturation get() = accent.saturation
    val accentBgColor
        get() = if (accentIsPrimary) (if (darkMode) accent.darkColor else accent.lightColor)
        else (if (darkMode) accent.lightColor else accent.darkColor)
    val accentAnchorColor get() = if (darkMode) accent.lightColor else accent.darkColor
    val accentContrastColor get() = if (accent.saturation > 0.5) accent.color else accentAnchorColor

    // Translucent washes (CSS `#rrggbbaa`/`#rgba`, as Elm emits them)
    val transparentBackgroundColor get() = if (darkMode) "#000A" else "#FFFA"
    val transparentPrimaryColor get() = primary.color + "F0"
    val barelyTransparentBackgroundColor get() = if (darkMode) "#000D" else "#FFFD"

    companion object {
        /**
         * How the web app paints a card of this server's: a border in the anchor color at 50% over a wash of the primary at
         * 5/255 (the alphas are the hex suffixes `80` and `05` of the Elm stylesheet).
         */
        const val CARD_BORDER_ALPHA = 0x80 / 255.0
        const val CARD_WASH_ALPHA = 0x05 / 255.0

        fun of(branding: ServerBranding, dark: Boolean) = branding.serverTheme(dark)
    }
}
