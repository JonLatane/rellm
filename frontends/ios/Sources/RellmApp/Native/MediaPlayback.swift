import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI

/// Plays audio -- one queue, one player, for the whole app -- and shows what is playing as a mini player over the
/// navigation bar, a full player sheet, and the lock screen's controls. (Video plays in its own full-screen view.)
@MainActor
final class PlaybackCenter: ObservableObject {
    @Published private(set) var queue: [MediaItem] = []
    @Published private(set) var index: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var failed = false
    /// Seconds into the track, and its length (0 until known).
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var showsFullPlayer = false
    /// Called as a track is about to start (the video player ends itself).
    var willStart: (() -> Void)?

    /// The tokens private media needs, kept current by the root view.
    @Published var authorizer = MediaAuthorizer() {
        didSet { if authorizer != oldValue { reauthorizeCurrent() } }
    }
    /// The account the queue's media belongs to when it was started from one account's My Media (nil: the server's active
    /// account, i.e. `authorizer`), and the tokens for such accounts, kept current by the root view.
    @Published private(set) var queueAccountId: String?
    @Published var accountAuthorizers: [String: MediaAuthorizer] = [:] {
        didSet {
            guard let id = queueAccountId else { return }
            // Once the account has tokens of its own the starting ones are never needed again: were the account signed out
            // later, they must not come back as a fallback.
            if accountAuthorizers[id] != nil { queueAuthorizer = nil }
            if accountAuthorizers != oldValue { reauthorizeCurrent() }
        }
    }
    /// What the queue's account's media was being drawn with when it was started (the caller's own authorizer), used until the
    /// root view has the account's pinned tokens -- so the first request is never made as some other account.
    private var queueAuthorizer: MediaAuthorizer?
    /// The tokens for the current queue's media, covers included: the queue account's own when it has one, never another
    /// account's (an empty set -- no token -- rather than the server's active account's when nothing better is known).
    var activeAuthorizer: MediaAuthorizer {
        guard let id = queueAccountId else { return authorizer }
        return accountAuthorizers[id] ?? queueAuthorizer ?? MediaAuthorizer()
    }
    /// The URL (token included) the current item was opened with.
    private var loadedURL: URL?

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?
    private var commandsInstalled = false

    var current: MediaItem? {
        guard let index, queue.indices.contains(index) else { return nil }
        return queue[index]
    }

    var hasNext: Bool { index.map { $0 + 1 < queue.count } ?? false }
    var hasPrevious: Bool { index.map { $0 > 0 } ?? false }

    // MARK: Controls

    /// Plays `items` from `start`. Non-audio items in the list are skipped over.
    func play(_ items: [MediaItem], startAt start: Int, accountId: String? = nil, authorizer queueAuthorizer: MediaAuthorizer? = nil) {
        let audio = items.enumerated().filter { $0.element.kind == .audio }
        guard let first = audio.first(where: { $0.offset >= start }) ?? audio.first else { return }
        // One thing plays at a time: a video (one in Picture in Picture too) ends when a track starts.
        willStart?()
        queueAccountId = accountId
        if let accountId, accountAuthorizers[accountId] == nil {
            self.queueAuthorizer = queueAuthorizer ?? self.queueAuthorizer
        } else {
            self.queueAuthorizer = nil
        }
        queue = audio.map(\.element)
        load(at: audio.firstIndex { $0.offset == first.offset } ?? 0)
        showsFullPlayer = false
    }

    func toggle() {
        guard let player else { return }
        if isPlaying { player.pause() } else {
            if failed, let index { load(at: index) } else { player.play() }
        }
    }

    func next() {
        guard let index, index + 1 < queue.count else { return }
        load(at: index + 1)
    }

    func previous() {
        guard let index else { return }
        // Past the first few seconds, "previous" restarts the track, as everywhere.
        if position > 3 || index == 0 { seek(to: 0) } else { load(at: index - 1) }
    }

