import SwiftUI
import UIKit

/// The Accounts panel's tabs, as the web app's: "Accounts & Servers" (the servers, the accounts and the way to add either),
/// "Settings" (the reader's preferences) and -- only while an enabled account is an admin -- "Debug".
struct AccountsTabs<Accounts: View>: View {
    enum Tab: String, CaseIterable, Identifiable {
        case accounts = "Accounts & Servers", settings = "Settings", debug = "Debug"
        /// A sign-in through the server's own page, shown inside the app: only while one is under way (`NativeSession.webSignIn`),
        /// just right of the first tab.
        case web = "Web Sign-In"
        var id: String { rawValue }
    }

    @ObservedObject var preferences: UserPreferences
    @EnvironmentObject private var session: NativeSession
    /// This run is on the made-up accounts (`NativeSession.isDemo`): the Debug tab says so beside its "Demo Accounts" switch.
    private let isDemo: Bool
    private let accounts: () -> Accounts
    @State private var tab: Tab = .accounts
    @Environment(\.appTheme) private var theme
    @Namespace private var underline

    init(preferences: UserPreferences, isDemo: Bool = false, @ViewBuilder accounts: @escaping () -> Accounts) {
        self.preferences = preferences
        self.isDemo = isDemo
        self.accounts = accounts
    }

