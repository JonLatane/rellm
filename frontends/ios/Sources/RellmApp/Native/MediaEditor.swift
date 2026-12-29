import AVFoundation
import SwiftUI

/// A media item to edit, and the account to edit it as.
struct MediaEditTarget: Identifiable {
    let item: MediaItem
    let account: RellmAccount
    var id: String { item.id }
}

extension NativeSession {
    /// Who can edit `item`: its owner's account (`preferring` it, in that account's own My Media), or an admin of its server. Nil: nobody
    /// signed in here can.
    func mediaEditTarget(for item: MediaItem, preferring accountId: String? = nil) -> MediaEditTarget? {
        // (A file known only by its address -- another network's, a federated one -- isn't in any library of ours.)
        guard item.source.kind == .rellm, !item.id.hasPrefix("attachment/") else { return nil }
        let host = item.source.host
        let usable = book.rellm.filter { $0.enabled && !$0.needsPassword && $0.host.caseInsensitiveCompare(host) == .orderedSame }
        let account = usable.first { $0.id == accountId } ?? usable.first { $0.userId == item.authorId } ?? usable.first { isAdmin(accountId: $0.id) }
        return account.map { MediaEditTarget(item: item, account: $0) }
    }
}

@MainActor
private final class MediaEditorModel: ObservableObject {
    @Published var draft: MediaDraft?
    @Published private(set) var loadError: String?
    @Published private(set) var saveError: String?
    @Published private(set) var deleteError: String?
    @Published private(set) var isSaving = false
    @Published private(set) var deleting: Rellm_MediaConversion?
    /// One write at a time: the server reads an item's stored versions and writes the list back for a save and for a version's deletion
    /// alike, so the two at once could bring a deleted file's entry back.
    var isBusy: Bool { isSaving || deleting != nil }

    func load(_ target: MediaEditTarget, session: NativeSession) async {
        guard draft == nil else { return }
        loadError = nil
        guard let data = session.dataSource(host: target.account.host, account: target.account.id) else { loadError = "Couldn't load"; return }
        do {
            guard let media = try await data.mediaToEdit(id: target.item.mediaId) else { loadError = "This item isn't on the server any more."; return }
            draft = MediaDraft(media)
        } catch {
            if !Task.isCancelled { loadError = Self.message(error) }
        }
    }

    /// The saved item, or nil (`saveError` says why).
    func save(_ target: MediaEditTarget, session: NativeSession) async -> MediaItem? {
        guard let draft, !isBusy, let data = session.dataSource(host: target.account.host, account: target.account.id) else { return nil }
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            return MediaAdapter(endpoint: data.endpoint).item(try await data.updateMedia(draft.request))
        } catch {
            saveError = Self.message(error)
            return nil
        }
    }

    func delete(_ version: StoredVersion, _ target: MediaEditTarget, session: NativeSession) async -> MediaItem? {
        guard !isBusy, let data = session.dataSource(host: target.account.host, account: target.account.id) else { return nil }
        deleting = version.conversion
        deleteError = nil
        defer { deleting = nil }
        do {
            let media = try await data.deleteMediaVersion(id: target.item.mediaId, version.conversion)
            draft?.rebase(media)
            return MediaAdapter(endpoint: data.endpoint).item(media)
        } catch {
            deleteError = Self.message(error)
            return nil
        }
    }

    private static func message(_ error: Error) -> String {
        if let error = error as? RPCError {
            if let known = MediaDraft.message(forCode: error.message) { return known }
            if error.isPermissionDenial { return "This account can't edit this item." }
        }
        return FeedFailure.message(for: error)
    }
}

/// Plays bits of the file being edited: how long it is, the frame at a time, and what a preview range sounds like.
@MainActor
private final class ClipPlayer: ObservableObject {
    /// Milliseconds (0 until known).
    @Published private(set) var duration: UInt64 = 0
    @Published private(set) var isPlaying = false
    let layer = AVPlayerLayer()
    private var player: AVPlayer?
    private var stopTask: Task<Void, Never>?

