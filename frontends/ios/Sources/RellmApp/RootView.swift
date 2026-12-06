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
                SplashView(palette: palette, logo: model.logo(dark: dark), name: model.displayName)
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

/// The tab bar: standard SwiftUI `TabView`, which is Liquid Glass on iOS 26 and the regular tab bar before it.
/// Tabs, their titles and icons come from the server's navigation settings.
private struct MainTabs: View {
    @EnvironmentObject private var model: AppModel
    let palette: BrandPalette
    let dark: Bool

    @State private var selection = "home"

    var body: some View {
        TabView(selection: $selection) {
            ForEach(model.tabItems) { item in
                TabPage(item: item, palette: palette)
                    .tabItem { tabLabel(item) }
                    .tag(item.id)
            }
        }
        .tint(palette.tint.color)
        .onChange(of: model.tabItems.map(\.id)) { _, ids in
            // The server changed its navigation and the selected tab is gone.
            if !ids.contains(selection) { selection = "home" }
        }
    }

    @ViewBuilder
    private func tabLabel(_ item: AppTabItem) -> some View {
        Label {
            Text(item.title)
        } icon: {
            if let image = (dark ? item.darkImage : nil) ?? item.image {
                Image(uiImage: image).renderingMode(.original)
            } else {
                Image(systemName: item.systemImage)
            }
        }
    }
}

/// One tab's web page, with an error screen for when the server can't be reached.
private struct TabPage: View {
    @EnvironmentObject private var model: AppModel
    let item: AppTabItem
    let palette: BrandPalette

    @State private var loadState: WebLoadState = .loading
    @State private var reloadToken = 0

    var body: some View {
        ZStack {
            if let url = model.endpoint.url(path: item.path) {
                SiteWebView(
                    url: url, policy: model.navigationPolicy, underPageColor: palette.primary.uiColor,
                    reloadToken: reloadToken, loadState: $loadState
                )
                // Full-bleed: the page scrolls under the status bar and under the glass tab bar, and gets the
                // bar heights as its safe-area insets (`env(safe-area-inset-*)`), which the web app already honors.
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
