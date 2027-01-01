import SwiftUI

/// One avatar on the Accounts button.
struct MenuAvatar: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL?
    /// The server's primary color, for an account on a server other than the app's own (as the web app's
    /// `border-color-primary`); the common case, only the app's own server, has no border at all.
    let border: Color?
}

/// The Accounts button's icon, as the web app's: "Login" (a plain person) with nobody signed in, otherwise a small avatar --
/// or its first-letter placeholder -- for every account that is signed in and switched on, Rellm, Mastodon and Bluesky alike,
/// overlapping in the panel's order; with exactly one, that one larger. Avatars slide in and out as accounts are switched on and
/// off, signed in and out, or reordered in the panel.
struct AccountsMenuIcon: View {
    /// Whether any account exists at all (even a switched-off one): the plain icon is then the filled one.
    let signedIn: Bool
    /// The plain icon's size, and the avatars' (several at once, and a lone one).
    var symbolSize: CGFloat = 22
    var avatarSize: CGFloat = 24
    var singleSize: CGFloat = 32
    /// How many avatars fit side by side; the rest are counted ("+2").
    var maxShown = 4
    /// How much of an avatar the next one covers.
    private static let overlap: CGFloat = 0.35
    @EnvironmentObject private var session: NativeSession

    /// How wide the avatars of `count` accounts are, the "+2" included (several at once; a lone one is `singleSize`).
    static func rowWidth(count: Int, avatarSize: CGFloat, maxShown: Int) -> CGFloat {
        let circles = CGFloat(min(count, maxShown) + (count > maxShown ? 1 : 0))
        return circles * avatarSize - max(circles - 1, 0) * avatarSize * overlap
    }

    var body: some View {
        Content(
            session: session, brandings: session.serverBrandings, signedIn: signedIn, symbolSize: symbolSize,
            avatarSize: avatarSize, singleSize: singleSize, maxShown: maxShown)
    }

    private struct Content: View {
        @ObservedObject var session: NativeSession
        @ObservedObject var brandings: ServerBrandingStore
        let signedIn: Bool
        let symbolSize: CGFloat
        let avatarSize: CGFloat
        let singleSize: CGFloat
        let maxShown: Int
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            let entries = avatars
            Group {
                if entries.isEmpty {
                    Image(systemName: signedIn ? "person.crop.circle.fill" : "person.crop.circle")
                        .font(.system(size: symbolSize))
                        .frame(height: singleSize)
                        .transition(.opacity)
                } else {
                    row(entries)
                }
            }
            .animation(Motion.smooth, value: entries.map(\.id))
            .animation(Motion.smooth, value: entries.isEmpty)
            // The button wears other servers' colors even while the Accounts panel is closed, so it asks for them itself
            // (the store keeps what it has and doesn't re-ask within 15 minutes).
            .task(id: remoteHosts.sorted()) { await brandings.refresh(remoteHosts) }
        }

        private func row(_ entries: [MenuAvatar]) -> some View {
            let single = entries.count == 1
            let size = single ? singleSize : avatarSize
            let shown = Array(entries.prefix(maxShown))
            let extra = entries.count - shown.count
            return HStack(spacing: -size * AccountsMenuIcon.overlap) {
                ForEach(shown) { entry in
                    AvatarView(url: entry.url, name: entry.name, size: size)
                        .overlay(Circle().strokeBorder(entry.border ?? .clear, lineWidth: 2))
                        .transition(.reorderItem)
                }
                if extra > 0 {
                    Text("+\(extra)")
                        .font(.system(size: size * 0.42, weight: .bold))
                        .frame(width: size, height: size)
                        .background(Color(white: 0.5).opacity(0.35), in: Circle())
                        .transition(.reorderItem)
                }
            }
            .frame(height: singleSize)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Accounts")
            .accessibilityValue(entries.map(\.name).joined(separator: ", "))
        }

        /// The servers (other than the app's own) of the accounts shown.
        private var remoteHosts: [String] {
            let book = session.book
            var hosts: [String] = []
            for row in book.menuAccounts {
                if case .rellm(let id) = row, let host = book.rellm.first(where: { $0.id == id })?.host,
                    host != session.mainHost, !hosts.contains(host)
                {
                    hosts.append(host)
                }
            }
            return hosts
        }

        private var avatars: [MenuAvatar] {
            let book = session.book
            return book.menuAccounts.compactMap { row -> MenuAvatar? in
                switch row {
                case .rellm(let id):
                    guard let account = book.rellm.first(where: { $0.id == id }) else { return nil }
                    let border: Color? =
                        account.host == session.mainHost
                        ? nil : AppTheme(branding: brandings.branding(for: account.host) ?? .fallback, dark: scheme == .dark).bar
                    return MenuAvatar(
                        id: id, name: account.shownName,
                        url: account.avatarURL, border: border)
                case .mastodon(let id):
                    guard let account = book.mastodon.first(where: { $0.id == id }) else { return nil }
                    return MenuAvatar(id: id, name: account.username, url: account.avatarURL.flatMap { URL(string: $0) }, border: nil)
                case .bluesky(let id):
                    guard let account = book.bluesky.first(where: { $0.id == id }) else { return nil }
                    return MenuAvatar(id: id, name: account.handle, url: account.avatarURL.flatMap { URL(string: $0) }, border: nil)
                }
            }
        }
    }
}
