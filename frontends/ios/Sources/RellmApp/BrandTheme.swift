import SwiftUI
import UIKit

extension RGBColor {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: 1) }
    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
}

/// Liquid Glass where the OS has it (iOS 26+), a system material elsewhere. The `#if` keeps the project buildable
/// with an older Xcode too: only Xcode 26 and later (Swift 6.2+) have the glass APIs.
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

    /// A glass card behind `self` that *materializes* as `isPresented` turns true and dissolves back as it turns false -- the
    /// liquid bloom of the system's own menus (iOS 26+; a material that fades before it). Change `isPresented` inside
    /// `withAnimation`. The glass is only a background: `self` fades (and scales) itself, so what is inside never hides the glass
    /// while it is forming.
    @ViewBuilder
    func liquidGlassCard(cornerRadius: CGFloat, isPresented: Bool) -> some View {
        #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                // (Glass changes of one container are drawn as one liquid piece; `.materialize` is the bloom in place.)
                GlassEffectContainer {
                    self.background {
                        if isPresented {
                            Color.clear
                                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
                                .glassEffectTransition(.materialize)
                        }
                    }
                }
            } else {
                self.background { fadingMaterial(cornerRadius: cornerRadius, isPresented: isPresented) }
            }
        #else
            self.background { fadingMaterial(cornerRadius: cornerRadius, isPresented: isPresented) }
        #endif
    }

    @ViewBuilder
    private func fadingMaterial(cornerRadius: CGFloat, isPresented: Bool) -> some View {
        if isPresented {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(.ultraThinMaterial).transition(.opacity)
        }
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

/// Liquid Glass surfaces for the app's own navigation: the same look on iOS 26+, a system material before it.
extension View {
    /// `self` on a glass (or frosted) `shape`; `interactive` glass reacts to touch.
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                let glass: Glass = interactive ? Glass.regular.interactive() : Glass.regular
                self.glassEffect(glass, in: shape)
            } else {
                self.background(.ultraThinMaterial, in: shape)
            }
        #else
            self.background(.ultraThinMaterial, in: shape)
        #endif
    }
}

extension View {
    /// `self` as a piece of Liquid Glass tinted with `tint` (iOS 26+); before that a frosted material under a strong wash of
    /// the tint, so a bar in the server's primary color looks the same family either way.
    @ViewBuilder
    func tintedGlass<S: Shape>(_ tint: Color, in shape: S) -> some View {
        #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                self.glassEffect(Glass.regular.tint(tint), in: shape)
            } else {
                self.background(.ultraThinMaterial, in: shape).background(tint.opacity(0.88), in: shape)
            }
        #else
            self.background(.ultraThinMaterial, in: shape).background(tint.opacity(0.88), in: shape)
        #endif
    }
}

/// Glass surfaces inside it are drawn as one piece of glass that blends where they come close (iOS 26+); a plain
/// container before that.
struct GlassGroup<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    init(spacing: CGFloat, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                GlassEffectContainer(spacing: spacing) { content }
            } else {
                content
            }
        #else
            content
        #endif
    }
}
