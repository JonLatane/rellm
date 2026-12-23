import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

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
    /// Where the row starts when it sits in a system strip along the top (the open Duo held upright): centered in it.
    static func stripRowTop(statusInset: CGFloat) -> CGFloat { max(0, ((statusInset - height) / 2).rounded()) }
}

private struct BarsInTopStripKey: EnvironmentKey { static let defaultValue = false }
private struct SidebarButtonInTopStripKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The system's strip is along the top (the open Duo held upright): the top bars put their row in it instead of below it.
    var barsInTopStrip: Bool {
        get { self[BarsInTopStripKey.self] }
        set { self[BarsInTopStripKey.self] = newValue }
    }
    /// ...and with the sidebar (not the bottom bar) that row also carries the sidebar's fold button.
    var sidebarButtonInTopStrip: Bool {
        get { self[SidebarButtonInTopStripKey.self] }
        set { self[SidebarButtonInTopStripKey.self] = newValue }
    }
}

private struct StatusInsetKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    /// The height of the status bar / camera island area at the top of the screen. The pages run under it (so what scrolls
    /// shows through the top bar's glass there too), which means the bars have to leave that room themselves.
    var statusInset: CGFloat {
        get { self[StatusInsetKey.self] }
        set { self[StatusInsetKey.self] = newValue }
    }
}

#if canImport(UIKit)
/// Reports where the view it backs starts in the window (UIKit's own answer -- SwiftUI's `.global` frame can disagree about what
/// "global" is under a navigation container), whenever it is laid out.
private struct WindowTopProbe: UIViewRepresentable {
    let onChange: (CGFloat) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.onChange = onChange
        view.report()
    }

    final class ProbeView: UIView {
        var onChange: ((CGFloat) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        func report() {
            guard window != nil else { return }
            let top = convert(bounds, to: nil).minY
            DispatchQueue.main.async { [weak self] in self?.onChange?(top) }
        }
    }
}
#endif

/// Leaves the top bar's row room for the status bar / camera island -- exactly the part of it that is not already above the
/// bar. Where the bar is laid out depends on the safe area its container reports, which can already count the status bar (a
/// navigation stack does, whatever the pages above it ignore); so the room is not guessed but *settled*: the row's actual
/// top in the window is read back and the room moved by whatever it is off from the status inset, until the row starts just
/// below the status bar / island, however the container placed the bar. Touches in that room, and in the safe area above it,
/// stop at the bar instead of reaching the page scrolling under it.
private struct StatusBarRoom: ViewModifier {
    @Environment(\.statusInset) private var statusInset
    @Environment(\.barsInTopStrip) private var inStrip
    /// The room currently left above the row; `nil` until measured (the whole status inset, the right answer when the container
    /// leaves the bar at the very top).
    @State private var room: CGFloat?

    func body(content: Content) -> some View {
        content
            #if canImport(UIKit)
            .background(WindowTopProbe { settle(rowTop: $0) })
            #endif
            // (In the strip: short of the system's clock and battery at its trailing end.)
            .padding(.trailing, inStrip ? NavBarMetrics.topStripStatusWidth : 0)
            .padding(.top, room ?? statusInset)
            .background(Color.black.opacity(0.001).ignoresSafeArea(edges: .top))
            .onChange(of: statusInset) { _, _ in room = nil }
            .onChange(of: inStrip) { _, _ in room = nil }
    }

    private func settle(rowTop: CGFloat) {
        let current = room ?? statusInset
        // In the strip the row moves up into it, which takes a negative room where the container already starts the bar below
        // the status inset. A bar that starts lower still (in a sheet) is not under the strip and stays put.
        let lift = inStrip && rowTop - current <= statusInset + 1
        let next = lift
            ? (current + TopBarMetrics.stripRowTop(statusInset: statusInset) - rowTop).rounded()
            : max(0, (current + statusInset - rowTop).rounded())
        if abs(next - current) >= 1 { room = next }
    }
}

extension View {
    func statusBarRoom() -> some View { modifier(StatusBarRoom()) }
}

private struct ReportScrolledKey: EnvironmentKey { static let defaultValue: (Bool) -> Void = { _ in } }

