import SwiftUI
import UIKit

/// Keeps a tab's page one width however far it is slid off the screen.
///
/// The tabs' pages sit side by side and slide with `.offset` (`MainTabs.pages`). Each page is a `NavigationStack`, which is UIKit's
/// `UINavigationController`, and UIKit works out a view's safe area from where the view is in the window: the part of a page that hangs
/// past the window's edge counts as unsafe, so a page one screen away has a horizontal safe-area inset as wide as the whole page, and one
/// being dragged in has an inset of whatever of it is still off the screen. SwiftUI lays the page's content out inside the safe area, so
/// the content was squeezed to the part showing and re-wrapped on every frame of a slide -- the last tab's text wrapping to a sliver
/// while it came in. (Ignoring the safe area in SwiftUI instead stretched every page to the window's width at rest, under the Duo's
/// strip, so this goes at the source.)
///
/// The pages are laid out inside the container, which already leaves out the window's own horizontal safe areas (a notch, the Duo's
/// strip), so a page never has a real horizontal inset: whatever UIKit reports is the overhang. This puts the opposite of it in the
/// navigation controller's `additionalSafeAreaInsets`, which keeps the horizontal insets at zero, so the content keeps the page's own
/// width at every position. Only the horizontal edges are touched; `isOn` false hands them back.
///
/// Place it as a full-bleed background of the stack's root page (`.background { PageSafeAreaPin(isOn:).ignoresSafeArea() }`): it needs
/// to span the page to be told when the insets change, and to sit inside the stack to find it.
struct PageSafeAreaPin: UIViewRepresentable {
    var isOn: Bool

    func makeUIView(context: Context) -> PinView {
        let view = PinView()
        view.isOn = isOn
        return view
    }

    func updateUIView(_ view: PinView, context: Context) {
        view.isOn = isOn
        view.apply()
    }

    final class PinView: UIView {
        var isOn = true
        private var applying = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            apply()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            apply()
        }

        /// The navigation controller this page is the root of: the nearest one up the responder chain.
        private func stack() -> UINavigationController? {
            var responder: UIResponder? = self
            while let current = responder {
                if let navigation = current as? UINavigationController { return navigation }
                responder = current.next
            }
            return nil
        }

        func apply() {
            guard !applying, window != nil, let navigation = stack() else { return }
            applying = true
            defer { applying = false }
            var extra = navigation.additionalSafeAreaInsets
            if isOn {
                // `safeAreaInsets` already includes what is added here, so taking the whole of it off again lands on zero (and stays).
                let inset = navigation.view.safeAreaInsets
                let width = max(navigation.view.bounds.width, 1)
                let left = max(-width, min(0, extra.left - inset.left))
                let right = max(-width, min(0, extra.right - inset.right))
                guard abs(left - extra.left) > 0.5 || abs(right - extra.right) > 0.5 else { return }
                extra.left = left
                extra.right = right
            } else {
                guard extra.left != 0 || extra.right != 0 else { return }
                extra.left = 0
                extra.right = 0
            }
            navigation.additionalSafeAreaInsets = extra
        }
    }
}
