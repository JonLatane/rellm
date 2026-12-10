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
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable { await model.reload() }
        .onChange(of: session.book.feedContext) { _, _ in Task { await model.reload() } }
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
        .id(section)
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable { await model.reload() }
        .onChange(of: session.book.feedContext) { _, _ in Task { await model.reload() } }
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

// MARK: The list

/// The media of a `MediaModel`, laid out by its kind. Puts no scroll view of its own around itself.
struct MediaListContent: View {
    @ObservedObject var model: MediaModel
    /// My Media adds a delete/rename menu to every row.
    var manage: ((MediaItem) -> MediaManagement)?
    @EnvironmentObject private var playback: PlaybackCenter
    @EnvironmentObject private var video: VideoCenter
    @Environment(\.appTheme) private var theme
    /// The tokens this list's media is drawn with (an account's own, in its My Media): the queue it starts is played with them.
    @Environment(\.mediaAuthorizer) private var listAuthorizer
    @State private var viewing: MediaItem?
    @State private var searchText = ""

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            searchField
            if !model.failedHosts.isEmpty {
                Label("Couldn't load from \(model.failedHosts.joined(separator: ", "))", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            }
            content
            footer
        }
        .padding(.horizontal, 12)
        .task { await model.loadIfNeeded() }
        .fullScreenCover(item: $viewing) { item in
            // (Reads the model's items as they stand, so what loads while swiping in the gallery joins it.)
            ImageGallery(items: model.items.filter { $0.kind == .image }, start: item, hasMore: model.hasMore) {
                await model.loadMoreImages()
            }
        }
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12, alignment: .top)], spacing: 14) {
                ForEach(model.items) { item in
                    VideoCard(item: item, manage: manage?(item)) {
                        // (Not when the tap is the end of a swipe between tabs: the page moved with the finger.)
                        guard !TabSwipeGuard.swallowsTap else { return }
                        video.open(item, authorizer: listAuthorizer, stopping: playback)
                    }
                        .onAppear { Task { await model.loadMoreIfNeeded(after: item) } }
                }
            }
        case .image?:
            // A photo gallery: square tiles, each captioned with its title, author and (when several servers are merged) server.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6)], spacing: 6) {
                ForEach(model.items) { item in
                    ImageCell(item: item, showsServer: model.sources.count > 1, manage: manage?(item)) {
                        guard !TabSwipeGuard.swallowsTap else { return }
                        viewing = item
                    }
                        .onAppear { Task { await model.loadMoreIfNeeded(after: item) } }
                }
            }
        default:
            // Audio, and every kind mixed (My Media): rows.
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                MediaRow(item: item, manage: manage?(item)) { open(item, at: index) }
                    .onAppear { Task { await model.loadMoreIfNeeded(after: item) } }
            }
        }
    }

    private func open(_ item: MediaItem, at index: Int) {
        guard !TabSwipeGuard.swallowsTap else { return }
        switch item.kind {
        case .audio: playback.play(model.items, startAt: index, accountId: model.owner?.accountId, authorizer: listAuthorizer)
        case .video: video.open(item, authorizer: listAuthorizer, stopping: playback)
        case .image: viewing = item
        case .other:
            break
        }
    }

    @ViewBuilder
    private var footer: some View {
        if model.isLoading || !model.hasLoaded {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else if model.items.isEmpty {
            ContentUnavailableView(
                searchText.isEmpty ? "Nothing here yet" : "No matches", systemImage: model.fixedKind.map(MediaThumbnail.symbol) ?? "photo.on.rectangle",
                description: Text(searchText.isEmpty ? "Pull down to refresh." : "Try another search."))
        } else if !model.hasMore {
            Text("That's everything").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding()
        }
    }
}

/// What My Media can do with an item.
struct MediaManagement {
    var rename: () -> Void
    var delete: () -> Void
}

// MARK: Cells

private struct ManageMenu: View {
    let management: MediaManagement
    var body: some View {
        Menu {
            Button { management.rename() } label: { Label("Edit Details", systemImage: "pencil") }
            Button(role: .destructive) { management.delete() } label: { Label("Delete", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).frame(width: 36, height: 36).contentShape(Rectangle())
        }
        .accessibilityLabel("More")
    }
}

struct VideoCard: View {
    let item: MediaItem
    var manage: MediaManagement?
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: open) {
                MediaThumbnail(item: item)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        Image(systemName: "play.circle.fill").font(.system(size: 44)).symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.45)).shadow(radius: 4)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(item.title)")
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    if let byline = item.byline { Text(byline).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if let manage { ManageMenu(management: manage) }
            }
        }
    }
}