extension EnvironmentValues {
    /// Where a page says whether it has been scrolled away from its top, for the bar over it (`reportsScroll()`).
    var reportScrolled: (Bool) -> Void {
        get { self[ReportScrolledKey.self] }
        set { self[ReportScrolledKey.self] = newValue }
    }
}

extension View {
    /// For a page's `ScrollView` (or `List`): tells the top bar over it when the content has moved under it, so the bar can
    /// let it show through. (iOS 18's scroll geometry; before that the bar just stays as it is.)
    @ViewBuilder
    func reportsScroll() -> some View { modifier(ScrollReporter()) }
}

private struct ScrollReporter: ViewModifier {
    @Environment(\.reportScrolled) private var report

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                // At rest the offset is minus the top inset (the bar's height); a few points past that counts as scrolled.
                geometry.contentOffset.y + geometry.contentInsets.top > 6
            } action: { _, scrolled in
                report(scrolled)
            }
        } else {
            content
        }
    }
}

/// What is behind the top bar: the server's primary color over a blur of whatever scrolls under it, running from the very top
/// of the screen -- the status bar and the camera island are part of the same single layer, so there is no seam between them
/// and the bar -- down past the buttons, and dissolving into the page rather than ending in a line (as the iOS Messages app's
/// does). Once the page has been scrolled the color eases back so the content shows through more.
struct TopBarBackdrop: View {
    var scrolled = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Rectangle().fill(theme.bar.opacity(scrolled ? 0.72 : 0.94))
        }
        // Solid down to the buttons' row, then a soft fade into the page.
        .mask(
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: TopBarMetrics.fade)
            })
        .ignoresSafeArea(edges: .top)
        .animation(Motion.smooth(duration: 0.3), value: scrolled)
        .allowsHitTesting(false)
    }
}

/// Something a page puts in the top bar under the title row -- the Countabilibar -- so the bar's height follows whether the page
/// has one (`topBarAccessory(id:_:)`). Equal by `id` alone: the view keeps itself current (it observes its own models), so a
/// page's re-render doesn't rebuild the bar; give a different `id` whenever what the view captures by value changes.
struct TopBarAccessory: Equatable {
    let id: String
    let view: AnyView
    static func == (lhs: TopBarAccessory, rhs: TopBarAccessory) -> Bool { lhs.id == rhs.id }
}

struct TopBarAccessoryKey: PreferenceKey {
    static let defaultValue: TopBarAccessory? = nil
    static func reduce(value: inout TopBarAccessory?, nextValue: () -> TopBarAccessory?) { value = nextValue() ?? value }
}

extension View {
    /// Shows `content` in the tab's top bar, below its title row, while this page is the tab's first page.
    func topBarAccessory<Content: View>(id: String, @ViewBuilder _ content: () -> Content) -> some View {
        preference(key: TopBarAccessoryKey.self, value: TopBarAccessory(id: id, view: AnyView(content())))
    }
}

/// The top bar of a tab's first page: the server's short name (or the tab's title) and, in the primary color's contrasting
/// text color (`primaryTextColor`), the Messages, Starred and Create buttons with what is waiting behind each.
struct NativeTopBar: View {
    let title: String
    /// The tab this is the first page of: its icon (the server's logo for Home, the tab's emoji or uploaded image, else its
    /// symbol) sits at the left, before the title.
    var item: AppTabItem?
    /// The page under the bar has been scrolled (the bar lets it show through more).
    var scrolled = false
    /// What the page has put under the row (its Countabilibar): part of the bar, so the bar is as tall as the two together.
    var accessory: TopBarAccessory?
    /// A page is pushed over the tab's first one, which has its own bar: this one is out of sight.
    var covered = false
    @EnvironmentObject private var session: NativeSession
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            row
            if let accessory {
                accessory.view
                    .foregroundStyle(theme.onBar)
                    .transition(.opacity)
            }
        }
        .animation(Motion.smooth(duration: 0.3), value: accessory?.id)
        .padding(.bottom, TopBarMetrics.fade)
        .background(TopBarBackdrop(scrolled: scrolled))
        .tint(theme.onBar)
    }

    private var row: some View {
        HStack(spacing: 2) {
            SidebarBarButton()
            if let item {
                TabIconImage(item: item, dark: scheme == .dark, size: TopBarMetrics.logoSize * 0.8)
                    .foregroundStyle(theme.onBar)
                    .frame(width: TopBarMetrics.logoSize, height: TopBarMetrics.logoSize)
                    .padding(.leading, 8)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.title3.weight(.medium))
                .foregroundStyle(theme.onBar)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.leading, item == nil ? 10 : 8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            TopBarActionButtons()
        }
        .padding(.horizontal, 10)
        .frame(height: TopBarMetrics.height)
        // The row sits below the status bar / camera island, which the bar's backdrop covers too.
        .statusBarRoom()
    }
}

