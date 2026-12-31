import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The web app's Starred panel, as a page: what is starred on this device, what the connected accounts have starred (each under its own
/// heading, posts, events and media together), and what they have saved.
enum StarredTab: Hashable {
    case device, server, saved

    /// The tab's lists; nil for this device's own.
    var mark: Mark? {
        switch self {
        case .device: nil
        case .server: .star
        case .saved: .save
        }
    }
}

struct StarredPage: View {
    @EnvironmentObject private var session: NativeSession

    var body: some View {
        StarredContent(model: session.starredModel)
    }
}

/// One row of the list: something starred on this device, a connected account's heading, something in its list, or a note about it.
private enum StarredRow: Identifiable, Equatable {
    case device(MarkedItem)
    case chip(StarredModel.AccountList, collapsed: Bool)
    case server(groupId: String, mark: Mark, item: MarkedItem, isLast: Bool)
    case status(groupId: String, text: String, retry: Bool)
    case loading(groupId: String)

    var id: String {
        switch self {
        case .device(let item): "device:\(item.id)"
        case .chip(let group, _): "chip:\(group.id)"
        case .server(let groupId, _, let item, _): "server:\(groupId):\(item.id)"
        case .status(let groupId, _, _): "status:\(groupId)"
        case .loading(let groupId): "loading:\(groupId)"
        }
    }
}

private struct StarredContent: View {
    /// The page watches the model itself (a page holding it only through a holder never redrew when a load finished, which left
    /// the list on its spinner for good).
    @ObservedObject var model: StarredModel
    @EnvironmentObject private var session: NativeSession
    @Environment(\.barInset) private var barInset
    @Environment(\.appTheme) private var theme
    @State private var picked: StarredTab = .device
    @State private var collapsed: Set<String> = []

    /// The tabs there is something for: this device's stars, the accounts' once they have any, and Saved as soon as some account can save.
    private var tabs: [StarredTab] {
        var tabs: [StarredTab] = []
        if !session.starred.entries.isEmpty { tabs.append(.device) }
        if model.hasRows(.star) || (tabs.isEmpty && model.isLoading(.star)) { tabs.append(.server) }
        if !model.accountLists(.save).isEmpty { tabs.append(.saved) }
        return tabs
    }

    /// The reader's pick, else the first there is.
    private var tab: StarredTab { tabs.contains(picked) ? picked : (tabs.first ?? .device) }

    private var deviceName: String {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        "Mac"
        #endif
    }

    private var rows: [StarredRow] {
        guard let mark = tab.mark else { return session.starred.entries.map { .device(MarkedItem($0)) } }
        var rows: [StarredRow] = []
        for group in model.accountLists(mark) {
            // An account with nothing in its list isn't shown by a heading of its own, unless it couldn't be read, which says so.
            if group.items.isEmpty && !group.failed && !group.loading { continue }
            let isCollapsed = collapsed.contains(group.id)
            rows.append(.chip(group, collapsed: isCollapsed))
            guard !isCollapsed else { continue }
            for (index, item) in group.items.enumerated() {
                rows.append(.server(groupId: group.id, mark: mark, item: item, isLast: index == group.items.count - 1 && group.next != nil))
            }
            if group.failed { rows.append(.status(groupId: group.id, text: "Couldn't load \(mark == .star ? "these stars" : "what's saved").", retry: true)) }
            if group.loading { rows.append(.loading(groupId: group.id)) }
        }
        return rows
    }

    var body: some View {
        let rows = self.rows
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if tabs.count > 1 { tabBar }
                if rows.isEmpty { empty }
                ForEach(rows) { row in
                    view(for: row)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                }
            }
            .padding(12)
            // Switching tabs, expanding a heading and new stars landing all slide the rows to where they now are.
            .animatedReorder(rows.map(\.id))
        }
        .reportsScroll()
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .barTitle("Starred")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.loadLists()
        }
        // (Not awaited in the refresh itself: letting go of the list would cancel what is being read.)
        .refreshable { await Task { await model.refresh() }.value }
    }