struct ImageCell: View {
    let item: MediaItem
    /// Whether to name the server (when more than one server's images are merged).
    var showsServer = false
    var manage: MediaManagement?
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
        .contextMenu {
            if let manage {
                Button { manage.rename() } label: { Label("Edit Details", systemImage: "pencil") }
                Button(role: .destructive) { manage.delete() } label: { Label("Delete", systemImage: "trash") }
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
    var manage: MediaManagement?
    let open: () -> Void
    @EnvironmentObject private var playback: PlaybackCenter
    @Environment(\.appTheme) private var theme
    @Environment(\.mediaAuthorizer) private var authorizer
    @State private var downloading = false
    @State private var downloadFailed = false
    @State private var exported: ExportedFile?
    @State private var lastExport: URL?

    var body: some View {
        HStack(spacing: 12) {
            Button {
                if item.kind == .other, let url = item.fileURL { Task { await download(url) } } else { open() }
            } label: {
                HStack(spacing: 12) {
                    MediaThumbnail(item: item)
                        .frame(width: 54, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay {
                            if item.kind == .audio, playback.current?.id == item.id {
                                Image(systemName: playback.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                                    .foregroundStyle(.white).padding(6).background(.black.opacity(0.5), in: Circle())
                            }
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            .foregroundStyle(playback.current?.id == item.id ? theme.accent : Color.primary)
                        if let byline = item.byline { Text(byline).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        Text("\(item.kind == .other ? "File" : item.kind.rawValue.capitalized) · \(ByteFormat.string(item.originalBytes))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if downloading { ProgressView() }
            if let manage { ManageMenu(management: manage) }
        }
        .sheet(item: $exported, onDismiss: removeExport) { file in ShareSheet(url: file.url) }
        .alert("Couldn't open the file", isPresented: $downloadFailed) { Button("OK", role: .cancel) {} }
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

/// Photos one at a time, swiping between them, with pinch to zoom and a details drawer.
struct ImageGallery: View {
    let items: [MediaItem]
    /// Whether the list the photos come from has more to load, and how to ask for it: swiping near the last one does.
    var hasMore = false
    var loadMore: () async -> Void = {}
    /// Bumped whenever the reader is near the end: the `.task` below runs the loading, so closing the gallery cancels it.
    @State private var demand = 0
    @State var selection: String
    @State private var showsDetails = false
    @Environment(\.dismiss) private var dismiss

    init(items: [MediaItem], start: MediaItem, hasMore: Bool = false, loadMore: @escaping () async -> Void = {}) {
        self.items = items
        self.hasMore = hasMore
        self.loadMore = loadMore
        _selection = State(initialValue: start.id)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            TabView(selection: $selection) {
                ForEach(items) { item in
                    ZoomableImage(item: item).tag(item.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .onChange(of: selection) { _, _ in loadMoreIfNearEnd() }
            // (Also when it opens on one of the last photos, and after each page lands: the reader may be at the end already.)
            .onChange(of: items.count) { _, _ in loadMoreIfNearEnd() }
            .onAppear { loadMoreIfNearEnd() }
            .task(id: demand) {
                guard demand > 0 else { return }
                await loadMore()
            }
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title) }
                    .accessibilityLabel("Close")
                Spacer()
                if let index = items.firstIndex(where: { $0.id == selection }), items.count > 1 {
                    Text("\(index + 1) / \(items.count)\(hasMore ? "+" : "")").font(.footnote.monospacedDigit())
                    Spacer()
                }
                if let current {
                    if current.visibility == .globalPublic, let url = current.fileURL {
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up").font(.title3) }
                    }
                    Button { withAnimation { showsDetails.toggle() } } label: { Image(systemName: "info.circle").font(.title3) }
                        .accessibilityLabel("Details")
                }
            }
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.white)
            .padding(16)
        }
        .overlay(alignment: .bottom) {
            if showsDetails, let current { MediaDetails(item: current).transition(.move(edge: .bottom)) }
        }
    }

    private var current: MediaItem? { items.first { $0.id == selection } }

    private func loadMoreIfNearEnd() {
        if hasMore, let index = items.firstIndex(where: { $0.id == selection }), index >= items.count - 3 { demand += 1 }
    }
}

private struct ZoomableImage: View {
    let item: MediaItem
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1

    var body: some View {
        Group {
            if let url = item.viewURL ?? item.fileURL {
                MediaImage(url: url) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFit()
                    case .failure: Label("Couldn't load this image", systemImage: "photo").foregroundStyle(.white)
                    default: ProgressView().tint(.white)
                    }
                }
            }
        }
        .scaleEffect(scale)
        .gesture(
            MagnifyGesture()
                .onChanged { scale = max(1, min(6, baseScale * $0.magnification)) }
                .onEnded { _ in
                    baseScale = scale
                    if scale < 1.05 { withAnimation { scale = 1; baseScale = 1 } }
                }
        )
        .onTapGesture(count: 2) { withAnimation { scale = scale > 1 ? 1 : 2.5; baseScale = scale } }
        .accessibilityLabel(item.title)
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
            row("Size", ByteFormat.string(item.originalBytes))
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
