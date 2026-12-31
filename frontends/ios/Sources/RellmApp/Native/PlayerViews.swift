import SwiftUI

// The player's own views: the mini player over the navigation bar (audio), a video's small window, the full player with the queue, and the queue by itself (over a
// full-screen video). They play whatever `PlaybackCenter`'s queue says is current, track or video.

/// The track that is playing, above the navigation bar: cover, title, play/pause, close. Tap for the full player. (A video has a window of
/// its own, `VideoMiniWindow`, not this bar.)
struct MiniPlayer: View {
    @ObservedObject var playback: PlaybackCenter
    @Environment(\.appTheme) private var theme

    /// The cover is drawn with the playing entry's own account's tokens (not whichever account is active on the server).
    var body: some View { player.environment(\.mediaAuthorizer, playback.activeAuthorizer) }

    @ViewBuilder private var player: some View {
        if let item = playback.current, item.kind == .audio {
            HStack(spacing: 12) {
                MediaThumbnail(item: item).frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(playback.failed ? "Couldn't play this" : (item.byline ?? " ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button { playback.toggle() } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 40, height: 40)
                }
                .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
                Button { playback.stop() } label: {
                    Image(systemName: "xmark").font(.subheadline.weight(.semibold)).frame(width: 36, height: 40)
                }
                .accessibilityLabel("Stop, clear the queue and close the player")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(alignment: .bottom) {
                ProgressLine(position: playback.position, duration: playback.duration)
                .padding(.horizontal, 18)
                .offset(y: 1)
            }
            .contentShape(Rectangle())
            .onTapGesture { playback.showsFullPlayer = true }
            .accessibilityElement(children: .contain)
            .accessibilityHint("Opens the player and the queue")
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// A video with no post, viewer or player sheet to be in -- the queue went on to it, or it was left by whatever was showing it: a small
/// window over the page, only for as long as it takes to go to Picture in Picture. It stays where that can't be: a paused video, or a
/// device without it. The player's layer stays here while the video floats, hidden, for the system to draw from.
struct VideoMiniWindow: View {
    @ObservedObject var video: VideoCenter
    @ObservedObject var progress: VideoProgress
    let playback: PlaybackCenter
    /// Something is over the page where the window would be.
    var covered = false
    @Environment(\.scenePhase) private var scenePhase

    private var isShown: Bool { !video.isPictureInPicture && !covered }

    private struct Wish: Equatable {
        let id: String?
        let floats: Bool
    }

    var body: some View {
        if video.showsMiniWindow {
            ZStack(alignment: .bottom) {
                InlineVideoSurface(video: video, host: VideoCenter.playerHost)
                    .background(Color.black)
                    .contentShape(Rectangle())
                    .onTapGesture { video.expand() }
                    .accessibilityElement()
                    .accessibilityLabel(video.item?.title ?? "Video")
                    .accessibilityHint("Opens it full screen")
                    .accessibilityAddTraits(.isButton)
                HStack(spacing: 0) {
                    button(progress.isPlaying ? "pause.fill" : "play.fill", progress.isPlaying ? "Pause" : "Play") { video.togglePlay() }
                    Spacer(minLength: 0)
                    button("list.bullet", "Queue") { playback.showsFullPlayer = true }
                    button("xmark", "Close video") { video.close() }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
            }
            .frame(width: 208, height: 117)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(radius: 6, y: 2)
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
            // The window can only be opened from the front, by a layer that has had a moment on the screen.
            .task(id: Wish(id: video.item?.id, floats: progress.isPlaying && scenePhase == .active && !video.isPictureInPicture && video.presented == nil)) {
                while !Task.isCancelled, scenePhase == .active, !video.floatFromWindow() {
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 40, height: 40).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

private struct ProgressLine: View {
    let position: Double
    let duration: Double
    @Environment(\.appTheme) private var theme

    var body: some View {
        if duration > 0 {
            ProgressView(value: min(max(position, 0), duration), total: duration).progressViewStyle(.linear).tint(theme.anchor)
        }
    }
}

/// The full player: the cover or the video, scrubber, transport, credits, and the queue under them.
struct PlayerSheet: View {
    @ObservedObject var playback: PlaybackCenter
    @EnvironmentObject private var video: VideoCenter
    @EnvironmentObject private var session: NativeSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var scrubbing = false
    @State private var scrubPosition: Double = 0
    @State private var editMode = EditMode.inactive
    @State private var editing: MediaEditTarget?

    var body: some View {
        NavigationStack {
            List {
                if let item = playback.current {
                    Section {
                        VStack(spacing: 18) {
                            picture(item)
                            VStack(spacing: 4) {
                                Text(item.title).font(.title3.weight(.bold)).multilineTextAlignment(.center)
                                if let byline = item.byline { Text(byline).foregroundStyle(.secondary) }
                                if let marks = MarkButtons(media: item, spacing: 20) { marks.padding(.top, 6) }
                                if let route = item.postRoute {
                                    Button("View Post", systemImage: "text.bubble") {
                                        dismiss()
                                        session.showOverPages(route)
                                    }
                                    .font(.subheadline)
                                    .buttonStyle(.borderless)
                                    .padding(.top, 4)
                                }
                                if playback.failed { Text("This couldn't be played.").font(.footnote).foregroundStyle(.red) }
                            }
                            // (A video has its own scrubber, over the picture.)
                            if item.kind == .audio { scrubber }
                            transport
                            if !item.credits.isEmpty { creditsView(item) }
                        }
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .environment(\.mediaAuthorizer, playback.activeAuthorizer)
                    }
                }
                QueueSection(playback: playback, editMode: $editMode)
            }
            .listStyle(.plain)
            .environment(\.editMode, $editMode)
            .errorPopoverHost()
            .navigationTitle("Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let item = playback.current, let target = session.mediaEditTarget(for: item, preferring: playback.queue.current?.accountId) {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Edit Details", systemImage: "pencil") { editing = target }
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sheet(item: $editing) { MediaEditorSheet(target: $0) }
        .fullScreenCover(isPresented: video.presentation(in: .player)) {
            VideoViewer(center: video).environment(\.mediaAuthorizer, video.authorizer)
        }
        // (The queue emptied under it: nothing left to show.)
        .onChange(of: playback.current == nil) { _, empty in if empty { dismiss() } }
    }

    @ViewBuilder private func picture(_ item: MediaItem) -> some View {
        if item.kind == .video {
            ZStack {
                Color.black
                if video.item?.id == item.id, video.inlineHost == VideoCenter.playerHost {
                    if !video.hasPicture { MediaThumbnail(item: item, contentMode: .fit) }
                    InlineVideoSurface(video: video, host: VideoCenter.playerHost)
                    if video.presented == nil { InlineControls(item: item, expand: { video.expand() }, progress: video.progress) }
                } else {
                    MediaThumbnail(item: item, contentMode: .fit)
                    Button { playback.toggle() } label: {
                        Image(systemName: "play.circle.fill").font(.system(size: 54)).foregroundStyle(.white).shadow(radius: 4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Play")
                }
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        } else {
            MediaThumbnail(item: item)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 300)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .shadow(radius: 10, y: 4)
        }
    }

    private var scrubber: some View {
        VStack(spacing: 2) {
            Slider(
                value: Binding(
                    get: { scrubbing ? scrubPosition : min(playback.position, max(playback.duration, 1)) },
                    set: { scrubPosition = $0 }),
                in: 0...max(playback.duration, 1),
                onEditingChanged: { editing in
                    if editing { scrubPosition = playback.position }
                    else { playback.seek(to: scrubPosition) }
                    scrubbing = editing
                }
            )
            .disabled(playback.duration <= 0)
            .accessibilityLabel("Position")
            .accessibilityValue("\(TimeText.string(playback.position)) of \(TimeText.string(playback.duration))")
            HStack {
                Text(TimeText.string(scrubbing ? scrubPosition : playback.position))
                Spacer()
                Text(playback.duration > 0 ? TimeText.string(playback.duration) : "--:--")
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var transport: some View {
        HStack(spacing: 36) {
            Button { playback.previous() } label: { Image(systemName: "backward.fill").font(.title2) }
                .accessibilityLabel("Previous")
            Button { playback.toggle() } label: {
                Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 60))
            }
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
            Button { playback.next() } label: { Image(systemName: "forward.fill").font(.title2) }
                .disabled(!playback.hasNext)
                .accessibilityLabel("Next")
        }
        // (Several buttons in one list row each need a style of their own, or the row's tap presses them all.)
        .buttonStyle(.borderless)
        .tint(theme.anchor)
    }

    private func creditsView(_ item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(item.credits, id: \.label) { credit in
                HStack(alignment: .firstTextBaseline) {
                    Text(credit.label).font(.footnote).foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
                    Text(credit.value).font(.footnote)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The queue by itself, over a full-screen video or a gallery.
struct QueueSheet: View {
    @ObservedObject var playback: PlaybackCenter
    /// Another entry than the one playing was tapped, and starts.
    var onChoose: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var editMode = EditMode.inactive

    var body: some View {
        NavigationStack {
            List { QueueSection(playback: playback, editMode: $editMode, onChoose: onChoose) }
                .listStyle(.plain)
                .environment(\.editMode, $editMode)
                .navigationTitle("Queue")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The queue's rows: tap one to play it, hold and drag to reorder (or Edit, for handles), swipe to take it out.
private struct QueueSection: View {
    @ObservedObject var playback: PlaybackCenter
    @Binding var editMode: EditMode
    var onChoose: () -> Void = {}

    var body: some View {
        let entries = playback.queue.entries
        Section {
            if entries.isEmpty { Text("Nothing is queued.").foregroundStyle(.secondary) }
            ForEach(entries) { entry in
                row(entry, first: entry.id == entries.first?.id, last: entry.id == entries.last?.id)
            }
            .onMove { playback.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { offsets in
                // (By identity: taking out what is playing can change more than one row.)
                for id in offsets.compactMap({ entries.indices.contains($0) ? entries[$0].id : nil }) { playback.remove(id) }
            }
        } header: {
            HStack(spacing: 8) {
                Text("Queue").font(.headline).foregroundStyle(Color.primary)
                Text("\(entries.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityLabel(entries.count == 1 ? "1 item" : "\(entries.count) items")
                Spacer()
                if entries.count > 1 {
                    Button("Clear") { withAnimation { playback.clearQueue() } }
                        .accessibilityHint("Takes out everything but what is playing")
                    Button(editMode.isEditing ? "Done" : "Edit") { withAnimation { editMode = editMode.isEditing ? .inactive : .active } }
                        .accessibilityLabel(editMode.isEditing ? "Done editing the queue" : "Edit the queue")
                }
            }
            .buttonStyle(.borderless)
            .font(.subheadline)
            .textCase(nil)
        }
    }

    private func row(_ entry: PlaybackQueue.Entry, first: Bool, last: Bool) -> some View {
        Button {
            let isAnother = entry.id != playback.queue.currentId
            playback.choose(entry.id)
            if isAnother { onChoose() }
        } label: {
            QueueRow(entry: entry, isCurrent: entry.id == playback.queue.currentId, isPlaying: playback.isPlaying)
        }
        .buttonStyle(.plain)
        .environment(\.mediaAuthorizer, playback.authorizer(for: entry))
        .contextMenu {
            if !first { Button("Move Up", systemImage: "arrow.up") { withAnimation { playback.move(entry.id, by: -1) } } }
            if !last { Button("Move Down", systemImage: "arrow.down") { withAnimation { playback.move(entry.id, by: 1) } } }
            Button("Remove from Queue", systemImage: "minus.circle", role: .destructive) { withAnimation { playback.remove(entry.id) } }
        }
        .accessibilityActions {
            if !first { Button("Move Up") { playback.move(entry.id, by: -1) } }
            if !last { Button("Move Down") { playback.move(entry.id, by: 1) } }
        }
    }
}

private struct QueueRow: View {
    let entry: PlaybackQueue.Entry
    let isCurrent: Bool
    let isPlaying: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        let item = entry.item
        HStack(spacing: 12) {
            MediaThumbnail(item: item)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    if isCurrent {
                        Image(systemName: isPlaying ? "speaker.wave.2.fill" : "speaker.fill").font(.footnote)
                            .foregroundStyle(.white).padding(6).background(.black.opacity(0.5), in: Circle())
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.subheadline.weight(isCurrent ? .semibold : .regular)).lineLimit(1)
                    .foregroundStyle(isCurrent ? theme.anchor : Color.primary)
                if let byline = item.byline { Text(byline).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            Image(systemName: item.kind == .video ? "film" : "music.note").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.title, item.byline, item.kind == .video ? "video" : "audio"].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(isCurrent ? (isPlaying ? "Playing" : "Paused") : "")
    }
}

/// "Play Next" and "Add to Queue", for a track's or video's menu (nothing for anything else, or for what is playing).
struct QueueActions: View {
    let item: MediaItem
    /// The account whose My Media the item is listed in, if it is.
    var accountId: String?
    @EnvironmentObject private var playback: PlaybackCenter
    @Environment(\.mediaAuthorizer) private var authorizer

    var body: some View {
        if PlaybackQueue.accepts(item), playback.queue.currentId != item.id {
            Group {
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    playback.enqueue(item, .next, accountId: accountId, authorizer: authorizer)
                }
                Button("Add to Queue", systemImage: "text.badge.plus") {
                    playback.enqueue(item, .last, accountId: accountId, authorizer: authorizer)
                }
            }
            .menuGlyphs()
        }
    }
}

extension View {
    /// A menu's glyphs in the color of its words: the text's, or `color` (a destructive item's red). Without it they take the page's tint.
    func menuGlyphs(_ color: Color = .primary) -> some View { tint(color) }
}
