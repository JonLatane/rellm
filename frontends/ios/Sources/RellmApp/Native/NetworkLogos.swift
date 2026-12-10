import SwiftUI

/// The logo of each Mastodon instance the app shows (its `thumbnail` from `GET /api/v1/instance`, as the web app's chips do),
/// kept in memory for the run. Bluesky's is the bundled butterfly (`BlueskyButterfly`): AT Protocol gives a server no way to
/// describe itself.
@MainActor
final class NetworkLogoStore: ObservableObject {
    @Published private(set) var mastodon: [String: URL] = [:]
    private var asked: Set<String> = []
    private let api = MastodonAPI()

    func mastodonLogo(for host: String) -> URL? { mastodon[host] }

    /// Asks instances not asked yet (once each per run: a logo hardly changes).
    func refreshMastodon(_ hosts: [String]) async {
        for host in hosts where asked.insert(host).inserted {
            let api = self.api
            Task {
                if let info = try? await api.instanceInfo(instance: host), let url = info.logoURL {
                    self.mastodon[host] = url
                } else {
                    // (A failed ask is tried again next time the instance is on screen.)
                    self.asked.remove(host)
                }
            }
        }
    }
}

/// Bluesky's butterfly, drawn as a vector (the path the web app embeds as an SVG) so it is sharp at any size and needs no file.
struct BlueskyButterfly: Shape {
    private static let commands = SVGPath.parse(NetworkMark.butterflyPath) ?? []

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / NetworkMark.butterflySize
        let originX = rect.midX - NetworkMark.butterflySize * scale / 2
        let originY = rect.midY - NetworkMark.butterflySize * scale / 2
        func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: originX + x * scale, y: originY + y * scale) }
        var path = Path()
        for command in Self.commands {
            switch command {
            case .move(let x, let y): path.move(to: point(x, y))
            case .line(let x, let y): path.addLine(to: point(x, y))
            case .curve(let x1, let y1, let x2, let y2, let x, let y):
                path.addCurve(to: point(x, y), control1: point(x1, y1), control2: point(x2, y2))
            case .close: path.closeSubpath()
            }
        }
        return path
    }
}
