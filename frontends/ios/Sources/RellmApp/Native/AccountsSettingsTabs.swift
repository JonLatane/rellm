import SwiftUI
import UIKit

/// The Accounts panel's tabs, as the web app's: "Accounts & Servers" (the servers, the accounts and the way to add either),
/// "Settings" (the reader's preferences) and -- only while an enabled account is an admin -- "Debug".
struct AccountsTabs<Accounts: View>: View {
    enum Tab: String, CaseIterable, Identifiable {
        case accounts = "Accounts & Servers", settings = "Settings", debug = "Debug"
        var id: String { rawValue }
    }

    @ObservedObject var preferences: UserPreferences
    private let accounts: () -> Accounts
    @State private var tab: Tab = .accounts
    @Environment(\.appTheme) private var theme
    @Namespace private var underline

    init(preferences: UserPreferences, @ViewBuilder accounts: @escaping () -> Accounts) {
        self.preferences = preferences
        self.accounts = accounts
    }

    private var tabs: [Tab] { preferences.hasAdminAccount ? Tab.allCases : [.accounts, .settings] }

    var body: some View {
        VStack(spacing: 0) {
            bar
            switch tab {
            case .accounts: accounts()
            case .settings: SettingsTab(preferences: preferences)
            case .debug: DebugTab(preferences: preferences)
            }
        }
        // The Debug tab goes when the last admin account does.
        .onChange(of: preferences.hasAdminAccount) { _, isAdmin in
            if !isAdmin && tab == .debug { withAnimation(Motion.smooth) { tab = .accounts } }
        }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { item in
                Button {
                    withAnimation(Motion.smooth) { tab = item }
                } label: {
                    Text(item.rawValue)
                        .font(.subheadline.weight(tab == item ? .semibold : .regular))
                        .foregroundStyle(tab == item ? theme.accentAnchor : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) {
                            if tab == item { Rectangle().fill(theme.accentAnchor).frame(height: 2).matchedGeometryEffect(id: "underline", in: underline) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == item ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(.horizontal, 16)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Settings: notifications, the feed Posts starts on, how the calendar treats crowded days, and which networks' links embed.
private struct SettingsTab: View {
    @ObservedObject var preferences: UserPreferences
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var push: PushCenter
    @EnvironmentObject private var statusArea: StatusAreaProbe
    @Environment(\.appTheme) private var theme
    @State private var debugExpanded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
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
                    .tint(theme.accent)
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
                    .tint(theme.accent)
                    .labelsHidden()
                    Text("Which feed Posts and Home start on. Until you choose, it follows \(app.branding.shortDisplayName(fallback: "the server")).")
                        .font(.caption).foregroundStyle(.secondary)
                    if preferences.postsSort != nil {
                        Button("Use the server's choice") { withAnimation(Motion.smooth) { preferences.setPostsSort(nil) } }
                            .font(.caption.weight(.medium))
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Calendar").font(.subheadline.weight(.semibold))
                    Toggle(
                        "Group Crowded Events",
                        isOn: Binding(get: { preferences.groupsCrowdedEvents }, set: { preferences.setGroupsCrowdedEvents($0) })
                    )
                    .tint(theme.accent)
                    .font(.subheadline)
                    Text("In the calendar's week and day, events at about the same time (starting within minutes of each other, ending within half an hour) become one block that opens all of them. Off, each is its own block, side by side.")
                        .font(.caption).foregroundStyle(.secondary)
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
                        .tint(theme.accent)
                        .font(.subheadline)
                    }
                }
                if preferences.hasAdminAccount { debugSettings }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// "Debug Settings" (admins): working defaults for things that can't be checked without a device, so a build carries them to be
    /// switched off from here if they misbehave, instead of waiting for another build.
    private var debugSettings: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Motion.smooth) { debugExpanded.toggle() }
            } label: {
                HStack {
                    Text("Debug Settings").font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).rotationEffect(.degrees(debugExpanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(debugExpanded ? "Expanded" : "Collapsed")
            if debugExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(
                        "Detect Live Activities",
                        isOn: Binding(get: { preferences.detectsLiveActivities }, set: { preferences.setDetectsLiveActivities($0) })
                    )
                    .tint(theme.accent)
                    .font(.subheadline)
                    Text("iPhone Duo only. The navigation strip leaves room below the status area only as far as the system's status area reaches, so Live Activities push it down while they show. Off, it always leaves room for two.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(readout).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding(.top, 8)
                .transition(.opacity)
            }
        }
    }

    /// What the system reports, whatever the switch says, so a screenshot shows whether the number follows Live Activities.
    private var readout: String {
        let frame = statusArea.reported
        guard frame.height > 0 else { return "Status area: not reported (no status bar showing)" }
        return "Status area: \(Int(frame.minX.rounded())),\(Int(frame.minY.rounded())) \(Int(frame.width.rounded())) x \(Int(frame.height.rounded())) pt, reaches \(Int(frame.maxY.rounded())) pt down"
    }
}

/// Debug (admins): what feeds leave out by default. Lasts until the app closes.
private struct DebugTab: View {
    @ObservedObject var preferences: UserPreferences
    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Toggle("Show Posts linked to Custom Tabs", isOn: Binding(get: { preferences.showCustomNavPosts }, set: preferences.setShowCustomNavPosts))
                Text("A post a server features in its own tabs, on Home or pinned is left out of that server's feeds, since it has a page of its own. Shown, it appears among the rest.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(
                    "Show Mastodon/Bluesky posts with sensitive media",
                    isOn: Binding(get: { preferences.showSensitiveMediaPosts }, set: preferences.setShowSensitiveMediaPosts))
                Text("Posts Mastodon flags \"sensitive\", or Bluesky puts any content label on (porn, sexual, nudity, graphic-media, ...), are hidden from feeds by default. Shown, they carry a notice and a tap to view the media.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .tint(theme.accent)
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
