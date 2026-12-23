import SwiftUI

/// Lets a page send the reader to another tab (the Home strips' "maximize" buttons go to the Events and Posts tabs).
/// The root view fills it in from the server's navigation; without a matching tab there is nowhere to go, so no button.
struct TabNavigator {
    var canOpen: (PredefinedPage) -> Bool = { _ in false }
    var open: (PredefinedPage) -> Void = { _ in }
}

private struct TabIsSelectedKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// Whether the tab this page is in is the one on screen (visited tabs stay mounted, off to the side, so
    /// `onAppear`/`onDisappear` don't say).
    var tabIsSelected: Bool {
        get { self[TabIsSelectedKey.self] }
        set { self[TabIsSelectedKey.self] = newValue }
    }
}

private struct TabIsFrontKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// Whether the page is actually in front of the reader: its tab is the selected one *and* nothing laid over the app (the
    /// Messages/Starred popover, the Accounts card, a calendar preview) covers it. (`tabIsSelected` stays true under those: a video
    /// that only keeps playing there is right, a message that would be marked read is not.)
    var tabIsFront: Bool {
        get { self[TabIsFrontKey.self] }
        set { self[TabIsFrontKey.self] = newValue }
    }
}

private struct TabNavigatorKey: EnvironmentKey { static let defaultValue = TabNavigator() }

extension EnvironmentValues {
    var tabNavigator: TabNavigator {
        get { self[TabNavigatorKey.self] }
        set { self[TabNavigatorKey.self] = newValue }
    }
}

/// A Home section's heading: its title, an optional control (a layout switch), and a "maximize" button to the tab that
/// shows the same thing full size -- the web app's ⛶ link.
struct SectionHeader<Trailing: View>: View {
    let title: String
    var maximizes: PredefinedPage?
    var collapsed: Binding<Bool>?
    /// A control at the very left, before the title (the Events filter).
    var leading: AnyView?
    /// Replaces the title text (Home's Posts, whose heading is the sort dropdown).
    var heading: AnyView?
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.tabNavigator) private var navigator
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            if let leading { leading }
            if let collapsed {
                Button {
                    withAnimation(.smooth) { collapsed.wrappedValue.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.bold))
                            .rotationEffect(.degrees(collapsed.wrappedValue ? 0 : 90))
                        Text(title).font(.title3.weight(.bold))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(collapsed.wrappedValue ? "Collapsed" : "Expanded")
                .accessibilityHint("Shows or hides the section")
            } else if let heading {
                heading
            } else {
                // The heading shows its words whole or not at all: where the controls leave no room for it (Events with its
                // filter and grouping buttons on a phone held upright) it is left transparent rather than cut to "E". It is
                // offered the room first, and is still read aloud as the heading either way.
                ViewThatFits(in: .horizontal) {
                    Text(title).font(.title3.weight(.bold)).fixedSize()
                    Text(title).font(.headline.weight(.bold)).fixedSize()
                    // Takes whatever room is left (the spacer's, so nothing moves), giving VoiceOver something to focus.
                    Color.clear
                        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, minHeight: 34, maxHeight: 34)
                        .contentShape(Rectangle())
                        .accessibilityElement()
                        .accessibilityLabel(title)
                }
                .accessibilityAddTraits(.isHeader)
                .layoutPriority(1)
            }
            Spacer(minLength: 0)
            trailing()
            if let page = maximizes, navigator.canOpen(page) {
                Button {
                    navigator.open(page)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                        // The server's primary color with its own contrasting text color (`primaryTextColor`) for the glyph.
                        .background(theme.bar, in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.onBar)
                .accessibilityLabel("Open \(page.defaultTitle)")
            }
        }
        .padding(.horizontal, 12)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String, maximizes: PredefinedPage? = nil, collapsed: Binding<Bool>? = nil) {
        self.init(title: title, maximizes: maximizes, collapsed: collapsed, leading: nil, heading: nil) { EmptyView() }
    }
}