/// The sidebar's fold button, in a top bar that sits in the system's top strip beside a sidebar (`sidebarButtonInTopStrip`);
/// elsewhere the sidebar has its own, or there is none, and this is nothing.
struct SidebarBarButton: View {
    @Environment(\.sidebarButtonInTopStrip) private var shown
    @EnvironmentObject private var sidebar: SidebarState

    var body: some View {
        if shown {
            Button { withAnimation(Motion.smooth) { sidebar.toggle() } } label: { BarGlyph(systemName: "sidebar.left") }
                .buttonStyle(.plain)
                .keyboardShortcut("s", modifiers: [.command, .control])
                .accessibilityLabel(sidebar.isExpanded ? "Collapse Sidebar" : "Expand Sidebar")
        }
    }
}

/// The Messages, Starred and Create buttons (with what is waiting behind each), at the right of every top bar.
struct TopBarActionButtons: View {
    @EnvironmentObject private var session: NativeSession

    var body: some View {
        if !session.rellmAccounts.isEmpty {
            MessagesBarButton(inbox: session.inbox, open: session.panel == .messages) { toggle(.messages) }
        }
        StarredBarButton(count: session.starred.entries.count, server: session.starredModel, open: session.panel == .starred) { toggle(.starred) }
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
        withAnimation(Motion.panel) { session.panel = session.panel == kind ? nil : kind }
    }
}

/// A symbol in the bar's contrasting color, sized to a comfortable touch target.
struct BarGlyph: View {
    let systemName: String
    var highlighted = false
    @Environment(\.appTheme) private var theme
    @Environment(\.inGlassPanel) private var inGlassPanel

    var body: some View {
        // In the popover the glyph sits on the card's glass, not on the server color, so it takes the system's own contrast.
        let ink = inGlassPanel ? Color.primary : theme.onBar
        Image(systemName: systemName)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(ink)
            .frame(width: TopBarMetrics.buttonSize, height: TopBarMetrics.buttonSize)
            .background(highlighted ? ink.opacity(0.18) : Color.clear, in: Circle())
            .contentShape(Circle())
    }
}

/// A count in a corner of a bar button.
private struct CornerCount: View {
    let value: Int
    /// There are more than `value` (a count that could only be read up to a limit): "40+".
    var more = false
    /// Whether a value over 99 reads "99+" (the message counters). The server star count says what it has: "150", or "300+"
    /// when it could only be read up to a limit.
    var capsAt99 = true
    let color: Color
    var foreground: Color = .white

