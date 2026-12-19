import SwiftUI

extension Color {
    /// `#rrggbb` (what `ServerTheme` produces).
    init(hex: String) {
        let rgb = HexRGB(hex: hex)
        self.init(.sRGB, red: Double(rgb.r) / 255, green: Double(rgb.g) / 255, blue: Double(rgb.b) / 255, opacity: 1)
    }
}

/// The server's colors, run through the same rules as the web app (`ServerTheme`, a port of Elm's `ColorMeta`/`UI.ServerTheme`),
/// so text is readable on the primary color and links on the page whatever the admin picked. Every color here is one Elm
/// identifier under the name Elm gives it -- they differ on purpose, so pick by what the color is *for*:
///
/// - **anchor** colors are *text/icons/outlines on the page*: lighter than the server's color in dark mode, darker in light mode,
///   so they read on the page background (Elm: links, switches, the starred heart, unread dots).
/// - **contrast** colors keep a saturated color as it is: they are *fills* (with the page background as their text), never text on
///   the page -- a navy primary is navy in `primaryContrastColor` on a dark page, which is the wrong color for a link.
/// - **fill + text** pairs (`primaryColor`/`primaryTextColor`, ...) are a solid area and what is written on it.
struct AppTheme: Equatable {
    let theme: ServerTheme
    /// The top bar and headers: the server's primary color, with the text color that contrasts with it.
    let bar: Color
    let onBar: Color
    /// Links, buttons, switches, selection: `primaryAnchorColor` (Elm's `a { color }`) -- the primary color in the shade that reads
    /// on the page. Also installed as the system `.tint`, which is what links inside `Text` and `Toggle`s use.
    let anchor: Color
    /// `accentAnchorColor` (whichever of primary/navigation is more vibrant, in the page-readable shade): small solid indicators --
    /// the unread dot, "today" in a calendar, a selected chip -- drawn with `background` as the text on top (Elm's
    /// `background-color-accent-anchor`).
    let accentAnchor: Color
    /// What is written on an `accentAnchor` fill (the page background where that reads, else black/white: `ServerTheme.onAccentAnchorColor`).
    let onAccentAnchor: Color
    /// What is written on an `anchor` fill -- a prominent button (`View.brandProminent()`).
    let onAnchor: Color
    /// `navAnchorColor`: the navigation color in the page-readable shade (secondary controls, chips).
    let navAnchor: Color
    let background: Color
    let text: Color
    /// A faint wash of the primary color for cards and chips.
    let wash: Color

    init(branding: ServerBranding, dark: Bool) {
        let theme = branding.serverTheme(dark: dark)
        self.theme = theme
        bar = Color(hex: theme.primaryColor)
        onBar = Color(hex: theme.primaryTextColor)
        anchor = Color(hex: theme.primaryAnchorColor)
        accentAnchor = Color(hex: theme.accentAnchorColor)
        onAccentAnchor = Color(hex: theme.onAccentAnchorColor)
        onAnchor = Color(hex: theme.onPrimaryAnchorColor)
        navAnchor = Color(hex: theme.navAnchorColor)
        background = Color(hex: theme.backgroundColor)
        text = Color(hex: theme.textColor)
        wash = Color(hex: theme.primaryBgColor)
    }

    static let `default` = AppTheme(branding: .fallback, dark: false)
}

private struct AppThemeKey: EnvironmentKey { static let defaultValue = AppTheme.default }

extension EnvironmentValues {
    var appTheme: AppTheme {
        get { self[AppThemeKey.self] }
        set { self[AppThemeKey.self] = newValue }
    }
}

/// Where a page's content ends: under the floating bottom bar. Applied as a bottom content margin.
enum PageInsets {
    static func bottom(safeBottom: CGFloat) -> CGFloat { NavBarMetrics.top(safeBottom: safeBottom) + 12 }
}

private struct BottomInsetKey: EnvironmentKey { static let defaultValue: CGFloat = 80 }

extension EnvironmentValues {
    /// How much of the bottom of a scrolling page the floating bar covers.
    var barInset: CGFloat {
        get { self[BottomInsetKey.self] }
        set { self[BottomInsetKey.self] = newValue }
    }
}

/// What a pushed page inside the Messages / Starred popover can do about the popover: open itself as a full page.
struct PanelActions {
    /// Opens `route` (the page being shown) on the tab behind the popover and closes the popover.
    var maximize: (AppRoute) -> Void
}

private struct PanelActionsKey: EnvironmentKey { static let defaultValue: PanelActions? = nil }

extension EnvironmentValues {
    /// Set only inside a top-bar popover.
    var panelActions: PanelActions? {
        get { self[PanelActionsKey.self] }
        set { self[PanelActionsKey.self] = newValue }
    }
}

extension View {
    /// Inside a top-bar popover, adds the button that opens this page (`route`) as a full page.
    func panelMaximize(_ route: AppRoute) -> some View { modifier(PanelMaximize(route: route)) }
}

private struct PanelMaximize: ViewModifier {
    let route: AppRoute
    @Environment(\.panelActions) private var actions

    func body(content: Content) -> some View {
        content.toolbar {
            if let actions {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { actions.maximize(route) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .accessibilityLabel("Open as a page")
                }
            }
        }
    }
}

/// A prominent (filled) button in the server's page-readable anchor color, with the label colored for *that fill*. SwiftUI's
/// `.borderedProminent` always writes its label in white, which on a light anchor -- the lighter dark-mode shade of a navy primary
/// (`#4a98fc`, 2.9:1 against white), a pale primary -- is unreadable; `onAnchor` is the page background where it reads and black/white
/// where it doesn't (`ServerTheme.onPrimaryAnchorColor`).
private struct BrandProminentStyle: ViewModifier {
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderedProminent)
            .tint(theme.anchor)
            .foregroundStyle(theme.onAnchor)
    }
}

extension View {
    func brandProminent() -> some View { modifier(BrandProminentStyle()) }
}
