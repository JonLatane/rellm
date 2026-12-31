import Foundation

/// A server color with everything needed to use it consistently: the text color that reads on it, and variants of
/// itself dark/light enough to pair with white/black text. A port of the Elm SPA's `UI.ServerTheme.ColorMeta`
/// (itself ported from the retired Tamagui app), so a server's colors are decided the same way -- the same text color,
/// the same light/dark variants -- in the web app and in the native one.
struct ColorMeta: Equatable, Sendable {
    /// `#rrggbb`.
    var color: String
    /// `#ffffff` or `#000000`.
    var textColor: String
    /// `color` itself when it already pairs with white text, else a darkened variant.
    var darkColor: String
    /// `color` itself when it already pairs with black text, else a lightened variant.
    var lightColor: String
    var luma: Double
    /// HSV saturation, 0...1.
    var saturation: Double
    /// Light enough that black text reads on it.
    var isDark: Bool

    /// The neutral placeholder used before a server's real colors are known (`#424242`).
    static let neutral = ColorMeta(rgb: HexRGB(r: 0x42, g: 0x42, b: 0x42))

    /// From a `ServerColors` ARGB value (only the low 24 bits matter).
    init(argb: UInt32) {
        self.init(rgb: HexRGB(r: Int((argb >> 16) & 0xFF), g: Int((argb >> 8) & 0xFF), b: Int(argb & 0xFF)))
    }

    /// From a `#rrggbb` string (anything unparseable is black, like the Elm code).
    init(hex: String) {
        self.init(rgb: HexRGB(hex: hex))
    }

    init(rgb: HexRGB) {
        let color = rgb.hex
        let luma = rgb.luma
        let isDark = luma > 0.5
        self.color = color
        self.luma = luma
        self.saturation = rgb.saturation
        self.isDark = isDark
        // Note the Elm naming: a *light* color (luma > 0.5) is `isDark = true`, it takes black text.
        if isDark {
            textColor = "#000000"
            lightColor = color
            darkColor = ColorShading.darken(color)
        } else {
            textColor = "#ffffff"
            darkColor = color
            lightColor = ColorShading.lighten(color)
        }
    }
}

/// An 8-bit-per-channel color.
struct HexRGB: Equatable, Sendable {
    var r: Int
    var g: Int
    var b: Int

    init(r: Int, g: Int, b: Int) {
        self.r = r
        self.g = g
        self.b = b
    }

    /// `#rrggbb` (missing or malformed pairs read as 0, as in the Elm port).
    init(hex: String) {
        func byte(at offset: Int) -> Int {
            let chars = Array(hex)
            guard chars.count >= offset + 2 else { return 0 }
            return Int(String(chars[offset..<offset + 2]), radix: 16) ?? 0
        }
        self.init(r: byte(at: 1), g: byte(at: 3), b: byte(at: 5))
    }

    var hex: String { String(format: "#%02x%02x%02x", r, g, b) }

    /// The original Tamagui app's simple (non-gamma-corrected) luma, distinct from WCAG relative luminance.
    var luma: Double { 0.2126 * (Double(r) / 255) + 0.7152 * (Double(g) / 255) + 0.0722 * (Double(b) / 255) }

    var saturation: Double {
        let high = Double(max(r, g, b))
        guard high > 0 else { return 0 }
        return (high - Double(min(r, g, b))) / high
    }
}

enum ColorShading {
    /// Repeatedly darkens (-20% steps) until the color pairs with white text -- the Tamagui search, exactly.
    static func darken(_ color: String) -> String {
        search(from: shade(color, percent: -20), percent: -20) { $0 <= 0.5 }
    }

    /// Repeatedly lightens (+20% steps) until the color pairs with black text.
    static func lighten(_ color: String) -> String {
        search(from: shade(color, percent: 20), percent: 20) { $0 >= 0.5 }
    }

    private static func search(from start: String, percent: Int, done: (Double) -> Bool) -> String {
        var color = start
        var iterations = 0
        while !done(HexRGB(hex: color).luma) && iterations <= 40 {
            let shaded = shade(color, percent: percent)
            if shaded == color { return color }
            color = shaded
            iterations += 1
        }
        return color
    }

    /// Scales every channel by the same multiplier (no per-channel floor, so hue and saturation are preserved --
    /// see the Elm `shade`), nudging a channel by one when the rounding would otherwise change nothing.
    static func shade(_ hex: String, percent: Int) -> String {
        let rgb = HexRGB(hex: hex)
        let multiplier = Double(100 + percent) / 100
        func adjust(_ channel: Int) -> Int {
            let n = Double(channel)
            let result = n * multiplier
            var nudged = result
            if elmRound(result) == elmRound(n) {
                if multiplier > 1 {
                    nudged = n + 1
                } else if multiplier < 1 {
                    nudged = n - 1
                }
            }
            return elmRound(min(max(nudged, 0), 255))
        }
        return HexRGB(r: adjust(rgb.r), g: adjust(rgb.g), b: adjust(rgb.b)).hex
    }

    /// Elm's `round` rounds half up (toward +infinity); Swift's `.rounded()` rounds half away from zero.
    private static func elmRound(_ value: Double) -> Int { Int((value + 0.5).rounded(.down)) }
}

/// A server's full color scheme for one appearance (light or dark): the cheap part of the Elm `fromColorMetas`.
struct ServerTheme: Equatable, Sendable {
    var primary: ColorMeta
    var nav: ColorMeta
    var accent: ColorMeta
    /// Whether `accent` is the primary color (it is the nav color otherwise).
    var accentIsPrimary: Bool
    var darkMode: Bool

