import SwiftUI

/// How one source -- a Rellm server, a Mastodon instance, Bluesky -- is drawn wherever its content appears: its name, logo
/// and colors. The web app themes a post, event or user card by the *item's own server* (`hostnameToCSSClass postServerHost`),
/// so Oak City's posts wear Oak City's green and yellow even when they're read from the Rellm app. Mastodon and Bluesky have no
/// Rellm theme, so (as on the web) their items wear the app's own.
struct SourceStyle: Equatable {
    var source: FeedSource
    /// The colors every card of this source uses; also installed as `\.appTheme` inside the card so nested wash, accent
    /// and link colors follow.
    var theme: AppTheme
    var name: String
    /// "⇄ Mastodon" / "⇄ Bluesky" under the name for the other networks.
    var service: String?
    var logoURL: URL?
    /// Bluesky's butterfly stands in for a logo image.
    var butterfly = false
    /// Rellm servers' logos are squares; a Bluesky one is a circle (an avatar).
    var circularLogo: Bool { source.kind == .bluesky }

    /// `border-color-primary-anchor-50`: the card's outline.
    var border: Color { Color(hex: theme.theme.primaryAnchorColor).opacity(ServerTheme.cardBorderAlpha) }
    /// `hover-border-color-primary-anchor`: the outline when pressed.
    var borderStrong: Color { Color(hex: theme.theme.primaryAnchorColor) }
    /// `background-color-primary-5`: the card's faint tint.
    var wash: Color { Color(hex: theme.theme.primaryColor).opacity(ServerTheme.cardWashAlpha) }
    /// `text-color-primary-anchor` / `post-star.starred`.
    var anchor: Color { Color(hex: theme.theme.primaryAnchorColor) }
    /// `text-color-nav-anchor`: the navigation color in the shade that reads on the page.
    var navAnchor: Color { theme.navAnchor }
    /// The navigation color as a fill, and what is written on it.
    var nav: Color { Color(hex: theme.theme.navColor) }
    var onNav: Color { Color(hex: theme.theme.navTextColor) }
    var primary: Color { theme.bar }
    var onPrimary: Color { theme.onBar }

    @MainActor
    static func resolve(
        _ source: FeedSource, mainHost: String, mainBranding: ServerBranding, brandings: ServerBrandingStore,
        logos: NetworkLogoStore? = nil, dark: Bool
    ) -> SourceStyle {
        switch source.kind {
        case .rellm:
            let branding = source.host == mainHost ? mainBranding : (brandings.branding(for: source.host) ?? .fallback)
            let logo = ServerEndpoint(source.host).flatMap { endpoint in
                branding.squareLogoMediaId(dark: dark).flatMap { endpoint.mediaURL(id: $0, size: "small") }
            }
            return SourceStyle(
                source: source, theme: AppTheme(branding: branding, dark: dark),
                name: branding.shortDisplayName(fallback: source.host), service: nil, logoURL: logo)
        case .mastodon:
            return SourceStyle(
                source: source, theme: AppTheme(branding: mainBranding, dark: dark), name: source.host, service: "⇄ Mastodon",
                logoURL: logos?.mastodonLogo(for: source.host))
        case .bluesky:
            var style = SourceStyle(
                source: source, theme: AppTheme(branding: mainBranding, dark: dark), name: "Bluesky", service: "⇄ Bluesky", logoURL: nil)
            style.butterfly = true
            return style
        }
    }
}

/// Hands `content` the style of a source, re-resolved when the servers' branding arrives or the appearance changes.
struct SourceStyled<Content: View>: View {
    let source: FeedSource
    @ViewBuilder var content: (SourceStyle) -> Content
    @EnvironmentObject private var session: NativeSession

    var body: some View {
        Inner(source: source, brandings: session.serverBrandings, logos: session.networkLogos, content: content)
    }

    private struct Inner: View {
        let source: FeedSource
        @ObservedObject var brandings: ServerBrandingStore
        @ObservedObject var logos: NetworkLogoStore
        let content: (SourceStyle) -> Content
        @EnvironmentObject private var session: NativeSession
        @EnvironmentObject private var app: AppModel
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            content(SourceStyle.resolve(source, mainHost: session.mainHost, mainBranding: app.branding, brandings: brandings, logos: logos, dark: scheme == .dark))
                // A server whose content is on screen is asked for its branding (the store keeps what it has, dedupes the
                // requests of every card from one server, and doesn't re-ask within 15 minutes) -- unless it is a server that is only
                // *named* (a profile's link) and isn't a public address or one the reader approved (`NativeSession.mayContact`).
                .task(id: source) {
                    if source.kind == .rellm, source.host != session.mainHost, session.mayContact(host: source.host) { await brandings.refresh([source.host]) }
                    if source.kind == .mastodon { await logos.refreshMastodon([source.host]) }
                }
        }
    }
}

