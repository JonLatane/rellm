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
    @Environment(\.appTheme) private var theme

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
                VStack(alignment: .leading, spacing: 6) {
                    Text("Calendar").font(.subheadline.weight(.semibold))
                    Toggle(
                        "Group Crowded Events",
                        isOn: Binding(get: { preferences.groupsCrowdedEvents }, set: { preferences.setGroupsCrowdedEvents($0) })
                    )
                    .tint(theme.anchor)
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
                        .tint(theme.anchor)
                        .font(.subheadline)
                    }
                }
                // Only once the app has seen the Duo's strip (`UserPreferences.duoStripWidth`): no one else has the choice.
                if preferences.duoStripWidth != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("iPhone Duo: Open Non-Split Navigation Tabs").font(.subheadline.weight(.semibold))
                        Picker(
                            "iPhone Duo: Open Non-Split Navigation Tabs",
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
}

/// Debug (admins): what feeds leave out by default (lasts until the app closes), and working defaults for things that can't be
/// checked without a device -- on in the build, so they can be switched off from here if they misbehave, instead of waiting for
/// another build (these are kept on the device).
private struct DebugTab: View {
    @ObservedObject var preferences: UserPreferences
    @EnvironmentObject private var statusArea: StatusAreaProbe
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
                Toggle("Drag Between Tabs", isOn: Binding(get: { preferences.scrubsTabs }, set: { preferences.setScrubsTabs($0) }))
                Text("Press and hold on the bottom bar or the Duo's control strip, then slide to change tabs: the pages follow your finger, the highlight hops to the tab it is over, and letting go settles on the nearest one. A quick swipe along the bar still scrolls it. Off, the bars only take taps. Kept on this device.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Detect Live Activities", isOn: Binding(get: { preferences.detectsLiveActivities }, set: preferences.setDetectsLiveActivities))
                Text("iPhone Duo only. On: the navigation strip leaves room below the status area only as far as the system says it reaches (the status bar's frame and, from iOS 27.1, the cutout's reserved region), so Live Activities push it down while they show -- if the system's reading includes them, which is what the guides below are for. Off (the default): it always leaves room for two. Kept on this device.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Live Activity Guides", isOn: Binding(get: { preferences.showsLiveActivityGuides }, set: preferences.setShowsLiveActivityGuides))
                Text("Draws lines across the page whatever Detect Live Activities says: red where the status bar says the status area ends, purple at the lowest edge of the system's reserved regions, orange where Detect would start the tabs, blue where they start now. With a Live Activity showing, a red or purple line above its lower edge means that reading leaves Live Activities out, and Detect would overlap them. Kept on this device.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Recover Stuck Event Preview", isOn: Binding(get: { preferences.recoversStuckPreview }, set: preferences.setRecoversStuckPreview))
                Text("Swiping down to dismiss a calendar event's preview could leave it faded out but still open. On (the default): a pull that never reports its end springs back, a close that doesn't take is asked again, a tap anywhere closes a faded preview, and a touch the system takes away puts it back. Off: the earlier behavior. Kept on this device.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Calendar Opens at Events That Start", isOn: Binding(get: { preferences.calendarOpensAtStarts }, set: preferences.setCalendarOpensAtStarts))
                Text("The calendar's week and day open scrolled to the earliest event. On (the default): that is the earliest event that starts in the days shown, so an event running from 7 PM to 7 PM the next day opens on its 7 PM start rather than at the top of the second day's column. Off: the earliest block of any kind, so a column an event only carries on into opens at midnight. Kept on this device.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Lift Accounts Panel Above Keyboard", isOn: Binding(get: { preferences.liftsAccountsAboveKeyboard }, set: preferences.setLiftsAccountsAboveKeyboard))
                Text("While you type in the Accounts panel's add-account form, the card sits right above the keyboard and may reach past the top of the screen, so its fields are never under the keyboard. Off: the card is squeezed into the room above the keyboard instead. Kept on this device.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Fit Accounts Panel to Screen Width", isOn: Binding(get: { preferences.fitsAccountsCardToWidth }, set: preferences.setFitsAccountsCardToWidth))
                Text("On the iPhone Duo's closed screen held upright (or in a split screen) the Accounts card was wider than the room beside the navigation strip, reaching over the strip with its server chips. On (the default): the card is never wider than the pages are, less its margins, and the server chips scroll inside it. Off: the earlier layout, a card up to 400 pt wide whatever the room. Kept on this device.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Keep Event Preview Clear of Side Strip", isOn: Binding(get: { preferences.previewClearsSideStrip }, set: preferences.setPreviewClearsSideStrip))
                Text("On the iPhone Duo the calendar's event preview (a tapped event or a group of them) was laid out across the whole screen, so its cards slid under the system's side strip and its close button, at the right, couldn't be tapped. On (the default): it is laid out in the room the pages have, beside the strip. Off: the earlier full-screen layout. Kept on this device.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(KeyboardObserver.lastReport).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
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
        return "\(bar)\n\(regions)\n\(used)"
    }
}
