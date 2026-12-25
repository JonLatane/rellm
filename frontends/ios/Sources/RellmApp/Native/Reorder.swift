import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// What the web app's FLIP animations (`UI.Flip`, `UI.FlipTracker`) do -- measure where things were, let the data change,
// then slide each thing from where it was to where it is, fading new ones in and old ones out -- SwiftUI does by itself for
// any list whose rows have a stable identity: when the data changes inside an animation, every row animates from its old
// frame to its new one. All that is left to get right is (1) to change the data *inside* an animation (`NativeSession.reload`
// does, for the account book; `.animatedReorder` below does it for a list whose order is derived from state that changes
// some other way), (2) rows keyed by what they are (`id: \.key`), never by their position, and (3) a transition for rows
// that come and go (`.reorderItem`).

/// The app's motion, which the system's Reduce Motion setting turns off: `Motion.smooth` is `nil` (no animation) then, so
/// `withAnimation(Motion.smooth) { ... }` and `.animation(Motion.smooth, value:)` just change things in place.
enum Motion {
    static var reduced: Bool {
        #if canImport(UIKit)
        return UIAccessibility.isReduceMotionEnabled
        #elseif canImport(AppKit)
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        return false
        #endif
    }
    static var smooth: Animation? { reduced ? nil : .smooth }
    static func smooth(duration: Double) -> Animation? { reduced ? nil : .smooth(duration: duration) }
    /// What opens and closes the Accounts, Messages and Starred panels: quicker than `smooth`, with a little spring so the card
    /// settles like the system's menus do.
    static var panel: Animation? { reduced ? nil : .snappy(duration: 0.28, extraBounce: 0.12) }
}

extension AnyTransition {
    /// A row (a chip, an account, an avatar) that appears or disappears: it grows and fades in, shrinks and fades out, while
    /// its neighbors slide to close or open the gap.
    static var reorderItem: AnyTransition { .opacity.combined(with: .scale(scale: 0.8)) }
}

private struct AnimatedReorder<Key: Hashable>: ViewModifier {
    let order: [Key]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : Animation.smooth(duration: 0.35), value: order)
    }
}

extension View {
    /// Whenever `order` (the keys of the rows, in the order shown) changes, the rows slide to their new places. Put it on the
    /// stack that holds the `ForEach`; only a change of `order` animates, so it can't make anything else on the page crawl.
    func animatedReorder<Key: Hashable>(_ order: [Key]) -> some View { modifier(AnimatedReorder(order: order)) }
}

// MARK: - Sliding pages

private struct PageHeights: PreferenceKey {
    static var defaultValue: [AnyHashable: CGFloat] { [:] }
    static func reduce(value: inout [AnyHashable: CGFloat], nextValue: () -> [AnyHashable: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Pages side by side, of which `selection`'s is shown: changing it slides the pages sideways -- toward the left when the new
/// page comes after the old one in `pages`, toward the right when it comes before, as tabs do -- and the pager's height
/// follows the shown page's own height, animated, so a page that grows or shrinks (fields appearing, a message) never
/// jumps. Every page stays built (so what was typed in one is still there when you come back), the others invisible and
/// out of reach.
struct SlidingPager<Page: Hashable, Content: View>: View {
    let pages: [Page]
    let selection: Page
    /// Folded away to nothing -- still built and measured, so unfolding it is only an animation (a form that is built as it
    /// opens hitches on the first time, and measures itself after it has been laid out once at the wrong size).
    var collapsed = false
    let content: (Page) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0
    @State private var heights: [AnyHashable: CGFloat] = [:]

    init(pages: [Page], selection: Page, collapsed: Bool = false, @ViewBuilder content: @escaping (Page) -> Content) {
        self.pages = pages
        self.selection = selection
        self.collapsed = collapsed
        self.content = content
    }

    private static func resignTextFocus() { resignTextFocusEverywhere() }

    /// The gap between neighboring pages while they slide.
    private static var gap: CGFloat { 24 }

    var body: some View {
        let selected = pages.firstIndex(of: selection) ?? 0
        let shownHeight = heights[AnyHashable(selection)]
        VStack(spacing: 0) {
            // Zero tall and as wide as the pager: how wide a page is.
            Color.clear
                .frame(height: 0)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { width = proxy.size.width }
                            .onChange(of: proxy.size.width) { _, new in width = SettledMeasurement.settled(width, measured: new) }
                    })
            ZStack(alignment: .topLeading) {
                ForEach(Array(pages.enumerated()), id: \.element) { index, page in
                    content(page)
                        .frame(width: width > 0 ? width : nil, alignment: .topLeading)
                        .fixedSize(horizontal: false, vertical: true)
                        .background(
                            GeometryReader { proxy in
                                Color.clear.preference(key: PageHeights.self, value: [AnyHashable(page): proxy.size.height])
                            }
                        )
                        .offset(x: CGFloat(index - selected) * (width + Self.gap))
                        .opacity(index == selected && !collapsed ? 1 : 0)
                        .allowsHitTesting(index == selected && !collapsed)
                        // Disabled, so the hidden pages' fields can't be reached by a hardware keyboard's Tab or Return.
                        .disabled(index != selected || collapsed)
                        .accessibilityHidden(index != selected || collapsed)
                }
            }
            .frame(height: collapsed ? 0 : shownHeight, alignment: .top)
            .clipped()
        }
        .onPreferenceChange(PageHeights.self) { heights = SettledMeasurement.settled(heights, measured: $0) }
        // The page that slid away must not keep the keyboard: whatever was being typed in it stops receiving keystrokes.
        .onChange(of: selection) { _, _ in Self.resignTextFocus() }
        .onChange(of: collapsed) { _, _ in Self.resignTextFocus() }
        .animation(reduceMotion ? nil : Animation.smooth(duration: 0.35), value: selection)
        .animation(reduceMotion ? nil : Animation.smooth(duration: 0.3), value: shownHeight)
        .animation(reduceMotion ? nil : Animation.smooth(duration: 0.3), value: collapsed)
    }
}

/// Ends whatever text editing is going on (the keyboard goes away).
func resignTextFocusEverywhere() {
    #if canImport(UIKit)
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    #elseif canImport(AppKit)
    NSApp.keyWindow?.makeFirstResponder(nil)
    #endif
}
