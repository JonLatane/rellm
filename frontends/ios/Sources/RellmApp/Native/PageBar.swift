import SwiftUI

#if canImport(UIKit)
import UIKit

// Hiding the system navigation bar (pages draw `PushedTopBar` instead) also switches off the swipe from the left edge that
// goes back. A pushed page puts an invisible `SwipeBackEnabler` in its background, which gives the controller's own gesture
// a delegate (this app's, not an override on UIKit's class) that lets it begin whenever there is somewhere to go back to.
private struct SwipeBackEnabler: UIViewControllerRepresentable {
    /// One for the whole app: a gesture recognizer doesn't keep its delegate alive, and a page that has gone must not leave
    /// the controller's gesture without one (it would begin on a root page, which freezes the app).
    final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
        static let shared = SwipeBackDelegate()
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            var responder: UIResponder? = gestureRecognizer.view
            while let current = responder {
                // (Not while a push or pop is still animating: the page being pushed is already on the stack.)
                if let navigation = current as? UINavigationController { return navigation.viewControllers.count > 1 && navigation.transitionCoordinator == nil }
                responder = current.next
            }
            return false
        }
    }

    final class Controller: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = SwipeBackDelegate.shared
        }
    }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}
}

extension View {
    fileprivate func swipeBackEnabled() -> some View { background(SwipeBackEnabler().frame(width: 0, height: 0)) }
}
#else
extension View {
    fileprivate func swipeBackEnabled() -> some View { self }
}
#endif

/// What a page pushed over a tab tells the bar drawn for it (`PushedTopBar`): its title and the buttons that are its own.
struct PageBarTitleKey: PreferenceKey {
    static var defaultValue: String? { nil }
    static func reduce(value: inout String?, nextValue: () -> String?) { value = nextValue() ?? value }
}

/// The page's own buttons. A preference must be `Equatable` (it is only reported when it changes) and views aren't, so two
/// values are the same when their `token` is: whatever the buttons depend on (a disabled state) goes in it.
struct PageBarActions: Equatable {
    var token: AnyHashable
    var view: AnyView
    static func == (a: PageBarActions, b: PageBarActions) -> Bool { a.token == b.token }
}

struct PageBarActionsKey: PreferenceKey {
    static var defaultValue: PageBarActions? { nil }
    static func reduce(value: inout PageBarActions?, nextValue: () -> PageBarActions?) { value = nextValue() ?? value }
}

/// A page of Messages itself: its bar leaves out the button that would open Messages over it.
struct HidesMessagesButtonKey: PreferenceKey {
    static var defaultValue: Bool { false }
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() || value }
}

extension View {
    func hidesMessagesButton() -> some View { preference(key: HidesMessagesButtonKey.self, value: true) }

    /// The page's title: the system bar's, and the title of the bar `pageBar()` draws.
    func barTitle(_ title: String) -> some View {
        navigationTitle(title).preference(key: PageBarTitleKey.self, value: title)
    }

    /// Buttons that belong to the page, at the right of its bar -- the system bar's trailing items (inside a popover, which
    /// keeps the system bar) or, in `pageBar()`'s, before the Messages, Starred and Create buttons.
    /// `token` is what the buttons' look depends on (e.g. whether one is disabled): the bar redraws them when it changes.
    func barActions<Actions: View>(_ token: some Hashable, @ViewBuilder _ actions: () -> Actions) -> some View {
        let content = actions()
        return toolbar { ToolbarItem(placement: .topBarTrailing) { content } }
            .preference(key: PageBarActionsKey.self, value: PageBarActions(token: AnyHashable(token), view: AnyView(content)))
    }

    func barActions<Actions: View>(@ViewBuilder _ actions: () -> Actions) -> some View {
        barActions(0, actions)
    }

    /// Replaces the system navigation bar on a page pushed over a tab with the same tinted Liquid Glass bar the tab's first
    /// page has (top margin, tint, and the Messages, Starred and Create buttons), with a back button and the page's title.
    /// Inside the Messages / Starred popover, which has a bar of its own, the system bar stays.
    /// `route` is the page's entry in the tab's path, which back takes off; a page a link pushed directly has none and is dismissed.
    func pageBar(route: AppRoute? = nil) -> some View { modifier(PageBarModifier(route: route)) }
}

