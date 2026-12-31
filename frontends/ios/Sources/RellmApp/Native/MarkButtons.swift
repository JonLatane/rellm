import SwiftUI

// The star and save buttons on everything that can be starred or saved: posts, event dates and media, of any network.

/// How the buttons are drawn: in a row of text buttons, or on something dark (a photo's tile).
enum MarkButtonStyle { case plain, onDark }

/// The star, with the count from every server that is switched on, and the bookmark beside it.
struct MarkButtons: View {
    let item: Markable
    /// The post itself, when it is one of Mastodon or Bluesky (which are asked about it by more than its ID).
    var post: FeedPost?
    var style = MarkButtonStyle.plain
    var spacing: CGFloat = 16
    @EnvironmentObject private var session: NativeSession

    init(post: FeedPost, style: MarkButtonStyle = .plain) {
        item = post.markable
        self.post = post.source.kind == .rellm ? nil : post
        self.style = style
    }

    init(item: Markable) { self.item = item }

    init?(media: MediaItem, style: MarkButtonStyle = .plain, spacing: CGFloat = 12) {
        guard let marked = media.marked else { return nil }
        item = marked.item
        post = marked.post
        self.style = style
        self.spacing = spacing
    }

    var body: some View { Buttons(model: session.starredModel, item: item, post: post, style: style, spacing: spacing) }

    private struct Buttons: View {
        @ObservedObject var model: StarredModel
        let item: Markable
        let post: FeedPost?
        let style: MarkButtonStyle
        let spacing: CGFloat
        @Environment(\.appTheme) private var theme

        var body: some View {
            let starred = model.isMarked(.star, item, post: post)
            let saved = model.isMarked(.save, item, post: post)
            let count = model.starCount(item, post: post)
            let canStar = starred || model.canMark(.star, item)
            HStack(spacing: spacing) {
                // (Media can only be starred with an account: without one its stars are just a number, if it has any.)
                if canStar {
                    button(.star, on: starred) { starCount(count, on: starred) }
                        .accessibilityLabel("\(starred ? "Starred" : "Star"), \(count == 1 ? "1 star" : "\(count) stars")")
                } else if count > 0 {
                    starCount(count, on: false).foregroundStyle(color(on: false))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(count == 1 ? "1 star" : "\(count) stars")
                }
                if saved || model.canMark(.save, item) {
                    button(.save, on: saved) { Image(systemName: saved ? "bookmark.fill" : "bookmark") }
                        .accessibilityLabel(saved ? "Saved" : "Save")
                }
            }
            .task(id: item.id) { model.shown(item) }
            .reportsError(
                model.failure.flatMap { $0.itemId == item.id ? $0.message : nil }, retry: model.failure?.retry,
                onDismiss: { model.failure = nil })
        }

        private func starCount(_ count: Int, on: Bool) -> some View {
            Label("\(count)", systemImage: on ? "star.fill" : "star").labelStyle(.titleAndIcon).lineLimit(1).fixedSize()
        }

        private func color(on: Bool) -> Color { style == .onDark ? .white : (on ? Color(hex: theme.theme.primaryAnchorColor) : .secondary) }

        private func button<Content: View>(_ mark: Mark, on: Bool, @ViewBuilder label: () -> Content) -> some View {
            Button {
                if !TabSwipeGuard.swallowsTap { model.toggle(mark, item, post: post) }
            } label: {
                label().foregroundStyle(color(on: on))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// "Star" and "Save" (or their opposites) in a media item's menu.
struct MarkMenuItems: View {
    let media: MediaItem
    @EnvironmentObject private var session: NativeSession

    var body: some View {
        if let marked = media.marked {
            let model = session.starredModel
            ForEach(Mark.allCases, id: \.self) { mark in
                let on = model.isMarked(mark, marked.item, post: marked.post)
                if on || model.canMark(mark, marked.item) {
                    Button(title(mark, on), systemImage: symbol(mark, on)) { model.toggle(mark, marked.item, post: marked.post) }
                }
            }
        }
    }

    private func title(_ mark: Mark, _ on: Bool) -> String { mark == .star ? (on ? "Unstar" : "Star") : (on ? "Remove from Saved" : "Save") }
    private func symbol(_ mark: Mark, _ on: Bool) -> String { "\(mark == .star ? "star" : "bookmark")\(on ? ".slash" : "")" }
}

/// On a post's own page: who starred it, server by server, once it is unfolded.
struct StarredByList: View {
    let item: Markable
    @EnvironmentObject private var session: NativeSession

    var body: some View { Content(model: session.starredModel, item: item) }

    private struct Content: View {
        @ObservedObject var model: StarredModel
        let item: Markable
        @Environment(\.openRoute) private var openRoute

        var body: some View {
            let open = model.starredBy[item.id]
            if open != nil || model.starsByAccounts(item) > 0 {
                VStack(alignment: .leading, spacing: 10) {
                    Button { withAnimation(Motion.smooth) { model.toggleStarredBy(item) } } label: {
                        HStack(spacing: 6) {
                            Text("Starred by")
                            Image(systemName: "chevron.down").font(.caption.weight(.semibold)).rotationEffect(.degrees(open == nil ? -90 : 0))
                        }
                        .font(.subheadline.weight(.semibold))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(open == nil ? "Collapsed" : "Expanded")
                    if let open {
                        let shown = open.filter { $0.loading || $0.failed || !$0.people.isEmpty }
                        if shown.isEmpty { Text("Nobody whose profile you can see.").font(.footnote).foregroundStyle(.secondary) }
                        ForEach(shown) { server in people(server) }
                    }
                }
            }
        }

        private func people(_ server: StarredModel.StarredByServer) -> some View {
            SourceStyled(source: FeedSource(kind: .rellm, host: server.host)) { style in
                VStack(alignment: .leading, spacing: 8) {
                    Text(style.name).font(.caption.weight(.semibold)).foregroundStyle(style.anchor)
                    ForEach(server.people) { starred in
                        Button {
                            if !TabSwipeGuard.swallowsTap, let profile = starred.person.profile { openRoute(.profile(profile)) }
                        } label: {
                            HStack(spacing: 8) {
                                AvatarView(url: starred.person.avatarURL, name: starred.person.name, size: 26)
                                Text(starred.person.name).lineLimit(1)
                                Text(starred.person.handle).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(.subheadline)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if server.loading {
                        ProgressView().controlSize(.small)
                    } else if server.failed || server.hasMore {
                        Button(server.failed ? "Couldn't load. Try Again" : "More") { model.moreStarredBy(item, host: server.host) }.font(.footnote)
                    }
                }
            }
        }
    }
}