    var body: some View {
        if value > 0 {
            Text(capsAt99 && value > 99 ? "99+" : "\(value)\(more ? "+" : "")")
                .font(.system(size: 10, weight: .bold))
                .monospacedDigit()
                // One line at its own width, whatever room the overlay it sits in is offered: a badge only a few points wide (the
                // button's corner, with a spinner beside it while the stars load) used to wrap "40+" onto two lines.
                .lineLimit(1)
                .fixedSize()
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
    /// Posts starred on this device (top right).
    let count: Int
    /// What connected Mastodon/Bluesky accounts keep starred (bottom right, "40+" when there are more than were read, a
    /// spinner while they are being read), as the web app's two badges.
    @ObservedObject var server: StarredModel
    let open: Bool
    let action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        let serverCount = server.serverCount
        Button(action: action) {
            BarGlyph(systemName: count > 0 || serverCount > 0 || open ? "star.fill" : "star", highlighted: open)
                .overlay(alignment: .topTrailing) {
                    CornerCount(value: count, color: theme.onBar, foreground: theme.bar).offset(x: 3, y: 1)
                }
                .overlay(alignment: .bottomTrailing) {
                    // The count, with a spinner beside it for as long as any account's stars are still being read (the count
                    // is only what has come in so far).
                    HStack(spacing: 1) {
                        if server.serverLoading {
                            ProgressView().controlSize(.mini).tint(theme.onBar).frame(width: 15, height: 15)
                        }
                        CornerCount(value: serverCount, more: server.serverHasMore, capsAt99: false, color: theme.onBar, foreground: theme.bar)
                    }
                    // Its own width, growing leftwards over the star (the overlay's room is only the button's): never squeezed.
                    .fixedSize()
                    .offset(x: 3, y: -1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Starred")
        .accessibilityValue(
            [count > 0 ? "\(count) on this device" : nil, serverCount > 0 ? "\(serverCount)\(server.serverHasMore ? "+" : "") on servers" : nil]
                .compactMap { $0 }.joined(separator: ", "))
    }
}

/// The popover that drops from the top bar (Messages or Starred), over the app, on Liquid Glass -- see-through, blurred, its
/// edges bending what is behind -- with a button to open the same thing as a full page. It has no close button: touching
/// outside it closes it (`MainTabs`), as with the Accounts card.
struct TopPanelCard: View {
    /// The panel the card is for (it is built, as a shell, even while closed).
    let kind: TopPanelKind
    /// The page inside it: nil while it is closed (and just as it opens), when only the glass is there.
    let content: TopPanelKind?
    /// Whether the card is showing: its glass blooms in and out with this, and the page inside fades.
    let isOpen: Bool
    let maxHeight: CGFloat
    let close: () -> Void
    let maximize: () -> Void
    /// Opens a page shown inside the popover (a conversation) as a full page.
    let maximizeRoute: (AppRoute) -> Void

    private static let corner: CGFloat = 26

    var body: some View {
        ZStack {
            if let content {
                NavigationStack {
                    Group {
                        switch content {
                        case .messages: MessagesPage()
                        case .starred: StarredPage()
                        }
                    }
                    // Nothing opaque inside: the glass is the card's background.
                    .scrollContentBackground(.hidden)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(action: maximize) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                                .accessibilityLabel(content == .messages ? "Open Messages as a page" : "Open Starred as a page")
                        }
                    }
                    .navigationDestination(for: AppRoute.self) { RouteDestination(route: $0) }
                }
                // (A different panel is a different stack, not the first one pushed over.)
                .id(content)
                .glassNavigationContainer()
                .toolbarBackground(.hidden, for: .navigationBar)
                .environment(\.barInset, 12)
                .environment(\.clearsKeyboard, false)
                .environment(\.inGlassPanel, true)
                // The pages inside stay built while it is closed: they read this to know nothing is on screen (a thread's read timers).
                .environment(\.tabIsSelected, isOpen)
                .environment(\.tabIsFront, isOpen)
                .mediaScope("panel")
                .environment(\.statusInset, 0)
                .environment(\.panelActions, PanelActions(maximize: maximizeRoute))
                .transition(.opacity.combined(with: .offset(y: -8)))
            }
        }
        // (The whole card, page and glass, fades with `isOpen`: `liquidGlassCard`.)
        .frame(maxWidth: 460)
        .frame(height: maxHeight)
        .liquidGlassCard(cornerRadius: Self.corner, isPresented: isOpen)
        .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
        .shadow(color: .black.opacity(isOpen ? 0.25 : 0), radius: 18, y: 8)
        .accessibilityAction(.escape) { close() }
        // While open it is all VoiceOver reads: what it covers (the bar's filters, the page) is out of reach, as it is for touch.
        .accessibilityAddTraits(isOpen ? .isModal : [])
        // Escape on a hardware keyboard closes it too (the close button this replaced was its only focusable way out).
        .background(Button("Close", action: close).keyboardShortcut(.escape, modifiers: []).opacity(0).accessibilityHidden(true))
    }
}

extension View {
    /// Inside the popover the navigation container's own (opaque) page background is cleared, so a pushed page shows the
    /// card's glass too. (iOS 18+; before that a pushed thread keeps the system background.)
    @ViewBuilder
    func glassNavigationContainer() -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            containerBackground(.clear, for: .navigation)
        } else {
            self
        }
    }
}

private struct InGlassPanelKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Inside the Messages / Starred popover: pages leave out their own opaque backgrounds, the card's glass shows instead.
    var inGlassPanel: Bool {
        get { self[InGlassPanelKey.self] }
        set { self[InGlassPanelKey.self] = newValue }
    }
}