private struct PageBarModifier: ViewModifier {
    let route: AppRoute?
    @Environment(\.panelActions) private var panel
    @Environment(\.appTheme) private var theme
    @State private var title: String?
    @State private var actions: AnyView?
    @State private var scrolled = false
    @State private var hidesMessages = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if panel != nil {
            content.errorPopoverHost()
        } else {
            content
                .errorPopoverHost()
                .clearingSideColumn()
                .background(theme.background.ignoresSafeArea())
                // (The tab's root page does this too, but can't while this one is over it: the screen may turn meanwhile.)
                .background { PageSafeAreaPin(isOn: true).ignoresSafeArea() }
                .onPreferenceChange(PageBarTitleKey.self) { title = $0 }
                .onPreferenceChange(PageBarActionsKey.self) { actions = $0?.view }
                .onPreferenceChange(HidesMessagesButtonKey.self) { hidesMessages = $0 }
                .toolbar(.hidden, for: .navigationBar)
                .swipeBackEnabled()
                .environment(\.reportScrolled, { scrolled = $0 })
                .safeAreaInset(edge: .top, spacing: 0) { PushedTopBar(title: title ?? "", actions: actions, scrolled: scrolled, showsMessages: !hidesMessages, route: route) }
        }
    }
}

/// The top bar of a page pushed over a tab: back, the title, the page's own buttons, then the same Messages / Starred / Create
/// buttons as the tab's first page. With the Duo's control strip the back button is the strip's (`StripBack`) and the bar shows
/// the tab's icon at its left instead, as the tab's first page does.
struct PushedTopBar: View {
    let title: String
    let actions: AnyView?
    var scrolled = false
    var showsMessages = true
    /// The page's entry in the tab's path (nil: a link pushed it directly).
    var route: AppRoute?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.leaveRoute) private var leaveRoute
    @EnvironmentObject private var session: NativeSession
    @Environment(\.appTheme) private var theme
    @Environment(\.stripBack) private var stripBack
    @Environment(\.stripTabItem) private var tabItem
    @Environment(\.colorScheme) private var scheme
    /// This page's registration with the strip's back button.
    @State private var pageId = UUID()

    var body: some View {
        HStack(spacing: 2) {
            SidebarBarButton()
            PushedLeading(stripBack: stripBack, item: tabItem, dark: scheme == .dark, dismiss: goBack)
            Text(title)
                .font(.title3.weight(.medium))
                .foregroundStyle(theme.onBar)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.leading, 8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let actions { actions.foregroundStyle(theme.onBar) }
            TopBarActionButtons(showsMessages: showsMessages)
        }
        .padding(.horizontal, TopBarMetrics.rowPadding)
        .frame(height: TopBarMetrics.height)
        .statusBarRoom()
        .padding(.bottom, TopBarMetrics.fade)
        .background(TopBarBackdrop(scrolled: scrolled))
        .tint(theme.onBar)
        .onAppear {
            // (A link straight to a view is pushed outside the tab's path: this is where such a move is seen.)
            session.noteNavigation()
            stripBack.register(tab: tabItem?.id ?? "", id: pageId, dismiss: goBack)
        }
        .onDisappear { stripBack.unregister(tab: tabItem?.id ?? "", id: pageId) }
    }

    /// Takes the page off the tab's path, which is what the stack shows, rather than relying on `dismiss` to find its way there.
    private func goBack() {
        if let route, leaveRoute(route) { return }
        dismiss()
    }
}

/// The left end of a pushed page's bar: the back button, or -- where the control strip has it -- the tab's icon.
private struct PushedLeading: View {
    @ObservedObject var stripBack: StripBack
    let item: AppTabItem?
    let dark: Bool
    let dismiss: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        if stripBack.inStrip, let item {
            TabIconImage(item: item, dark: dark, size: TopBarMetrics.logoSize * 0.8)
                .foregroundStyle(theme.onBar)
                .frame(width: TopBarMetrics.logoSize, height: TopBarMetrics.logoSize)
                .padding(.leading, 8)
                .accessibilityHidden(true)
        } else {
            // Round glass at the sidebar button's size (`SidebarBarButton`).
            Button(action: dismiss) {
                BarGlyph(systemName: "chevron.backward")
                    .glassSurface(in: Circle(), interactive: true)
            }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
        }
    }
}
