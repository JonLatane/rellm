import SwiftUI
import UIKit

/// The sideways swipe between tabs, as a UIKit pan recognizer on the window rather than a SwiftUI `DragGesture`: UIKit can say
/// what is under the finger when the swipe starts, so
///
/// * a horizontal scroll view (the Countabilibar, a table or code block inside a post, a row of tiles) keeps the drag while it
///   can still scroll that way -- the tabs only take it once the content is at its end -- and
/// * content that handles sideways drags itself (the calendar's pages, a segmented control) says so with `blocksTabSwipe()`,
///   which marks the area it covers.
///
/// A swipe also begins only on the pages themselves -- not on the bottom bar or mini player (`reservedBottom`), nor on the
/// sidebar, which covers the pages' leading edge (`reservedLeading`) -- and not while something is presented over the app (a sheet, the video viewer).
///
/// A SwiftUI gesture put on the scrollers for this (a zero-distance drag) fought the vertical page scroll -- a vertical drag that
/// began on a horizontal scroller could not scroll the page -- which is why this looks at the views instead of adding gestures.
struct TabSwipeRecognizer: UIViewRepresentable {
    /// Whether a swipe may start now (no panel open, no page pushed over the tab).
    var isEnabled: () -> Bool
    /// The room at the bottom of the pages that belongs to the floating bar and the mini player: a drag that starts there is theirs.
    var reservedBottom: CGFloat = 0
    var reservedLeading: CGFloat = 0
    /// The recognizer is for something that lies over the pages (the sidebar, which this swipe opens and folds): it takes the drags
    /// that start on it whatever is underneath, and from its very edge, since the back gesture is the page's.
    var coversPages = false
    var began: () -> Void
    var changed: (CGFloat) -> Void
    /// The horizontal translation and velocity when the finger lifted, and whether it was a two-finger swipe on a trackpad.
    var ended: (CGFloat, CGFloat, Bool) -> Void
    var cancelled: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.rightToLeft = context.environment.layoutDirection == .rightToLeft
    }

    static func dismantleUIView(_ view: AnchorView, coordinator: Coordinator) {
        coordinator.detach()
    }

    /// An invisible view that attaches the recognizer to the window it is in.
    final class AnchorView: UIView {
        weak var coordinator: Coordinator?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            coordinator?.anchor = self
            if let window { coordinator?.attach(to: window) } else { coordinator?.detach() }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: TabSwipeRecognizer
        /// The leading edge (the sidebar's and the back gesture's) is the right one.
        var rightToLeft = false
        private let pan = UIPanGestureRecognizer()
        private weak var window: UIWindow?
        /// The swipe in progress is a scroll on a trackpad, which has no touches.
        private var isTrackpad = false
        weak var anchor: UIView?

        init(_ parent: TabSwipeRecognizer) {
            self.parent = parent
            super.init()
            pan.addTarget(self, action: #selector(handle(_:)))
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            // The touches that became a swipe are taken away from what is under them, so a card the pages were dragged by
            // doesn't also count the lift of the finger as a tap.
            pan.cancelsTouchesInView = true
            // Two fingers on a trackpad (the Mac, an iPad's keyboard) swipe like one on the screen.
            pan.allowedScrollTypesMask = .continuous
        }

        func attach(to window: UIWindow) {
            guard self.window !== window else { return }
            detach()
            window.addGestureRecognizer(pan)
            self.window = window
        }

        func detach() {
            window?.removeGestureRecognizer(pan)
            window = nil
        }

        @objc private func handle(_ pan: UIPanGestureRecognizer) {
            let translation = pan.translation(in: window).x
            switch pan.state {
            case .began:
                isTrackpad = pan.numberOfTouches == 0
                TabSwipeGuard.swallowUntil = .distantFuture
                parent.began()
                parent.changed(translation)
            case .changed:
                parent.changed(translation)
            case .ended:
                TabSwipeGuard.swallowUntil = Date().addingTimeInterval(TabSwipeGuard.afterDelay)
                parent.ended(translation, pan.velocity(in: window).x, isTrackpad)
            case .cancelled, .failed:
                TabSwipeGuard.swallowUntil = Date().addingTimeInterval(TabSwipeGuard.afterDelay)
                parent.cancelled()
            default:
                break
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let window, parent.isEnabled() else { return false }
            let translation = pan.translation(in: window)
            // Mostly sideways only (a scroll is not a tab swipe), and never from the very edge (the back gesture's).
            guard abs(translation.x) > abs(translation.y) * 1.5 else { return false }
            // A finger has moved from where it came down; a trackpad's scroll (no touches) leaves the pointer where it is.
            let location = pan.location(in: window)
            let start = pan.numberOfTouches == 0 ? location : CGPoint(x: location.x - translation.x, y: location.y - translation.y)
            guard parent.coversPages || (rightToLeft ? window.bounds.width - start.x : start.x) > 24 else { return false }
            // Only what begins on the pages, and only while nothing is presented over them.
            guard window.rootViewController?.presentedViewController == nil else { return false }
            if let anchor {
                var area = anchor.convert(anchor.bounds, to: nil)
                area.size.height -= parent.reservedBottom
                if !rightToLeft { area.origin.x += parent.reservedLeading }
                area.size.width -= parent.reservedLeading
                guard area.contains(start) else { return false }
            }
            return parent.coversPages || !Self.contentTakesDrag(in: window, at: start, movingRight: translation.x > 0)
        }

        /// Whether something at `point` keeps a sideways drag: a marked area, or a horizontal scroll view that can still scroll
        /// the way the finger is going (`movingRight`: the content follows the finger to the right, towards its left end).
        private static func contentTakesDrag(in root: UIView, at point: CGPoint, movingRight: Bool) -> Bool {
            var found = false
            func visit(_ view: UIView) {
                guard !found, !view.isHidden, view.alpha > 0.01 else { return }
                let frame = view.convert(view.bounds, to: nil)
                if view is TabSwipeBlockerView, frame.contains(point) {
                    found = true
                    return
                }
                if let scroll = view as? UIScrollView, scroll.isScrollEnabled, frame.contains(point) {
                    let minX = -scroll.adjustedContentInset.left
                    let maxX = scroll.contentSize.width + scroll.adjustedContentInset.right - scroll.bounds.width
                    if maxX > minX + 1 {
                        let canScroll = movingRight ? scroll.contentOffset.x > minX + 1 : scroll.contentOffset.x < maxX - 1
                        if canScroll {
                            found = true
                            return
                        }
                    }
                }
                for sub in view.subviews { visit(sub) }
            }
            visit(root)
            return found
        }
    }
}

/// How far the pages are dragged by a tab swipe. A reference, changed on every touch sample: nothing but `TabDragOffset` observes it,
/// so a touch re-renders one offset and not the tabs' pages (see `MainTabs.drag`).
@MainActor
final class TabDragState: ObservableObject {
    @Published private(set) var offset: CGFloat = 0

    func set(_ value: CGFloat) {
        if offset != value { offset = value }
    }
}

/// How far something is from rest while a finger drags it (a calendar's pages, a message): the same idea as
/// `TabDragState` for any drag. A reference changed on every touch sample, which only a small modifier observes (`FollowingShift`,
/// `SwipeReveal`), so a touch re-runs one `.offset` and not the (large) view being moved -- keeping the distance in `@State`
/// of that view rebuilt all of it per sample, which is what made drags choppy while the release animation, run by the render
/// server, was smooth. Hold it in plain `@State` (not `@StateObject`/`@ObservedObject`) so the holder never subscribes.
@MainActor
final class FollowingOffset: ObservableObject {
    @Published var value: CGFloat = 0
}

/// Moves what it wraps sideways by the offset less `rest` (where the strip rests: the page it shows is that far in).
struct FollowingShift: ViewModifier {
    @ObservedObject var offset: FollowingOffset
    var rest: CGFloat = 0

    func body(content: Content) -> some View {
        content.offset(x: offset.value - rest)
    }
}

/// Moves what it wraps by `drag.offset`. The wrapped content is handed in unchanged, so a touch re-runs only this modifier's body (a
/// single `.offset`), never the pages' -- and when the offset is set inside `withAnimation` (the settle on release) it animates.
struct TabDragOffset: ViewModifier {
    @ObservedObject var drag: TabDragState

    func body(content: Content) -> some View {
        content.offset(x: drag.offset)
    }
}

/// When the pages are being (or have just been) dragged between tabs, a lift of the finger must not also be a tap on what the
/// pages happened to be under: the page moves with the finger, so to the card under it the touch never moved. Actions a drag
/// could trigger by accident check `swallowsTap`.
@MainActor
enum TabSwipeGuard {
    /// Taps are ignored until this moment: forever while a swipe is in progress, a moment past its end.
    static var swallowUntil: Date = .distantPast
    static let afterDelay: TimeInterval = 0.4
    static var swallowsTap: Bool { Date() < swallowUntil }
}

/// What `blocksTabSwipe()` leaves in the view tree: an invisible view over the area, found by `TabSwipeRecognizer`.
final class TabSwipeBlockerView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

private struct TabSwipeBlocker: UIViewRepresentable {
    func makeUIView(context: Context) -> TabSwipeBlockerView { TabSwipeBlockerView() }
    func updateUIView(_ view: TabSwipeBlockerView, context: Context) {}
}

extension View {
    /// For content that drags sideways itself (the calendar's pages, a segmented control): a swipe that starts on it is not a
    /// tab swipe. (Plain horizontal scroll views need nothing: they are recognised as they are.)
    func blocksTabSwipe() -> some View {
        background(TabSwipeBlocker())
    }
}
