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
            let image = UIImage(data: data), image.size.height > 0, image.size.width > 0,
            // Custom emoji are small. A huge or absurdly shaped image would cost memory and break the line it sits in.
            image.size.width <= 1024, image.size.height <= 1024, image.size.width / image.size.height <= 6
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

private struct MediaAuthorizerKey: EnvironmentKey { static let defaultValue = MediaAuthorizer() }

extension EnvironmentValues {
    /// Adds the signed-in account's token to the server's own media URLs as they are drawn.
    var mediaAuthorizer: MediaAuthorizer {
        get { self[MediaAuthorizerKey.self] }
        set { self[MediaAuthorizerKey.self] = newValue }
    }
}

private struct MediaScopeKey: EnvironmentKey { static let defaultValue = "" }

extension EnvironmentValues {
    /// Where in the app the views below are (the tab or panel, a section of a page, the card a post is quoted in): with the post
    /// and attachment, it names an inline video player, so the same post shown in two places is two players.
    var mediaScope: String {
        get { self[MediaScopeKey.self] }
        set { self[MediaScopeKey.self] = newValue }
    }
}

extension View {
    /// Adds `part` to the `mediaScope` of everything below.
    func mediaScope(_ part: String) -> some View {
        transformEnvironment(\.mediaScope) { $0 += "/" + part }
    }
}

/// Puts the session's current media tokens into the environment for everything below (so `MediaImage` can use them).
struct MediaAuthorization<Content: View>: View {
    @ObservedObject var session: NativeSession
    @ViewBuilder var content: () -> Content
    var body: some View { content().environment(\.mediaAuthorizer, session.mediaAuthorizer) }
}

/// `AsyncImage` for a model's (token-less) media URL: the token private media needs is added here, at draw time.
struct MediaImage<Content: View>: View {
    let url: URL
    @ViewBuilder var content: (AsyncImagePhase) -> Content
    @Environment(\.mediaAuthorizer) private var authorizer

    var body: some View { AsyncImage(url: authorizer.authorize(url), content: content) }
}

extension Image {
    /// The picture cropped to fill exactly the space it is offered. Use this, never a bare `scaledToFill()`: that reports its
    /// overflowing size to layout, and `clipShape`/`clipped` hide only the drawing, so a wide banner made its card wider than
    /// its slot and it overlapped its neighbors. The picture takes no hits; the frame does, so a button around it stays tappable.
    func filling() -> some View {
        Color.clear
            .overlay { resizable().scaledToFill().allowsHitTesting(false) }
            .clipped()
            .contentShape(Rectangle())
    }
}

/// An avatar: the image in a circle, or the first letter of the name until (or if) it loads.
struct AvatarView: View {
    let url: URL?
    let name: String
    var size: CGFloat = 40

    var body: some View {
        Group {
            if let url {
                MediaImage(url: url) { phase in
                    switch phase {
                    case .success(let image): image.filling()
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

    /// The web app's placeholder (`.placeholder` avatars): a translucent gray disc with the name's first letter in bold, in the
    /// surrounding foreground (the page's text color, or the bar's contrasting one on a server-colored bar) -- the same for every user and account, whatever the server's colors.
    private var placeholder: some View {
        ZStack {
            Color(white: 0.5).opacity(0.35)
            Text(AvatarInitial.letter(for: name))
                .font(.system(size: size * 0.5, weight: .bold))
                .minimumScaleFactor(0.5)
        }
    }
}
