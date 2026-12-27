import SwiftUI

/// A post from any network: author, content (behind its content warning), media, link card, a quoted post, user
/// tags, and the counts.
struct PostCard: View {
    let post: FeedPost
    var depth = 0
    /// Tapping the card opens the post's page (any network's post; the post's own page turns this off).
    var opens = true
    @Environment(\.appTheme) private var theme
    @Environment(\.openRoute) private var openRoute
    @EnvironmentObject private var session: NativeSession
    @State private var revealed = false

    private var route: AppRoute? {
        guard opens && depth == 0 else { return nil }
        switch post.source.kind {
        case .rellm: return .post(host: post.source.host, id: post.sourceId)
        // Each network has its own page and way of loading its posts (`FederatedPostLoader`).
        case .mastodon, .bluesky: return .federatedPost(source: post.source, id: post.sourceId)
        }
    }

    var body: some View {
        // Each post wears the colors of the server it is *from* (as the web app's `hostnameToCSSClass postServerHost`), whichever
        // server's app it is read in; a quoted post sits inside its parent's card and keeps that theme.
        if depth == 0 {
            SourceStyled(source: post.source) { style in card(style) }
        } else {
            card(nil)
        }
    }

    private func card(_ style: SourceStyle?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let booster = post.boostedBy {
                Label {
                    Text("\(booster.name) boosted")
                } icon: {
                    Image(systemName: "arrow.2.squarepath")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            AuthorRow(author: post.author, date: post.createdAt, source: post.source)
            if let title = post.title, !title.isEmpty {
                Text(title).font(.headline)
            }
            if let warning = post.contentWarning, !warning.isEmpty {
                warningView(warning)
            } else {
                content
            }
            if !post.tags.isEmpty { TagsRow(tags: post.tags) }
            if depth == 0, !post.quoted.isEmpty {
                ForEach(post.quoted) { quoted in
                    PostCard(post: quoted, depth: depth + 1).mediaScope("quoted-in:\(post.id)")
                }
            }
            if depth == 0 { countsRow }
        }
        .padding(depth == 0 ? 14 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PostCardChrome(style: style, quotedTheme: theme))
        .modifier(OptionalUnverifiedWarning(author: depth == 0 ? post.author : nil))
        .contentShape(RoundedRectangle(cornerRadius: depth == 0 ? 16 : 12))
        .onTapGesture { if !TabSwipeGuard.swallowsTap, let route { openRoute(route) } }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open post") { if let route { openRoute(route) } }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !post.content.isEmpty { RichBlocksView(blocks: post.content) }
            if !post.media.isEmpty { MediaGrid(media: post.media, sensitive: post.sensitive, source: post.source, scope: "postCard/\(post.id)") }
            if let card = post.card { LinkCardView(card: card) }
            if depth == 0 { PostEmbedSlot(post: post) }
        }
    }

