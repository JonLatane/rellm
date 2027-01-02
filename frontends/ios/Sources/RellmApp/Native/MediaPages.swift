import SwiftUI
import UIKit

// MARK: Pages

/// The Video, Audio and Images tabs: one kind of media from every server the reader has enabled -- a grid of videos, a
/// track list, a photo grid -- with a search box.
struct MediaKindPage: View {
    let kind: MediaKind
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()
    @Environment(\.barInset) private var barInset

    var body: some View {
        let model = holder.model(session: session, kind: kind)
        ScrollView {
            MediaListContent(model: model).padding(.top, 8)
        }
        .reportsScroll()
        .topBarAccessory(id: "media-\(kind.rawValue)") { MediaBarAccessory(model: model) }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable { await model.reload() }
        .onChange(of: session.book.feedContext) { _, _ in Task { await model.accountsChanged() } }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: MediaModel?
        func model(session: NativeSession, kind: MediaKind) -> MediaModel {
            if let created { return created }
            let model = MediaModel(session: session, kind: kind)
            created = model
            return model
        }
    }
}

/// The Media tab: Video, Audio and Images side by side, and (when signed in) My Media.
struct MediaTabPage: View {
    enum MediaSection: String, CaseIterable, Identifiable {
        case video = "Video", audio = "Audio", images = "Images", mine = "My Media"
        var id: String { rawValue }
    }

    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()
    @State private var section: MediaSection = .video
    @Environment(\.barInset) private var barInset
    @Environment(\.reportScrolled) private var reportScrolled

    var body: some View {
        let sections = session.rellmAccounts.isEmpty ? Array(MediaSection.allCases.dropLast()) : MediaSection.allCases
        VStack(spacing: 0) {
            Picker("Section", selection: $section) {
                ForEach(sections) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .blocksTabSwipe()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            switch section {
            case .mine: MyMediaView()
            default: listPage(section)
            }
        }
        .onChange(of: session.rellmAccounts.isEmpty) { _, empty in
            if empty && section == .mine { section = .video }
        }
        // A new section's list starts at its top: the bar must not keep the last one's scrolled look.
        .onChange(of: section) { _, _ in reportScrolled(false) }
    }

    private func listPage(_ section: MediaSection) -> some View {
        let model = holder.model(session: session, section: section)
        return ScrollView {
            MediaListContent(model: model)
        }
        .reportsScroll()
        .topBarAccessory(id: "media-tab-\(section.rawValue)") { MediaBarAccessory(model: model) }
        .id(section)
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable { await model.reload() }
        .onChange(of: session.book.feedContext) { _, _ in Task { await model.accountsChanged() } }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var models: [MediaSection: MediaModel] = [:]
        func model(session: NativeSession, section: MediaSection) -> MediaModel {
            if let existing = models[section] { return existing }
            let kind: MediaKind? = section == .video ? .video : (section == .audio ? .audio : .image)
            let model = MediaModel(session: session, kind: kind)
            models[section] = model
            return model
        }
    }
}

/// How much of the list each server and person has, in the top bar; unchecking one hides theirs.
private struct MediaBarAccessory: View {
    @ObservedObject var model: MediaModel

    var body: some View {
        CountabilibarView(
            chips: model.chips, hasHidden: model.bar.hasHidden, toggleSource: { model.toggle(source: $0) }, toggleAuthor: { model.toggle(author: $0) },
            showAll: { model.showAll() }, noun: "items", inBar: true)
    }
}

// MARK: The list

/// The media of a `MediaModel`, laid out by its kind. Puts no scroll view of its own around itself.
struct MediaListContent: View {
    @ObservedObject var model: MediaModel
    /// Called after an item was edited (My Media: what it stores may have changed).
    var onEdited: () -> Void = {}
    /// My Media adds "Delete" to every item's menu.
    var manage: ((MediaItem) -> MediaManagement)?
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var playback: PlaybackCenter
    @EnvironmentObject private var video: VideoCenter
    @Environment(\.appTheme) private var theme
    /// The tokens this list's media is drawn with (an account's own, in its My Media): the queue it starts is played with them.
    @Environment(\.mediaAuthorizer) private var listAuthorizer
    @State private var viewing: MediaItem?
    @State private var editing: MediaEditTarget?
    /// What the gallery zooms open from and back to (iOS 18+): each photo's tile.
    @Namespace private var zoomSpace
    @State private var searchText = ""
    @State private var arrivals = Arrivals()

