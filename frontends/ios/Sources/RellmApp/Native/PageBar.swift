import SwiftUI

#if canImport(UIKit)
import UIKit

// Hiding the system navigation bar (pages draw `PushedTopBar` instead) also switches off the swipe from the left edge that
// goes back; this puts it back whenever there is somewhere to go back to.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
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

extension View {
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
    func pageBar(_ enabled: Bool = true) -> some View { modifier(PageBarModifier(enabled: enabled)) }
}

private struct PageBarModifier: ViewModifier {
    let enabled: Bool
    @Environment(\.panelActions) private var panel
    @State private var title: String?
    @State private var actions: AnyView?

    @ViewBuilder
    func body(content: Content) -> some View {
        if panel != nil || !enabled {
            content
        } else {
            content
                .onPreferenceChange(PageBarTitleKey.self) { title = $0 }
                .onPreferenceChange(PageBarActionsKey.self) { actions = $0?.view }
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) { PushedTopBar(title: title ?? "", actions: actions) }
        }
    }
}

/// The top bar of a page pushed over a tab: back, the title, the page's own buttons, then the same Messages / Starred / Create
/// buttons as the tab's first page.
struct PushedTopBar: View {
    let title: String
    let actions: AnyView?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            Button { dismiss() } label: { BarGlyph(systemName: "chevron.backward") }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(theme.onBar)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.leading, 2)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let actions { actions.foregroundStyle(theme.onBar) }
            TopBarActionButtons()
        }
        .padding(.horizontal, 10)
        .frame(height: TopBarMetrics.height)
        .background(
            GeometryReader { row in
                Color.clear.preference(key: TopBarBottomKey.self, value: row.frame(in: .named(TopBarMetrics.space)).maxY)
            })
        .padding(.bottom, TopBarMetrics.fade)
        .background(TopBarBackdrop())
        .tint(theme.onBar)
    }
}