    private var tabs: [Tab] {
        [.accounts] + (session.webSignIn != nil ? [.web] : []) + [.settings] + (preferences.showsDebugTab ? [.debug] : [])
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            switch tab {
            case .accounts: accounts()
            case .settings: SettingsTab(preferences: preferences)
            case .debug: DebugTab(preferences: preferences, isDemo: isDemo)
            case .web:
                // (Built only while shown: the web view costs nothing until a web sign-in is under way and its tab is open.)
                if let request = session.webSignIn { WebSignInTab(request: request) }
            }
        }
        // The web tab opens as the sign-in starts and goes when it ends (finished, cancelled or replaced).
        .onChange(of: session.webSignIn) { _, request in
            if request != nil { withAnimation(Motion.smooth) { tab = .web } } else if tab == .web { withAnimation(Motion.smooth) { tab = .accounts } }
        }
        // The Debug tab goes when the last admin account does (and no demo run needs it to be turned off).
        .onChange(of: preferences.showsDebugTab) { _, shows in
            if !shows && tab == .debug { withAnimation(Motion.smooth) { tab = .accounts } }
        }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { item in
                Button {
                    withAnimation(Motion.smooth) { tab = item }
                } label: {
                    tabLabel(item)
                        .font(.subheadline.weight(tab == item ? .semibold : .regular))
                        .foregroundStyle(tab == item ? theme.accentAnchor : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: item == .web ? 48 : .infinity)
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) {
                            if tab == item { Rectangle().fill(theme.accentAnchor).frame(height: 2).matchedGeometryEffect(id: "underline", in: underline) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == item ? [.isSelected, .isButton] : .isButton)
                .accessibilityLabel(item.rawValue)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .overlay(alignment: .bottom) { Divider() }
        .animation(Motion.smooth, value: tabs)
    }

    @ViewBuilder private func tabLabel(_ item: Tab) -> some View {
        if item == .web { Image(systemName: "globe") } else { Text(item.rawValue) }
    }
}

/// Settings: notifications, the feed Posts starts on, how the calendar treats crowded days, and which networks' links embed.
private struct SettingsTab: View {
    @EnvironmentObject private var statusArea: StatusAreaProbe
    @ObservedObject var preferences: UserPreferences
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var push: PushCenter
    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("In-App Browser").font(.subheadline.weight(.semibold))
                    onOff(
                        "In-App Browser", preferences.inAppBrowser,
                        set: { on in
                            preferences.setInAppBrowser(on)
                            if !on { app.browser.unload() }
                        })
                    Text("A browser with its own tabs, one swipe past the last navigation tab. Web links open there.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("In-App Browser History of Closed Tabs").font(.subheadline.weight(.semibold)).padding(.top, 6)
                    onOff(
                        "In-App Browser History of Closed Tabs", preferences.keepsClosedTabHistory,
                        set: { on in
                            preferences.setKeepsClosedTabHistory(on)
                            if !on { app.browser.forgetClosedHistory() }
                        })
                    Text("On: the pages of closed tabs are kept, and the browser has a History button. Off: closing a tab forgets its pages. Kept on this device.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Notifications").font(.subheadline.weight(.semibold))
                    Toggle(
                        "Push Notifications",
                        isOn: Binding(
                            get: { preferences.pushEnabled },
                            set: {
                                preferences.setPushEnabled($0)
                                push.preferenceChanged()
                            })
                    )
                    .tint(theme.anchor)
                    .font(.subheadline)
                    Text("New messages and subscription updates on the accounts that are switched on, even while the app is closed.")
                        .font(.caption).foregroundStyle(.secondary)
                    if preferences.pushEnabled, push.authorization == .denied {
                        Text("Notifications are turned off for this app in the system's Settings.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .font(.caption.weight(.medium))
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Default Posts Feed").font(.subheadline.weight(.semibold))
                    Picker("Default Posts Feed", selection: Binding(get: { preferences.defaultFeed(server: app.branding.defaultFeedMode) }, set: { preferences.setPostsSort($0) })) {
                        ForEach(FeedMode.allCases) { mode in Text(mode.postsTitle).tag(mode) }
                    }
                    .pickerStyle(.menu)
                    .tint(theme.anchor)
                    .labelsHidden()
                    Text("Which feed Posts and Home start on. Until you choose, it follows \(app.branding.shortDisplayName(fallback: "the server")).")
                        .font(.caption).foregroundStyle(.secondary)
                    if preferences.postsSort != nil {
                        Button("Use the server's choice") { withAnimation(Motion.smooth) { preferences.setPostsSort(nil) } }
                            .font(.caption.weight(.medium))
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Embeds").font(.subheadline.weight(.semibold))
                    Text("Links to posts on these networks show the post itself under the text. Off, they stay plain links.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(EmbedNetwork.allCases) { network in
                        Toggle(
                            "Embed \(network.title) Links",
                            isOn: Binding(get: { preferences.embedsEnabled(network) }, set: { preferences.setEmbeds(network, enabled: $0) })
                        )
                        .tint(theme.anchor)
                        .font(.subheadline)
                    }
                }
                // Only on a Duo, known by its strip (`UserPreferences.duoStripWidth`) or its open screen: no one else has these choices.
                if preferences.duoStripWidth != nil || statusArea.placement.map({ NavBarMetrics.isOpenDuoScreen($0.screen) }) == true {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("iPhone Duo").font(.subheadline.weight(.semibold))
                        Text("Control Strip Navigation Style").font(.subheadline)
                        Picker(
                            "Control Strip Navigation Style",
                            selection: Binding(get: { preferences.controlStripStyle }, set: { preferences.setControlStripStyle($0) })
                        ) {
                            ForEach(ControlStripStyle.allCases) { style in Text(style.title).tag(style) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 260)
                        // (A sideways drag on it is its own, not a tab swipe.)
                        .blocksTabSwipe()
                        Text("How the tabs look in the strip at the screen's side edge.")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("Open Non-Split Navigation Tabs").font(.subheadline).padding(.top, 6)
                        Picker(
                            "Open Non-Split Navigation Tabs",
                            selection: Binding(get: { preferences.duoOpenLayout }, set: { preferences.setDuoOpenLayout($0) })
                        ) {
                            ForEach(DuoOpenLayout.allCases) { layout in Text(layout.title).tag(layout) }
                        }
                        .pickerStyle(.menu)
                        .tint(theme.anchor)
                        .labelsHidden()
                        Text("Where the tabs go when one app has the whole open display. Split between two apps, each half always has the control strip, on the outer edge. Applies at once.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func onOff(_ label: String, _ value: Bool, set: @escaping (Bool) -> Void) -> some View {
        Picker(label, selection: Binding(get: { value }, set: { on in withAnimation(Motion.smooth) { set(on) } })) {
            Text("Off").tag(false)
            Text("On").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 160)
        // (A sideways drag on it is its own, not a tab swipe.)
        .blocksTabSwipe()
    }
}

/// Debug (admins): what feeds leave out by default (lasts until the app closes), and a few switches for things that can't be
/// checked without a device (these are kept on the device). Not a home for every small change: see the `ios-*` skills.
private struct DebugTab: View {
    @ObservedObject var preferences: UserPreferences
    let isDemo: Bool
    @EnvironmentObject private var statusArea: StatusAreaProbe
    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Toggle("Demo Accounts", isOn: Binding(get: { preferences.demoAccounts }, set: preferences.setDemoAccounts))
                Text(demoNote).font(.caption).foregroundStyle(.secondary)
                Toggle("Show Posts linked to Custom Tabs", isOn: Binding(get: { preferences.showCustomNavPosts }, set: preferences.setShowCustomNavPosts))
                Text("A post a server features in its own tabs, on Home or pinned is left out of that server's feeds, since it has a page of its own. Shown, it appears among the rest.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(
                    "Show Mastodon/Bluesky posts with sensitive media",
                    isOn: Binding(get: { preferences.showSensitiveMediaPosts }, set: preferences.setShowSensitiveMediaPosts))
                Text("Posts Mastodon flags \"sensitive\", or Bluesky puts any content label on (porn, sexual, nudity, graphic-media, ...), are hidden from feeds by default. Shown, they carry a notice and a tap to view the media.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Sign in Via Webview", isOn: Binding(get: { preferences.signsInViaWebView }, set: { preferences.setSignsInViaWebView($0) }))
                Label(WebSignInTab.warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                Text("Off by default. Adds a \"Sign in Via Webview\" button to the add-account form that shows the server's own sign-in page in a web tab here, instead of only sending you to your browser. The web view keeps nothing when it closes and shows only that server's pages. Kept on this device.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(
                    "Sign into other hosts with username/password",
                    isOn: Binding(get: { preferences.passwordSignInOnOtherHosts }, set: { preferences.setPasswordSignInOnOtherHosts($0) }))
                Text("Off by default, and until the app closes. Other servers are signed in to through their own page (\"Sign in from <server>…\"); on, the add-account form also takes a password or code for them.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Drag Between Tabs", isOn: Binding(get: { preferences.scrubsTabs }, set: { preferences.setScrubsTabs($0) }))
                Text("Press and hold on the bottom bar or the Duo's control strip, then slide to change tabs: the pages follow your finger, the highlight hops to the tab it is over, and letting go settles on the nearest one. A quick swipe along the bar still scrolls it. Off, the bars only take taps. Kept on this device.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(KeyboardObserver.lastReport).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text("iPhone Duo").font(.subheadline.weight(.semibold)).padding(.top, 6)
                Toggle("Detect Live Activities", isOn: Binding(get: { preferences.detectsLiveActivities }, set: preferences.setDetectsLiveActivities))
                Text("On: the navigation strip leaves room below the status area only as far as the system says it reaches (the status bar's frame and, from iOS 27.1, the cutout's reserved region), so Live Activities push it down while they show. On (the default). Off: it always leaves room for two. Kept on this device.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Live Activity Guides", isOn: Binding(get: { preferences.showsLiveActivityGuides }, set: preferences.setShowsLiveActivityGuides))
                Text("Off by default. Draws lines across the page whatever Detect Live Activities says: red where the status bar says the status area ends, purple at the lowest edge of the system's reserved regions, orange where Detect would start the tabs, blue where they start now. With a Live Activity showing, a red or purple line above its lower edge means that reading leaves Live Activities out, and Detect would overlap them. Kept on this device.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(readout).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text(placementReadout).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .tint(theme.anchor)
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// What "Demo Accounts" does, and whether the app is on them right now (the choice is read once per launch).
    private var demoNote: String {
        let what = "Replaces your accounts with made-up ones (a Rellm account on this server and another, a Mastodon one and a Bluesky one) so the Accounts panel can be shown or photographed. Nothing is sent to any server for them, your real accounts are not read, changed or signed out, and the panel is labeled \"Demo accounts\" while they are in use. Takes effect the next time the app starts: close it from the app switcher and open it again. Kept on this device."
        switch (isDemo, preferences.demoAccounts) {
        case (true, true): return "Using the made-up accounts now. " + what
        case (true, false): return "Still using the made-up accounts until the app is restarted. " + what
        case (false, true): return "Off for now: your own accounts are in use until the app is restarted. " + what
        case (false, false): return what
        }
    }

    /// Where the system says the window is, for split screen: the layout goes by it.
    private var placementReadout: String {
        guard let place = statusArea.placement else { return "Window: position not reported" }
        let r = place.window
        return "Window: \(Int(r.minX.rounded())),\(Int(r.minY.rounded())) \(Int(r.width.rounded())) x \(Int(r.height.rounded())) pt on a \(Int(place.screen.width.rounded())) x \(Int(place.screen.height.rounded())) pt screen; strip \(statusArea.knownStrip.map { "\(Int($0.rounded())) pt" } ?? "not seen yet")"
    }

    /// What the system reports, whatever the switches say, so a screenshot shows whether the numbers follow Live Activities.
    private var readout: String {
        let frame = statusArea.reported
        let bar = frame.height > 0
            ? "Status bar: \(Int(frame.minX.rounded())),\(Int(frame.minY.rounded())) \(Int(frame.width.rounded())) x \(Int(frame.height.rounded())) pt, reaches \(Int(frame.maxY.rounded())) pt down"
            : "Status bar: not reported (none showing)"
        let regions = statusArea.occlusions.isEmpty
            ? "Reserved regions: none reported"
            : "Reserved regions: " + statusArea.occlusions.map {
                "\(Int($0.minX.rounded())),\(Int($0.minY.rounded())) \(Int($0.width.rounded())) x \(Int($0.height.rounded()))"
            }.joined(separator: "; ")
        let used = statusArea.detectedExtent.map { "Detect would use \(Int($0.rounded())) pt" } ?? "Detect has nothing to go by"
        let top = statusArea.detectedTrailing.map { "Top strip: detected \(Int($0.rounded())) pt in from the trailing edge" }
            ?? "Top strip: nothing detected"
        return "\(bar)\n\(regions)\n\(used)\n\(top), leaving \(Int(NavBarMetrics.topStripReserve(statusArea.trailing).rounded())) pt"
    }
}
