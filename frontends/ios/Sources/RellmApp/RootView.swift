import SwiftUI

/// Splash, then the native tab bar over the server's web app.
struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let dark = colorScheme == .dark
        let palette = model.palette(dark: dark)
        ZStack {
            if model.phase == .ready {
                MainTabs(palette: palette, dark: dark)
                    .transition(.opacity)
            }
            if model.phase == .splash {
                SplashView(palette: palette, logo: model.logo(dark: dark), name: model.shortName)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .background(palette.primary.color.ignoresSafeArea())
        #if targetEnvironment(macCatalyst)
            // The Mac version's window never gets smaller than a phone-sized page.
            .frame(minWidth: 420, minHeight: 560)
        #endif
        .task { await model.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refreshIfStale() } }
        }
    }
}

/// The app's navigation: every tab's page side by side (all loaded at launch, so switching never waits for a page),
/// sliding left and right as the selection changes, under the native Liquid Glass bar (`NativeNavigationBar`).
/// Tabs, their titles and icons come from the server's navigation settings.
private struct MainTabs: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let palette: BrandPalette
    let dark: Bool

    @State private var selection = "home"

    var body: some View {
        GeometryReader { proxy in
            let layout = NavBarMetrics.layout(safeBottom: proxy.safeAreaInsets.bottom)
            ZStack(alignment: .bottom) {
                pages(size: proxy.size, layout: layout)
                NativeNavigationBar(
                    items: model.tabItems, selection: $selection, palette: palette, dark: dark,
                    shell: model.shell(for: selection)
                )
                .padding(.bottom, NavBarMetrics.bottomPadding(safeBottom: proxy.safeAreaInsets.bottom))
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        // Full-bleed: the pages scroll under the status bar and under the bar. The page keeps clear of the bar
        // itself, from the layout it is told (`NativeLayout`).
        .ignoresSafeArea()
        .tint(palette.tint.color)
        .onChange(of: model.tabItems.map(\.id)) { _, ids in
            // The server changed its navigation and the selected tab is gone.
            if !ids.contains(selection) { selection = "home" }
        }
        .onChange(of: selection) { old, _ in
            // The Accounts panel belongs to the tab being left; don't leave it open behind the new one.
            model.shell(for: old).closeAccounts()
        }
    }

    private func pages(size: CGSize, layout: NativeLayout) -> some View {
        let items = model.tabItems
        let selected = items.firstIndex { $0.id == selection } ?? 0
        return ZStack {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                TabPage(item: item, palette: palette, shell: model.shell(for: item.id), layout: layout)
                    .frame(width: size.width, height: size.height)
                    .offset(x: CGFloat(index - selected) * size.width)
                    .allowsHitTesting(index == selected)
                    .accessibilityHidden(index != selected)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .animation(reduceMotion ? nil : Animation.smooth(duration: 0.35), value: selection)
    }
}

/// One tab's web page, with an error screen for when the server can't be reached.
private struct TabPage: View {
    @EnvironmentObject private var model: AppModel
    let item: AppTabItem
    let palette: BrandPalette
    let shell: PageShell
    let layout: NativeLayout

    @State private var loadState: WebLoadState = .loading
    @State private var reloadToken = 0

    var body: some View {
        ZStack {
            if let url = model.endpoint.url(path: item.path) {
                SiteWebView(
                    url: url, policy: model.navigationPolicy, underPageColor: palette.primary.uiColor,
                    reloadToken: reloadToken, shell: shell, layout: layout, loadState: $loadState
                )
                // Full-bleed: the page scrolls under the status bar and under the glass bar. The status bar's
                // height reaches it as `env(safe-area-inset-top)`, which the web app already honors; the bar's
                // is its `layout`.
                .ignoresSafeArea()
            }
            if loadState == .failed {
                OfflineView(name: model.displayName, palette: palette) {
                    loadState = .loading
                    reloadToken += 1
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: loadState)
    }
}

private struct OfflineView: View {
    let name: String
    let palette: BrandPalette
    let retry: () -> Void

    var body: some View {
        ZStack {
            palette.primary.color.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 44))
                Text("Can't reach \(name)")
                    .font(.title3.weight(.semibold))
                Text("Check your connection and try again.")
                    .font(.subheadline)
                    .opacity(0.8)
                Button("Try Again", action: retry)
                    .glassProminentButton()
                    .tint(palette.onPrimary.color)
                    .foregroundStyle(palette.primary.color)
                    .padding(.top, 8)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(palette.onPrimary.color)
            .padding(32)
        }
    }
}
