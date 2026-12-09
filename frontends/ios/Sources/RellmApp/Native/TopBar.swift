import SwiftUI

/// Which popover drops from the top bar.
enum TopPanelKind: Equatable, Sendable { case messages, starred }

enum TopBarMetrics {
    /// The row of title and buttons, below the status bar / camera island.
    static let height: CGFloat = 52
    /// Glass below the row that fades into the page, so the bar has no hard edge.
    static let fade: CGFloat = 14
    static let buttonSize: CGFloat = 40
    /// The current tab's icon at the left.
    static let logoSize: CGFloat = 32
    /// The coordinate space of the app's layout (the pages and the popovers over them) that `TopBarBottomKey` is measured in.
    static let space = "appLayout"
    /// The buttons are centered in the row; this is how far its bottom edge is below them.
    static let rowSlack: CGFloat = (height - buttonSize) / 2
}

/// Where the top bar's row ends (nil until a bar has appeared).
struct TopBarBottomKey: PreferenceKey {
    static var defaultValue: CGFloat? { nil }
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = value ?? nextValue() }
}

/// The glass behind the top bar: the server's primary color as Liquid Glass, running from the very top of the screen --
/// the status bar and the camera island are part of it -- down past the buttons, and dissolving into the page rather
/// than ending in a line (as the iOS Messages app's does).
struct TopBarBackdrop: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        Rectangle()
            .fill(.clear)
            .tintedGlass(theme.bar, in: Rectangle())
            // Solid down to the buttons' row, then a soft fade into the page.
            .mask(
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: TopBarMetrics.fade)
                })
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
    }
}

