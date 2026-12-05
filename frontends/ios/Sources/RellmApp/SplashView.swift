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
                logoImage
                    .resizable()
                    .scaledToFit()
                    .frame(width: 128, height: 128)
                    .padding(28)
                    .glassCard(cornerRadius: 44)
                    .accessibilityHidden(true)
                Text(name)
                    .font(.title.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(palette.onPrimary.color)
                ProgressView()
                    .tint(palette.onPrimary.color)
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
