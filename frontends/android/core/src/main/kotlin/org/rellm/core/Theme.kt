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
    }
}

/** The colors the splash and the tab bar tint use; `BrandPalette` in the iOS app. */
data class BrandPalette(val primary: RGBColor, val onPrimary: RGBColor, val tint: RGBColor) {
    companion object {
        const val MINIMUM_CONTRAST = 3.0

        fun of(branding: ServerBranding, dark: Boolean): BrandPalette {
            val primary = branding.primary
            val navigation = branding.navigation
            // The server's own rule (ColorMeta, as the web app's navbar text): a light color (luma > 0.5) takes black, else white,
            // unless that leaves it hard to read: then whichever of black/white reads better.
            val preferred = if (ColorMeta.fromHex(primary.hex).textColor == "#000000") RGBColor.BLACK else RGBColor.WHITE
            val onPrimary = if (primary.contrast(preferred) >= MINIMUM_CONTRAST) preferred else primary.readableForeground
            val surface = if (dark) RGBColor.DARK_BACKGROUND else RGBColor.WHITE
            val readable = listOf(primary, navigation).firstOrNull { it.contrast(surface) >= MINIMUM_CONTRAST }
            val tint = readable ?: run {
                val target = if (dark) RGBColor.WHITE else RGBColor.BLACK
                var adjusted = primary
                for (step in 1..10) {
                    if (adjusted.contrast(surface) < MINIMUM_CONTRAST) adjusted = primary.mixed(target, step / 10.0)
                }
                adjusted
            }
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
    val primaryBgColor get() = if (darkMode) primary.darkColor else primary.lightColor
    val primaryAnchorColor get() = if (darkMode) primary.lightColor else primary.darkColor
    val primaryContrastColor get() = if (primary.saturation > 0.5) primary.color else primaryAnchorColor

    val navColor get() = nav.color
    val navTextColor get() = nav.textColor
    val navBgColor get() = if (darkMode) nav.lightColor else nav.darkColor
    val navAnchorColor get() = if (darkMode) nav.lightColor else nav.darkColor
    val navContrastColor get() = if (nav.saturation > 0.5) nav.color else navAnchorColor

    val accentColor get() = accent.color
    val accentTextColor get() = accent.textColor
    val accentBgColor
        get() = if (accentIsPrimary) (if (darkMode) accent.darkColor else accent.lightColor)
        else (if (darkMode) accent.lightColor else accent.darkColor)
    val accentAnchorColor get() = if (darkMode) accent.lightColor else accent.darkColor
    val accentContrastColor get() = if (accent.saturation > 0.5) accent.color else accentAnchorColor

    companion object {
        /**
         * How the web app paints a card of this server's: a border in the anchor color at 50% over a wash of the primary at
         * 5/255 (the alphas are the hex suffixes `80` and `05` of the Elm stylesheet).
         */
        const val CARD_BORDER_ALPHA = 0x80 / 255.0
        const val CARD_WASH_ALPHA = 0x05 / 255.0

        fun of(branding: ServerBranding, dark: Boolean) = ServerTheme(
            ColorMeta.fromArgb(branding.primaryColor ?: ServerBranding.DEFAULT_PRIMARY_COLOR),
            ColorMeta.fromArgb(branding.navigationColor ?: ServerBranding.DEFAULT_NAVIGATION_COLOR), dark,
        )
    }
}