/// The top bar of a tab's first page: the server's short name (or the tab's title) and, in the primary color's contrasting
/// text color (`primaryTextColor`), the Messages, Starred and Create buttons with what is waiting behind each, and -- when
/// the sidebar is closed -- the sidebar and Accounts buttons.
struct NativeTopBar: View {
    let title: String
    /// The tab this is the first page of: its icon (the server's logo for Home, the tab's emoji or uploaded image, else its
    /// symbol) sits at the left, before the title.
    var item: AppTabItem?
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var sidebar: SidebarState
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 2) {
            if sidebar.isAvailable && !sidebar.isExpanded {
                barButton("sidebar.left", label: "Show Sidebar") { withAnimation(Motion.smooth) { sidebar.isExpanded = true } }
                    .keyboardShortcut("s", modifiers: [.command, .control])
            }
            if let item {
                TabIconImage(item: item, dark: scheme == .dark, size: TopBarMetrics.logoSize * 0.8)
                    .foregroundStyle(theme.onBar)
                    .frame(width: TopBarMetrics.logoSize, height: TopBarMetrics.logoSize)
                    .padding(.leading, 8)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(theme.onBar)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.leading, item == nil ? 10 : 8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if sidebar.isAvailable && !sidebar.isExpanded {
                Button { withAnimation(Motion.smooth) { session.accountsOpen.toggle() } } label: {
                    AccountsMenuIcon(signedIn: session.isLoggedIn, symbolSize: 19, avatarSize: 22, singleSize: 30, maxShown: 3)
                        .foregroundStyle(theme.onBar)
                        .frame(minWidth: TopBarMetrics.buttonSize, minHeight: TopBarMetrics.buttonSize)
                        // Wider than a circle: the avatars (and the "+N") run side by side.
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(session.isLoggedIn ? "Accounts" : "Login")
            }
            TopBarActionButtons()
        }
        .padding(.horizontal, 10)
        .frame(height: TopBarMetrics.height)
        // Where the row ends in the app's layout, so a popover can open right under the buttons whatever the device's top is.
        .background(
            GeometryReader { row in
                Color.clear.preference(key: TopBarBottomKey.self, value: row.frame(in: .named(TopBarMetrics.space)).maxY)
            })
        .padding(.bottom, TopBarMetrics.fade)
        .background(TopBarBackdrop())
        .tint(theme.onBar)
    }

    private func barButton(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { BarGlyph(systemName: systemName) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

/// The Messages, Starred and Create buttons (with what is waiting behind each), at the right of every top bar.
struct TopBarActionButtons: View {
    @EnvironmentObject private var session: NativeSession

    var body: some View {
        if !session.rellmAccounts.isEmpty {
            MessagesBarButton(inbox: session.inbox, open: session.panel == .messages) { toggle(.messages) }
        }
        StarredBarButton(count: session.starred.entries.count, open: session.panel == .starred) { toggle(.starred) }
        Menu {
            Button { session.composer = .post(host: nil, replyTo: nil) } label: { Label("New Post", systemImage: "square.and.pencil") }
            Button { session.composer = .event(host: nil) } label: { Label("New Event", systemImage: "calendar.badge.plus") }
            Button { session.composer = .message(host: nil, to: []) } label: { Label("New Message", systemImage: "envelope") }
        } label: {
            BarGlyph(systemName: "plus")
        }
        .accessibilityLabel("Create")
    }

    private func toggle(_ kind: TopPanelKind) {
        withAnimation(Motion.smooth) { session.panel = session.panel == kind ? nil : kind }
    }
}

/// A symbol in the bar's contrasting color, sized to a comfortable touch target.
struct BarGlyph: View {
    let systemName: String
    var highlighted = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(theme.onBar)
            .frame(width: TopBarMetrics.buttonSize, height: TopBarMetrics.buttonSize)
            .background(highlighted ? theme.onBar.opacity(0.18) : Color.clear, in: Circle())
            .contentShape(Circle())
    }
}

/// A count in a corner of a bar button.
private struct CornerCount: View {
    let value: Int
    let color: Color
    var foreground: Color = .white

    var body: some View {
        if value > 0 {
            Text(value > 99 ? "99+" : "\(value)")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(foreground)
                .padding(.horizontal, 4)
                .frame(minWidth: 15, minHeight: 15)
                .background(color, in: Capsule())
                .accessibilityHidden(true)
        }
    }
}

/// The envelope, with four counts in its corners, as the web app's: unread messages (top right), tags waiting for approval
/// (bottom right), unread notes on the reader's own subscriptions (bottom left) and -- for an admin -- on any subscription
/// (top left).
struct MessagesBarButton: View {
    @ObservedObject var inbox: InboxModel
    let open: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            BarGlyph(systemName: open ? "envelope.open.fill" : "envelope", highlighted: open)
                .overlay(alignment: .topTrailing) { CornerCount(value: inbox.unreadMessages, color: .red).offset(x: 3, y: 1) }
                .overlay(alignment: .bottomTrailing) { CornerCount(value: inbox.pendingTags, color: .orange).offset(x: 3, y: -1) }
                .overlay(alignment: .bottomLeading) { CornerCount(value: inbox.unreadSubscriptionNotes, color: .blue).offset(x: -3, y: -1) }
                .overlay(alignment: .topLeading) { CornerCount(value: inbox.unreadFulfillmentNotes, color: .purple).offset(x: -3, y: 1) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Messages")
        .accessibilityValue(summary)
    }

    private var summary: String {
        var parts: [String] = []
        if inbox.unreadMessages > 0 { parts.append("\(inbox.unreadMessages) unread") }
        if inbox.pendingTags > 0 { parts.append("\(inbox.pendingTags) tags to approve") }
        if inbox.unreadSubscriptionNotes > 0 { parts.append("\(inbox.unreadSubscriptionNotes) subscription notes") }
        if inbox.unreadFulfillmentNotes > 0 { parts.append("\(inbox.unreadFulfillmentNotes) fulfillment notes") }
        return parts.joined(separator: ", ")
    }
}

/// The star, with how many posts the reader has starred.
struct StarredBarButton: View {
    let count: Int
    let open: Bool
    let action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            BarGlyph(systemName: count > 0 || open ? "star.fill" : "star", highlighted: open)
                .overlay(alignment: .topTrailing) {
                    CornerCount(value: count, color: theme.onBar, foreground: theme.bar).offset(x: 3, y: 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Starred")
        .accessibilityValue(count > 0 ? "\(count) starred" : "")
    }
}

/// The popover that drops from the top bar (Messages or Starred), over the app, with a button to open the same thing as a
/// full page.
struct TopPanelCard: View {
    let kind: TopPanelKind
    let maxHeight: CGFloat
    let close: () -> Void
    let maximize: () -> Void
    /// Opens a page shown inside the popover (a conversation) as a full page.
    let maximizeRoute: (AppRoute) -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        NavigationStack {
            Group {
                switch kind {
                case .messages: MessagesPage()
                case .starred: StarredPage()
                }
            }
            .navigationDestination(for: AppRoute.self) { RouteDestination(route: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: close) { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: maximize) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .accessibilityLabel(kind == .messages ? "Open Messages as a page" : "Open Starred as a page")
                }
            }
        }
        .toolbarBackground(theme.bar, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(theme.theme.primary.isDark ? .dark : .light, for: .navigationBar)
        .background(theme.background)
        .environment(\.barInset, 12)
        .environment(\.clearsKeyboard, false)
        .environment(\.panelActions, PanelActions(maximize: maximizeRoute))
        .frame(maxWidth: 460)
        .frame(height: maxHeight)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(theme.bar.opacity(0.5), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }
}