    func seek(to seconds: Double) {
        guard let player else { return }
        let target = CMTime(seconds: max(0, min(seconds, duration > 0 ? duration : seconds)), preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        position = target.seconds
        updateNowPlaying()
    }

    func stop() {
        teardown()
        queueAccountId = nil
        queueAuthorizer = nil
        queue = []
        index = nil
        isPlaying = false
        failed = false
        position = 0
        duration = 0
        showsFullPlayer = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Loading

    /// A token lasts 15 minutes and rides in the item's URL, so a longer track (or a seek, or a retry after a failure) would
    /// be refused: when the tokens are renewed, reopen the current item with the new one, at the same place.
    private func reauthorizeCurrent() {
        guard let index, queue.indices.contains(index), let url = queue[index].fileURL else { return }
        guard activeAuthorizer.authorize(url) != loadedURL else { return }
        load(at: index, startAt: position, autoplay: isPlaying || failed)
    }

    private func load(at newIndex: Int, startAt start: Double = 0, autoplay: Bool = true) {
        guard queue.indices.contains(newIndex), let url = queue[newIndex].fileURL else { return }
        teardown()
        index = newIndex
        failed = false
        position = start
        duration = 0
        isBuffering = true
        configureSession()
        installCommandsIfNeeded()

        // The token goes in at the moment the file is asked for (it expires, so it is never kept in the model).
        let authorized = activeAuthorizer.authorize(url)
        loadedURL = authorized
        let item = AVPlayerItem(url: authorized)
        let player = AVPlayer(playerItem: item)
        self.player = player
        if start > 0 { player.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor [weak self] in
                guard let self, self.player?.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.isBuffering = false
                    let length = item.duration.seconds
                    self.duration = length.isFinite ? length : 0
                    self.updateNowPlaying()
                case .failed:
                    self.isBuffering = false
                    self.failed = true
                    self.isPlaying = false
                default: break
                }
            }
        }
        rateObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor [weak self] in
                guard let self, self.player === player else { return }
                self.isPlaying = player.timeControlStatus != .paused
                self.isBuffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                self.updateNowPlaying()
            }
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                // Not a position queued for a track that has since been replaced.
                guard let self, self.player === player, time.seconds.isFinite else { return }
                self.position = time.seconds
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                // The end of the track that is playing, not of one already switched away from.
                guard let self, self.player?.currentItem === item else { return }
                if self.hasNext { self.next() } else {
                    self.isPlaying = false
                    self.seek(to: 0)
                    self.player?.pause()
                }
            }
        }
        if autoplay { player.play() }
        updateNowPlaying()
    }

    private func teardown() {
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        statusObservation = nil
        rateObservation = nil
        player?.pause()
        player = nil
    }

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    // MARK: Lock screen

    private func installCommandsIfNeeded() {
        guard !commandsInstalled else { return }
        commandsInstalled = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in if self?.isPlaying == false { self?.toggle() } }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in if self?.isPlaying == true { self?.toggle() } }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let item = current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let byline = item.byline { info[MPMediaItemPropertyArtist] = byline }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

/// "3:07", "1:02:03".
enum TimeText {
    static func string(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }
}

/// A still for a media item: its thumbnail, or a glyph for its kind.
struct MediaThumbnail: View {
    let item: MediaItem
    var contentMode: ContentMode = .fill
    @Environment(\.appTheme) private var theme

