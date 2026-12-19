package org.rellm.app.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.lightColorScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.rellm.core.BrandPalette
import org.rellm.core.RGBColor
import org.rellm.core.ServerBranding
import org.rellm.core.ServerTheme

/** `#rrggbb` -> Compose color. */
fun hexColor(hex: String): Color {
    val h = hex.removePrefix("#")
    val v = h.padEnd(6, '0').take(6).toLongOrNull(16) ?: 0L
    return Color(0xFF000000 or v)
}

fun RGBColor.compose(): Color = Color(red.toFloat(), green.toFloat(), blue.toFloat())

/**
 * The colors a server's pages wear: the web app's `UI.ServerTheme` (primary/nav/accent, anchors, card border and wash) plus the
 * contrast-checked palette for the top bar. One per server, in light or dark.
 */
@Immutable
class AppTheme(val branding: ServerBranding, val dark: Boolean) {
    val server: ServerTheme = ServerTheme.of(branding, dark)
    val palette: BrandPalette = BrandPalette.of(branding, dark)

    val primary: Color = palette.primary.compose()
    val onPrimary: Color = palette.onPrimary.compose()
    /**
     * Links, buttons, switches, selection: `primaryAnchorColor` (Elm's `a { color }`) -- the primary color in the shade that reads
     * on the page (lighter in dark mode, darker in light mode). Never the raw primary or `primaryContrastColor`: those keep a saturated
     * color as it is, which is a *fill*, and a navy link is unreadable on the dark page.
     */
    val tint: Color = palette.tint.compose()
    /** What is written on a `tint` fill: the page background (Elm's pairing) where that reads, else black/white (`ServerTheme.onPrimaryAnchorColor`). */
    val onTint: Color = hexColor(server.onPrimaryAnchorColor)
    /** `accentAnchorColor` (whichever of primary/navigation is more vibrant, page-readable): solid indicators and count badges. */
    val accentAnchor: Color = hexColor(server.accentAnchorColor)
    /** What is written on an `accentAnchor` fill. */
    val onAccentAnchor: Color = hexColor(server.onAccentAnchorColor)

    val background: Color = hexColor(server.backgroundColor)
    val text: Color = hexColor(server.textColor)
    val nav: Color = hexColor(server.navColor)
    val onNav: Color = hexColor(server.navTextColor)
    val navAnchor: Color = hexColor(server.navAnchorColor)
    val anchor: Color = hexColor(server.primaryAnchorColor)
    val cardBorder: Color = anchor.copy(alpha = ServerTheme.CARD_BORDER_ALPHA.toFloat())
    val cardWash: Color = hexColor(server.primaryColor).copy(alpha = ServerTheme.CARD_WASH_ALPHA.toFloat())
    val warning: Color = hexColor(server.warningAnchorColor)
    val surfaceVariant: Color = if (dark) Color(0xFF23262D) else Color(0xFFF1F2F4)
    val outline: Color = if (dark) Color(0xFF3B3F48) else Color(0xFFD5D7DC)
    val muted: Color = text.copy(alpha = 0.62f)
}

val LocalAppTheme = compositionLocalOf { AppTheme(ServerBranding.FALLBACK, false) }

private val AppTypography = Typography().let { base ->
    base.copy(
        titleLarge = base.titleLarge.copy(fontWeight = FontWeight.Medium),
        titleMedium = base.titleMedium.copy(fontWeight = FontWeight.Medium),
        bodyLarge = TextStyle(fontSize = 16.sp, lineHeight = 23.sp),
        bodyMedium = TextStyle(fontSize = 14.sp, lineHeight = 20.sp),
    )
}

/** Material 3 dressed in a server's colors; dynamic (wallpaper) color is deliberately off: the server's look is the brand. */
@Composable
fun RellmTheme(theme: AppTheme, content: @Composable () -> Unit) {
    val scheme = if (theme.dark) {
        darkColorScheme(
            primary = theme.tint, onPrimary = theme.onTint, secondary = theme.tint, onSecondary = theme.onTint,
            background = theme.background, onBackground = theme.text, surface = theme.background, onSurface = theme.text,
            surfaceVariant = theme.surfaceVariant, onSurfaceVariant = theme.muted, outline = theme.outline, outlineVariant = theme.outline,
            primaryContainer = theme.primary, onPrimaryContainer = theme.onPrimary,
            surfaceContainer = theme.surfaceVariant, surfaceContainerHigh = theme.surfaceVariant, surfaceContainerHighest = theme.surfaceVariant,
            surfaceContainerLow = theme.background, surfaceContainerLowest = theme.background,
            error = Color(0xFFFF6B6B),
        )
    } else {
        lightColorScheme(
            primary = theme.tint, onPrimary = theme.onTint, secondary = theme.tint, onSecondary = theme.onTint,
            background = theme.background, onBackground = theme.text, surface = theme.background, onSurface = theme.text,
            surfaceVariant = theme.surfaceVariant, onSurfaceVariant = theme.muted, outline = theme.outline, outlineVariant = theme.outline,
            primaryContainer = theme.primary, onPrimaryContainer = theme.onPrimary,
            surfaceContainer = theme.surfaceVariant, surfaceContainerHigh = theme.surfaceVariant, surfaceContainerHighest = theme.surfaceVariant,
            surfaceContainerLow = theme.background, surfaceContainerLowest = theme.background,
            error = Color(0xFFB3261E),
        )
    }
    CompositionLocalProvider(LocalAppTheme provides theme) {
        MaterialTheme(
            colorScheme = scheme, typography = AppTypography,
            shapes = Shapes(small = RoundedCornerShape(8.dp), medium = RoundedCornerShape(12.dp), large = RoundedCornerShape(16.dp)),
            content = content,
        )
    }
}

/** The theme of the server an item is from (its own colors on its card), falling back to the app's. */
@Composable
fun themeFor(host: String?, others: Map<String, ServerBranding>, main: AppTheme = LocalAppTheme.current): AppTheme {
    val branding = host?.let { others[it] } ?: return main
    return remember(branding, main.dark) { AppTheme(branding, main.dark) }
}

@Composable
fun isDark(): Boolean = isSystemInDarkTheme()
