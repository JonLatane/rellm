import SwiftUI
import UIKit

/// Custom emoji (Mastodon) drawn inline in text. `Text` can only embed images it already has, so they are fetched
/// once, scaled to the text's height and kept; the views that use them redraw when one arrives.
@MainActor
final class EmojiStore: ObservableObject {
    static let shared = EmojiStore()

    /// Bumped whenever an image lands, so views that read `image(for:)` redraw.
    @Published private(set) var revision = 0
    private var images: [URL: UIImage] = [:]
    private var inFlight: Set<URL> = []
    private var failed: Set<URL> = []

    /// The emoji scaled to the body text's line height, or nil while it loads (and for good if it can't be had).
    func image(for url: URL) -> UIImage? {
        if let image = images[url] { return image }
        guard !failed.contains(url), inFlight.insert(url).inserted else { return nil }
        Task { await load(url) }
        return nil
    }

    private func load(_ url: URL) async {
        defer { inFlight.remove(url) }
        guard url.scheme == "https",
            let (data, response) = try? await URLSession.shared.data(from: url),
            (response as? HTTPURLResponse)?.statusCode == 200, data.count < 1_000_000,
            let image = UIImage(data: data), image.size.height > 0
        else {
            failed.insert(url)
            return
        }
        let height = UIFontMetrics(forTextStyle: .body).scaledValue(for: 20)
        let size = CGSize(width: height * image.size.width / image.size.height, height: height)
        images[url] = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        revision += 1
    }
}

/// An avatar: the image in a circle, or the first letter of the name until (or if) it loads.
struct AvatarView: View {
    let url: URL?
    let name: String
    var size: CGFloat = 40
    @Environment(\.appTheme) private var theme

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFill()
                    default: placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            theme.wash
            Text(String(name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "?"))
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(theme.accent)
        }
    }
}