    func load(_ url: URL) async {
        guard player == nil else { return }
        let asset = AVURLAsset(url: url)
        guard let length = try? await asset.load(.duration), length.isNumeric, length.seconds > 0, length.seconds < 1_000_000, !Task.isCancelled,
              player == nil else { return }
        let made = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        player = made
        layer.player = made
        duration = UInt64(length.seconds * 1000)
    }

    func show(_ milliseconds: UInt64) {
        stop()
        player?.seek(to: Self.time(milliseconds), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func play(from start: UInt64, to end: UInt64) {
        guard let player, end > start else { return }
        stop()
        isPlaying = true
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        stopTask = Task { [weak self] in
            await player.seek(to: Self.time(start), toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled else { return }
            player.play()
            // (By the file's own clock, so a stall doesn't cut the range short.)
            while !Task.isCancelled, player.currentTime() < Self.time(end), player.currentItem?.status != .failed {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        stopTask?.cancel()
        stopTask = nil
        player?.pause()
        if isPlaying { isPlaying = false }
    }

    private static func time(_ milliseconds: UInt64) -> CMTime { CMTime(value: CMTimeValue(milliseconds), timescale: 1000) }
}

/// Everything the owner (or an admin) can change about a media item: its name and description, credits and tags, who can see it, its preview
/// times and cover art, and the copies the server stores of it -- the web app's media editor as a form.
struct MediaEditorSheet: View {
    let target: MediaEditTarget
    /// Called with the item as it is now, after a save or a stored copy's deletion.
    var onChanged: (MediaItem) -> Void = { _ in }
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var playback: PlaybackCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @StateObject private var model = MediaEditorModel()
    @StateObject private var clip = ClipPlayer()
    @FocusState private var focused: MediaCreditField?
    @State private var confirmsDiscard = false
    @State private var choosingCover = false
    @State private var showsVersions = false
    @State private var deletingVersion: StoredVersion?

    private var canSave: Bool { model.draft.map { $0.fieldErrors.isEmpty && !model.isBusy } ?? false }
    private var hasChanges: Bool { model.draft?.hasChanges ?? false }
    private var authorizer: MediaAuthorizer { session.mediaAuthorizer(for: target.account) }

    var body: some View {
        NavigationStack {
            Group {
                if let draft = Binding($model.draft) {
                    form(draft).disabled(model.isSaving)
                } else if let error = model.loadError {
                    ContentUnavailableView {
                        Label("Couldn't open this for editing", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Try Again") { Task { await model.load(target, session: session) } }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Edit Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasChanges { confirmsDiscard = true } else { dismiss() } }
                        .disabled(model.isBusy)
                        .confirmationDialog("Discard your changes?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                            Button("Discard Changes", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.isSaving { ProgressView() } else { Button("Save", action: save).disabled(!canSave) }
                }
            }
        }
        .interactiveDismissDisabled(hasChanges || model.isBusy)
        .environment(\.mediaAuthorizer, authorizer)
        .task { await model.load(target, session: session) }
        // The file is read with this account's own token, which may only arrive after the pin below asks for it.
        .task(id: clipURL) { if let clipURL { await clip.load(clipURL) } }
        .onAppear { session.pinMediaAccount(target.account.id) }
        .onDisappear {
            clip.stop()
            session.unpinMediaAccount(target.account.id)
        }
    }

    private var clipURL: URL? {
        guard target.item.kind == .audio || target.item.kind == .video, let url = target.item.fileURL else { return nil }
        return authorizer.authorize(url)
    }

    private func save() {
        clip.stop()
        Task {
            guard let saved = await model.save(target, session: session) else { return }
            changed(saved)
            dismiss()
        }
    }

    private func changed(_ item: MediaItem) {
        playback.itemUpdated(item)
        onChanged(item)
    }

    private func form(_ draft: Binding<MediaDraft>) -> some View {
        Form {
            if let error = model.saveError {
                Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }
            Section("Name") { TextField("Name", text: draft.name) }
            credits(draft)
            Section("Description") { TextField("Description", text: draft.description, axis: .vertical).lineLimit(3...10) }
            Section {
                Picker("Visibility", selection: draft.visibility) {
                    if draft.wrappedValue.visibility == nil { Text("Unchanged").tag(MediaVisibility?.none) }
                    ForEach(MediaVisibility.allCases) { Text($0.label).tag(MediaVisibility?.some($0)) }
                }
            } footer: {
                if let visibility = draft.wrappedValue.visibility { Text(visibility.summary) }
            }
            if draft.wrappedValue.isAudio { coverArt(draft) }
            if clip.duration > MediaDraft.step {
                if draft.wrappedValue.isVideo { videoFrame(draft) }
                if draft.wrappedValue.isAudioOrVideo { previewRange(draft) }
            }
            storedVersions(draft.wrappedValue)
        }
        // (On the form, not its section: a modifier on a section is put on every one of its rows.)
        .sheet(isPresented: $choosingCover) {
            MediaChooserSheet(account: target.account, choice: .coverArt, currentMediaId: draft.wrappedValue.coverArtMediaId) {
                draft.wrappedValue.coverArtMediaId = $0.mediaId
            }
        }
    }

    // MARK: Credits

    private func credits(_ draft: Binding<MediaDraft>) -> some View {
        let errors = draft.wrappedValue.fieldErrors
        return Section("Credits") {
            ForEach(draft.wrappedValue.shownFields) { field in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(field.label).foregroundStyle(.secondary).frame(width: 92, alignment: .leading).accessibilityHidden(true)
                        TextField(field.placeholder, text: Binding(get: { draft.wrappedValue.text(field) }, set: { draft.wrappedValue.set(field, $0) }))
                            .focused($focused, equals: field)
                            .keyboardType(field.style == .bpm ? .decimalPad : .default)
                            .textInputAutocapitalization(field.style == .key ? .sentences : .words)
                            .autocorrectionDisabled()
                            .accessibilityLabel(field.label)
                    }
                    if let error = errors[field] { Text(error).font(.footnote).foregroundStyle(.red) }
                }
            }
            if !draft.wrappedValue.addableFields.isEmpty {
                Menu {
                    ForEach(draft.wrappedValue.addableFields) { field in
                        Button(field.label) {
                            withAnimation { draft.wrappedValue.open(field) }
                            // (Once the row is there to take it.)
                            Task { focused = field }
                        }
                    }
                } label: {
                    Label("Add Credit", systemImage: "plus.circle.fill")
                }
            }
        }
    }

    // MARK: Cover art

    private func coverArt(_ draft: Binding<MediaDraft>) -> some View {
        Section("Cover Art") {
            if let id = draft.wrappedValue.coverArtMediaId {
                MediaIdImage(host: target.account.host, mediaId: id, size: "medium")
                    .frame(width: 120, height: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Cover art")
            }
            Button(draft.wrappedValue.coverArtMediaId == nil ? "Choose Image…" : "Choose Another Image…", systemImage: "photo") { choosingCover = true }
            if draft.wrappedValue.coverArtMediaId != nil {
                Button("Remove Cover Art", systemImage: "trash", role: .destructive) { draft.wrappedValue.coverArtMediaId = nil }
            }
        }
    }

    // MARK: Preview times

    private func videoFrame(_ draft: Binding<MediaDraft>) -> some View {
        Section {
            InlineVideoSurface(layer: clip.layer)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .listRowInsets(EdgeInsets())
                .accessibilityHidden(true)
                .onAppear { clip.show(draft.wrappedValue.shownVideoPreviewTime(duration: clip.duration)) }
            timeSlider("Preview Frame", draft.wrappedValue.shownVideoPreviewTime(duration: clip.duration)) { draft.wrappedValue.videoPreviewTime = $0 }
        } header: {
            Text("Video Preview")
        } footer: {
            Text("The still shown before the video plays.")
        }
    }

    private func previewRange(_ draft: Binding<MediaDraft>) -> some View {
        let start = draft.wrappedValue.shownPreviewStart(duration: clip.duration)
        let end = draft.wrappedValue.shownPreviewEnd(duration: clip.duration)
        return Section {
            timeSlider("Start", start) { draft.wrappedValue.setPreviewStart($0, duration: clip.duration) }
            timeSlider("End", end) { draft.wrappedValue.setPreviewEnd($0, duration: clip.duration) }
            Button(clip.isPlaying ? "Stop" : "Play This Part", systemImage: clip.isPlaying ? "stop.fill" : "play.fill") {
                if clip.isPlaying { clip.stop() } else {
                    playback.pause()
                    clip.play(from: start, to: end)
                }
            }
        } header: {
            Text("Unlicensed Preview")
        } footer: {
            Text("What people without a license hear or see when the visibility is Licensed.")
        }
    }

    private func timeSlider(_ label: String, _ value: UInt64, set: @escaping (UInt64) -> Void) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                Text(MediaDraft.formatTime(value)).monospacedDigit().foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: {
                        let time = UInt64(max($0, 0))
                        // (The slider also writes back its own value as it is laid out; that isn't a choice.)
                        guard time != value else { return }
                        set(time)
                        clip.show(time)
                    }),
                in: 0...Double(clip.duration), step: Double(MediaDraft.step))
                .accessibilityLabel(label)
                .accessibilityValue(MediaDraft.formatTime(value))
        }
    }

    // MARK: Stored versions

    @ViewBuilder private func storedVersions(_ draft: MediaDraft) -> some View {
        let versions = draft.versions
        if !versions.isEmpty {
            Section {
                DisclosureGroup(isExpanded: $showsVersions) {
                    ForEach(Array(versions.enumerated()), id: \.element.id) { index, version in
                        HStack(spacing: 10) {
                            Circle().fill(color(index)).frame(width: 10, height: 10).accessibilityHidden(true)
                            Text(version.label)
                            Spacer()
                            Text(ByteFormat.string(version.bytes)).monospacedDigit().foregroundStyle(.secondary)
                            if model.deleting == version.conversion {
                                ProgressView().frame(width: 30)
                            } else {
                                Button("Delete \(version.label)", systemImage: "trash", role: .destructive) { deletingVersion = version }
                                    .labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 30)
                                    // (The server keeps the last copy: deleting that is deleting the item.)
                                    .disabled(versions.count < 2 || model.isBusy)
                                    // (On the button, not the form: the system points the confirmation at the view it is attached to.)
                                    .confirmationDialog(
                                        "Delete this version?",
                                        isPresented: Binding(get: { deletingVersion?.id == version.id }, set: { if !$0 { deletingVersion = nil } }),
                                        titleVisibility: .visible
                                    ) {
                                        Button("Delete \(version.label) (\(ByteFormat.string(version.bytes)))", role: .destructive) {
                                            deletingVersion = nil
                                            Task { if let item = await model.delete(version, target, session: session) { changed(item) } }
                                        }
                                    } message: {
                                        Text(version.conversion == .original
                                            ? "This is the file as it was uploaded. Only the smaller copies will be left. This can't be undone."
                                            : "It's deleted from the server right away. This can't be undone.")
                                    }
                            }
                        }
                        .accessibilityElement(children: .contain)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(versions.count == 1 ? "1 version" : "\(versions.count) versions")
                            Spacer()
                            Text(ByteFormat.string(StoredVersion.totalBytes(versions))).foregroundStyle(.secondary)
                        }
                        sizeBar(versions)
                    }
                }
                if let error = model.deleteError { Text(error).font(.footnote).foregroundStyle(.red) }
            } header: {
                Text("Stored Versions")
            } footer: {
                Text("Every copy counts toward the owner's storage.")
            }
        }
    }

    /// One bar, cut in proportion to each version's bytes, largest first.
    private func sizeBar(_ versions: [StoredVersion]) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(Array(zip(versions.indices, StoredVersion.shares(versions))), id: \.0) { index, share in
                    color(index).frame(width: geometry.size.width * share)
                }
            }
        }
        .frame(height: 12)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    /// The web app's two alternating colors.
    private func color(_ index: Int) -> Color { index.isMultiple(of: 2) ? theme.anchor : theme.navAnchor }
}