    var body: some View {
        let _ = arrivals.note(model.items.map(\.id))
        LazyVStack(alignment: .leading, spacing: 12) {
            searchField
            if !model.failedHosts.isEmpty {
                Label("Couldn't load from \(model.failedHosts.joined(separator: ", "))", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            }
            content
            footer
        }
        // As the posts feed: what lands opens where it belongs, and the rest slides out of its way.
        .animatedReorder(model.items.map(\.id))
        .padding(.horizontal, 12)
        .task { await model.loadIfNeeded() }
        .fullScreenCover(item: $viewing) { item in
            // (Reads the model's items as they stand, so what loads while swiping in the gallery joins it.)
            MediaGallery(items: model.items.filter { $0.kind == .image }, start: item, hasMore: model.hasMore, zoomSpace: zoomSpace, onEdited: { model.updated($0); onEdited() }) {
                await model.loadMoreImages()
            }
        }
        .sheet(item: $editing) { target in
            MediaEditorSheet(target: target) { item in
                model.updated(item)
                onEdited()
            }
        }
    }

    /// What `item`'s menu offers the reader.
    private func actions(for item: MediaItem) -> MediaActions {
        let target = session.mediaEditTarget(for: item, preferring: model.owner?.accountId)
        return MediaActions(item: item, accountId: model.owner?.accountId, edit: target.map { target in { editing = target } }, delete: manage?(item).delete)
    }

    private var searchField: some View {
        PageSearchField(text: $searchText, prompt: "Search \(model.fixedKind.map { $0 == .image ? "images" : $0.rawValue } ?? "media")")
            // The list follows the field 311 ms after typing stops (a cleared field at once), as the web app's.
            .task(id: searchText) {
                let text = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard text != model.search else { return }
                if !text.isEmpty { try? await Task.sleep(for: .milliseconds(311)) }
                guard !Task.isCancelled else { return }
                model.search = text
                // (Not awaited here: the next keystroke cancels this task, and a cancelled request would leave the list failed
                // for text the model already counts as loaded. The model drops a superseded reload by itself.)
                Task { await model.reload() }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.fixedKind {
        case .video?:
            VideoColumns(items: model.items) { item in
                VideoCard(item: item, showsSource: model.sources.count > 1, accountId: model.owner?.accountId, actions: actions(for: item))
                    .onAppear { Task { await model.loadMoreIfNeeded(after: item) } }
                    .arriving(arrivals, item.id)
            }
        case .image?:
            // A photo gallery: square tiles, each captioned with its title, author and (when several servers are merged) server.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6)], spacing: 6) {
                ForEach(model.items) { item in
                    ImageCell(item: item, showsServer: model.sources.count > 1, actions: actions(for: item)) {
                        guard !TabSwipeGuard.swallowsTap else { return }
                        viewing = item
                    }
                        .imageZoomSource(id: item.id, in: zoomSpace)
                        .onAppear { Task { await model.loadMoreIfNeeded(after: item) } }
                        .arriving(arrivals, item.id)
                }
            }
        default:
            // Audio, and every kind mixed (My Media): rows.
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                MediaRow(item: item, showsSource: model.owner == nil && model.sources.count > 1, actions: actions(for: item)) { open(item, at: index, from: $0) }
                    .onAppear { Task { await model.loadMoreIfNeeded(after: item) } }
                    .arriving(arrivals, item.id)
            }
        }
    }

    private func open(_ item: MediaItem, at index: Int, from frame: CGRect?) {
        guard !TabSwipeGuard.swallowsTap else { return }
        switch item.kind {
        case .audio: playback.play(model.items, startAt: index, accountId: model.owner?.accountId, authorizer: listAuthorizer)
        case .video: video.open(item, authorizer: listAuthorizer, accountId: model.owner?.accountId, stopping: playback, from: frame)
        case .image: viewing = item
        case .other:
            break
        }
    }

    @ViewBuilder
    private var footer: some View {
        if model.isLoading || !model.hasLoaded {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else if model.hasMore {
            // The list reads on by itself as it is scrolled, but a network's next posts may have had nothing for it to scroll to.
            VStack(spacing: 10) {
                if model.items.isEmpty { Text("Nothing in the latest posts.").font(.subheadline).foregroundStyle(.secondary) }
                Button(model.items.isEmpty ? "Keep Looking" : "Load More") { Task { await model.loadMore() } }.buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity).padding()
        } else if model.items.isEmpty {
            ContentUnavailableView(
                searchText.isEmpty ? "Nothing here yet" : "No matches", systemImage: model.fixedKind.map(MediaThumbnail.symbol) ?? "photo.on.rectangle",
                description: Text(searchText.isEmpty ? "Pull down to refresh." : "Try another search."))
        } else {
            Text("That's everything").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding()
        }
    }
}

/// What My Media can do with an item (besides what every list offers: `MediaActions`).
struct MediaManagement {
    /// Deletes it, without asking: the row whose menu offers it asks first (`MediaActions.askToDelete`).
    var delete: () -> Void
}

/// The items of a media item's menu: queueing it, starring and saving it, the post it is from and whose it is, its link, and editing or deleting it for those who can.
struct MediaActions: View {
    let item: MediaItem
    var accountId: String?
    var edit: (() -> Void)?
    /// Deletes the item, without asking.
    var delete: (() -> Void)?
    /// Asks whether to delete it. Set by the cell that shows the question; without it the menu has no "Delete".
    var askToDelete: (() -> Void)?
    @Environment(\.openRoute) private var openRoute

    var isEmpty: Bool { !PlaybackQueue.accepts(item) && item.marked == nil && item.postRoute == nil && profile == nil && link == nil && edit == nil && askToDelete == nil }

    /// What "Copy Link" copies: the item's own address on its server (none for a file from another network's post).
    private var link: URL? { MediaLink.url(for: item) }

    /// (Not in My Media, where everything is the reader's own.)
    private var profile: ProfileRef? { accountId == nil ? item.author?.profile : nil }

