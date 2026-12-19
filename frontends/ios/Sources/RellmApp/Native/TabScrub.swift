import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Dragging along a tab bar -- the bottom bar, or the Duo's control strip -- to change tabs: press, hold a moment, then slide.
/// The pages follow the finger as they do under a sideways swipe (`MainTabs`' `TabSwipeRecognizer`), the bar's highlight hops to
/// the tab the finger has reached, and on release the pages settle on the nearest tab with the usual eased slide.
///
/// The short hold is what keeps the bars' own scrolling (they scroll when there are more tabs than fit): a quick drag is still a
/// scroll, and once the hold has been recognised the scrolling is switched off (`isScrubbing`, read by the bars as
/// `.scrollDisabled`) before the finger has moved, so the two never fight.
///
/// The finger's distance is turned into a (fractional) tab *relative to the selected tab* -- `pitch` points of drag per tab -- and
/// measured in screen coordinates, so a bar that scrolls to keep the highlight in view under the finger can't feed back into it.
///
/// Per-touch work is kept off the views: the pages' offset goes straight into `TabDragState` (see `MainTabs.drag`); only a change of
/// the tab under the finger is published (`preview`).
@MainActor
final class TabScrub: ObservableObject {
    /// How long a touch is held before the drag moves the pages (long enough that a scroll of the bar, which starts moving at once,
    /// never counts).
    static let holdDuration: TimeInterval = 0.16

    /// What the scrub moves, handed over by `MainTabs` on every update (nil while the Debug switch is off).
    struct Driver {
        var ids: [String]
        var selected: String
        /// The pages follow the finger: the fractional index of the tab it is over (past either end the pages resist).
        var follow: (CGFloat) -> Void
        /// Make the page at this index (and its neighbors) ready as they slide in: a tab never shown has no page yet.
        var prepare: (Int) -> Void
        /// Land on the tab at this index, or put the pages back (nil).
        var settle: (Int?) -> Void
    }

    var driver: Driver?

    /// The tab the finger has reached while scrubbing (the bar highlights it); nil at rest.
    @Published private(set) var preview: String?
    /// A scrub is in progress: the bars stop scrolling under the finger.
    @Published private(set) var isScrubbing = false

    #if canImport(UIKit)
    private let pickUp = UIImpactFeedbackGenerator(style: .light)
    private let hop = UISelectionFeedbackGenerator()
    #endif

    /// The tab nearest a fractional index.
    static func nearest(_ fraction: CGFloat, count: Int) -> Int {
        guard count > 0, fraction.isFinite else { return 0 }
        return min(max(Int(fraction.rounded()), 0), count - 1)
    }

    /// The hold was recognised: starts from the selected tab. Returns its index, or nil when there is nothing to scrub.
    func begin() -> Int? {
        guard !isScrubbing, let driver, let index = driver.ids.firstIndex(of: driver.selected) else { return nil }
        driver.prepare(index)
        #if canImport(UIKit)
        pickUp.impactOccurred()
        hop.prepare()
        #endif
        isScrubbing = true
        preview = driver.selected
        return index
    }

    /// The finger is over this (fractional) tab.
    func move(to fraction: CGFloat) {
        guard isScrubbing, let driver, !driver.ids.isEmpty, fraction.isFinite else { return }
        driver.follow(fraction)
        let index = Self.nearest(fraction, count: driver.ids.count)
        let id = driver.ids[index]
        guard id != preview else { return }
        driver.prepare(index)
        #if canImport(UIKit)
        hop.selectionChanged()
        #endif
        withAnimation(Motion.smooth(duration: 0.3)) { preview = id }
    }

    /// The finger lifted at this (fractional, flick included) tab: land on the nearest one.
    func end(at fraction: CGFloat) {
        guard isScrubbing, let driver, !driver.ids.isEmpty else { return cancel() }
        let target = Self.nearest(fraction, count: driver.ids.count)
        // (No animation here: the highlight is already on the tab the page settles on, or moves with the pages' own slide.)
        isScrubbing = false
        preview = nil
        driver.settle(target)
    }

    /// The touch was taken away, or never moved: the pages go back and the highlight returns to the selected tab.
    func cancel() {
        guard isScrubbing else { return }
        isScrubbing = false
        withAnimation(Motion.smooth(duration: 0.25)) { preview = nil }
        driver?.settle(nil)
    }
}

private struct TabScrubGesture: ViewModifier {
    @ObservedObject var scrub: TabScrub
    let axis: Axis
    /// Points of drag along `axis` for one tab.
    let pitch: CGFloat

    @GestureState private var touching = false
    @State private var startIndex = 0

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(gesture)
            .onChange(of: touching) { _, now in
                // A touch the system took away (a call, a sheet) never reaches `onEnded`; a finished one has by the time this hop
                // runs, which leaves nothing to cancel.
                if !now { DispatchQueue.main.async { scrub.cancel() } }
            }
    }

    private func along(_ size: CGSize) -> CGFloat { axis == .horizontal ? size.width : size.height }

    private var gesture: some Gesture {
        LongPressGesture(minimumDuration: TabScrub.holdDuration, maximumDistance: 14)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                guard case .second(true, let drag) = value else { return }
                if !scrub.isScrubbing {
                    guard let index = scrub.begin() else { return }
                    startIndex = index
                }
                if let drag { scrub.move(to: CGFloat(startIndex) + along(drag.translation) / max(pitch, 1)) }
            }
            .onEnded { value in
                guard case .second(true, let drag?) = value, scrub.isScrubbing else { return scrub.cancel() }
                // A flick carries a little further than where the finger lifted.
                let moved = along(drag.translation)
                let projected = moved + (along(drag.predictedEndTranslation) - moved) * 0.3
                scrub.end(at: CGFloat(startIndex) + projected / max(pitch, 1))
            }
    }
}

extension View {
    /// Dragging along this bar (after a short hold) scrubs between tabs: see `TabScrub`. `pitch` is how far the finger goes for one tab.
    func tabScrub(_ scrub: TabScrub, axis: Axis, pitch: CGFloat) -> some View {
        modifier(TabScrubGesture(scrub: scrub, axis: axis, pitch: pitch))
    }
}