    @ViewBuilder private var empty: some View {
        if tab == .saved {
            ContentUnavailableView(
                "Nothing saved yet", systemImage: "bookmark",
                description: Text("Tap the bookmark on a post, event or media to keep it here. Only you can see what you save."))
        } else {
            ContentUnavailableView(
                "Nothing starred yet", systemImage: "star",
                description: Text("Tap the star on a post, event or media to keep it here."))
        }
    }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(spacing: 8) {
            ForEach(tabs, id: \.self) { tab in
                if let mark = tab.mark {
                    tabButton(tab, title: mark == .star ? "Server" : "Saved", count: "\(model.count(mark))" + (model.hasMore(mark) ? "+" : ""))
                } else {
                    tabButton(tab, title: deviceName, count: "\(session.starred.entries.count)")
                }
            }
            Spacer(minLength: 0)
        }
        .transition(.opacity)
    }

    private func tabButton(_ candidate: StarredTab, title: String, count: String) -> some View {
        let selected = tab == candidate
        return Button {
            withAnimation(Motion.smooth) { picked = candidate }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                Text(count)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(selected ? theme.onBar.opacity(0.25) : theme.anchor.opacity(0.2), in: Capsule())
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(selected ? theme.onBar : theme.text)
            .background(selected ? theme.bar : Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(count)
    }

    // MARK: Rows

    @ViewBuilder
    private func view(for row: StarredRow) -> some View {
        switch row {
        case .device(let item):
            MarkedItemRow(model: model, mark: .star, item: item).mediaScope("starred-device")
        case .chip(let group, let isCollapsed):
            AccountHeading(group: group, collapsed: isCollapsed) {
                withAnimation(Motion.smooth) {
                    if collapsed.contains(group.id) { collapsed.remove(group.id) } else { collapsed.insert(group.id) }
                }
            }
        case .server(let groupId, let mark, let item, let isLast):
            MarkedItemRow(model: model, mark: mark, item: item).mediaScope("starred-server:\(groupId)")
                // The last row of a list with more behind it reads on when it comes into view.
                .onAppear { if isLast { Task { await model.loadMore(groupId) } } }
        case .status(let groupId, let text, let retry):
            HStack {
                Label(text, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                if retry { Button("Retry") { Task { await model.retry(groupId) } } }
            }
            .padding(12)
        case .loading:
            ProgressView().frame(maxWidth: .infinity).padding()
        }
    }
}

/// An account's heading: its picture, name and server, and an arrow that folds its list away.
private struct AccountHeading: View {
    let group: StarredModel.AccountList
    let collapsed: Bool
    let toggle: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 10) {
                AvatarView(url: group.avatarURL, name: group.title, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.kind == .rellm ? group.title : "⇄ \(group.title)").font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(group.badge).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .rotationEffect(.degrees(collapsed ? -90 : 0))
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(theme.anchor.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.anchor.opacity(0.35)))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(group.title), \(group.badge)")
        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
        .accessibilityHint("Shows or hides its list")
    }
}

/// One thing starred or saved: a post, an event or a media item, read first if its list only named it.
struct MarkedItemRow: View {
    @ObservedObject var model: StarredModel
    /// Which list it is in.
    let mark: Mark
    let item: MarkedItem

    var body: some View {
        content.task(id: "\(model.revision)|\(item.id)") { await model.read(item) }
    }

    @ViewBuilder private var content: some View {
        switch model.detail(item) {
        case .post(let post): PostCard(post: post)
        case .event(let event): EventCard(event: event, calendar: EventCalendar())
        case .media(let media): MarkedMediaCard(item: media)
        case .gone: note("This isn't available any more", "questionmark.folder")
        // (What can never be read again -- its server gone, say -- mustn't strand its entry.)
        case .failed: note("Couldn't load this", "exclamationmark.triangle") { Task { await model.read(item, again: true) } }
        case nil: ProgressView().frame(maxWidth: .infinity).padding()
        }
    }

    private func note(_ text: String, _ symbol: String, retry: (() -> Void)? = nil) -> some View {
        HStack {
            Label(text, systemImage: symbol).foregroundStyle(.secondary)
            Spacer()
            if let retry { Button("Retry", action: retry) }
            Button("Remove", role: .destructive) { model.toggle(mark, item.markable, post: item.post) }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// A starred or saved media item, which opens where it stands: a track in the player, a video or picture over the whole screen.
struct MarkedMediaCard: View {
    let item: MediaItem
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var playback: PlaybackCenter
    @EnvironmentObject private var video: VideoCenter
    @Environment(\.mediaAuthorizer) private var authorizer
    @State private var viewing: MediaItem?
    @State private var editing: MediaEditTarget?

    var body: some View {
        SourceStyled(source: item.source) { style in
            MediaRow(item: item, showsSource: true, actions: MediaActions(item: item, edit: session.mediaEditTarget(for: item).map { target in { editing = target } }), open: open)
                .padding(12)
                .sourceCard(style, radius: 16)
        }
        .fullScreenCover(item: $viewing) { MediaGallery(items: [$0], start: $0) }
        .sheet(item: $editing) { MediaEditorSheet(target: $0) }
    }

    private func open(from frame: CGRect?) {
        guard !TabSwipeGuard.swallowsTap else { return }
        switch item.kind {
        case .audio: playback.play([item], startAt: 0, authorizer: authorizer)
        case .video: video.open(item, authorizer: authorizer, stopping: playback, from: frame)
        case .image: viewing = item
        case .other: break
        }
    }
}
