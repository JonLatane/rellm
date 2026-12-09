import Foundation

/// An sRGB color, 0...1 per channel.
struct RGBColor: Equatable, Sendable, Codable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// From a Rellm `ServerColors` value. Only the low 24 bits matter: the server never stores a translucent
    /// color (its CSS/manifest output masks with `0xFFFFFF` too).
    init(argb: UInt32) {
        self.init(
            red: Double((argb >> 16) & 0xFF) / 255,
            green: Double((argb >> 8) & 0xFF) / 255,
            blue: Double(argb & 0xFF) / 255
        )
    }

    static let white = RGBColor(red: 1, green: 1, blue: 1)
    static let black = RGBColor(red: 0, green: 0, blue: 0)
    /// The Elm SPA's dark-mode page background (`theme-color` in its `index.html`).
    static let darkBackground = RGBColor(argb: 0x16181D)

    /// `#rrggbb`.
    var hex: String {
        func byte(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(red), byte(green), byte(blue))
    }

    /// WCAG relative luminance.
    var luminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast ratio, 1...21.
    func contrast(with other: RGBColor) -> Double {
        let lighter = max(luminance, other.luminance)
        let darker = min(luminance, other.luminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// Moves toward black or white, `amount` 0...1.
    func mixed(with other: RGBColor, amount: Double) -> RGBColor {
        let t = min(max(amount, 0), 1)
        return RGBColor(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t
        )
    }

    /// Black or white, whichever reads better on top of this color.
    var readableForeground: RGBColor {
        contrast(with: .white) >= contrast(with: .black) ? .white : .black
    }
}

/// The colors the app derives from a server's primary/navigation colors for one appearance (light or dark).
struct BrandPalette: Equatable, Sendable {
    /// Backdrop of the splash screen and of the strip under the status bar -- the server's primary color, which is
    /// what its web app's navbar is painted with.
    var primary: RGBColor
    /// Text/icons drawn over `primary` (the splash screen's name and spinner): always black or white, as `ColorMeta`
    /// (the web app's rule) picks for `primary` -- never the server's navigation color, which can be any hue.
    var onPrimary: RGBColor
    /// The selected-tab tint of the native tab bar, which sits on a translucent glass material over the page
    /// (white in light mode, near-black in dark mode), not over `primary`: the server color that is readable
    /// there, nudged toward black/white if neither quite is.
    var tint: RGBColor

    /// Minimum contrast for text/icons (WCAG's 3:1 for large text/graphics).
    static let minimumContrast = 3.0

    init(branding: ServerBranding, dark: Bool) {
        let primary = branding.primary
        let navigation = branding.navigation
        self.primary = primary
        // The server's own rule (ColorMeta, as the web app's navbar text): a light color (luma > 0.5) takes black, else white.
        // Unless that leaves it hard to read (a vivid green takes white at under 3:1): then whichever of black/white reads better.
        let preferred: RGBColor = ColorMeta(hex: primary.hex).textColor == "#000000" ? .black : .white
        self.onPrimary = primary.contrast(with: preferred) >= Self.minimumContrast ? preferred : primary.readableForeground

        let surface: RGBColor = dark ? .darkBackground : .white
        let candidates = [primary, navigation]
        if let readable = candidates.first(where: { $0.contrast(with: surface) >= Self.minimumContrast }) {
            self.tint = readable
        } else {
            // Neither server color stands out from the surface: darken (light mode) or lighten (dark mode) the
            // primary until it does, so the selected tab is always findable and stays recognizably the brand.
            let target: RGBColor = dark ? .white : .black
            var adjusted = primary
            for step in 1...10 where adjusted.contrast(with: surface) < Self.minimumContrast {
                adjusted = primary.mixed(with: target, amount: Double(step) / 10)
            }
            self.tint = adjusted
        }
    }
}