    /// Page text and background, as the Elm app's `main.css` paints them.
    var textColor: String { darkMode ? "#eaeaea" : "#1a1a1a" }
    var backgroundColor: String { darkMode ? "#16181d" : "#ffffff" }
    /// Warning text that reads on the page background.
    var warningAnchorColor: String { darkMode ? "#EBDF1C" : "#bf6d00" }

    init(primary: ColorMeta, nav: ColorMeta, darkMode: Bool) {
        self.primary = primary
        self.nav = nav
        self.darkMode = darkMode
        // Whichever is vibrant wins accent: the primary only when it is much more saturated than the nav color.
        accentIsPrimary = primary.saturation >= nav.saturation + 0.65
        accent = accentIsPrimary ? primary : nav
    }

    // The primary color
    var primaryColor: String { primary.color }
    var primaryTextColor: String { primary.textColor }
    var primaryDarkColor: String { primary.darkColor }
    var primaryLightColor: String { primary.lightColor }
    var primaryLuma: Double { primary.luma }
    var primarySaturation: Double { primary.saturation }
    var primaryBgColor: String { darkMode ? primary.darkColor : primary.lightColor }
    /// The color of every link (Elm: `a { color: primaryAnchorColor }`), switch and star that is on: the variant of the primary color
    /// that reads as text on the page background -- the *lighter* one in dark mode, the *darker* one in light mode. A saturated
    /// primary is *not* kept as it is here (see `primaryContrastColor`): Bull City's navy would be unreadable on the dark page.
    var primaryAnchorColor: String { darkMode ? primary.lightColor : primary.darkColor }
    /// The raw color when it is saturated enough to read as itself, else the anchor variant. A *fill* (Elm's
    /// `background-color-nav-contrast`, with the page background as its text), not text on the page: use the anchor for that.
    var primaryContrastColor: String { primary.saturation > 0.5 ? primary.color : primaryAnchorColor }

    /// How the web app paints a card of this server's: a border in the anchor color at 50% (`border-color-primary-anchor-50`,
    /// full strength on hover/press) over a wash of the primary at 5/255 (`background-color-primary-5`): the alphas are the
    /// hex suffixes `80` and `05` of the Elm stylesheet; the colors are `primaryAnchorColor` and `primaryColor`.
    static let cardBorderAlpha = Double(0x80) / 255
    static let cardWashAlpha = Double(0x05) / 255

    /// The color of a link sitting *on* a `primaryColor` fill (Elm: `.background-color-primary:not(.navbar, .account-row) a`), where
    /// the primary's own anchor -- derived from that same fill -- wouldn't stand out: the nav color's dark variant on a light fill
    /// (`primaryLuma > 0.55`), its light variant otherwise.
    var linkOnPrimaryColor: String { primary.luma > 0.55 ? nav.darkColor : nav.lightColor }

    /// Native addition (Elm has no such identifier): the text on a solid *anchor* fill -- a prominent button, a count badge, a selected
    /// chip. Elm pairs an anchor fill with `backgroundColor`, which reads on every anchor except where the anchor is itself near the
    /// page color's lightness (a vivid green `#00b200` stays its own anchor in light mode, 2.85:1 against white; the dark-mode navy
    /// anchor `#4a98fc` is 2.9:1 against SwiftUI's default white label), so this keeps the background when it reads at
    /// `BrandPalette.minimumContrast` and otherwise takes black or white, whichever reads better.
    var onPrimaryAnchorColor: String { legibleOn(primaryAnchorColor) }
    /// `onPrimaryAnchorColor` for an `accentAnchorColor` fill.
    var onAccentAnchorColor: String { legibleOn(accentAnchorColor) }

    private func legibleOn(_ fill: String) -> String {
        let fillColor = RGBColor(hex: fill)
        let preferred = RGBColor(hex: backgroundColor)
        return (fillColor.contrast(with: preferred) >= BrandPalette.minimumContrast ? preferred : fillColor.readableForeground).hex
    }

    // The navigation color
    var navColor: String { nav.color }
    var navTextColor: String { nav.textColor }
    var navDarkColor: String { nav.darkColor }
    var navLightColor: String { nav.lightColor }
    var navLuma: Double { nav.luma }
    var navSaturation: Double { nav.saturation }
    var navBgColor: String { darkMode ? nav.lightColor : nav.darkColor }
    var navAnchorColor: String { darkMode ? nav.lightColor : nav.darkColor }
    var navContrastColor: String { nav.saturation > 0.5 ? nav.color : navAnchorColor }

    // The accent color (whichever of primary/nav is more vibrant)
    var accentColor: String { accent.color }
    var accentTextColor: String { accent.textColor }
    var accentDarkColor: String { accent.darkColor }
    var accentLightColor: String { accent.lightColor }
    var accentLuma: Double { accent.luma }
    var accentSaturation: Double { accent.saturation }
    /// Elm: a primary accent is (dark ? darkColor : lightColor); a nav accent is (dark ? lightColor : darkColor).
    var accentBgColor: String {
        accentIsPrimary
            ? (darkMode ? accent.darkColor : accent.lightColor)
            : (darkMode ? accent.lightColor : accent.darkColor)
    }
    var accentAnchorColor: String { darkMode ? accent.lightColor : accent.darkColor }
    var accentContrastColor: String { accent.saturation > 0.5 ? accent.color : accentAnchorColor }

    // Translucent washes (CSS `#rrggbbaa`/`#rgba`, as Elm emits them)
    var transparentBackgroundColor: String { darkMode ? "#000A" : "#FFFA" }
    var transparentPrimaryColor: String { primary.color + "F0" }
    var barelyTransparentBackgroundColor: String { darkMode ? "#000D" : "#FFFD" }
}