    private func warningView(_ warning: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "exclamationmark.triangle")
                RichInlineText(Linkifier.apply(to: warning, style: [.bold], emoji: post.author.emoji, detectMentions: false))
                Spacer(minLength: 0)
            }
            Button(revealed ? "Hide" : "Show content") { withAnimation { revealed.toggle() } }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.bordered)
            if revealed { content }
        }
    }

    private var countsRow: some View {
        HStack(spacing: 18) {
            counter("bubble.left", post.replyCount, "replies")
            counter("arrow.2.squarepath", post.shareCount, "boosts")
            if post.source.kind == .rellm {
                StarButton(post: post)
            } else {
                FederatedStarButton(post: post, model: session.starredModel)
            }
            Spacer()
            if let link = session.webLink(for: post) {
                BrowserLink(url: link) { Image(systemName: "safari") }
                    .accessibilityLabel("Open in browser")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func counter(_ symbol: String, _ count: Int, _ label: String) -> some View {
        Label("\(count)", systemImage: symbol)
            .labelStyle(.titleAndIcon)
            .accessibilityLabel("\(count) \(label)")
    }
}

/// The warning on a top-level post by a linked profile that doesn't link back (a quoted post has none).
private struct OptionalUnverifiedWarning: ViewModifier {
    let author: FeedAuthor?
    @ViewBuilder func body(content: Content) -> some View {
        if let author { content.unverifiedWarning(for: author) } else { content }
    }
}

/// A top-level post's source-colored card, or a quoted post's tinted, anchor-outlined box (`post-card-quote`).
private struct PostCardChrome: ViewModifier {
    let style: SourceStyle?
    let quotedTheme: AppTheme

    func body(content: Content) -> some View {
        if let style {
            content.sourceCard(style, radius: 16)
        } else {
            content
                .background(quotedTheme.wash.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12).strokeBorder(
                        Color(hex: quotedTheme.theme.primaryAnchorColor).opacity(ServerTheme.cardBorderAlpha)))
        }
    }
}

/// Stars a Rellm post: remembered on this device, counted on the server.
struct StarButton: View {
    let post: FeedPost
    @EnvironmentObject private var session: NativeSession
    @Environment(\.appTheme) private var theme
    @State private var delta = 0
    @State private var serverCount: Int?

    var body: some View {
        let starred = session.isStarred(host: post.source.host, postId: post.sourceId)
        Button {
            Task {
                let willStar = !starred
                delta += willStar ? 1 : -1
                serverCount = await session.toggleStar(host: post.source.host, postId: post.sourceId)
                if serverCount != nil { delta = 0 }
            }
        } label: {
            Label("\(serverCount ?? max(0, post.likeCount + delta))", systemImage: starred ? "star.fill" : "star")
                .foregroundStyle(starred ? Color(hex: theme.theme.primaryAnchorColor) : Color.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(starred ? "Starred, \(serverCount ?? post.likeCount + delta) stars" : "Star, \(serverCount ?? post.likeCount + delta) stars")
        .accessibilityHint("Stars or unstars this post")
    }
}

/// The heart on a Mastodon or Bluesky post. It always works: the post is kept on this device (as a Rellm post's star is), and
/// when an account of that network is connected it is also favourited / liked there (the web app's `ToggleFederatedStar`).
struct FederatedStarButton: View {
    let post: FeedPost
    @ObservedObject private var model: StarredModel
    @EnvironmentObject private var session: NativeSession
    @Environment(\.appTheme) private var theme

    init(post: FeedPost, model: StarredModel) {
        self.post = post
        _model = ObservedObject(wrappedValue: model)
    }

    var body: some View {
        let accountId = model.serverStarAccount(for: post)
        let starred = model.isFederatedStarred(post)
        let count = model.serverStarCount(post, accountId: accountId)
        let noun = post.source.kind == .bluesky ? "likes" : "favourites"
        let network = post.source.kind == .bluesky ? "Bluesky" : "Mastodon"
        Button {
            Task { await model.toggleFederatedStar(post) }
        } label: {
            Label("\(count)", systemImage: starred ? "heart.fill" : "heart")
                .foregroundStyle(starred ? Color(hex: theme.theme.primaryAnchorColor) : Color.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(starred ? "Starred, \(count) \(noun)" : "Star, \(count) \(noun)")
        .accessibilityHint(accountId == nil ? "Keeps this post in your Starred list on this device" : "Saves this to your account on \(network) and to your Starred list")
        .alert(
            "Couldn't save the star",
            isPresented: Binding(
                get: { model.serverStarError?.postId == post.id }, set: { if !$0 { model.serverStarError = nil } })
        ) {
            if model.hasFailedStar(post) { Button("Try Again") { Task { await model.retryFailedStar(post) } } }
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.serverStarError?.message ?? "")
        }
    }
}

struct AuthorRow: View {
    let author: FeedAuthor
    var date: Date? = nil
    var source: FeedSource? = nil
    @Environment(\.appTheme) private var theme

    var body: some View {
        let row = HStack(spacing: 10) {
            AvatarView(url: author.avatarURL, name: author.name, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                RichInlineText(Linkifier.apply(to: author.name, style: [.bold], emoji: author.emoji, detectMentions: false))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(author.handle).lineLimit(1)
                    if let date {
                        Text("·")
                        Text(date, style: .relative)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let source { SourceBadge(source: source) }
        }
        if let profile = author.profile, let url = profile.url {
            Link(destination: url) { row }.buttonStyle(.plain)
        } else {
            row
        }
    }
}

struct SourceBadge: View {
    let source: FeedSource
    var body: some View {
        // A Rellm server's logo (in its colors) on its posts; the network's mark for the others.
        if source.kind == .rellm {
            SourceStyled(source: source) { style in
                SourceLabel(style: style, logoSize: 20, showsName: false)
            }
        } else {
            mark
        }
    }

    private var mark: some View {
        Image(systemName: symbol)
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityLabel(source.kind == .bluesky ? "Bluesky" : source.host)
    }

    private var symbol: String {
        switch source.kind {
        case .rellm: return "r.circle"
        case .mastodon: return "m.circle"
        case .bluesky: return "cloud"
        }
    }
}

/// People tagged in a post. A pending tag (only the author and the tagged person see those) is dimmed.
struct TagsRow: View {
    let tags: [FeedTag]
    @Environment(\.appTheme) private var theme

    var body: some View {
        let visible = tags.filter { $0.status != .rejected }
        if !visible.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "tag").foregroundStyle(.secondary)
                ForEach(Array(visible.enumerated()), id: \.offset) { _, tag in
                    let chip = HStack(spacing: 4) {
                        AvatarView(url: tag.user.avatarURL, name: tag.user.name, size: 18)
                        Text(tag.user.name).lineLimit(1)
                        if tag.status == .pending { Text("(pending)").foregroundStyle(.secondary) }
                    }
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(theme.wash, in: Capsule())
                    .opacity(tag.status == .pending ? 0.7 : 1)
                    if let url = tag.user.profile?.url {
                        Link(destination: url) { chip }.buttonStyle(.plain)
                    } else {
                        chip
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Tagged: " + visible.map(\.user.name).joined(separator: ", "))
        }
    }
}

struct MediaGrid: View {
    let media: [FeedMedia]
    let sensitive: Bool
    /// Where the media is from (what a video's viewer calls its source).
    let source: FeedSource
    /// Where on the screen the grid is (the tab, a section of a page, the post it is quoted in): see `View.mediaScope`.
    @Environment(\.mediaScope) private var location
    /// Which post (and which page of the app shows it) this grid is in: with a tile's position, it names the player in
    /// `InlineVideoPlayer`, so a post the lazy list rebuilds is still the one that was playing.
    let scope: String
    @State private var hidden: Bool
    /// The photo or video open full screen (the post's photos and videos, swiped through).
    @State private var viewing: MediaItem?
    @EnvironmentObject private var video: VideoCenter
    /// What the gallery zooms open from and back to (iOS 18+): each photo's tile.
    @Namespace private var zoomSpace
    /// The tile a video was expanded from, so Picture in Picture goes back to that one when the gallery closes.
    @State private var originTile: (itemId: String, host: String)?

    init(media: [FeedMedia], sensitive: Bool, source: FeedSource, scope: String) {
        self.media = media
        self.sensitive = sensitive
        self.source = source
        self.scope = scope
        _hidden = State(initialValue: sensitive)
    }

    var body: some View {
        let columns = media.count == 1 ? 1 : 2
        ZStack {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
                ForEach(Array(media.enumerated()), id: \.offset) { index, item in
                    MediaTile(item: item, single: media.count == 1, source: source, hostKey: "\(location)|\(scope)#\(index)", concealed: hidden, zoomSpace: zoomSpace) { opened in
                        // (A video's expand button has no guard of its own.)
                        guard !TabSwipeGuard.swallowsTap else { return }
                        let selected = MediaItem(attachment: opened, source: source)
                        // A video playing in its tile carries on in the gallery's page for it.
                        if opened.kind == .video {
                            video.moveInline(from: "\(location)|\(scope)#\(index)", to: galleryHostKey(selected.id))
                            originTile = (selected.id, "\(location)|\(scope)#\(index)")
                        } else {
                            originTile = nil
                        }
                        viewing = selected
                    }
                }
            }
            .blur(radius: hidden ? 30 : 0)
            .allowsHitTesting(!hidden)
            if hidden {
                Button { if !TabSwipeGuard.swallowsTap { withAnimation { hidden = false } } } label: {
                    Label("Sensitive content", systemImage: "eye.slash").padding(10).background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .fullScreenCover(item: $viewing, onDismiss: handBackPictureInPicture) { start in
            let shown = galleryMedia
            MediaGallery(
                items: shown.map { MediaItem(attachment: $0, source: source) }, start: start, zoomSpace: zoomSpace,
                videoHostKey: galleryHostKey,
                aspectRatios: Dictionary(shown.compactMap { media in media.aspectRatio.map { (MediaItem(attachment: media, source: source).id, $0) } }, uniquingKeysWith: { first, _ in first }))
        }
    }

    /// What the gallery pages through: the post's photos and videos together, as the web app's viewer does (audio plays in the mini
    /// player; a Mastodon `gifv` is a silent loop its tile plays itself). A file the post names twice is one page.
    private var galleryMedia: [FeedMedia] {
        var seen = Set<String>()
        return media.filter { ($0.kind == .image || ($0.kind == .video && !$0.isLooping)) && seen.insert(MediaItem(attachment: $0, source: source).id).inserted }
    }

    /// A video in Picture in Picture when the gallery closes goes back to the tile it started from (so the post shows it, and the
    /// scroll-away rules apply). One playing in the gallery's page goes back the same way from `VideoCenter.inlineHostUnmounted`
    /// as the page leaves -- this runs after the dismissal animation, which is too late to be the only hand-back.
    private func handBackPictureInPicture() {
        guard video.isPictureInPicture else { return }
        // The tile the video was expanded from (a file the post names twice has two tiles and one gallery page).
        if let origin = originTile { video.moveInline(from: galleryHostKey(origin.itemId), to: origin.host) }
        for (index, item) in media.enumerated() where item.kind == .video {
            video.moveInline(from: galleryHostKey(MediaItem(attachment: item, source: source).id), to: "\(location)|\(scope)#\(index)")
        }
    }

    /// Names the gallery's player for a video (see `InlineVideoPlayer.hostKey`).
    private func galleryHostKey(_ itemId: String) -> String { "gallery|\(location)|\(scope)|\(itemId)" }
}

private struct MediaTile: View {
    let item: FeedMedia
    let single: Bool
    let source: FeedSource
    /// The inline player's identity (see `MediaGrid.scope`).
    let hostKey: String
    /// The sensitive-content warning is still up over the grid.
    let concealed: Bool
    /// What a photo's tile is registered in as the gallery's zoom source.
    let zoomSpace: Namespace.ID
    /// Opens a photo or video in the post's gallery.
    let openImage: (FeedMedia) -> Void
    @EnvironmentObject private var playback: PlaybackCenter
    @Environment(\.mediaAuthorizer) private var authorizer

    var body: some View {
        switch item.kind {
        case .image:
            // The in-app gallery (pinch to zoom, swipe between the post's photos), not the browser.
            Button {
                guard !TabSwipeGuard.swallowsTap else { return }
                openImage(item)
            } label: { picture(item.previewURL ?? item.url) }
                .buttonStyle(.plain)
                .imageZoomSource(id: MediaItem(attachment: item, source: source).id, in: zoomSpace)
                .accessibilityLabel(item.alt.isEmpty ? "Image" : item.alt)
        case .video where item.isLooping:
            // A Mastodon gifv: a silent clip that loops by itself, like the GIF it came from.
            GifvPlayer(item: MediaItem(attachment: item, source: source), aspectRatio: item.aspectRatio, alt: item.alt, concealed: concealed)
                // (A refreshed post whose clip at this position changed starts that one, not the old file.)
                .id(item.url)
        case .video:
            // Plays right in the post, moves to Picture in Picture as the post scrolls away, and expands to the viewer.
            // "Full screen" opens the post's gallery on this video, so the photos beside it are a swipe away.
            InlineVideoPlayer(
                item: MediaItem(attachment: item, source: source), hostKey: hostKey, aspectRatio: item.aspectRatio, alt: item.alt,
                onExpand: { openImage(item) })
                .imageZoomSource(id: MediaItem(attachment: item, source: source).id, in: zoomSpace)
        case .audio:
            // Opens in the app's own audio player (its mini player, background playback) -- not played inside the post -- as
            // the web app's post cards hand a track to its audio bar. The tile is the track's waveform, as there.
            Button {
                guard !TabSwipeGuard.swallowsTap else { return }
                playback.play([MediaItem(attachment: item, source: source)], startAt: 0, authorizer: authorizer)
            } label: { audioTile }
                .buttonStyle(.plain)
                .contextMenu { QueueActions(item: MediaItem(attachment: item, source: source)) }
                .accessibilityLabel(item.alt.isEmpty ? "Play audio" : "Play audio: " + item.alt)
                .accessibilityHint("Opens it in the audio player")
        case .other:
            Link(destination: item.url) {
                Label("Attachment", systemImage: "paperclip")
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.15))
            }
        }
    }

    /// An audio track in the grid: its waveform (squashed into a strip, not cropped -- it has no detail to lose) with a play button, or
    /// a plain tile with the title where the server made none (not processed yet, a federated attachment with no preview).
    private var audioTile: some View {
        ZStack {
            if let preview = item.previewURL {
                MediaImage(url: preview) { phase in
                    switch phase {
                    case .success(let image):
                        if item.previewIsWaveform { image.resizable() } else { image.filling() }
                    case .failure:
                        audioPlaceholder
                    default:
                        Color.secondary.opacity(0.12)
                    }
                }
            } else {
                audioPlaceholder
            }
            Image(systemName: "play.fill")
                .font(single ? .title3 : .callout)
                .foregroundStyle(.white)
                .frame(width: single ? 48 : 36, height: single ? 48 : 36)
                .background(Circle().fill(.black.opacity(0.6)))
        }
        .aspectRatio(single ? 2.5 : 2, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .background(Color.secondary.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
    }

    private var audioPlaceholder: some View {
        // The play button sits over the middle, so the title rides the bottom edge instead of under it.
        VStack {
            Spacer(minLength: 0)
            Text(item.alt.isEmpty ? "Audio" : item.alt)
                .font(.caption2).lineLimit(1).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.bottom, 4)
        }
    }

    private func picture(_ url: URL) -> some View {
        MediaImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.filling()
            case .failure:
                Color.secondary.opacity(0.2).overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
            default:
                Color.secondary.opacity(0.12).overlay { ProgressView() }
            }
        }
        .aspectRatio(single ? (item.aspectRatio.map { min(max($0, 0.6), 2.2) } ?? 4 / 3) : 1, contentMode: .fit)
        .clipped()
    }
}

struct LinkCardView: View {
    let card: FeedLinkCard
    @Environment(\.appTheme) private var theme

    var body: some View {
        Link(destination: card.url) {
            VStack(alignment: .leading, spacing: 0) {
                if let image = card.imageURL {
                    AsyncImage(url: image) { phase in
                        if case .success(let loaded) = phase { loaded.filling() } else { Color.secondary.opacity(0.12) }
                    }
                    .frame(height: 140)
                    .clipped()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    if !card.summary.isEmpty { Text(card.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    Text(card.url.host ?? "").font(.caption2).foregroundStyle(theme.anchor)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(theme.wash.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.secondary.opacity(0.3)))
        }
        .buttonStyle(.plain)
    }
}
