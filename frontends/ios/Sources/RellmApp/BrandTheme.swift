import SwiftUI
import UIKit

extension RGBColor {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: 1) }
    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
}

/// Liquid Glass where the OS has it (iOS 26+), a system material elsewhere. The `#if` keeps the project buildable
/// with an older Xcode too: only Xcode 26's SDK (Swift 6.2) has the glass APIs.
extension View {
    /// A glass (or frosted) rounded card behind `self`.
    @ViewBuilder
    func glassCard(cornerRadius: CGFloat) -> some View {
        #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                self.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
            } else {
                self.background(.ultraThinMaterial, in: .rect(cornerRadius: cornerRadius))
            }
        #else
            self.background(.ultraThinMaterial, in: .rect(cornerRadius: cornerRadius))
        #endif
    }

    /// A prominent button in the glass style on iOS 26+, the standard prominent style before it.
    @ViewBuilder
    func glassProminentButton() -> some View {
        #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.borderedProminent)
            }
        #else
            self.buttonStyle(.borderedProminent)
        #endif
    }
}
