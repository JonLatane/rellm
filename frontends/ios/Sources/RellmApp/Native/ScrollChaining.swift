import SwiftUI
#if canImport(UIKit)
import UIKit

/// Lets a vertical scroll view that sits inside a page's own scroll view hand a drag over at its ends: scrolling the calendar's
/// hours to midnight (or back to the start) and carrying on then scrolls the page, as the web does, instead of bouncing on the
/// spot. (UIKit gives a drag to the innermost scroll view for good; this watches the drag alongside it and, once the inner one has
/// nowhere left to go in that direction, moves the outer one by the rest -- and lets it coast on when the finger lifts.)
///
/// Put it in the inner scroll view's content (`.background(ScrollChaining())`).
struct ScrollChaining: UIViewRepresentable {
    func makeUIView(context: Context) -> ProbeView { ProbeView() }
    func updateUIView(_ view: ProbeView, context: Context) { view.installIfNeeded() }

    final class ProbeView: UIView {
        private var coordinator: Chain?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                coordinator?.remove()
                coordinator = nil
            } else {
                // (The scroll view is wrapped around the content a moment after it is in the window.)
                DispatchQueue.main.async { [weak self] in self?.installIfNeeded() }
            }
        }

        func installIfNeeded() {
            guard coordinator == nil, window != nil, let inner = enclosing(self) else { return }
            coordinator = Chain(inner: inner)
        }

        private func enclosing(_ view: UIView) -> UIScrollView? {
            var current = view.superview
            while let candidate = current {
                if let scroll = candidate as? UIScrollView { return scroll }
                current = candidate.superview
            }
            return nil
        }
    }

    /// The pan recognizer added to the inner scroll view, and what it does with the drag.
    @MainActor
    final class Chain: NSObject, UIGestureRecognizerDelegate {
        private weak var inner: UIScrollView?
        private let recognizer = UIPanGestureRecognizer()
        private var lastY: CGFloat = 0
        private var moved = false

        init(inner: UIScrollView) {
            self.inner = inner
            super.init()
            recognizer.addTarget(self, action: #selector(pan(_:)))
            recognizer.delegate = self
            recognizer.cancelsTouchesInView = false
            inner.addGestureRecognizer(recognizer)
        }

        func remove() { inner?.removeGestureRecognizer(recognizer) }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        /// Only a clearly vertical drag (sideways ones are the calendar's days).
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.y) > abs(velocity.x)
        }

        /// The next scroll view out, if there is one.
        private func outer() -> UIScrollView? {
            var current = inner?.superview
            while let candidate = current {
                if let scroll = candidate as? UIScrollView, scroll.isScrollEnabled { return scroll }
                current = candidate.superview
            }
            return nil
        }

        @objc private func pan(_ gesture: UIPanGestureRecognizer) {
            guard let inner, let outer = outer() else { return }
            let y = gesture.translation(in: inner).y
            switch gesture.state {
            case .began:
                lastY = y
                moved = false
            case .changed:
                let delta = y - lastY
                lastY = y
                // Dragging up (negative) scrolls the content down: at the bottom, that goes to the page; the same at the top.
                let atBottom = inner.contentOffset.y >= inner.contentSize.height - inner.bounds.height + inner.adjustedContentInset.bottom - 0.5
                let atTop = inner.contentOffset.y <= -inner.adjustedContentInset.top + 0.5
                guard (delta < 0 && atBottom) || (delta > 0 && atTop) else {
                    // The finger turned back and the grid scrolls again: letting go now is the grid's, not a hand-off.
                    moved = false
                    return
                }
                scroll(outer, by: -delta)
                moved = true
            case .ended, .cancelled:
                guard moved, gesture.state == .ended else { return }
                // Coasts on with what the finger had left, easing out, as a scroll view does.
                let velocity = -gesture.velocity(in: inner).y
                coast(outer, velocity: velocity)
            default:
                break
            }
        }

        private func limits(_ scroll: UIScrollView) -> ClosedRange<CGFloat> {
            let low = -scroll.adjustedContentInset.top
            let high = max(low, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            return low...high
        }

        private func scroll(_ scroll: UIScrollView, by delta: CGFloat) {
            let range = limits(scroll)
            var offset = scroll.contentOffset
            offset.y = min(max(offset.y + delta, range.lowerBound), range.upperBound)
            scroll.setContentOffset(offset, animated: false)
        }

        private func coast(_ scroll: UIScrollView, velocity: CGFloat) {
            guard abs(velocity) > 80 else { return }
            let range = limits(scroll)
            var target = scroll.contentOffset
            target.y = min(max(target.y + velocity * 0.35, range.lowerBound), range.upperBound)
            UIView.animate(withDuration: 0.45, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                scroll.contentOffset = target
            }
        }
    }
}
#else
/// (No UIKit: nothing to chain.)
struct ScrollChaining: View { var body: some View { EmptyView() } }
#endif
