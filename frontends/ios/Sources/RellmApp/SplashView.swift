import SwiftUI

/// The launch screen as the *server* brands it: its primary color, its logo, its name. iOS's own static launch
/// screen (the white-label's bundled logo on a neutral background) hands over to this the moment the app is up, so
/// the server's identity -- cached from the last launch, or fetched on the first -- is what you actually see.
struct SplashView: View {
    let palette: BrandPalette
    let logo: UIImage?
    let name: String

    @State private var appeared = false

    var body: some View {
        ZStack {
            palette.primary.color.ignoresSafeArea()
            VStack(spacing: 24) {
                // The logo fills its whole area (an app-icon-style logo already is a rounded square; iOS's corner radius
                // keeps a full-bleed one from showing sharp corners) -- no card or outline around it.
                logoImage
                    .resizable()
                    .scaledToFit()
                    .frame(width: 168, height: 168)
                    .clipShape(.rect(cornerRadius: 168 * 0.2237, style: .continuous))
                    .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
                    .accessibilityHidden(true)
                Text(name)
                    .font(.title.weight(.medium))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(palette.onPrimary.color)
                SplashSpinner(color: palette.onPrimary.color)
            }
            .padding(32)
            .scaleEffect(appeared ? 1 : 0.92)
            .opacity(appeared ? 1 : 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Loading \(name)"))
        .onAppear { withAnimation(.easeOut(duration: 0.5)) { appeared = true } }
    }

    /// The server's logo, or this build's bundled brand logo until the server's is available.
    private var logoImage: Image {
        if let logo { return Image(uiImage: logo) }
        return Image("BrandLogo")
    }
}

/// A spinner drawn in `color` itself: the system `ProgressView` keeps its own gray, which is dim on a colored background.
private struct SplashSpinner: View {
    let color: Color
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .trim(from: 0.08, to: 0.8)
            .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            .frame(width: 26, height: 26)
            // With Reduce Motion on, the ring just sits there (still reading as "loading" next to the splash).
            .rotationEffect(.degrees(turning && !reduceMotion ? 360 : 0))
            .animation(reduceMotion ? nil : .linear(duration: 0.9).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
            .accessibilityHidden(true)
    }
}