    var body: some View {
        QueueActions(item: item, accountId: accountId)
        MarkMenuItems(media: item).menuGlyphs()
        Group {
            if let route = item.postRoute { Button("View Post", systemImage: "text.bubble") { openRoute(route) } }
            if let profile { Button("View Profile", systemImage: "person.crop.circle") { openRoute(.profile(profile)) } }
            if let edit { Button("Edit Details", systemImage: "pencil", action: edit) }
            if let link { Button("Copy Link", systemImage: "link") { copyToPasteboard(link.absoluteString) } }
        }
        .menuGlyphs()
        if let askToDelete { Button("Delete", systemImage: "trash", role: .destructive, action: askToDelete).menuGlyphs(.red) }
    }
}

// MARK: One item

/// The page a link to one media item (`MediaLink`) opens: the item with its menu, which opens by itself once it has been read -- a video
/// or photo over the whole screen, a track in the player. (Any other file is a tap away: opening it means downloading it.)
struct MediaItemPage: View {
    let host: String
    let mediaId: String
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var playback: PlaybackCenter
    @EnvironmentObject private var video: VideoCenter
    @Environment(\.mediaAuthorizer) private var authorizer
    @Environment(\.barInset) private var barInset
    @Environment(\.tabIsFront) private var tabIsFront
    @Environment(\.mediaScope) private var location
    @Namespace private var zoomSpace
    @State private var item: MediaItem?
    @State private var failure: String?
    @State private var attempt = 0
    /// Whether it has opened by itself (once: coming back to the page doesn't start it again).
    @State private var opened = false
    /// Who `item` was read as (nil: a guest).
    @State private var readAs: String?
    @State private var viewing: MediaItem?
    @State private var editing: MediaEditTarget?

    var body: some View {
        ScrollView {
            content.readsVideoRoom().padding(12).frame(maxWidth: 700).frame(maxWidth: .infinity)
        }
        .reportsScroll()
        .sourceThemed(host: host)
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .barTitle(item?.title ?? "Media")
        // (Read again as someone else when the account in use changes: a private item may only now be readable, or no longer.)
        .task(id: "\(attempt) \(session.book.activeRellmAccount(on: host)?.id ?? "")") { await load() }
        .fullScreenCover(item: $viewing) { photo in
            MediaGallery(items: [item ?? photo], start: photo, hasMore: false, zoomSpace: zoomSpace, onEdited: { item = $0 }) {}
        }
        .sheet(item: $editing) { target in MediaEditorSheet(target: target) { item = $0 } }
    }

    @ViewBuilder
    private var content: some View {
        if let item {
            switch item.kind {
            case .video: VideoCard(item: item, actions: actions(for: item))
            case .image: ImageCell(item: item, actions: actions(for: item)) { open(item) }.imageZoomSource(id: item.id, in: zoomSpace)
            case .audio, .other: MediaRow(item: item, actions: actions(for: item)) { _ in open(item) }
            }
        } else if let failure {
            ContentUnavailableView {
                Label("Can't open this media", systemImage: "exclamationmark.triangle")
            } description: {
                Text(failure)
            } actions: {
                Button("Try Again") { attempt += 1 }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 60)
        }
    }

    private func actions(for item: MediaItem) -> MediaActions {
        MediaActions(item: item, edit: session.mediaEditTarget(for: item).map { target in { editing = target } })
    }

    private func load() async {
        failure = nil
        // What another account could see isn't this one's: only the same reader's copy stays up while it is read again.
        let account = session.book.activeRellmAccount(on: host)?.id
        if readAs != account { forget() }
        readAs = account
        guard let data = session.dataSource(host: host) else { failure = "This server can't be asked."; return }
        do {
            let media = try await data.mediaToEdit(id: mediaId)
            guard !Task.isCancelled else { return }
            item = media.map(MediaAdapter(endpoint: data.endpoint).item)
            guard let item else { forget(); failure = "It may have been deleted, or you may not be allowed to see it."; return }
            if !opened, tabIsFront, item.kind != .other {
                opened = true
                // (A track that is already in the player plays on from where it is.)
                if playback.current?.id != item.id { open(item) } else if !playback.isPlaying { playback.toggle() }
            }
        } catch {
            guard !Task.isCancelled else { return }
            if item == nil { failure = FeedFailure.message(for: error) }
        }
    }

    private func forget() {
        item = nil
        viewing = nil
        editing = nil
    }

    private func open(_ item: MediaItem) {
        guard !TabSwipeGuard.swallowsTap else { return }
        switch item.kind {
        case .audio: playback.play([item], startAt: 0, authorizer: authorizer)
        // (Closing it leaves it in its card.)
        case .video: video.open(item, authorizer: authorizer, stopping: playback, host: VideoCard.hostKey(item, in: location))
        case .image: viewing = item
        case .other: break
        }
    }
}

// MARK: Cells

private struct MoreMenu: View {
    let actions: MediaActions

