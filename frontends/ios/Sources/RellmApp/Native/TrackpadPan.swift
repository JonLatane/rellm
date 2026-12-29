import SwiftUI
import UIKit

/// A sideways two-finger scroll on a trackpad (or a Magic Mouse) over the view this is the background of: what a SwiftUI `DragGesture`,
/// which only hears touches and click-drags, never gets. A pan recognizer on the window that takes scroll events and no touches.
struct TrackpadPan: UIViewRepresentable {
    var changed: (CGSize) -> Void
    /// The translation and the horizontal velocity as the fingers lifted.
    var ended: (CGSize, CGFloat) -> Void
    var cancelled: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) { context.coordinator.parent = self }

    static func dismantleUIView(_ view: AnchorView, coordinator: Coordinator) { coordinator.detach() }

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
        var parent: TrackpadPan
        weak var anchor: UIView?
        private let pan = UIPanGestureRecognizer()
        private weak var window: UIWindow?

        init(_ parent: TrackpadPan) {
            self.parent = parent
            super.init()
            pan.addTarget(self, action: #selector(handle(_:)))
            pan.delegate = self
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
            let point = pan.translation(in: window)
            let translation = CGSize(width: point.x, height: point.y)
            switch pan.state {
            case .began, .changed: parent.changed(translation)
            case .ended: parent.ended(translation, pan.velocity(in: window).x)
            case .cancelled, .failed: parent.cancelled()
            default: break
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { false }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let window, let anchor else { return false }
            let translation = pan.translation(in: window)
            guard abs(translation.x) > abs(translation.y) * 1.5 else { return false }
            let point = pan.location(in: window)
            guard anchor.convert(anchor.bounds, to: nil).contains(point) else { return false }
            // What the pointer is on must be in the page the view is in: not the bar the page scrolls under, nor a panel, an event's
            // preview or a sheet over it.
            guard let hit = window.hitTest(point, with: nil) else { return false }
            var page = anchor.superview
            while let view = page, !(view is UIScrollView) { page = view.superview }
            return page.map { hit.isDescendant(of: $0) } ?? false
        }
    }
}