    var body: some View {
        ZStack {
            theme.wash
            if let url = item.thumbnailURL {
                MediaImage(url: url) { phase in
                    switch phase {
                    case .success(let image): image.resizable().aspectRatio(contentMode: contentMode)
                    default: glyph
                    }
                }
            } else {
                glyph
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private var glyph: some View {
        Image(systemName: Self.symbol(item.kind)).font(.title2).foregroundStyle(theme.accent.opacity(0.7))
    }

    static func symbol(_ kind: MediaKind) -> String {
        switch kind {
        case .video: return "film"
        case .audio: return "music.note"
        case .image: return "photo"
        case .other: return "doc"
        }
    }
}

// MARK: Audio player UI

/// What is playing, above the navigation bar: cover, title, play/pause, close. Tap for the full player.
struct AudioMiniPlayer: View {
    @ObservedObject var playback: PlaybackCenter
    @Environment(\.appTheme) private var theme

    /// The cover is drawn with the playing queue's own account's tokens (not whichever account is active on the server).
    var body: some View { player.environment(\.mediaAuthorizer, playback.activeAuthorizer) }

    @ViewBuilder private var player: some View {
        if let item = playback.current {
            HStack(spacing: 12) {
                MediaThumbnail(item: item)
                    .frame(width: 44, height: 44)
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
                .accessibilityLabel("Stop and close the player")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(alignment: .bottom) {
                if playback.duration > 0 {
                    ProgressView(value: min(playback.position, playback.duration), total: playback.duration)
                        .progressViewStyle(.linear)
                        .tint(theme.accent)
                        .padding(.horizontal, 18)
                        .offset(y: 1)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { playback.showsFullPlayer = true }
            .accessibilityElement(children: .contain)
            .accessibilityHint("Opens the player")
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// The full audio player: big cover, scrubber, transport, and the queue.
struct AudioPlayerSheet: View {
    @ObservedObject var playback: PlaybackCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var scrubbing = false
    @State private var scrubPosition: Double = 0

    var body: some View { sheet.environment(\.mediaAuthorizer, playback.activeAuthorizer) }

    private var sheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let item = playback.current {
                        MediaThumbnail(item: item)
                            .aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: 320)
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                            .shadow(radius: 10, y: 4)
                        VStack(spacing: 4) {
                            Text(item.title).font(.title3.weight(.bold)).multilineTextAlignment(.center)
                            if let byline = item.byline { Text(byline).foregroundStyle(.secondary) }
                            if playback.failed { Text("This couldn't be played.").font(.footnote).foregroundStyle(.red) }
                        }
                        scrubber
                        transport
                        if !item.credits.isEmpty { creditsView(item) }
                    }
                    if playback.queue.count > 1 { queueView }
                }
                .padding(20)
            }
            .navigationTitle("Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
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
        .buttonStyle(.plain)
        .foregroundStyle(theme.accent)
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

    private var queueView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Up Next").font(.headline)
            ForEach(Array(playback.queue.enumerated()), id: \.element.id) { index, item in
                Button {
                    playback.play(playback.queue, startAt: index, accountId: playback.queueAccountId)
                    playback.showsFullPlayer = true
                } label: {
                    HStack {
                        Image(systemName: index == playback.index ? "speaker.wave.2.fill" : "music.note").frame(width: 24)
                            .foregroundStyle(index == playback.index ? theme.accent : .secondary)
                        VStack(alignment: .leading) {
                            Text(item.title).lineLimit(1)
                            if let byline = item.byline { Text(byline).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Video

/// The one video that is open: owns the player and the system player controller *outside* any view, so the video survives
/// its viewer closing -- which is what lets Picture in Picture (started from the player's own button, or by the system when
/// the app goes to the Home Screen or another app mid-play) carry on while the viewer is gone, and the PiP window's "restore"
/// button bring the viewer back at the same moment, as the web app's miniplayer / viewer pair does.
@MainActor
final class VideoCenter: NSObject, ObservableObject, @preconcurrency AVPlayerViewControllerDelegate {
    /// The video whose viewer is on screen (the full-screen cover binds to this).
    @Published var presented: MediaItem?
    @Published private(set) var isPictureInPicture = false
    /// Set while a sheet that can start a video (My Media) is up: a full-screen cover can't be presented from under a sheet, so
    /// the sheet presents it itself (`presentation(inSheet:)`) for as long as it is.
    @Published var sheetUp = false

    private(set) var item: MediaItem?
    private(set) var authorizer = MediaAuthorizer()
    let controller = AVPlayerViewController()
    private var player: AVPlayer?
    private var progressObserver: Any?
    private var restoringFromPiP = false
    /// Where each video got to (seconds), so one picks up where it was left. Kept on the device only.
    private let positions = VideoPositions()

    override init() {
        super.init()
        controller.delegate = self
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.videoGravity = .resizeAspect
    }

    /// The binding a full-screen cover shows the viewer with: the app's root one, or -- while a sheet is up -- the sheet's.
    func presentation(inSheet: Bool) -> Binding<MediaItem?> {
        Binding(
            get: { self.sheetUp == inSheet ? self.presented : nil },
            set: { if $0 == nil, self.sheetUp == inSheet { self.presented = nil } })
    }

    /// Opens `item` in the viewer. The same video that is already open (in PiP, say) just comes back.
    func open(_ item: MediaItem, authorizer: MediaAuthorizer, stopping audio: PlaybackCenter) {
        if self.item?.id == item.id, player != nil {
            presented = item
            return
        }
        guard let url = item.fileURL else { return }
        close()
        audio.stop()
        self.item = item
        self.authorizer = authorizer
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)

        let avItem = AVPlayerItem(url: authorizer.authorize(url))
        // The system's controls, lock screen and PiP window show the title.
        let title = AVMutableMetadataItem()
        title.identifier = .commonIdentifierTitle
        title.value = item.title as NSString
        title.extendedLanguageTag = "und"
        avItem.externalMetadata = [title]
        let made = AVPlayer(playerItem: avItem)
        // Keep going when the screen is off or the app is behind another (PiP, AirPlay).
        made.allowsExternalPlayback = true
        made.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        player = made
        controller.player = made
        if let start = positions.position(for: item.id) {
            made.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        // (A sample belongs to the video it was taken from: one queued just before another video opens is dropped, not saved as
        // the new video's place.)
        let openedId = item.id
        progressObserver = made.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, self.player === made, self.item?.id == openedId else { return }
                self.remember(time.seconds)
            }
        }
        presented = item
        made.play()
    }

    /// Ends the video: the viewer closes, PiP (if on) goes away and the place is remembered.
    func close() {
        if let player, let item, let progressObserver {
            remember(player.currentTime().seconds, of: item, duration: player.currentItem?.duration.seconds)
            player.removeTimeObserver(progressObserver)
        }
        progressObserver = nil
        player?.pause()
        controller.player = nil
        player = nil
        item = nil
        presented = nil
        isPictureInPicture = false
        restoringFromPiP = false
    }

    /// The viewer's close button: with the video playing and PiP on, closing just hides the viewer; otherwise it ends the video.
    func dismissViewer() {
        if isPictureInPicture { presented = nil } else { close() }
    }

    private func remember(_ seconds: Double) {
        guard let item else { return }
        remember(seconds, of: item, duration: player?.currentItem?.duration.seconds)
    }

    private func remember(_ seconds: Double, of item: MediaItem, duration: Double?) {
        guard seconds.isFinite else { return }
        positions.set(seconds, duration: duration, for: item.id)
    }

    // MARK: AVPlayerViewControllerDelegate

    func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        isPictureInPicture = true
    }

    func playerViewControllerDidStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        // Started with the player's own button while the app is in use: the video has shrunk into the PiP window and the viewer
        // gets out of the way (as the miniplayer takes a video off its page). Started by the system as the app goes to the
        // background, the viewer stays, so coming back finds the video where it was. (Only once it has really started: a PiP
        // that fails leaves the viewer as it was.)
        if UIApplication.shared.applicationState == .active { presented = nil }
    }

    func playerViewController(_ playerViewController: AVPlayerViewController, failedToStartPictureInPictureWithError error: Error) {
        isPictureInPicture = false
        if item != nil { presented = item }
    }

    func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        isPictureInPicture = false
        if restoringFromPiP { restoringFromPiP = false; return }
        // The PiP window's close button (or the video ending there) with the viewer not on screen -- or with the app still in the
        // background, where an automatic PiP's viewer is only waiting: the video is done. With the app back in front and the
        // viewer up, PiP ended by coming back to the app, and the video carries on in the viewer.
        if presented == nil || UIApplication.shared.applicationState == .background { close() }
    }

    func playerViewController(
        _ playerViewController: AVPlayerViewController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        restoringFromPiP = true
        presented = item
        // The viewer needs a moment to be on screen before the PiP window flies back into it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { completionHandler(true) }
    }

    func playerViewControllerShouldAutomaticallyDismissAtPictureInPictureStart(_ playerViewController: AVPlayerViewController) -> Bool { false }
}

/// Where each video was left, in UserDefaults (nothing leaves the device).
struct VideoPositions {
    private let key = "videoPositions"
    private let limit = 200

    func position(for id: String) -> Double? {
        guard let entry = (UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]])?[id], entry.count == 2 else { return nil }
        return entry[0] > 5 ? entry[0] : nil
    }

    func set(_ seconds: Double, duration: Double?, for id: String) {
        var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]]) ?? [:]
        // Within the last stretch (or unknown length and near the start) a video counts as watched: it starts over next time.
        if let duration, duration.isFinite, duration > 0, seconds > duration - 10 { all[id] = nil } else {
            all[id] = [seconds, Date().timeIntervalSince1970]
        }
        if all.count > limit {
            let oldest = all.sorted { $0.value[1] < $1.value[1] }.prefix(all.count - limit)
            for (stale, _) in oldest { all[stale] = nil }
        }
        UserDefaults.standard.set(all, forKey: key)
    }
}

/// The system player controller (controls, AirPlay, PiP, speed, captions) as a SwiftUI view. The controller itself belongs to
/// `VideoCenter`, so it outlives this view.
private struct SystemVideoPlayer: UIViewControllerRepresentable {
    let controller: AVPlayerViewController

    func makeUIViewController(context: Context) -> UIViewController {
        let host = UIViewController()
        host.view.backgroundColor = .black
        attach(controller, to: host)
        return host
    }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        if controller.parent !== host { attach(controller, to: host) }
    }

    private func attach(_ controller: AVPlayerViewController, to host: UIViewController) {
        if controller.parent != nil {
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
        }
        host.addChild(controller)
        controller.view.frame = host.view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.addSubview(controller.view)
        controller.didMove(toParent: host)
    }

    static func dismantleUIViewController(_ host: UIViewController, coordinator: ()) {
        // The controller is kept by `VideoCenter` (PiP needs it alive); only let go of this host.
        for child in host.children where child is AVPlayerViewController {
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
    }
}

/// A video, full screen. The system controls sit under a bar of our own (title, close), so the close button can never land on
/// the system's AirPlay / PiP buttons; PiP (its button, or leaving the app mid-play) keeps the video going in a window.
struct VideoViewer: View {
    @ObservedObject var center: VideoCenter

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { center.dismissViewer() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2).symbolRenderingMode(.hierarchical).foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close")
                Text(center.item?.title ?? "")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 48)
            if center.controller.player != nil {
                SystemVideoPlayer(controller: center.controller)
            } else {
                ContentUnavailableView("Can't play this video", systemImage: "film")
                    .foregroundStyle(.white).frame(maxHeight: .infinity)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .statusBarHidden(false)
    }
}