    var body: some View {
        if !actions.isEmpty {
            Menu { actions } label: {
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .accessibilityLabel("More")
        }
    }
}

extension MediaItem {
    /// The page of the Mastodon or Bluesky post the item came in.
    var postRoute: AppRoute? { postId.map { .federatedPost(source: source, id: $0) } }
}

/// The small line under a video: whose it is (a way to their page), from when, and from where when several places are merged.
private struct MediaByline: View {
    let item: MediaItem
    let showsSource: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if let author = item.author, let url = author.profile?.url {
                    Link(destination: url) { person(author) }.buttonStyle(.plain).accessibilityHint("Opens their profile")
                } else if let author = item.author {
                    person(author)
                } else if let byline = item.byline {
                    Text(byline).lineLimit(1)
                }
                if let date = item.createdAt { Text(date.formatted(date: .abbreviated, time: .omitted)).lineLimit(1).fixedSize() }
            }
            if showsSource {
                SourceStyled(source: item.source) { style in
                    HStack(spacing: 5) {
                        SourceLabel(style: style, logoSize: 14, showsName: false).accessibilityHidden(true)
                        Text(style.name).lineLimit(1)
                    }
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func person(_ author: FeedAuthor) -> some View {
        HStack(spacing: 5) {
            AvatarView(url: author.avatarURL, name: author.name, size: 18)
            Text(item.byline ?? author.name).lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}

/// The Video page's cards, in as many columns as fit. Each is as tall as its video, so they are stacked column by column: in rows, a tall one
/// would leave holes beside it.
private struct VideoColumns<Card: View>: View {
    let items: [MediaItem]
    @ViewBuilder let card: (MediaItem) -> Card
    @State private var page = CGSize.zero
    private static var spacing: CGFloat { 12 }

    var body: some View {
        let count = VideoShape.columnCount(in: page.width, minimum: 220, spacing: Self.spacing)
        Group {
            if count == 1 {
                LazyVStack(spacing: 14) { ForEach(items, content: card) }
            } else {
                let width = (page.width - Self.spacing * CGFloat(count - 1)) / CGFloat(count)
                let columns = VideoShape.columns(of: items.map(\.aspectRatio), count: count, width: width, room: page.height)
                HStack(alignment: .top, spacing: Self.spacing) {
                    ForEach(0..<count, id: \.self) { column in
                        LazyVStack(spacing: 14) { ForEach(columns[column].map { items[$0] }, content: card) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .modifier(VideoRoom(page: $page))
    }
}

/// Reads how wide the content is and how tall the scroll view it is in, for the video cards in it (`\.videoRoom`).
private struct VideoRoom: ViewModifier {
    @Binding var page: CGSize

    func body(content: Content) -> some View {
        content
            .environment(\.videoRoom, page.height)
            // (Behind the cards, so its size is nobody's: only read.)
            .background(alignment: .top) {
                Color.clear
                    .containerRelativeFrame(.vertical)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        page = CGSize(
                            width: SettledMeasurement.settled(page.width, measured: size.width),
                            height: SettledMeasurement.settled(page.height, measured: size.height))
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

private struct OwnVideoRoom: ViewModifier {
    @State private var page = CGSize.zero
    func body(content: Content) -> some View { content.modifier(VideoRoom(page: $page)) }
}

private extension View {
    func readsVideoRoom() -> some View { modifier(OwnVideoRoom()) }
}

/// A video on the Video page: it plays right there, as in a post, and grows to full screen from there.
struct VideoCard: View {
    let item: MediaItem
    /// Whether to name where it is from (when more than one server or network is merged).
    var showsSource = false
    /// Whose media it is, when it isn't being watched as the server's active account.
    var accountId: String?
    let actions: MediaActions
    @Environment(\.mediaScope) private var location

    /// Names the card's player (`InlineVideoPlayer.hostKey`).
    static func hostKey(_ item: MediaItem, in location: String) -> String { "\(location)|media|\(item.id)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            InlineVideoPlayer(item: item, hostKey: Self.hostKey(item, in: location), aspectRatio: item.aspectRatio, alt: item.title, ownShape: true, accountId: accountId, actions: actions)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    MediaByline(item: item, showsSource: showsSource)
                    if let marks = MarkButtons(media: item, spacing: 16) { marks.font(.subheadline).padding(.top, 4) }
                }
                Spacer(minLength: 0)
                MoreMenu(actions: actions)
            }
        }
    }
}

struct ImageCell: View {
    let item: MediaItem
    /// Whether to name the server (when more than one server's images are merged).
    var showsServer = false
    let actions: MediaActions
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { MediaThumbnail(item: item) }
                .overlay(alignment: .bottom) { caption }
                .overlay(alignment: .topLeading) { if item.visibility == .licensed { licensedBadge } }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // (The label is set on the button itself, which keeps its action: VoiceOver reads this and opens the gallery.)
        .accessibilityLabel(accessibilityText)
        .contextMenu { actions }
        // (Beside the button, not in it: a tap on the star doesn't open the picture.)
        .overlay(alignment: .topTrailing) {
            if let marks = MarkButtons(media: item, style: .onDark, spacing: 10) {
                marks.font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(6)
            }
        }
    }

    /// The web tile's caption (title, author, server), always shown on a touch screen.
    private var caption: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(item.title).font(.caption.weight(.semibold)).lineLimit(1)
            HStack(spacing: 4) {
                if let author = item.authorName { Text(author).lineLimit(1) }
                if showsServer { Text(item.source.host).lineLimit(1).opacity(0.85) }
            }
            .font(.caption2)
        }
        .foregroundStyle(.white)
        .shadow(radius: 2)
        .padding(.horizontal, 8)
        .padding(.top, 18)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
    }

    /// "Full quality requires a license; previews are free." (`licensedBadge` on the web).
    private var licensedBadge: some View {
        Text("Licensed")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(6)
    }

    private var accessibilityText: String {
        var parts = [item.title]
        if let author = item.authorName { parts.append("by \(author)") }
        if showsServer { parts.append("on \(item.source.host)") }
        if item.visibility == .licensed { parts.append("licensed") }
        return parts.joined(separator: ", ")
    }
}

struct MediaRow: View {
    let item: MediaItem
    /// Whether to name where it is from (when more than one server or network is merged).
    var showsSource = false
    let actions: MediaActions
    /// Opens it: from this thumbnail, which is here on the screen.
    let open: (CGRect?) -> Void
    @State private var thumbnail = FrameBox()
    @EnvironmentObject private var playback: PlaybackCenter
    @Environment(\.appTheme) private var theme
    @Environment(\.mediaAuthorizer) private var authorizer
    @State private var confirmsDelete = false
    @State private var downloading = false
    @State private var downloadFailed = false
    @State private var exported: ExportedFile?
    @State private var lastExport: URL?

    var body: some View {
        HStack(spacing: 12) {
            Button {
                if item.kind == .other, let url = item.fileURL { Task { await download(url) } } else { open(thumbnail.frame) }
            } label: {
                HStack(spacing: 12) {
                    MediaThumbnail(item: item)
                        .frame(width: 54, height: 54)
                        .frame(readBy: thumbnail)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay {
                            if playback.current?.id == item.id {
                                Image(systemName: playback.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                                    .foregroundStyle(.white).padding(6).background(.black.opacity(0.5), in: Circle())
                            }
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            .foregroundStyle(playback.current?.id == item.id ? theme.anchor : Color.primary)
                        if let byline = item.byline { Text(byline).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        Text(facts).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { menu }
            if downloading { ProgressView() }
            if let marks = MarkButtons(media: item, spacing: 10) { marks.font(.footnote) }
            MoreMenu(actions: menu)
                // (On this row's menu, not the page: the system points the confirmation at the view it is attached to.)
                .confirmationDialog("Delete this?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                    Button("Delete \"\(item.title)\"", role: .destructive) { actions.delete?() }
                } message: {
                    Text("It's removed from your storage and from anything that shows it. This can't be undone.")
                }
        }
        .sheet(item: $exported, onDismiss: removeExport) { file in ShareSheet(url: file.url) }
        .alert("Couldn't open the file", isPresented: $downloadFailed) { Button("OK", role: .cancel) {} }
    }

    /// The row's actions, "Delete" (where it is offered) asking first.
    private var menu: MediaActions {
        var menu = actions
        if actions.delete != nil { menu.askToDelete = { confirmsDelete = true } }
        return menu
    }

    /// "Audio · 4 MB", or for a file from a post, whose size nobody says, "Audio · Mar 3, 2026"; then where it is from.
    private var facts: String {
        var parts = [item.kind == .other ? "File" : item.kind.rawValue.capitalized]
        if item.isProcessing { parts.append(VideoProcessing.note) }
        if item.postId == nil { parts.append(ByteFormat.string(item.originalBytes)) }
        else if let date = item.createdAt { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        if showsSource { parts.append(item.source.title) }
        return parts.joined(separator: " · ")
    }

    /// Fetches the file inside the app and hands the local copy to the share sheet. The account's token never goes into
    /// a link given to the browser (it would sit in its address bar and history).
    private func download(_ url: URL) async {
        guard !downloading else { return }
        downloading = true
        defer { downloading = false }
        var folder: URL?
        do {
            let (temporary, response) = try await URLSession.shared.download(from: authorizer.authorize(url))
            guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
                downloadFailed = true
                return
            }
            let created = FileManager.default.temporaryDirectory.appendingPathComponent("downloads", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            folder = created
            try FileManager.default.createDirectory(at: created, withIntermediateDirectories: true)
            // The title is what the reader named it, so it may carry no extension; the served name (Content-Disposition,
            // else the URL) says what kind of file it is, and receiving apps decide what to do with it from that.
            let served = response.suggestedFilename ?? url.lastPathComponent
            let servedExtension = (served as NSString).pathExtension
            var name = item.title.isEmpty ? served : item.title.replacingOccurrences(of: "/", with: "-")
            if !servedExtension.isEmpty, (name as NSString).pathExtension.lowercased() != servedExtension.lowercased() {
                name += "." + servedExtension
            }
            let destination = created.appendingPathComponent(name)
            try FileManager.default.moveItem(at: temporary, to: destination)
            lastExport = destination
            exported = ExportedFile(url: destination)
        } catch {
            if let folder { try? FileManager.default.removeItem(at: folder) }
            downloadFailed = true
        }
    }

    /// The copy only exists to be shared: once the sheet closes (shared or cancelled) it goes, so private media doesn't
    /// pile up in the app's temporary files.
    private func removeExport() {
        guard let file = lastExport else { return }
        lastExport = nil
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }
}

struct ExportedFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// The system share sheet for one local file (open in another app, save to Files, AirDrop...).
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: Images, full screen

extension View {
    /// Marks this view as where an `MediaGallery` zooms open from (and closes back to) on iOS 18+, where the system has the zoom
    /// transition; earlier systems just present the gallery.
    @ViewBuilder
    func imageZoomSource(id: String, in space: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) { matchedTransitionSource(id: id, in: space) } else { self }
    }

    @ViewBuilder
    fileprivate func imageZoomTransition(sourceID: String, in space: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let space { navigationTransition(.zoom(sourceID: sourceID, in: space)) } else { self }
    }
}

/// Photos and videos one at a time, swiping between them (a post's two photos and its video, say, as the web app's viewer pages
/// through a post's media), with pinch to zoom (and pan while zoomed) on a photo, the video's own controls on a video page, a
/// details drawer, and a swipe up or down that closes it. Where the photo came from (`zoomSpace`, with `View.imageZoomSource`), it zooms open from that tile and
/// closes back to the one on show; the tile is whichever photo the reader swiped to.
struct MediaGallery: View {
    let items: [MediaItem]
    /// Whether the list the photos come from has more to load, and how to ask for it: swiping near the last one does.
    var hasMore = false
    var loadMore: () async -> Void = {}
    var zoomSpace: Namespace.ID?
    /// Names the player a video page draws its video with (`InlineVideoPlayer.hostKey`), by the item's ID.
    var videoHostKey: (String) -> String = { "gallery|\($0)" }
    @EnvironmentObject private var video: VideoCenter
    @EnvironmentObject private var playback: PlaybackCenter
    @EnvironmentObject private var session: NativeSession
    @State private var showsQueue = false
    /// The gallery goes once its queue sheet has (a sheet over it would take the dismissal for itself).
    @State private var leavesAfterQueue = false
    @State private var editing: MediaEditTarget?
    /// Items edited from here, as they are now (the list the gallery was opened with isn't its own to change).
    @State private var edited: [String: MediaItem] = [:]
    /// Tells the list too, where it can take it.
    var onEdited: (MediaItem) -> Void = { _ in }
    /// Bumped whenever the reader is near the end: the `.task` below runs the loading, so closing the gallery cancels it.
    @State private var demand = 0
    @State var selection: String
    @State private var showsDetails = false
    @State private var detailsHeight: CGFloat = 0
    /// The photos pinched in past 1x: a drag on one of those pans it, so it doesn't close the gallery.
    @State private var zoomed: Set<String> = []
    /// How far the photo has followed a closing swipe. Held in an object only `GalleryDragStyle`/`GalleryDragFade` observe, so a touch
    /// re-runs those modifiers' bodies and not this view's (and the pages').
    @State private var closeDrag = FollowingOffset()
    /// What the swipe in progress turned out to be, decided once by its first movement.
    @State private var swipeAxis: Axis?
    /// A closing swipe is under the finger (true until it ends *or is cancelled* -- a call or a system gesture takes the touch
    /// without an `onEnded`): when it goes false and the gallery isn't closing, the photo comes back whatever ended it.
    @GestureState private var isSwiping = false
    @State private var isClosing = false
    /// The pages' size, which says how far halfway to the window is.
    @State private var pagesSize: CGSize = .zero
    /// The video is on its way to its window: the black and the buttons go.
    @State private var isLeaving = false
    @Environment(\.dismiss) private var dismiss

    init(
        items: [MediaItem], start: MediaItem, hasMore: Bool = false, zoomSpace: Namespace.ID? = nil,
        videoHostKey: @escaping (String) -> String = { "gallery|\($0)" },
        onEdited: @escaping (MediaItem) -> Void = { _ in }, loadMore: @escaping () async -> Void = {}
    ) {
        self.onEdited = onEdited
        self.items = items
        self.videoHostKey = videoHostKey
        self.hasMore = hasMore
        self.loadMore = loadMore
        self.zoomSpace = zoomSpace
        _selection = State(initialValue: start.id)
    }

    var body: some View {
        // (Read out here: the pages reach the edges of the screen, the iPhone Duo's control strip included, and their controls don't.)
        GeometryReader { safe in content(insets: safe.safeAreaInsets) }
        // The black is faded by the swipe, so the cover itself has none (what's behind shows through as it goes).
        .presentationBackground(.clear)
        // The swipe above is the way out (the system's own, on the zoom transition, would race it).
        .interactiveDismissDisabled()
        .imageZoomTransition(sourceID: selection, in: zoomSpace)
        .accessibilityAction(.escape) { dismiss() }
        // (Something else to play, a track or a video, isn't in the gallery: choosing it leaves.)
        .sheet(isPresented: $showsQueue, onDismiss: { if leavesAfterQueue { dismiss() } }) { QueueSheet(playback: playback, onChoose: leave) }
        .sheet(item: $editing) { target in
            MediaEditorSheet(target: target) { item in
                edited[item.id] = item
                onEdited(item)
            }
        }
    }

    private func content(insets: EdgeInsets) -> some View {
        // (A video's controls move up over the details.)
        var controls = insets
        if showsDetails { controls.bottom += detailsHeight }
        return ZStack(alignment: .top) {
            Color.black.ignoresSafeArea().modifier(GalleryDragFade(offset: closeDrag, floor: 0.25, distance: 300)).opacity(isLeaving ? 0 : 1)
            TabView(selection: $selection) {
                ForEach(items) { item in
                    // (Each page says so too: the system lays it out inside the safe area again.)
                    if item.kind == .video {
                        GalleryVideoPage(item: item, hostKey: videoHostKey(item.id), insets: controls).ignoresSafeArea().tag(item.id)
                    } else {
                        ZoomableImage(item: item, isZoomed: zoomedBinding(for: item.id)).ignoresSafeArea().tag(item.id)
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            // measurement-ok: only read when a swipe ends, never by the layout.
            .onGeometryChange(for: CGSize.self) { $0.size } action: { pagesSize = $0 }
            .ignoresSafeArea()
            .modifier(GalleryDragStyle(offset: closeDrag))
            .simultaneousGesture(closeSwipe)
            .onChange(of: isSwiping) { _, swiping in
                guard !swiping, !isClosing else { return }
                swipeAxis = nil
                if closeDrag.value != 0 { withAnimation(.spring(duration: 0.3)) { closeDrag.value = 0 } }
            }
            .onChange(of: selection) { _, now in
                loadMoreIfNeeded()
                // A video that is playing stops when the reader swipes to another page (its own page is the only place it plays).
                if video.item?.id != now, video.inlineHost != nil, !video.isPictureInPicture { video.pause() }
            }
            // The queue went on to another video (what was playing was taken out): it plays in the player over the pages, not behind this.
            .onChange(of: video.inlineHost) { _, host in
                if host == VideoCenter.playerHost, !isClosing { leave() }
            }
            // (Also when it opens on one of the last photos, and after each page lands: the reader may be at the end already.)
            .onChange(of: items.count) { _, _ in loadMoreIfNeeded() }
            .onAppear {
                loadMoreIfNeeded()
                // (A video playing in the post under the gallery goes quiet, unless it is the one the gallery opened on.)
                if video.inlineHost != nil, video.item?.id != selection, !video.isPictureInPicture { video.pause() }
            }
            .task(id: demand) {
                guard demand > 0 else { return }
                await loadMore()
            }
            chrome.modifier(GalleryDragFade(offset: closeDrag, floor: 0, distance: 120)).opacity(isLeaving ? 0 : 1)
        }
        .errorPopoverHost()
        .overlay(alignment: .bottom) {
            if showsDetails, let current {
                MediaDetails(item: current)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { detailsHeight = SettledMeasurement.settled(detailsHeight, measured: $0) }
                    .transition(.move(edge: .bottom))
            }
        }
    }

    /// Close, the position, share and details: each on its own dark disc, so they read over a white photo too (and a photo can't
    /// swallow them -- they are above the pages).
    private var chrome: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: { disc("xmark") }
                .accessibilityLabel("Close")
            Spacer()
            if let index = items.firstIndex(where: { $0.id == selection }), items.count > 1 {
                Text("\(index + 1) / \(items.count)\(hasMore ? "+" : "")")
                    .font(.footnote.monospacedDigit())
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(.black.opacity(0.5), in: Capsule())
                Spacer()
            }
            if let current {
                if current.kind == .video {
                    Button { showsQueue = true } label: { disc("list.bullet") }
                        .accessibilityLabel("Queue")
                }
                if let marks = MarkButtons(media: current, style: .onDark, spacing: 14) {
                    marks.font(.system(size: 16, weight: .semibold))
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(.black.opacity(0.5), in: Capsule())
                }
                if current.visibility == .globalPublic, let url = current.fileURL {
                    ShareLink(item: url) { disc("square.and.arrow.up") }
                }
                if let target = session.mediaEditTarget(for: current) {
                    Button { video.pause(); editing = target } label: { disc("pencil") }
                        .accessibilityLabel("Edit Details")
                }
                Button { withAnimation { showsDetails.toggle() } } label: { disc("info") }
                    .accessibilityLabel("Details")
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func disc(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 44, height: 44)
            .background(.black.opacity(0.5), in: Circle())
            .contentShape(Circle())
    }

    /// A mostly-vertical drag moves the photo with the finger and closes the gallery past a distance or a flick; a sideways one is
    /// the pages' (and a photo pinched in is panned instead). A video playing on the page goes to Picture in Picture when pulled down
    /// (`VideoPull`, as from the full-screen viewer), and back to its post when pushed up or paused.
    private var closeSwipe: some Gesture {
        DragGesture(minimumDistance: 14)
            .updating($isSwiping) { _, swiping, _ in swiping = true }
            .onChanged { drag in
                if swipeAxis == nil { swipeAxis = abs(drag.translation.height) > abs(drag.translation.width) * 1.2 ? .vertical : .horizontal }
                guard swipeAxis == .vertical, !zoomed.contains(selection), !isClosing else { return }
                closeDrag.value = drag.translation.height
            }
            .onEnded { drag in
                // (Whatever it was, a swipe that doesn't close springs back in `onChange(of: isSwiping)`.)
                guard swipeAxis == .vertical, !zoomed.contains(selection), !isClosing else { return }
                if drag.translation.height > 0, video.inlineHost == videoHostKey(selection), video.canFloatOut {
                    if VideoPull.floats(dragged: drag.translation.height, velocity: drag.velocity.height, height: pagesSize.height) { floatOut(at: drag.velocity.height) }
                    return
                }
                if abs(drag.translation.height) > 110 || abs(drag.predictedEndTranslation.height) > 380 {
                    isClosing = true
                    dismiss()
                }
            }
    }

    private func leave() {
        // (Choosing a video asks twice, here and through its new host: the sheet already on its way out closes the gallery.)
        guard !leavesAfterQueue else { return }
        if showsQueue { leavesAfterQueue = true; showsQueue = false } else { dismiss() }
    }

    private func floatOut(at velocity: CGFloat) {
        isClosing = true
        // The window opens from here, and the system flies it to its corner: the picture only drifts on until it does.
        withAnimation(.easeOut(duration: 0.25)) {
            isLeaving = true
            closeDrag.value += VideoPull.coast(velocity: velocity)
        }
        Task { @MainActor in
            if await video.floatOut() {
                // (The picture has already left: what remains of the gallery just goes.)
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { dismiss() }
            } else {
                isClosing = false
                withAnimation(.spring(duration: 0.3)) {
                    isLeaving = false
                    closeDrag.value = 0
                }
            }
        }
    }

    private func zoomedBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { zoomed.contains(id) },
            set: { if $0 { zoomed.insert(id) } else { zoomed.remove(id) } })
    }

    private var current: MediaItem? { edited[selection] ?? items.first { $0.id == selection } }

    private func loadMoreIfNeeded() {
        if hasMore, let index = items.firstIndex(where: { $0.id == selection }), index >= items.count - 3 { demand += 1 }
    }
}

/// A video as a page of the gallery: its poster with a play button, then the video with its controls (play, scrubber, Picture in
/// Picture) -- the same player as in the post, without "full screen" since it is already.
private struct GalleryVideoPage: View {
    let item: MediaItem
    let hostKey: String
    let insets: EdgeInsets

    var body: some View {
        InlineVideoPlayer(item: item, hostKey: hostKey, alt: item.title, inGallery: true, controlInsets: insets)
            .accessibilityLabel(item.title)
    }
}

/// The size a photo is shown at before zooming (see `ZoomableImage.clamped`).
private struct FittedPhotoSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

/// Moves and shrinks the photos with a closing swipe.
private struct GalleryDragStyle: ViewModifier {
    @ObservedObject var offset: FollowingOffset

    func body(content: Content) -> some View {
        content
            .scaleEffect(1 - min(abs(offset.value) / 1500, 0.15))
            .offset(y: offset.value)
    }
}

/// Fades what it wraps, down to `floor`, as a closing swipe goes `distance` points.
private struct GalleryDragFade: ViewModifier {
    @ObservedObject var offset: FollowingOffset
    let floor: Double
    let distance: Double

    func body(content: Content) -> some View {
        content.opacity(1 - min(abs(offset.value) / distance, 1) * (1 - floor))
    }
}

private struct ZoomableImage: View {
    let item: MediaItem
    /// Whether the photo is pinched in (the gallery's closing swipe then leaves it alone).
    @Binding var isZoomed: Bool
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var basePan: CGSize = .zero
    /// The photo's own size as shown at 1x (aspect-fitted in the frame): what a zoomed photo may be dragged within.
    @State private var fitted: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let url = item.viewURL ?? item.fileURL {
                    MediaImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFit()
                                .background(GeometryReader { Color.clear.preference(key: FittedPhotoSizeKey.self, value: $0.size) })
                        case .failure: Label("Couldn't load this image", systemImage: "photo").foregroundStyle(.white)
                        default: ProgressView().tint(.white)
                        }
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .scaleEffect(scale)
            .offset(pan)
            .gesture(
                MagnifyGesture()
                    .onChanged { scale = max(1, min(6, baseScale * $0.magnification)) }
                    .onEnded { _ in
                        baseScale = scale
                        if scale < 1.05 { reset() } else { pan = clamped(pan, in: geometry.size); basePan = pan }
                    }
            )
            // A zoomed photo is dragged around inside its frame (and the pages and the closing swipe wait while it is).
            .gesture(
                DragGesture()
                    .onChanged { pan = clamped(CGSize(width: basePan.width + $0.translation.width, height: basePan.height + $0.translation.height), in: geometry.size) }
                    .onEnded { _ in basePan = pan },
                including: scale > 1 ? .all : .subviews
            )
            .onTapGesture(count: 2) {
                withAnimation {
                    if scale > 1 { reset(animated: false) } else { scale = 2.5; baseScale = 2.5 }
                }
            }
        }
        // measurement-ok: only limits how far a zoomed photo is dragged.
        .onPreferenceChange(FittedPhotoSizeKey.self) { fitted = $0 }
        .onChange(of: scale > 1) { _, zoomed in isZoomed = zoomed }
        .accessibilityLabel(item.title)
    }

    private func reset(animated: Bool = true) {
        let apply = { scale = 1; baseScale = 1; pan = .zero; basePan = .zero }
        if animated { withAnimation { apply() } } else { apply() }
    }

    /// Keeps a zoomed photo's edges from being dragged past the frame's: only as far as the photo (not the frame around it) is
    /// bigger than the frame, so a wide photo in a tall frame can't be pulled off its edge to show black.
    private func clamped(_ offset: CGSize, in size: CGSize) -> CGSize {
        let shown = fitted == .zero ? size : fitted
        let limitX = max(0, (shown.width * scale - size.width) / 2)
        let limitY = max(0, (shown.height * scale - size.height) / 2)
        return CGSize(width: max(-limitX, min(limitX, offset.width)), height: max(-limitY, min(limitY, offset.height)))
    }
}

/// A media item's details: who, when, what it costs, its credits and description.
struct MediaDetails: View {
    let item: MediaItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title).font(.headline)
            if let description = item.description, !description.isEmpty { Text(description).font(.subheadline) }
            if let author = item.authorName { row("By", author) }
            if let date = item.createdAt { row("Added", date.formatted(date: .abbreviated, time: .omitted)) }
            // (No network says how big its files are.)
            if item.originalBytes > 0 { row("Size", ByteFormat.string(item.originalBytes)) }
            ForEach(item.credits, id: \.label) { row($0.label, $0.value) }
            row("Server", item.source.host)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.footnote).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            Text(value).font(.footnote)
        }
    }
}
