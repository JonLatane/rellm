import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Dragging along a tab bar -- the bottom bar, or the Duo's control strip -- to change tabs: press, hold a moment, then slide.
/// The pages follow the finger as they do under a sideways swipe (`MainTabs`' `TabSwipeRecognizer`), the bar's highlight hops to
/// the tab the finger has reached, and on release the pages settle on the nearest tab with the usual eased slide.
///
/// Smooth tab scrolling (the Debug switch, on by default; `startsOnTouch`): the drag starts as soon as the finger has moved a few
/// points along the bar, with no hold, and the bars' own scrolling is given up to it for as long as scrubbing is possible
/// (`claimsDrags`, read by the bars as `.scrollDisabled`) -- the bar follows the tab under the finger instead. A tap, which never
/// moves that far, is still the tab's button.
///
/// Off, a short hold is what keeps the bars' own scrolling (they scroll when there are more tabs than fit): a quick drag is still a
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
    /// How far (points) a touch moves along the bar before it counts as a drag, with no hold: further than a tap's wobble, less than the
    /// 10 points after which a scroll view takes a drag for its own.
    static let touchSlop: CGFloat = 5

    /// What the scrub moves, handed over by `MainTabs` on every update (nil while the Debug switch is off).
    struct Driver {
        var ids: [String]
        var selected: String
        /// The pages follow the finger: the fractional index of the tab it is over (past either end the pages resist).
        var follow: (CGFloat) -> Void
        /// Make the page at this index (and its neighbors) ready as they slide in: a tab never shown has no page yet.
        var prepare: (Int) -> Void
        /// Land on the tab at this index, or put the pages back (nil). A landing calls `landed` once the selection has changed (a page
        /// never shown is built first, so that can be a moment later): until then the bar keeps its highlight on the target.
        var settle: (Int?, _ landed: @escaping () -> Void) -> Void
    }

    /// What the next scrub drives; replaced on every update of `MainTabs` (nil while scrubbing is off or something covers the pages).
    var driver: Driver?
    /// Smooth tab scrolling is on: a drag starts at once from the touch (see above). Handed over with `driver`.
    var startsOnTouch = false
    /// The bars hand their drags to the scrub rather than scrolling: there is something to scrub and it starts on touch.
    var claimsDrags: Bool { startsOnTouch && driver != nil }
    /// The driver a scrub in progress started with: it is finished through this one even if `driver` is replaced or removed meanwhile
    /// (the tabs changed, the Debug switch went off, a panel opened), so the pages are always put back.
    private var active: Driver?
    /// The finger has really moved (not just held): only then are pages made ready.
    private var hasMoved = false
    private var startIndex = 0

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
        // (Nothing is built yet: a hold that lifts without moving must not load the neighbors' pages.)
        #if canImport(UIKit)
        pickUp.impactOccurred()
        hop.prepare()
        #endif
        active = driver
        hasMoved = false
        startIndex = index
        isScrubbing = true
        preview = driver.selected
        return index
    }

    /// The finger is over this (fractional) tab.
    func move(to fraction: CGFloat) {
        guard isScrubbing, let driver = active, !driver.ids.isEmpty, fraction.isFinite else { return }
        if !hasMoved {
            // A finger resting on the bar jitters a little: that is still a hold.
            guard abs(fraction - CGFloat(startIndex)) >= 0.08 else { return }
            hasMoved = true
            driver.prepare(startIndex)
        }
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
        guard isScrubbing, hasMoved, let driver = active, !driver.ids.isEmpty else { return cancel() }
        let target = Self.nearest(fraction, count: driver.ids.count)
        // The highlight stays on the target (`preview`) until the selection has changed -- a flick can land on a page that has to be
        // built first, a moment later -- so it never falls back to the old tab in between. Scrolling comes back at once.
        isScrubbing = false
        active = nil
        preview = driver.ids[target]
        driver.settle(target) { [weak self] in self?.preview = nil }
    }

    /// The touch was taken away, or never moved: the pages go back and the highlight returns to the selected tab.
    func cancel() {
        guard isScrubbing else { return }
        let driver = active
        isScrubbing = false
        active = nil
        withAnimation(Motion.smooth(duration: 0.25)) { preview = nil }
        driver?.settle(nil) {}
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
            // (Both stay attached, so the bar's own view identity -- and its scroll position -- never changes; the mask turns the one
            // not in use off, leaving the tabs' own buttons alone.)
            .simultaneousGesture(touchGesture, including: scrub.startsOnTouch ? .all : .subviews)
            .simultaneousGesture(holdGesture, including: scrub.startsOnTouch ? .subviews : .all)
            .onChange(of: touching) { _, now in
                // A touch the system took away (a call, a sheet) never reaches `onEnded`; a finished one has by the time this hop
                // runs, which leaves nothing to cancel.
                if !now { DispatchQueue.main.async { scrub.cancel() } }
            }
    }

    private func along(_ size: CGSize) -> CGFloat { axis == .horizontal ? size.width : size.height }
    private func across(_ size: CGSize) -> CGFloat { axis == .horizontal ? size.height : size.width }

    /// Where a drag that lifted ends up: a flick carries a little further than where the finger lifted.
    private func landing(_ drag: DragGesture.Value) -> CGFloat {
        let moved = along(drag.translation)
        let projected = moved + (along(drag.predictedEndTranslation) - moved) * 0.3
        return CGFloat(startIndex) + projected / max(pitch, 1)
    }

    /// Smooth tab scrolling: a drag along the bar scrubs from the first few points of movement. One that goes mostly across the
    /// bar (not along it) is not a scrub, and a tap never gets this far.
    private var touchGesture: some Gesture {
        DragGesture(minimumDistance: TabScrub.touchSlop, coordinateSpace: .global)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { drag in
                if !scrub.isScrubbing {
                    guard abs(along(drag.translation)) > abs(across(drag.translation)), let index = scrub.begin() else { return }
                    startIndex = index
                }
                scrub.move(to: CGFloat(startIndex) + along(drag.translation) / max(pitch, 1))
            }
            .onEnded { drag in
                guard scrub.isScrubbing else { return scrub.cancel() }
                scrub.end(at: landing(drag))
            }
    }

    /// Press, hold, then slide (smooth tab scrolling off).
    private var holdGesture: some Gesture {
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
                scrub.end(at: landing(drag))
            }
    }
}

extension View {
    /// Dragging along this bar (after a short hold) scrubs between tabs: see `TabScrub`. `pitch` is how far the finger goes for one tab.
    func tabScrub(_ scrub: TabScrub, axis: Axis, pitch: CGFloat) -> some View {
        modifier(TabScrubGesture(scrub: scrub, axis: axis, pitch: pitch))
    }
}
