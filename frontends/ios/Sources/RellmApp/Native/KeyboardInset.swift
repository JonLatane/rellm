import SwiftUI
import UIKit

/// How much of the bottom of the screen the on-screen keyboard covers. The app's pages run to the bottom edge of the
/// screen (under the floating bar), so SwiftUI doesn't move them for the keyboard: a page with a text box has to.
@MainActor
final class KeyboardObserver: ObservableObject {
    @Published private(set) var height: CGFloat = 0
    private var tokens: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] note in
            let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
            MainActor.assumeIsolated { self?.update(frame) }
        })
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.height = 0 }
        })
    }

    deinit { tokens.forEach(NotificationCenter.default.removeObserver) }

    private func update(_ frame: CGRect) {
        let screen = UIScreen.main.bounds
        // Only a keyboard docked to the bottom covers the page; a floating or split one (iPad) doesn't.
        height = frame.maxY >= screen.maxY - 1 ? max(0, screen.maxY - frame.minY) : 0
    }
}

private struct ClearsKeyboardKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// Whether a bottom-pinned box makes room for the keyboard itself. A popover over the app has been made shorter for it
    /// already, so the box inside it must not.
    var clearsKeyboard: Bool {
        get { self[ClearsKeyboardKey.self] }
        set { self[ClearsKeyboardKey.self] = newValue }
    }
}

private struct ClearingBarAndKeyboard: ViewModifier {
    @Environment(\.barInset) private var barInset
    @Environment(\.clearsKeyboard) private var clearsKeyboard
    @StateObject private var keyboard = KeyboardObserver()

    func body(content: Content) -> some View {
        content
            .padding(.bottom, clearsKeyboard && keyboard.height > 0 ? keyboard.height : barInset)
            .animation(.smooth(duration: 0.25), value: keyboard.height)
    }
}

extension View {
    /// Keeps a bottom-pinned view (a reply box) above the floating bar and the mini player -- or, while the keyboard is
    /// up, above the keyboard (which covers the bar).
    func clearingBarAndKeyboard() -> some View { modifier(ClearingBarAndKeyboard()) }
}