/// A card drawn as the web app's `border-color-primary-anchor-50` + `background-color-primary-5` card of its source's server:
/// the fill under it, a faint tint of the server's primary and its outline, with the server's theme for everything inside.
struct SourceCardBackground: ViewModifier {
    let style: SourceStyle
    var base: Color = Color(.secondarySystemBackground)
    var radius: CGFloat = 16
    var lineWidth: CGFloat = 1.5

    func body(content: Content) -> some View {
        content
            // `.background` layers go behind what was already applied: the wash first, so it sits in front of the opaque base.
            .background(style.wash, in: RoundedRectangle(cornerRadius: radius))
            .background(base, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(style.border, lineWidth: lineWidth))
            .environment(\.appTheme, style.theme)
            // The system's own links, buttons and switches follow the item's server too, not the server being viewed.
            .tint(style.theme.anchor)
    }
}

extension View {
    func sourceCard(_ style: SourceStyle, base: Color = Color(.secondarySystemBackground), radius: CGFloat = 16) -> some View {
        modifier(SourceCardBackground(style: style, base: base, radius: radius))
    }
}

/// A server's logo and name -- `RellmServers.rellmServerNameAndLogo` -- or, for the other networks, the instance with its
/// "⇄ Mastodon"/"⇄ Bluesky" line and the name's initial standing in for a logo.
struct SourceLabel: View {
    let style: SourceStyle
    var logoSize: CGFloat = 20
    /// Off for a bare logo (the badge on a card); the name is then its accessibility label.
    var showsName = true

    var body: some View {
        HStack(spacing: 6) {
            logo
            if showsName {
                VStack(alignment: .leading, spacing: 0) {
                    Text(style.name).lineLimit(1)
                    if let service = style.service {
                        Text(service).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(style.service.map { "\(style.name), \($0)" } ?? style.name)
    }

    @ViewBuilder private var logo: some View {
        if style.butterfly {
            BlueskyButterfly()
                .fill(Color(red: 0.07, green: 0.52, blue: 1.0))
                .padding(logoSize * 0.06)
                .frame(width: logoSize, height: logoSize)
                .accessibilityHidden(true)
        } else if let url = style.logoURL {
            MediaImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFit()
                } else {
                    initial
                }
            }
            .frame(width: logoSize, height: logoSize)
            .clipShape(RoundedRectangle(cornerRadius: style.circularLogo ? logoSize / 2 : logoSize * 0.2))
            .accessibilityHidden(true)
        } else {
            initial
        }
    }

    private var initial: some View {
        Text(AvatarInitial.letter(for: style.name))
            .font(.system(size: logoSize * 0.55, weight: .bold))
            .foregroundStyle(style.onPrimary)
            .frame(width: logoSize, height: logoSize)
            .background(style.primary, in: RoundedRectangle(cornerRadius: style.circularLogo ? logoSize / 2 : logoSize * 0.2))
            .accessibilityHidden(true)
    }
}

// MARK: - A whole page wears its content's server

/// A page about one source's content -- a profile, a post, an event -- wears that source's theme for everything *in* it: the
/// links, buttons, switches and accents (`\.appTheme` for the app's own colored views, `.tint` for the system's `Link`,
/// `Button` and `Toggle`). The web app does it with the page's hostname class, so a Bull City Social profile read from the
/// Oak City app has Bull City's blue links, not Oak City's green. The page's own top bar is outside the modifier (it is the
/// app's server's, as the web app's nav is).
private struct SourceThemedPage: ViewModifier {
    let source: FeedSource

    func body(content: Content) -> some View {
        SourceStyled(source: source) { style in
            content
                .environment(\.appTheme, style.theme)
                .tint(style.theme.anchor)
        }
    }
}

extension View {
    /// Themes this page's content by `source`'s server (see `SourceThemedPage`).
    func sourceThemed(_ source: FeedSource) -> some View { modifier(SourceThemedPage(source: source)) }
    /// ... for a Rellm server's content.
    func sourceThemed(host: String) -> some View { sourceThemed(FeedSource(kind: .rellm, host: host)) }
}

extension ProfileRef {
    /// The source a profile is of (`mainHost` for a Rellm profile that names no server).
    func source(mainHost: String) -> FeedSource {
        switch self {
        case .rellm(_, let host): return FeedSource(kind: .rellm, host: host ?? mainHost)
        case .rellmUser(_, let host, _): return FeedSource(kind: .rellm, host: host)
        case .mastodon(_, let instance): return FeedSource(kind: .mastodon, host: instance)
        case .bluesky: return .bluesky
        }
    }
}
