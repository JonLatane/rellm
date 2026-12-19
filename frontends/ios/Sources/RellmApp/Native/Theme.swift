import SwiftUI

extension Color {
    /// `#rrggbb` (what `ServerTheme` produces).
    init(hex: String) {
        let rgb = HexRGB(hex: hex)
        self.init(.sRGB, red: Double(rgb.r) / 255, green: Double(rgb.g) / 255, blue: Double(rgb.b) / 255, opacity: 1)
    }
}

/// The server's colors, run through the same contrast rules as the web app (`ServerTheme`, a port of Elm's
/// `ColorMeta`/`UI.ServerTheme`), so text is readable on the primary color and links on the page whatever the admin picked.
struct AppTheme: Equatable {
    let theme: ServerTheme
    /// The top bar and headers: the server's primary color, with the text color that contrasts with it.
    let bar: Color
    let onBar: Color
    /// Links, buttons, selection: the primary color where it stands out from the page, else a shade of it that does.
    let accent: Color
    /// The accent color's *anchor* variant (`ServerTheme.accentAnchorColor`: whichever of primary/navigation is more vibrant, in the
    /// shade that contrasts with the page): always readable on it, which `accent` -- a saturated color kept as it is -- is not on
    /// a dark page (Bull City's blue on dark glass).
    let accentAnchor: Color
    /// The same for the navigation color (the bottom bar's selection, secondary chips).
    let navAccent: Color
    let background: Color
    let text: Color
    /// A faint wash of the primary color for cards and chips.
    let wash: Color

    init(branding: ServerBranding, dark: Bool) {
        let theme = ServerTheme(
            primary: ColorMeta(argb: branding.primaryColor ?? ServerBranding.defaultPrimaryColor),
            nav: ColorMeta(argb: branding.navigationColor ?? ServerBranding.defaultNavigationColor), darkMode: dark)
        self.theme = theme
        bar = Color(hex: theme.primaryColor)
        onBar = Color(hex: theme.primaryTextColor)
        accent = Color(hex: theme.primaryContrastColor)
        accentAnchor = Color(hex: theme.accentAnchorColor)
        navAccent = Color(hex: theme.navContrastColor)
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
