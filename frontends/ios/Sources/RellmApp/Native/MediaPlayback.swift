import Accessibility
import AVFoundation
import AVKit
import Combine
import MediaPlayer
import SwiftUI

/// What plays, for the whole app: one queue of audio *and* video (`PlaybackQueue`, as the web app's), the audio player itself, the mini
/// player over the navigation bar, the full player sheet with the queue, and the lock screen's controls. Video plays in `VideoCenter`,
/// which this one starts, stops and listens to.
@MainActor
final class PlaybackCenter: ObservableObject {
    @Published private(set) var queue = PlaybackQueue() {
        didSet { queueChanged(from: oldValue) }
    }
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var failed = false
    /// Seconds into the audio track, and its length (0 until known). A video's are `VideoCenter.progress`.
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var showsFullPlayer = false {
        didSet {
            guard showsFullPlayer != oldValue else { return }
            // A video opened from the player's sheet is shown over that sheet; one playing in a post moves into it.
            video?.playerSheetUp = showsFullPlayer
            if showsFullPlayer, let current { video?.moveToPlayer(current.id) } else { video?.leavePlayer() }
        }
    }
    /// Plays the queue's videos. Set once by the root view.
    weak var video: VideoCenter?

    /// The tokens private media needs, kept current by the root view.
    @Published var authorizer = MediaAuthorizer() {
        didSet { if authorizer != oldValue { reauthorizeCurrent() } }
    }
    /// The accounts whose own media (their My Media) is in the queue, besides the servers' active ones, and the tokens for such
    /// accounts, kept current by the root view.
    @Published private(set) var queueAccountIds: Set<String> = []
    @Published var accountAuthorizers: [String: MediaAuthorizer] = [:] {
        didSet {
            // Once an account has tokens of its own the starting ones are never needed again: were the account signed out
            // later, they must not come back as a fallback.
            for id in accountAuthorizers.keys { startingAuthorizers[id] = nil }
            if accountAuthorizers != oldValue { reauthorizeCurrent() }
        }
    }
    /// What an account's media was being drawn with when it was queued (the caller's own authorizer), used until the root view has
    /// the account's pinned tokens -- so the first request is never made as some other account.
    private var startingAuthorizers: [String: MediaAuthorizer] = [:]
    /// The tokens for an entry's media, cover included: its account's own when it has one, never another account's (an empty set -- no
    /// token -- rather than the server's active account's when nothing better is known).
    func authorizer(for entry: PlaybackQueue.Entry?) -> MediaAuthorizer {
        guard let id = entry?.accountId else { return authorizer }
        return accountAuthorizers[id] ?? startingAuthorizers[id] ?? MediaAuthorizer()
    }
    var activeAuthorizer: MediaAuthorizer { authorizer(for: queue.current) }

    /// The URL (token included) the current track was opened with.
    private var loadedURL: URL?
    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?
    private var commandsInstalled = false
    /// Where the lock screen thinks a video is, and since when.
    private var shownVideoClock: (seconds: Double, at: Date, duration: Double)?

    var current: MediaItem? { queue.current?.item }
    private var currentIsVideo: Bool { current?.kind == .video }

    var hasNext: Bool { queue.next != nil }
    var hasPrevious: Bool { queue.previous != nil }

    /// Whether the mini player is over the bar: for a track. A video has a picture of its own instead -- its post's, the viewer's, or
    /// Picture in Picture (`VideoMiniWindow`) -- each with its way to the queue, as in the web app.
    var showsMiniPlayer: Bool { current?.kind == .audio }

    // MARK: Starting and queueing

    /// Plays the audio track at `start` in `items`, then the rest of that list, then what was already queued.
    func play(_ items: [MediaItem], startAt start: Int, accountId: String? = nil, authorizer: MediaAuthorizer? = nil) {
        guard items.indices.contains(start), PlaybackQueue.accepts(items[start]) else { return }
        noteStarting(authorizer, accountId: accountId)
        let entries = items[start...].map { PlaybackQueue.Entry(item: $0, accountId: accountId) }
        // (A list of every kind goes on with its tracks, as its audio page would; its videos are opened one at a time.)
        queue.playNow(entries[0], following: entries.dropFirst().filter { $0.item.kind == .audio })
        startCurrent()
        showsFullPlayer = false
    }

    /// "Play Next" / "Add to Queue". With nothing loaded it starts.
    func enqueue(_ item: MediaItem, _ placement: PlaybackQueue.Placement, accountId: String? = nil, authorizer: MediaAuthorizer? = nil) {
        noteStarting(authorizer, accountId: accountId)
        let entry = PlaybackQueue.Entry(item: item, accountId: accountId)
        var changed = queue
        let starts = changed.enqueue(entry, placement)
        queue = changed
        if starts { startCurrent() }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let announcement: String
        if starts { announcement = "Playing \(item.title)" }
        else if placement == .next { announcement = "\(item.title) plays next" }
        else { announcement = "\(item.title) added to the queue" }
        AccessibilityNotification.Announcement(announcement).post()
    }

    private func noteStarting(_ authorizer: MediaAuthorizer?, accountId: String?) {
        if let accountId, let authorizer, accountAuthorizers[accountId] == nil { startingAuthorizers[accountId] = authorizer }
    }

    /// A tap on a queued entry: the current one plays or pauses, another starts. The order stays.
    func choose(_ id: String) {
        if id == queue.currentId { return toggle() }
        go(to: id)
    }

    private func go(to id: String) {
        var changed = queue
        guard changed.select(id) else { return }
        queue = changed
        startCurrent()
    }

    // MARK: Managing the queue

    func move(fromOffsets offsets: IndexSet, toOffset destination: Int) { queue.move(fromOffsets: offsets, toOffset: destination) }
    func move(_ id: String, by offset: Int) { queue.move(id, by: offset) }

    /// Taking out what is playing moves on to the next entry (still playing, or still paused).
    func remove(_ id: String) {
        let wasPlaying = isPlaying
        var changed = queue
        let replaced = changed.remove(id)
        queue = changed
        guard replaced else { return }
        if changed.current == nil { stop() } else { startCurrent(autoplay: wasPlaying) }
    }

    /// Empties the queue but for what is playing.
    func clearQueue() { queue.clearOthers() }

    /// The item was edited: show its new title, credits and cover.
    func itemUpdated(_ item: MediaItem) {
        queue.update(item)
        updateNowPlaying()
    }

    private func queueChanged(from old: PlaybackQueue) {
        guard queue != old else { return }
        let ids = Set(queue.entries.compactMap(\.accountId))
        if ids != queueAccountIds { queueAccountIds = ids }
        startingAuthorizers = startingAuthorizers.filter { ids.contains($0.key) }
        updateCommands()
    }

    // MARK: Controls

    func toggle() {
        guard let current else { return }
        if current.kind == .video {
            // (A video that couldn't be opened is still in the queue: play tries again.)
            if video?.item?.id == current.id { video?.togglePlay() } else { startCurrent() }
        } else if let player {
            if isPlaying { player.pause() } else if failed { load() } else { player.play() }
        } else {
            load()
        }
    }

    func next() {
        if let next = queue.next { go(to: next.id) }
    }

    func previous() {
        // Past the first few seconds, "previous" restarts what is playing, as everywhere.
        let elapsed = currentIsVideo ? (video?.progress.seconds ?? 0) : position
        if elapsed <= 3, let previous = queue.previous { go(to: previous.id) } else { seek(to: 0) }
    }

    func pause() {
        if currentIsVideo { video?.pause() } else { player?.pause() }
    }

    func seek(to seconds: Double) {
        if currentIsVideo { video?.seek(to: seconds); return }
        guard let player else { return }
        let target = CMTime(seconds: max(0, min(seconds, duration > 0 ? duration : seconds)), preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        position = target.seconds
        updateNowPlaying()
    }

    /// Ends what is playing and empties the queue.
    func stop() {
        teardown()
        video?.end()
        queue = PlaybackQueue()
        startingAuthorizers = [:]
        isPlaying = false
        failed = false
        position = 0
        duration = 0
        showsFullPlayer = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        AudioFocus.yield()
    }

    // MARK: Video

    /// The reader opened a video somewhere (a post, a list, the viewer): it is what plays now, and the queue follows it.
    func videoOpened(_ item: MediaItem, authorizer: MediaAuthorizer, accountId: String?) {
        teardown()
        isBuffering = false
        failed = false
        guard queue.currentId != item.id else { return }
        noteStarting(authorizer, accountId: accountId)
        queue.playNow(PlaybackQueue.Entry(item: item, accountId: accountId))
    }

    func videoPlaying(_ playing: Bool) {
        guard currentIsVideo else { return }
        if isPlaying != playing { isPlaying = playing }
        installCommandsIfNeeded()
        updateNowPlaying()
    }

    /// The video's clock: the lock screen counts by itself, so it is only told of what it can't know (a seek, the length).
    func videoTicked(seconds: Double, duration: Double) {
        guard currentIsVideo, seconds.isFinite else { return }
        if let shown = shownVideoClock {
            let expected = shown.seconds + (isPlaying ? Date().timeIntervalSince(shown.at) : 0)
            if abs(expected - seconds) < 1.5 && shown.duration == duration { return }
        }
        updateNowPlaying()
    }

    /// The video played to its end: on to the next entry, if there is one.
    func videoEnded(_ id: String) {
        guard queue.currentId == id, hasNext else { return }
        next()
    }

    /// The reader closed the video: it leaves the queue, and a queued track waits in the mini player (`PlaybackQueue.closeVideo`).
    func videoClosed(_ id: String) {
        guard queue.currentId == id else { return }
        var left = queue
        left.closeVideo(id)
        guard left.current != nil else { return stop() }
        queue = left
        isPlaying = false
        isBuffering = false
        failed = false
        position = 0
        duration = 0
        updateNowPlaying()
    }

    // MARK: Loading

    /// Hands the queue's current entry to the player for its kind.
    private func startCurrent(autoplay: Bool = true) {
        guard let entry = queue.current else { return }
        if entry.item.kind == .video {
            teardown()
            isPlaying = false
            isBuffering = false
            failed = false
            position = 0
            duration = 0
            video?.openFromQueue(entry.item, authorizer: authorizer(for: entry), queue: self, autoplay: autoplay)
            updateNowPlaying()
        } else {
            video?.end()
            isPlaying = false
            load(autoplay: autoplay)
        }
    }

    /// A token lasts 15 minutes and rides in the item's URL, so a longer track (or a seek, or a retry after a failure) would
    /// be refused: when the tokens are renewed, reopen the current item with the new one, at the same place.
    private func reauthorizeCurrent() {
        guard player != nil, let entry = queue.current, entry.item.kind == .audio, let url = entry.item.fileURL else { return }
        guard activeAuthorizer.authorize(url) != loadedURL else { return }
        load(startAt: position, autoplay: isPlaying || failed)
    }

    /// Opens the queue's current track.
    private func load(startAt start: Double = 0, autoplay: Bool = true) {
        guard let current, current.kind == .audio, let url = current.fileURL else { return }
        teardown()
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
        loadedURL = nil
    }

    private func configureSession() { AudioFocus.take(.default) }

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

    private func updateCommands() {
        guard commandsInstalled else { return }
        MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = hasNext
    }

    private func updateNowPlaying() {
        guard let item = current else { return }
        updateCommands()
        var elapsed = position
        var duration = self.duration
        if item.kind == .video {
            let open = video?.item?.id == item.id
            elapsed = open ? video?.progress.seconds ?? 0 : 0
            duration = open ? video?.progress.duration ?? 0 : 0
            shownVideoClock = (elapsed, Date(), duration)
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: (item.kind == .video ? MPNowPlayingInfoMediaType.video : .audio).rawValue,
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
                    case .success(let image):
                        if contentMode == .fill { image.filling() } else { image.resizable().scaledToFit() }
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
        Image(systemName: Self.symbol(item.kind)).font(.title2).foregroundStyle(theme.anchor.opacity(0.7))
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

/// Who the phone's sound belongs to. Until the reader plays something the app only ever mixes in with what another app is playing: even a
/// silent GIF, which plays by itself, would otherwise stop their music.
@MainActor
enum AudioFocus {
    static func yield() { try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default) }

    /// The reader started something.
    static func take(_ mode: AVAudioSession.Mode) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: mode)
        try? session.setActive(true)
    }
}

// MARK: Video

/// The one video that is open: owns the player and its picture (`inlineLayer`) *outside* any view, so the video survives whatever is
/// showing it closing. A post's tile, the full-screen viewer and the Picture in Picture window all show that same picture, handed from one
/// to the next while it plays, as the web app does with its `<video>` element: nothing is opened again and nothing pauses. In the viewer
/// the system's own player (its controls, AirPlay, captions) comes to the front once the picture has settled, playing the same `AVPlayer`.
@MainActor
final class VideoCenter: NSObject, ObservableObject, @preconcurrency AVPictureInPictureControllerDelegate {
    /// The video whose viewer is on screen (the full-screen cover binds to this).
    @Published var presented: MediaItem? {
        didSet { if presented == nil { isPulled = false } }
    }
    /// The video playing *inline* in a post (its `MediaItem.id`), if that is how the open video was started: the post's player
    /// draws `inlineLayer`, and scrolling it away moves it to Picture in Picture.
    @Published private(set) var inlineItemId: String?
    /// Which on-screen player (an `InlineVideoPlayer`'s own token, not the media's identity: the same video can be in two posts)
    /// draws and controls the video.
    @Published private(set) var inlineHost: String?
    /// A full-screen video was pulled down and let go, and its Picture in Picture window is opening (`floatOut`): the picture is the
    /// app's own layer now, drawn where the finger left it, so nothing else may take the layer.
    @Published private(set) var isFloatingOut = false
    /// The finger is pulling the full-screen video down: its viewer already draws the app's own layer, so that Picture in Picture can
    /// start the moment it is let go.
    @Published var isPulled = false
    /// The video whose pull asked for a window (`playbackSession`), should the system open it only after `floatOut` gave up waiting.
    private var floatAsked: Int?
    /// Whether that window opened (nil until the system has said).
    private var floatOutcome: Bool?
    /// Picture in Picture was asked for because the video's post is out of view, and it hasn't started: if it fails, the small window
    /// has the video.
    private var scrollAwayPiPPending = false
    /// Whether the player that started the video is out of view (scrolled off, or its tab not showing) -- what a failed
    /// scroll-away PiP checks before taking it to the small window.
    private var hostHidden = false
    /// Counts videos: what was waited for on behalf of one says nothing about the next.
    private var playbackSession = 0
    /// Picture in Picture windows that are closing because their video was ended here. The system pauses whatever a closing window's
    /// layer holds, so the next video gets a layer of its own (`retirePictureInPicture`) and these are only kept until they are gone.
    private var closingWindows: [AVPictureInPictureController] = []
    /// The post a video was in when the player's sheet (`moveToPlayer`) or the small window (`moveToWindow`) took it: it goes back there
    /// once the sheet has closed and the post is in view.
    private var postOrigin: String?
    /// The video whose window the system refused: it isn't asked again by itself (`floatFromWindow`).
    private var refusedWindow: Int?
    /// Where the open video is (seconds, length, playing): its own object, so the clock's ticks redraw only the inline controls.
    let progress = VideoProgress()
    /// What an inline player draws: one layer for the app, so the video survives its post scrolling away (Picture in Picture needs
    /// it alive) and moves between posts and the viewer without reloading.
    @Published private(set) var inlineLayer = VideoCenter.makeLayer()
    private var pip: AVPictureInPictureController?
    /// The reader asked to come back to the post from Picture in Picture (not to the full-screen viewer, not to end the video).
    private var returningInline = false
    /// The video floats because its post scrolled away (or was scrolled away while it floated): it comes back into the post by
    /// itself when the post is in view again.
    private var returnWhenVisible = false
    /// The post came back into view while the floating window was still opening: it goes back in as soon as it has opened.
    private var returnAfterStart = false
    /// The video was playing when its Picture in Picture window began to close (to come back into the post or the viewer):
    /// whatever the system does to the player on the way, it carries on.
    private var resumeOnStop = false
    /// Which inline players (`hostKey`s) the scroll view has in view right now -- kept for every player, not only the one with the
    /// video, so a video handed back to a tile (from the gallery) knows whether that tile is showing.
    private var visibleHosts: Set<String> = [VideoCenter.playerHost]
    /// For a gallery's player, the post tile the video came from: closing the gallery hands it back there, still playing.
    private var returnHosts: [String: String] = [:]
    /// The post whose video is waiting for its layer to be drawn so it can float (`floatWhenPossible`).
    private var floatingHost: String?
    /// Which wait that is: a float for another post (the video moved on while one was pending) replaces it, and the old wait, seeing
    /// its token gone, neither starts PiP, moves the video nor clears the new one.
    private var floatToken = 0
    /// A return from Picture in Picture is waiting for the post's player to stop moving (`stopPictureInPictureWhenSettled`), and
    /// which wait that is (a hide or a close cancels it by moving the token on).
    private var settlingReturn = false
    private var settleToken = 0
    private var statusObservation: NSKeyValueObservation?
    private var displayObserver: Any?
    private weak var displayObserverPlayer: AVPlayer?
    /// Whether a Rellm server also serves its videos as HLS (`VideoStream`), set by the app from the server's settings.
    var streamsVideo: (String) -> Bool = { _ in false }
    /// Videos whose stream failed here: they play from their file until the app is next started.
    private var streamless: Set<String> = []
    /// How long the videos opened or read ahead here are, in seconds: only a long one is streamed (`VideoStream`).
    private var lengths: [String: Double] = [:]
    /// The shapes of videos (by item ID) whose server doesn't say, as their previews have shown them.
    var previewShapes: [String: Double] = [:]
    /// What the open item was opened from (token included), and whether that is its stream.
    private var openedURL: URL?
    private var isStream = false
    private var itemObservation: NSKeyValueObservation?
    private var failureObserver: NSObjectProtocol?
    private var startTask: Task<Void, Never>?
    private var lengthTask: Task<Void, Never>?
    /// The video has been stopped by the reader (or the system), as opposed to by its file failing.
    private var isHeld = false
    /// Videos on screen that haven't been started, with their headers already read (`warm`): the newest few, by address.
    private var warmed: [(url: URL, asset: AVURLAsset)] = []
    private static let warmLimit = 4
    @Published private(set) var isPictureInPicture = false
    /// Set while a sheet that can start a video (My Media, the player's own) is up: a full-screen cover can't be presented from under
    /// a sheet, so the sheet presents it itself (`presentation(in:)`) for as long as it is.
    @Published var sheetUp = false
    @Published var playerSheetUp = false

    /// Where the viewer's full-screen cover is attached.
    enum Presenter { case root, myMedia, player }
    private var presenter: Presenter { playerSheetUp ? .player : (sheetUp ? .myMedia : .root) }

    /// The queue this player's videos are entries of.
    private weak var queue: PlaybackCenter?
    /// The player itself (the small window, or the player sheet) as the place that draws a video, as a post's tile is by its `hostKey`.
    /// It is never out of view: it is over every page.
    static let playerHost = "player"
    private var endObserver: NSObjectProtocol?

    private(set) var item: MediaItem?
    private(set) var authorizer = MediaAuthorizer()
    /// The viewer's system player.
    let controller = AVPlayerViewController()
    private var player: AVPlayer?
    private var progressObserver: Any?
    /// How the viewer comes up.
    enum Arrival {
        /// The picture grows from where it was on the screen (nil: it just fades in).
        case grows(from: CGRect?)
        /// The Picture in Picture window grows into it, which the system draws.
        case window
    }
    private(set) var arrival = Arrival.grows(from: nil)
    /// Where a video opened from a list's thumbnail came from, to shrink back to.
    private var opener: (itemId: String, frame: CGRect)?
    /// The Picture in Picture window is on its way into the viewer.
    @Published private(set) var isReturningToViewer = false
    /// The viewer is on the screen with the picture in place (`VideoStageController`), so the window can grow into it.
    var stageIsReady = false
    /// The window opened by itself as the app was left: coming back to the app brings the video back to where it was.
    private var floatedOnLeaving = false
    /// The views drawing the picture in a post or the small window, by `hostKey`.
    private var surfaces: [String: WeakSurface] = [:]
    private struct WeakSurface { weak var view: LayerHostView? }
    /// Whether the picture has anything to show yet (until then the poster is under it).
    @Published private(set) var hasPicture = false
    private var pictureObservation: NSKeyValueObservation?
    /// Where each video got to (seconds), so one picks up where it was left. Kept on the device only.
    private let positions = VideoPositions()

    override init() {
        super.init()
        AudioFocus.yield()
        // (There is one window, `pip`'s.)
        controller.allowsPictureInPicturePlayback = false
        // (`PlaybackCenter` tells the lock screen about videos too, with the queue's next and previous.)
        controller.updatesNowPlayingInfoCenter = false
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.videoGravity = .resizeAspect
        pip = makePictureInPicture()
        watchPicture()
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.cameBackToApp() }
        }
    }

    private func watchPicture() {
        pictureObservation = inlineLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.hasPicture != self.inlineLayer.isReadyForDisplay else { return }
                self.hasPicture = self.inlineLayer.isReadyForDisplay
            }
        }
    }

    private static func makeLayer() -> AVPlayerLayer {
        let layer = AVPlayerLayer()
        layer.videoGravity = .resizeAspect
        return layer
    }

    private func makePictureInPicture() -> AVPictureInPictureController? {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return nil }
        let made = AVPictureInPictureController(playerLayer: inlineLayer)
        made?.delegate = self
        made?.canStartPictureInPictureAutomaticallyFromInline = true
        return made
    }

    /// Closes the open Picture in Picture window, if any, for good: it keeps its own layer and player, and what plays next gets new ones,
    /// so nothing the system does to the closing window's player reaches the next video.
    private func retirePictureInPicture() {
        // (Or one that has been asked for and is still on its way.)
        if let window = pip, window.isPictureInPictureActive || isPictureInPicture || scrollAwayPiPPending || floatAsked != nil {
            closingWindows.append(window)
            window.canStartPictureInPictureAutomaticallyFromInline = false
            window.stopPictureInPicture()
            inlineLayer = Self.makeLayer()
            pip = makePictureInPicture()
            watchPicture()
        }
    }

    /// The binding a full-screen cover shows the viewer with: the app's root one, or -- while a sheet is up -- the sheet's. (Whether,
    /// not which: when one queued video follows another the viewer stays up and shows the new one.)
    func presentation(in place: Presenter) -> Binding<Bool> {
        Binding(
            get: { self.presenter == place && self.presented != nil },
            set: { if !$0, self.presenter == place { self.presented = nil } })
    }

    /// Puts the viewer up or takes it away at once: it moves the picture itself, and the system's cover would slide.
    private func show(_ item: MediaItem?) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { presented = item }
    }

    // MARK: Where the picture is

    func surfaceAppeared(_ view: LayerHostView, host: String) {
        guard surfaces[host]?.view !== view else { return }
        surfaces = surfaces.filter { $0.value.view != nil }
        surfaces[host] = WeakSurface(view: view)
    }

    private func frame(ofHost host: String?) -> CGRect? {
        guard let host, let view = surfaces[host]?.view, view.window != nil, view.bounds.width > 0 else { return nil }
        return view.convert(view.bounds, to: nil)
    }

    /// Where the viewer's picture goes as it closes: the player it came from, if that is in view. Nil: nowhere, it fades.
    var closingFrame: CGRect? {
        guard let item, !isPictureInPicture else { return nil }
        if let inlineHost, inlineItemId == item.id { return visibleHosts.contains(inlineHost) ? frame(ofHost: inlineHost) : nil }
        return opener?.itemId == item.id ? opener?.frame : nil
    }

    /// The picture's shape, width over height.
    var pictureAspect: CGFloat { knownPictureAspect ?? 16.0 / 9 }

    /// The same, once enough of the video is loaded to say.
    var knownPictureAspect: CGFloat? {
        let size = player?.currentItem?.presentationSize ?? .zero
        return size.width > 0 && size.height > 0 ? size.width / size.height : nil
    }

    /// Plays one of the queue's videos: in the viewer if that is up (the last video was in it), else in Picture in Picture (or the
    /// player's sheet, while that is up).
    func openFromQueue(_ item: MediaItem, authorizer: MediaAuthorizer, queue: PlaybackCenter, autoplay: Bool = true) {
        let inViewer = presented != nil
        open(
            item, authorizer: authorizer, stopping: queue, inline: !inViewer, host: inViewer ? nil : Self.playerHost, keepsWindow: true, autoplay: autoplay)
    }

    /// The player's sheet opened: a video playing in a post moves into it.
    func moveToPlayer(_ id: String) {
        guard item?.id == id, presented == nil, !isPictureInPicture, let origin = inlineHost, origin != Self.playerHost else { return }
        postOrigin = origin
        inlineHost = Self.playerHost
        hostHidden = false
        floatingHost = nil
        floatToken += 1
        cancelSettlingReturn()
    }

    /// The player's sheet closed: a video it took from a post goes back there if the post is in view. (Any other is in the small window
    /// now, on its way to Picture in Picture.)
    func leavePlayer() { returnToPost() }

    /// A video whose post is out of view and that isn't floating -- paused, or Picture in Picture can't be had -- goes to the small
    /// window, so its controls and the queue stay within reach.
    private func moveToWindow(from host: String) {
        guard item != nil, inlineHost == host, host != Self.playerHost, presented == nil, !isPictureInPicture else { return }
        postOrigin = host
        inlineHost = Self.playerHost
        hostHidden = false
    }

    /// Takes the video out of the small window, or the floating one that followed it, back into its post, if that is in view.
    private func returnToPost() {
        guard let origin = postOrigin, visibleHosts.contains(origin), inlineHost == Self.playerHost, presented == nil, !playerSheetUp else { return }
        postOrigin = nil
        inlineHost = origin
        hostHidden = false
        if isPictureInPicture || scrollAwayPiPPending {
            returnWhenVisible = true
            comeBackFromScrollAway()
        }
    }

    /// Whether the video has no post, viewer or sheet to be in: the small window over the page has it (`VideoMiniWindow`), until it is in
    /// Picture in Picture.
    /// (Also under the viewer, which grows out of it and shrinks back.)
    var showsMiniWindow: Bool { item != nil && inlineHost == Self.playerHost && !playerSheetUp && !isFloatingOut }

    /// Takes the video from the small window to Picture in Picture, once that can be. True when there is nothing more to wait for.
    func floatFromWindow() -> Bool {
        guard showsMiniWindow, presented == nil, progress.isPlaying, !isPictureInPicture, refusedWindow != playbackSession, let pip else { return true }
        guard pip.isPictureInPicturePossible, inlineLayer.isReadyForDisplay else { return false }
        scrollAwayPiPPending = true
        pip.startPictureInPicture()
        return true
    }

    /// Opens `item` in the viewer. The same video that is already open (in PiP, say) just comes back.
    /// `inline`: the video plays in the post that started it (`InlineVideoPlayer`) instead of the full-screen viewer.
    /// It becomes the current entry of `audio`'s queue, which follows it. `accountId`: whose media it is, when it isn't being watched as
    /// the server's active account. `keepsWindow`: a video floating in Picture in Picture gives its window to this one.
    /// `host`: the player it plays in, or that the viewer closes to. `frame`: where the viewer grows from, for one without.
    func open(
        _ item: MediaItem, authorizer: MediaAuthorizer, accountId: String? = nil, stopping audio: PlaybackCenter, inline: Bool = false, host: String? = nil,
        from frame: CGRect? = nil, keepsWindow: Bool = false, autoplay: Bool = true
    ) {
        if self.item?.id == item.id, player != nil {
            // In Picture in Picture, and tapped in another place than it floated from: its window grows into the viewer. (The place it
            // floated from offers to take it back; a gallery's page is full screen already, so the window goes there.)
            if inline, isPictureInPicture, host?.hasPrefix("gallery|") != true {
                player?.play()
                expand(from: frame)
            } else if inline {
                inlineItemId = item.id
                inlineHost = host
                hostHidden = false
                postOrigin = nil
                player?.play()
                if isPictureInPicture { returnFromPictureInPicture() }
            } else {
                expand(from: frame)
            }
            return
        }
        guard item.fileURL != nil else { return }
        // (Not a window that is already on its way back into the page.)
        let floating = keepsWindow && isPictureInPicture && !returningInline && !isReturningToViewer ? player : nil
        end(keepingWindow: floating != nil)
        queue = audio
        audio.videoOpened(item, authorizer: authorizer, accountId: accountId)
        self.item = item
        // (A video already queued as its owner is opened as them, wherever it was tapped.)
        let queued = audio.queue.current.flatMap { $0.id == item.id && $0.accountId != nil ? $0 : nil }
        let opening = queued.map { audio.authorizer(for: $0) } ?? authorizer
        self.authorizer = opening
        AudioFocus.take(.moviePlayback)

        // A Picture in Picture window belongs to its player: the next video goes into the same one, or the window would close (and the
        // system lets an app open another only from the foreground, with the player on screen).
        let made = floating ?? AVPlayer()
        // Keep going when the screen is off or the app is behind another (PiP, AirPlay).
        made.allowsExternalPlayback = true
        made.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        player = made
        isHeld = !autoplay
        load(into: made, item: item, from: positions.position(for: item.id))
        if controller.player !== made { controller.player = made }
        // (A sample belongs to the video it was taken from: one queued just before another video opens is dropped, not saved as
        // the new video's place.)
        let openedId = item.id
        progressObserver = made.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, self.player === made, self.item?.id == openedId else { return }
                self.remember(time.seconds)
            }
        }
        // The inline player's picture and clock, and whether it is playing.
        if inlineLayer.player !== made { inlineLayer.player = made }
        inlineItemId = host == nil ? nil : item.id
        inlineHost = host
        hostHidden = false
        playbackSession += 1
        progress.reset()
        statusObservation = made.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            let failed = player.currentItem?.status == .failed
            Task { @MainActor in
                // (A callback from a player that has since been replaced says nothing about the current one.)
                guard let self, self.player === player, self.item?.id == openedId else { return }
                // On its way from its window back into the page it doesn't stop, whatever the system does to the player.
                let left = (player.currentItem?.duration.seconds ?? 0) - player.currentTime().seconds
                if !playing, !failed, self.resumeOnStop, self.returningInline || self.isReturningToViewer, !(left < 0.5) { player.play(); return }
                if playing { self.isHeld = false } else if !failed { self.isHeld = true }
                self.progress.isPlaying = playing
                self.queue?.videoPlaying(playing)
            }
        }
        displayObserverPlayer = made
        displayObserver = made.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, self.player === made, self.item?.id == openedId else { return }
                self.progress.update(seconds: time.seconds, duration: made.currentItem?.duration.seconds)
                self.queue?.videoTicked(seconds: time.seconds, duration: self.progress.duration)
            }
        }
        if !inline {
            opener = frame.map { (item.id, $0) }
            arrival = .grows(from: frame ?? self.frame(ofHost: host))
            show(item)
        }
        if autoplay { made.play() }
    }

    // MARK: Loading

    /// Where `item` is opened from: its stream if it is known to be long and its server has one, else its file.
    private func address(of item: MediaItem) -> (url: URL, isStream: Bool)? {
        if !streamless.contains(item.id), let playlist = VideoStream.playlist(of: item, length: lengths[item.id]), streamsVideo(item.source.host) { return (playlist, true) }
        return item.fileURL.map { ($0, false) }
    }

    /// Puts `item` into the player, at `start` seconds, and sees it off (`watchStart`) or onto its file if its stream fails.
    private func load(into player: AVPlayer, item: MediaItem, from start: Double?) {
        guard let address = address(of: item) else { return }
        stopWatchingItem()
        let url = authorizer.authorize(address.url)
        openedURL = url
        isStream = address.isStream
        // (One that was read ahead is used once, and not if that failed.)
        let ready = warmed.firstIndex { $0.url == url }.map { warmed.remove(at: $0).asset }
        var usable = ready
        if case .failed? = ready?.status(of: .isPlayable) { usable = nil }
        let avItem = AVPlayerItem(asset: usable ?? AVURLAsset(url: url))
        // The system's controls, lock screen and PiP window show the title.
        let title = AVMutableMetadataItem()
        title.identifier = .commonIdentifierTitle
        title.value = item.title as NSString
        title.extendedLanguageTag = "und"
        avItem.externalMetadata = [title]
        player.replaceCurrentItem(with: avItem)
        if let start {
            // (From the nearest picture at or a little before it: the exact one has to be worked out from there first.)
            player.seek(
                to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: CMTime(seconds: 3, preferredTimescale: 600), toleranceAfter: .zero)
        }
        let openedId = item.id
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: avItem, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.player === player, self.item?.id == openedId else { return }
                // (A video in a post's gallery stays put: what follows would play unseen behind it.)
                if self.inlineHost?.hasPrefix("gallery|") != true { self.queue?.videoEnded(openedId) }
            }
        }
        itemObservation = avItem.observe(\.status, options: [.new]) { [weak self] avItem, _ in
            guard avItem.status == .failed else { return }
            Task { @MainActor in self?.itemFailed(avItem, wasPlaying: false) }
        }
        failureObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: avItem, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.itemFailed(avItem, wasPlaying: true) }
        }
        if !isStream { learnLength(player, avItem, start: start) }
        watchStart(player, avItem, start: start)
    }

    private func stopWatchingItem() {
        startTask?.cancel()
        startTask = nil
        lengthTask?.cancel()
        lengthTask = nil
        itemObservation = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        failureObserver = nil
    }

    /// Starts the video as soon as there is a second of it, where the system would wait until it expects never to stall (it still
    /// waits like that if the video does stall later). A stream that can't begin in time -- not open, or open with too little of it
    /// loaded -- gives way to the file.
    private func watchStart(_ player: AVPlayer, _ avItem: AVPlayerItem, start: Double?) {
        let began = Date()
        startTask = Task { @MainActor [weak self] in
            while Date().timeIntervalSince(began) < 30 {
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled, let self, self.player === player, player.currentItem === avItem, avItem.status != .failed else { return }
                if avItem.status == .readyToPlay {
                    // (Playing already, or paused.)
                    guard player.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
                    let now = player.currentTime().seconds
                    let ahead = avItem.loadedTimeRanges.map(\.timeRangeValue)
                        .first { $0.start.seconds <= now + 0.1 && $0.end.seconds > now }.map { $0.end.seconds - now } ?? 0
                    let length = avItem.duration.seconds
                    if VideoStream.canBegin(ahead: ahead, left: length.isFinite ? length - now : nil) {
                        player.playImmediately(atRate: player.defaultRate)
                        return
                    }
                }
                if self.isStream, Date().timeIntervalSince(began) > VideoStream.patience {
                    self.playFile(at: start, playing: !self.isHeld)
                    return
                }
            }
        }
    }

    /// The file's header says how long the video is: a long one goes to its stream instead. The header is read before there is a picture
    /// to show, so this comes before the video begins, or in its first moments if the rest was there at once.
    private func learnLength(_ player: AVPlayer, _ avItem: AVPlayerItem, start: Double?) {
        let asset = avItem.asset
        lengthTask = Task { @MainActor [weak self] in
            guard let length = try? await asset.load(.duration).seconds, length.isFinite, length > 0 else { return }
            guard !Task.isCancelled, let self, self.player === player, player.currentItem === avItem, let item = self.item else { return }
            self.lengths[item.id] = length
            // (One that is under way, or that the reader has moved, stays with its file this time.)
            guard self.address(of: item)?.isStream == true, !(player.currentTime().seconds > (start ?? 0) + 0.5) else { return }
            // (The rate asked for: not 0 while it waits to begin.)
            let playing = player.rate != 0
            self.load(into: player, item: item, from: start)
            if playing { player.play() }
        }
    }

    /// The open video can't go on: from a stream it goes on from its file; from a file only if there is a newer token to ask with (they
    /// last 15 minutes and ride in the address).
    private func itemFailed(_ avItem: AVPlayerItem, wasPlaying: Bool) {
        guard let player, player.currentItem === avItem, let item else { return }
        let now = player.currentTime().seconds
        let at = now.isFinite && now > 0 ? now : positions.position(for: item.id)
        let playing = wasPlaying || !isHeld
        if isStream { return playFile(at: at, playing: playing) }
        refreshAuthorizer()
        guard let url = item.fileURL, authorizer.authorize(url) != openedURL else { return }
        load(into: player, item: item, from: at)
        if playing { player.play() }
    }

    private func playFile(at start: Double?, playing: Bool) {
        guard let player, let item else { return }
        streamless.insert(item.id)
        refreshAuthorizer()
        load(into: player, item: item, from: start)
        if playing { player.play() }
    }

    private func refreshAuthorizer() {
        if let queue, queue.queue.currentId == item?.id { authorizer = queue.activeAuthorizer }
    }

    /// Reads the header of a Rellm video that is on screen, not yet started, so that starting it is quicker: the server fetches a file
    /// from its storage the first time it is asked for it, which is most of the wait. A file that turns out to be long has its stream
    /// read ahead instead.
    func warm(_ item: MediaItem, authorizer: MediaAuthorizer) {
        guard self.item?.id != item.id, VideoStream.mediaId(of: item) != nil, let address = address(of: item) else { return }
        let url = authorizer.authorize(address.url)
        guard !warmed.contains(where: { $0.url == url }) else { return }
        let asset = AVURLAsset(url: url)
        warmed.append((url, asset))
        if warmed.count > Self.warmLimit { warmed.removeFirst().asset.cancelLoading() }
        Task { [weak self] in
            guard let (_, duration) = try? await asset.load(.isPlayable, .duration), !address.isStream, duration.seconds.isFinite else { return }
            guard let self else { return }
            self.lengths[item.id] = duration.seconds
            guard self.address(of: item)?.isStream == true, let index = self.warmed.firstIndex(where: { $0.url == url }) else { return }
            self.warmed.remove(at: index)
            self.warm(item, authorizer: authorizer)
        }
    }

    // MARK: Inline playback

    /// Plays `item` in the post or list that shows it (a tap on its poster).
    func playInline(_ item: MediaItem, authorizer: MediaAuthorizer, accountId: String? = nil, stopping audio: PlaybackCenter, host: String) {
        open(item, authorizer: authorizer, accountId: accountId, stopping: audio, inline: true, host: host)
    }

    func togglePlay() {
        guard let player else { return }
        if player.timeControlStatus == .paused {
            // A video that played to its end starts over.
            if let duration = player.currentItem?.duration.seconds, duration.isFinite, player.currentTime().seconds >= duration - 0.5 {
                player.seek(to: .zero)
            }
            player.play()
        } else {
            player.pause()
        }
    }

    func seek(to seconds: Double) {
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Pauses the open video (a swipe to another page of a gallery).
    func pause() { player?.pause() }

    /// Hands the video playing inline in one place (a post's tile) to another (the gallery that opens over the post, where its
    /// page draws it from the same moment). Nothing happens unless `host` is the one playing it.
    func moveInline(from host: String, to newHost: String) {
        // (Also while the video is in Picture in Picture: its window outlives the page that started it.)
        guard inlineHost == host, presented == nil else { return }
        inlineHost = newHost
        floatingHost = nil
        floatToken += 1
        if newHost.hasPrefix("gallery|") { returnHosts[newHost] = host; hostHidden = false } else { hostHidden = !visibleHosts.contains(newHost) }
    }

    /// The gallery that was showing the video closed: the video goes back to the tile it came from and carries on there -- playing
    /// in the post if the post is in view, in Picture in Picture if it has scrolled away.
    private func handBackFromGallery(_ host: String) {
        guard let origin = returnHosts.removeValue(forKey: host), inlineHost == host, presented == nil else { return }
        inlineHost = origin
        hostHidden = !visibleHosts.contains(origin)
        if hostHidden { floatWhenPossible(host: origin) }
    }

    /// The full-screen viewer, carrying on from the same moment: the picture grows from where it is, be that a post, the small window or
    /// Picture in Picture. `frame`: where from, if it is nowhere on the screen.
    func expand(from frame: CGRect? = nil) {
        guard let item, presented == nil else { return }
        if let frame, inlineItemId == nil { opener = (item.id, frame) }
        if isPictureInPicture { return bringWindowIntoViewer() }
        arrival = .grows(from: inlineFrameInWindow() ?? frame)
        show(item)
    }

    /// The Picture in Picture window grows into the viewer. The viewer comes up at once, empty, with the picture's place laid out, as that is
    /// what the system flies the window to. `completion`: the system's own, when it is the window's button that asked.
    private func bringWindowIntoViewer(then completion: ((Bool) -> Void)? = nil) {
        guard let item, !isReturningToViewer else { completion?(true); return }
        isReturningToViewer = true
        cancelSettlingReturn()
        returnWhenVisible = false
        returnAfterStart = false
        resumeOnStop = progress.isPlaying
        if presented == nil {
            stageIsReady = false
            arrival = .window
            show(item)
        }
        let session = playbackSession
        Task { @MainActor in
            let clock = ContinuousClock()
            let began = clock.now
            // (A window that is still opening can't be closed yet.)
            while began.duration(to: clock.now) < .seconds(2), playbackSession == session, isReturningToViewer,
                  !stageIsReady || (completion == nil && pip?.isPictureInPictureActive != true) {
                try? await Task.sleep(for: .milliseconds(10))
            }
            // One more frame, for the picture's place to be on the screen.
            try? await Task.sleep(for: .milliseconds(30))
            if let completion { completion(true) } else if playbackSession == session, isReturningToViewer { pip?.stopPictureInPicture() }
            // (A window that never closed keeps the video, and its button.)
            try? await Task.sleep(for: .seconds(2))
            guard playbackSession == session, isReturningToViewer else { return }
            isReturningToViewer = false
            resumeOnStop = false
        }
    }

    /// A video that went to its window because the app was left goes back to where it was.
    private func cameBackToApp() async {
        guard floatedOnLeaving else { return }
        // (The window's own button may be what opened the app: it says where to by itself.)
        try? await Task.sleep(for: .milliseconds(300))
        guard floatedOnLeaving else { return }
        floatedOnLeaving = false
        guard pip?.isPictureInPictureActive == true, !returningInline, !isReturningToViewer else { return }
        if presented != nil { bringWindowIntoViewer() }
        else if let inlineHost, inlineHost != Self.playerHost, visibleHosts.contains(inlineHost) { returnFromPictureInPicture() }
    }

    var canPictureInPicture: Bool { pip != nil }

    /// The inline player's own PiP button.
    func startPictureInPicture() {
        if pip?.isPictureInPicturePossible == true { pip?.startPictureInPicture() }
    }

    /// Whether pulling the full-screen video down can take it to Picture in Picture: it is playing, and there is such a thing here.
    /// (A paused one is just closed.)
    var canFloatOut: Bool { canFloat && progress.isPlaying }
    var canFloat: Bool { pip != nil && item != nil && !isPictureInPicture && !isReturningToViewer }

    /// The full-screen video -- the viewer's, or a gallery page's -- goes to Picture in Picture from where it is on the screen, which is
    /// where a pull left it. Only the system knows where its window goes (the corner it was last dragged to), so it is asked at once and
    /// flies the picture there itself. Answers whether it floated: the viewer is gone then (a gallery closes itself); if not, everything
    /// is as it was, for the caller to put back in place.
    func floatOut() async -> Bool {
        guard canFloat, !isFloatingOut, let pip else { return false }
        isFloatingOut = true
        floatOutcome = nil
        let session = playbackSession
        let clock = ContinuousClock()
        let began = clock.now
        var askedAt: ContinuousClock.Instant?
        while true {
            if askedAt != nil { try? await Task.sleep(for: .milliseconds(10)) }
            // (The video ended or another took its place meanwhile; `end` has cleared the rest.)
            guard playbackSession == session else { return false }
            if floatOutcome != nil { break }
            if let askedAt {
                // (Once the window has begun to open the picture is the system's, and it only has to finish.)
                if askedAt.duration(to: clock.now) > .seconds(isPictureInPicture ? 3 : 1) { break }
                continue
            }
            // (The app was left mid-pull and it floated by itself.)
            if isPictureInPicture { break }
            // (The picture may be new to the screen, and need a moment.)
            let waited = began.duration(to: clock.now)
            if pip.isPictureInPicturePossible, inlineLayer.isReadyForDisplay || waited > .milliseconds(200) {
                askedAt = clock.now
                floatAsked = session
                pip.startPictureInPicture()
            } else if waited > .milliseconds(500) {
                break
            } else {
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        let floated = floatOutcome ?? (isPictureInPicture || pip.isPictureInPictureActive)
        isFloatingOut = false
        floatOutcome = nil
        guard floated else { return false }
        floatAsked = nil
        leaveViewerFloating()
        return true
    }

    /// The full-screen viewer goes, its video now in a window.
    private func leaveViewerFloating() {
        guard presented != nil else { return }
        // A video that was only ever full screen has the player to come back to.
        let host = inlineHost ?? Self.playerHost
        inlineHost = host
        hostHidden = !visibleHosts.contains(host)
        // (The picture has already left: the empty viewer just goes.)
        show(nil)
    }

    /// The post showing the video playing inline has scrolled out of view: it carries on in Picture in Picture (as the web app's
    /// miniplayer takes a playing inline video that scrolls away), or -- paused, or where that isn't possible -- in the small window.
    private func inlineScrolledAway(host: String) {
        // (A float already waiting for the layer decides for itself.)
        guard inlineHost == host, floatingHost != host, presented == nil, !isPictureInPicture, !scrollAwayPiPPending else { return }
        if progress.isPlaying, let pip, pip.isPictureInPicturePossible {
            scrollAwayPiPPending = true
            returnWhenVisible = true
            pip.startPictureInPicture()
        } else {
            moveToWindow(from: host)
        }
    }

    /// The post showing the video came into view or left it (scrolled, or its tab selected / deselected).
    func inlineVisibility(host: String, visible: Bool) {
        if visible { visibleHosts.insert(host) } else { visibleHosts.remove(host) }
        if visible, postOrigin == host { returnToPost(); return }
        guard inlineHost == host else { return }
        hostHidden = !visible
        if visible {
            comeBackFromScrollAway()
            scrollAwayPiPPending = false
        } else {
            // Gone again before a window that was going to take it back in had opened: it stays out until the post is back.
            if returnAfterStart { returnAfterStart = false; returnWhenVisible = true }
            // (Floating already -- the reader's own PiP button -- and then scrolled away: it comes back when the post does.)
            if pip?.isPictureInPictureActive == true, presented == nil { returnWhenVisible = true }
            // (A return that was waiting for the post to settle is off: the post is gone again, the window stays out.)
            cancelSettlingReturn()
            inlineScrolledAway(host: host)
        }
    }

    /// The post is in view again: a video that floated off because it scrolled away goes back into it, playing on.
    private func comeBackFromScrollAway() {
        guard returnWhenVisible, presented == nil else { return }
        if pip?.isPictureInPictureActive == true {
            returnWhenVisible = false
            returnFromPictureInPicture()
        } else if isPictureInPicture || scrollAwayPiPPending {
            // Still opening: go back in the moment it has.
            returnWhenVisible = false
            returnAfterStart = true
        }
    }

    /// How many on-screen `InlineVideoPlayer`s carry each `hostKey` (a rebuilt post is briefly gone and back, so one view leaving
    /// isn't the post leaving).
    private var mountedHosts: [String: Int] = [:]

    func inlineHostMounted(_ host: String) { mountedHosts[host, default: 0] += 1 }

    /// A player's view left the hierarchy -- its page was popped, or the lazy list dropped it. Scrolling away already moved a
    /// video to Picture in Picture or the small window, so what is left here is a video still inline with nobody
    /// showing it, which is a page closed under it: it ends, unless it is in Picture in Picture or the viewer.
    /// Called a beat after `onDisappear` so the scroll-away handler (which can run in either order, on iOS 17) has had its say.
    func inlineHostUnmounted(_ host: String) {
        mountedHosts[host] = max((mountedHosts[host] ?? 1) - 1, 0)
        if mountedHosts[host] == 0 { mountedHosts[host] = nil; visibleHosts.remove(host) }
        Task { @MainActor [weak self] in
            // A real beat: the scroll-away handler (`inlineVisibility`) may run just after `onDisappear`, and a lazy list's own
            // rebuild of the post remounts it; neither has happened yet when this task is first scheduled.
            try? await Task.sleep(for: .milliseconds(200))
            guard let self, mountedHosts[host] == nil, inlineHost == host, presented == nil else { return }
            // The gallery closing: the video goes back to its tile (playing, if it was) rather than ending with the gallery.
            if returnHosts[host] != nil { handBackFromGallery(host); return }
            guard !isPictureInPicture, !scrollAwayPiPPending, floatingHost == nil else { return }
            close()
        }
    }

    /// Like `inlineScrolledAway`, for a video whose post is out of view but whose layer is not drawn yet (the viewer or gallery that
    /// had it just closed, a return from Picture in Picture just finished): PiP is not possible until SwiftUI has put the layer back
    /// in a view, so it is asked for again for up to a second before the video goes to the small window, as it does where there is no PiP. (A paused one goes at once.)
    private func floatWhenPossible(host: String) {
        // (One wait per destination: the same post asking again joins the one already waiting.)
        guard floatingHost != host else { return }
        guard progress.isPlaying else { return moveToWindow(from: host) }
        floatToken += 1
        let token = floatToken
        floatingHost = host
        Task { @MainActor [weak self] in
            await self?.waitAndFloat(host: host, token: token)
            if self?.floatToken == token { self?.floatingHost = nil }
        }
    }

    /// While a float is being waited for the other handlers (a late "hidden", the unmount check) leave the video alone (`floatingHost`).
    private func waitAndFloat(host: String, token: Int) async {
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(100))
            // (The post came back, the video changed or ended, or something else already moved it: nothing left to do.)
            guard floatToken == token, inlineHost == host, presented == nil, hostHidden, !isPictureInPicture, !returningInline else { return }
            guard progress.isPlaying else { break }
            if pip?.isPictureInPicturePossible == true {
                scrollAwayPiPPending = true
                returnWhenVisible = true
                pip?.startPictureInPicture()
                return
            }
        }
        moveToWindow(from: host)
    }

    /// The post's player, from the PiP window: the video comes back into the post.
    func returnFromPictureInPicture() {
        if pip?.isPictureInPictureActive == true {
            stopPictureInPictureWhenSettled()
        } else if isPictureInPicture {
            // Still opening: back the moment it has.
            returnAfterStart = true
        }
    }

    private func cancelSettlingReturn() {
        guard settlingReturn else { return }
        settleToken += 1
        settlingReturn = false
    }

    /// Where the post's player is on the screen (the window's coordinates), or nil while its layer is in no view.
    private func inlineFrameInWindow() -> CGRect? {
        guard inlineLayer.superlayer != nil, inlineLayer.bounds.width > 0 else { return nil }
        return inlineLayer.convert(inlineLayer.bounds, to: nil)
    }

    /// Closes the floating window so the video flies back into the post -- once the post has stopped moving. The system animates the
    /// window to where the player is *when it starts* and there is no way to steer it afterwards, so a return started while the
    /// reader is still scrolling lands where the player used to be. So: sample the player's place every 50 ms and start the
    /// animation after it has held still for 150 ms (or after 3 s of scrolling, which is no worse than before). A post that
    /// leaves the screen again in the meantime cancels the return (`cancelSettlingReturn`), and so does anything that ends the video.
    private func stopPictureInPictureWhenSettled() {
        guard !settlingReturn, !returningInline else { return }
        settlingReturn = true
        settleToken += 1
        let token = settleToken
        let host = inlineHost
        Task { @MainActor [weak self] in
            let started = ContinuousClock.now
            // Where the current still run began: each sample is compared with *this*, not with the sample before it, so a slow
            // drift (under a point per sample) can't pass as "still".
            var anchor: CGRect?
            var still = 0
            while true {
                try? await Task.sleep(for: .milliseconds(50))
                // (Cancelled, the window closed by its own X, or the video replaced: nothing to return.)
                guard let self else { return }
                // (A different host -- the gallery opened or closed over the post -- is another destination: this wait was for the old one.)
                guard self.settleToken == token, self.presented == nil, self.inlineHost == host, self.pip?.isPictureInPictureActive == true else {
                    if self.settleToken == token { self.settlingReturn = false }
                    return
                }
                let frame = self.inlineFrameInWindow()
                // (A missing frame -- the post's layer is in no view -- is never "settled": there is nothing to fly back to.)
                if let frame, let from = anchor, Self.sameSpot(from, frame) { still += 1 } else { still = 0; anchor = frame }
                if still >= 3 || ContinuousClock.now - started > .seconds(3) { break }
            }
            guard let self, self.settleToken == token else { return }
            self.settlingReturn = false
            guard self.presented == nil, self.inlineHost == host, self.pip?.isPictureInPictureActive == true else { return }
            // The post has to be on screen to receive the video: with its layer detached (it unmounted or scrolled off while
            // we waited) the window stays floating until a visibility report brings it back.
            guard self.inlineFrameInWindow() != nil, self.visibleHosts.contains(self.inlineHost ?? "") else { return }
            self.returningInline = true
            self.resumeOnStop = self.progress.isPlaying
            self.pip?.stopPictureInPicture()
        }
    }

    /// Whether two samples of the player's place are the same spot (within a point).
    private static func sameSpot(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1 && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
    }

    /// The reader is done with the video: it ends, and the queue is told (`PlaybackCenter.videoClosed`).
    func close() {
        let closed = item?.id
        end()
        if let closed { queue?.videoClosed(closed) }
    }

    /// Ends the video: the viewer closes, PiP (if on) goes away and the place is remembered.
    func end() { end(keepingWindow: false) }

    /// `keepingWindow`: the next video takes over the player, and with it the Picture in Picture window (`open`).
    private func end(keepingWindow: Bool) {
        stopWatchingItem()
        openedURL = nil
        isStream = false
        if let player, let item, let progressObserver {
            remember(player.currentTime().seconds, of: item, duration: player.currentItem?.duration.seconds)
            player.removeTimeObserver(progressObserver)
        }
        progressObserver = nil
        if let displayObserver, let observed = displayObserverPlayer { observed.removeTimeObserver(displayObserver) }
        displayObserver = nil
        displayObserverPlayer = nil
        statusObservation = nil
        // (Its player is paused and let go below; the closing window's layer keeps it until then.)
        if !keepingWindow { retirePictureInPicture() }
        postOrigin = nil
        scrollAwayPiPPending = false
        returnWhenVisible = false
        returnAfterStart = false
        resumeOnStop = false
        returnHosts = [:]
        floatingHost = nil
        floatToken += 1
        settleToken += 1
        settlingReturn = false
        hostHidden = false
        isFloatingOut = false
        isPulled = false
        floatOutcome = nil
        floatAsked = nil
        playbackSession += 1
        if !keepingWindow { inlineLayer.player = nil }
        inlineItemId = nil
        inlineHost = nil
        progress.reset()
        returningInline = false
        isReturningToViewer = false
        opener = nil
        player?.pause()
        if !keepingWindow { controller.player = nil }
        player = nil
        item = nil
        show(nil)
        if !keepingWindow { isPictureInPicture = false; floatedOnLeaving = false }
    }

    /// The viewer has closed: with the video in PiP or in a player on the page it goes on there; otherwise it ends.
    func dismissViewer() {
        guard presented != nil else { return }
        if isPictureInPicture {
            show(nil)
        } else if inlineItemId != nil && inlineItemId == item?.id {
            // Opened from a post's own player: back to the post, playing on if it was (in Picture in Picture if the post has since
            // scrolled away).
            show(nil)
            if let host = inlineHost {
                // (From what the scroll view reports now, not the cached flag: the tile may have been dropped while the viewer was up.)
                hostHidden = !visibleHosts.contains(host)
                if hostHidden { floatWhenPossible(host: host) } else { returnToPost() }
            }
        } else {
            close()
        }
    }

    private func remember(_ seconds: Double) {
        guard let item else { return }
        remember(seconds, of: item, duration: player?.currentItem?.duration.seconds)
    }

    private func remember(_ seconds: Double, of item: MediaItem, duration: Double?) {
        guard seconds.isFinite else { return }
        positions.set(seconds, duration: duration, for: item.id)
    }

    // MARK: AVPictureInPictureControllerDelegate (the inline player's)

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === pip else { return }
        isPictureInPicture = true
        scrollAwayPiPPending = false
        floatedOnLeaving = UIApplication.shared.applicationState != .active
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        // (Its video ended while the window was still opening.)
        guard controller === pip else { controller.stopPictureInPicture(); return }
        if isFloatingOut { floatOutcome = true }
        // (The window a pull asked for came after all, with the viewer already back in place: it still gets the video.)
        else if floatAsked == playbackSession { leaveViewerFloating() }
        // (The viewer was opened while a window was still on its way: the two become one.)
        else if presented != nil, !floatedOnLeaving { bringWindowIntoViewer() }
        floatAsked = nil
        // The post came back into view while the window was opening.
        if returnAfterStart { returnAfterStart = false; returnFromPictureInPicture() }
    }

    func pictureInPictureControllerWillStopPictureInPicture(_ controller: AVPictureInPictureController) {
        if controller === pip { resumeOnStop = resumeOnStop || progress.isPlaying }
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        guard controller === pip else { closingWindows.removeAll { $0 === controller }; return }
        isPictureInPicture = false
        refusedWindow = playbackSession
        if isFloatingOut { floatOutcome = false }
        floatAsked = nil
        returnAfterStart = false
        returnWhenVisible = false
        // A video that scrolled away and couldn't float would play on with nothing to see.
        if scrollAwayPiPPending, hostHidden, let host = inlineHost { moveToWindow(from: host) }
        scrollAwayPiPPending = false
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        // (A window whose video was ended here: whatever is open now is not what was floating.)
        guard controller === pip else { closingWindows.removeAll { $0 === controller }; return }
        isPictureInPicture = false
        floatedOnLeaving = false
        returnWhenVisible = false
        returnAfterStart = false
        // Coming back into the post or the viewer: a video that was playing keeps playing.
        let resume = resumeOnStop
        resumeOnStop = false
        if returningInline {
            returningInline = false
            if resume { player?.play() }
            // The post left the screen again while the window was closing: out it goes again, rather than playing unseen.
            if hostHidden, let host = inlineHost { floatWhenPossible(host: host) }
            return
        }
        if isReturningToViewer { isReturningToViewer = false; if resume { player?.play() }; return }
        // The PiP window's close button (or the video ending there): the video is done, unless the reader is looking at it in the
        // viewer or the post.
        if presented == nil || UIApplication.shared.applicationState == .background { close() }
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        // (Closed by the app, which has already seen to where it goes.)
        if returningInline || isReturningToViewer || controller !== pip { completionHandler(true); return }
        // The window's own "restore": back to the gallery page or, after leaving the app, the post it was in; else the viewer.
        if presented == nil, let inlineHost, inlineHost != Self.playerHost, visibleHosts.contains(inlineHost),
           floatedOnLeaving || inlineHost.hasPrefix("gallery|") {
            returningInline = true
            resumeOnStop = progress.isPlaying
            completionHandler(true)
        } else {
            bringWindowIntoViewer(then: completionHandler)
        }
        floatedOnLeaving = false
    }
}

/// The open video's clock, apart from `VideoCenter` so its half-second ticks redraw only the inline controls (every post card
/// observes the center).
@MainActor
final class VideoProgress: ObservableObject {
    @Published var seconds = 0.0
    @Published var duration = 0.0
    @Published var isPlaying = false

    func update(seconds: Double, duration: Double?) {
        if seconds.isFinite { self.seconds = seconds }
        if let duration, duration.isFinite, duration > 0 { self.duration = duration }
    }

    func reset() {
        seconds = 0
        duration = 0
        isPlaying = false
    }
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

/// The viewer's picture. The app's own one (`VideoCenter.inlineLayer`) is always here, and is what grows from the post, follows a pulling
/// finger and flies to and from Picture in Picture; the system's player, with its controls, is on top of it while nothing moves.
@MainActor
final class VideoStageController: UIViewController {
    private let picture = LayerHostView()
    private var poster: UIView?
    private let system: AVPlayerViewController
    private let center: VideoCenter
    private var readiness: NSKeyValueObservation?
    private var fallback: Task<Void, Never>?
    private var showsSystem = false
    private var hasOpened = false
    /// The room the viewer's own bar takes at the top, which the system's controls stay under. (The picture has the whole screen.)
    private let barHeight: CGFloat
    /// Where the picture is on the screen, full size.
    private var restingFrame = CGRect.zero
    /// The picture has begun to come up; it is in place.
    var opening: () -> Void = {}
    var arrived: () -> Void = {}
    /// Whether the picture is where it belongs, not under a finger.
    var isResting: () -> Bool = { true }

    init(center: VideoCenter, barHeight: CGFloat) {
        self.center = center
        self.barHeight = barHeight
        system = center.controller
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        // (The viewer's own black is behind it, so the bars beside the picture don't travel with the finger.)
        view.backgroundColor = .clear
        system.view.backgroundColor = .clear
        system.view.alpha = 0
        system.additionalSafeAreaInsets.top = barHeight
        if system.parent != nil { Self.detach(system) }
        addChild(system)
        view.addSubview(system.view)
        system.didMove(toParent: self)
        picture.isUserInteractionEnabled = false
        view.addSubview(picture)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        system.view.frame = view.bounds
        // (Not its frame, which means nothing while it is drawn smaller.)
        picture.bounds = CGRect(origin: .zero, size: view.bounds.size)
        picture.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        poster?.frame = picture.bounds
        openIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        openIfNeeded()
    }

    /// Shows this video's picture, over its poster until there is one.
    func show(_ layer: AVPlayerLayer, hasPicture: Bool) {
        picture.claim(layer)
        if hasPicture {
            poster?.removeFromSuperview()
            poster = nil
        } else if poster == nil, let url = center.item?.thumbnailURL {
            let address = center.authorizer.authorize(url)
            let made = UIHostingConfiguration { AsyncImage(url: address) { $0.resizable().scaledToFit() } placeholder: { Color.clear } }
                .margins(.all, 0).makeContentView()
            made.backgroundColor = .clear
            made.frame = picture.bounds
            picture.insertSubview(made, at: 0)
            poster = made
        }
    }

    /// Puts the system's player on top, once it has the picture too, or takes it away.
    func showSystem(_ shows: Bool) {
        guard shows != showsSystem else { return }
        showsSystem = shows
        readiness = nil
        fallback?.cancel()
        guard shows else {
            system.view.alpha = 0
            view.bringSubviewToFront(picture)
            return
        }
        // (Under the picture meanwhile, where it can still be tapped.)
        system.view.alpha = 1
        readiness = system.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, change in
            guard change.newValue == true else { return }
            Task { @MainActor in self?.raiseSystem() }
        }
        // A video that can't be shown still gets its controls, which say so.
        fallback = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled { self?.raiseSystem() }
        }
    }

    private func raiseSystem() {
        guard showsSystem else { return }
        readiness = nil
        fallback?.cancel()
        view.bringSubviewToFront(system.view)
    }

    private func openIfNeeded() {
        guard view.window != nil, view.bounds.width > 0, view.bounds.height > 0 else { return }
        if isResting() { restingFrame = view.convert(view.bounds, to: nil) }
        guard !hasOpened else { return }
        hasOpened = true
        var grows = false
        if case .grows(let from) = center.arrival {
            grows = true
            place(at: from)
        }
        // (Not in the layout pass, nor in the transaction that puts the viewer up, which has animations off.)
        DispatchQueue.main.async { [self] in
            center.stageIsReady = true
            opening()
            guard grows else { return arrived() }
            UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
                self.picture.transform = .identity
                self.picture.alpha = 1
            } completion: { _ in self.arrived() }
        }
    }

    /// Shrinks the picture to `frame` on the screen, or fades it out.
    func close(to frame: CGRect?, then finish: @escaping () -> Void) {
        showSystem(false)
        UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.place(at: frame)
        } completion: { _ in finish() }
    }

    private func place(at frame: CGRect?) {
        if let frame, !UIAccessibility.isReduceMotionEnabled, let spot = VideoExpansion.place(
            tileX: frame.minX, tileY: frame.minY, tileWidth: frame.width, tileHeight: frame.height,
            screenX: restingFrame.minX, screenY: restingFrame.minY, screenWidth: restingFrame.width, screenHeight: restingFrame.height,
            aspect: center.pictureAspect) {
            picture.transform = CGAffineTransform(a: spot.scale, b: 0, c: 0, d: spot.scale, tx: spot.x, ty: spot.y)
        } else {
            picture.transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(scaleX: 0.85, y: 0.85)
            picture.alpha = 0
        }
    }

    /// The system's player is `VideoCenter`'s and outlives this.
    func letGo() {
        fallback?.cancel()
        readiness = nil
        picture.release()
        if system.parent === self { Self.detach(system) }
        center.stageIsReady = false
    }

    private static func detach(_ child: UIViewController) {
        child.willMove(toParent: nil)
        child.view.removeFromSuperview()
        child.removeFromParent()
    }
}

/// Lets the viewer tell its stage to close.
@MainActor
private final class VideoStageHandle {
    weak var controller: VideoStageController?
}

/// The stage as a SwiftUI view. Pulling the video down is a UIKit pan on it, beside the system player's own gestures: a SwiftUI one isn't
/// told of touches that player takes.
private struct VideoStage: UIViewControllerRepresentable {
    @ObservedObject var center: VideoCenter
    let handle: VideoStageHandle
    let pull: VideoPullState
    let showsSystem: Bool
    let barHeight: CGFloat
    /// The screen was tapped, whatever was there.
    let tapped: () -> Void
    /// The finger lifted at this distance down, moving at this speed (nil: the system took the touch away).
    let released: ((dragged: CGFloat, velocity: CGFloat)?) -> Void
    let opening: () -> Void
    let arrived: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(center: center, pull: pull) }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let center: VideoCenter
        let pull: VideoPullState
        var released: ((dragged: CGFloat, velocity: CGFloat)?) -> Void = { _ in }
        var tapped: () -> Void = {}

        init(center: VideoCenter, pull: VideoPullState) {
            self.center = center
            self.pull = pull
        }

        @objc func touched(_ tap: UITapGestureRecognizer) { tapped() }

        @objc func panned(_ pan: UIPanGestureRecognizer) {
            // (In the window's coordinates: the view itself moves with the finger.)
            let window = pan.view?.window
            let moved = pan.translation(in: window)
            switch pan.state {
            case .began, .changed:
                if pan.state == .began { center.isPulled = true }
                pull.offset = CGSize(width: moved.x, height: max(0, moved.y))
            case .ended:
                released((dragged: moved.y, velocity: pan.velocity(in: window).y))
            default:
                released(nil)
            }
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            guard let view = pan.view, pull.follows else { return false }
            let velocity = pan.velocity(in: view.window)
            guard VideoPull.begins(x: velocity.x, y: velocity.y), view.bounds.width > 0, view.bounds.height > 0 else { return false }
            // It shrinks about the finger, so what is under the finger stays there.
            let point = pan.location(in: view)
            pull.anchor = UnitPoint(x: point.x / view.bounds.width, y: point.y / view.bounds.height)
            pull.size = view.bounds.size
            return true
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeUIViewController(context: Context) -> VideoStageController {
        let stage = VideoStageController(center: center, barHeight: barHeight)
        stage.isResting = { [pull] in pull.offset == .zero }
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        stage.view.addGestureRecognizer(pan)
        // (Beside the system player's own tap, which brings its controls up.)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.touched(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        stage.view.addGestureRecognizer(tap)
        handle.controller = stage
        return stage
    }

    func updateUIViewController(_ stage: VideoStageController, context: Context) {
        context.coordinator.released = released
        context.coordinator.tapped = tapped
        stage.opening = opening
        stage.arrived = arrived
        // (Once the viewer is going, the picture is somebody else's.)
        if center.presented != nil { stage.show(center.inlineLayer, hasPicture: center.hasPicture) }
        stage.showSystem(showsSystem)
    }

    static func dismantleUIViewController(_ stage: VideoStageController, coordinator: Coordinator) { stage.letGo() }
}

/// Where a full-screen video is under a pulling finger. Its own object, which only `VideoPullStyle`/`VideoPullFade` observe, so a touch
/// moves the picture without re-running the viewer's body.
@MainActor
final class VideoPullState: ObservableObject {
    @Published var offset = CGSize.zero
    /// How much of the black and the bar there is, apart from the pull: they come in as the picture grows and go as it shrinks.
    @Published var shown: CGFloat = 0
    /// Where on the picture the finger took hold, and the size of the view it is in.
    var anchor = UnitPoint.center
    var size = CGSize.zero
    /// Whether a pull may begin (not while the picture is on its way anywhere).
    var follows = false
}

private struct VideoPullStyle: ViewModifier {
    @ObservedObject var pull: VideoPullState

    func body(content: Content) -> some View {
        content
            .scaleEffect(VideoPull.scale(dragged: pull.offset.height, height: pull.size.height), anchor: pull.anchor)
            .offset(pull.offset)
    }
}

/// Fades what it wraps as the video is pulled down (`sooner`: that many times faster than the black behind it).
private struct VideoPullFade: ViewModifier {
    @ObservedObject var pull: VideoPullState
    var sooner: CGFloat = 1

    func body(content: Content) -> some View { content.opacity(VideoPull.backdrop(dragged: pull.offset.height * sooner) * pull.shown) }
}

/// A video, full screen, grown from wherever it was playing. Pull it down and it follows the finger, shrinking over the page behind it: let
/// go and it goes on in Picture in Picture (a paused one closes), or push it back up. The picture has the whole screen, the iPhone Duo's
/// control strip included; only the controls stay inside the safe area. The system's sit under a bar of our own (title, the queue, close), so
/// the close button can never land on the system's AirPlay button. Where that bar is over the picture it goes after a moment, as theirs do,
/// and a tap brings it back. PiP (our button, or leaving the app mid-play) keeps the video going in a window.
struct VideoViewer: View {
    @ObservedObject var center: VideoCenter
    @EnvironmentObject private var playback: PlaybackCenter
    @EnvironmentObject private var session: NativeSession
    @State private var showsQueue = false
    @State private var pull = VideoPullState()
    @State private var stage = VideoStageHandle()
    @State private var hasArrived = false
    @State private var isClosing = false
    @State private var showsBar = true
    /// Bumped by every tap: the bar shows, and stays its few seconds from then.
    @State private var barAsks = 0
    @State private var isPlaying = false
    @State private var pointer = Pointer()

    private static let buttonRowHeight: CGFloat = 48
    /// The title, and the star and save buttons.
    private static let titleRowHeight: CGFloat = 36
    private static let barHeight = buttonRowHeight + titleRowHeight

    /// A mouse over the viewer. (An object nothing observes: it moves many times a second.)
    private final class Pointer {
        var lastMoved = Date.distantPast
        var isOverBar = false
        var isBusy: Bool { isOverBar || Date().timeIntervalSince(lastMoved) < 3 }
    }

    /// What brings the bar back: a tap, the video stopping, another video, or the screen turned.
    private struct BarMoment: Equatable {
        let asks: Int
        let isPlaying: Bool
        let video: String?
        let screen: CGSize
    }

    /// Whether the picture stays put, so the system's player can be on top of it.
    private var isSettled: Bool {
        hasArrived && !isClosing && !center.isPulled && !center.isFloatingOut && !center.isPictureInPicture && !center.isReturningToViewer
    }

    private var bar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { close() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2).symbolRenderingMode(.hierarchical).foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close")
                Spacer(minLength: 0)
                if playback.hasPrevious { barButton("backward.end.fill", "Previous") { playback.previous() } }
                if playback.hasNext { barButton("forward.end.fill", "Next") { playback.next() } }
                if center.canPictureInPicture { barButton("pip.enter", "Picture in Picture") { floatOut() } }
                if let route = center.item?.postRoute {
                    barButton("text.bubble", "View Post") {
                        close {
                            playback.showsFullPlayer = false
                            session.showOverPages(route)
                        }
                    }
                }
                barButton("list.bullet", "Queue") { showsQueue = true }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: Self.buttonRowHeight)
            HStack(spacing: 12) {
                Text(center.item?.title ?? "")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                Spacer(minLength: 0)
                if let item = center.item, let marks = MarkButtons(media: item, style: .onDark, spacing: 18) { marks }
            }
            .padding(.horizontal, 18)
            .frame(minHeight: Self.titleRowHeight)
        }
        .background {
            // (Read over a bright picture, too.)
            LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: [.top, .horizontal]).allowsHitTesting(false)
        }
        .onHover { pointer.isOverBar = $0 }
        .opacity(showsBar ? 1 : 0)
        .modifier(VideoPullFade(pull: pull, sooner: 2.5))
        .allowsHitTesting(showsBar && !center.isFloatingOut && !isClosing)
    }

    private var picture: some View {
        VideoStage(
            center: center, handle: stage, pull: pull, showsSystem: isSettled, barHeight: Self.barHeight, tapped: { barAsks += 1 }, released: released,
            opening: { withAnimation(.easeOut(duration: 0.3)) { pull.shown = 1 } },
            arrived: {
                hasArrived = true
                pull.follows = true
            })
            // (Gone once the window has the picture, or its empty place would be seen.)
            .opacity(center.isFloatingOut && center.isPictureInPicture ? 0 : 1)
            .modifier(VideoPullStyle(pull: pull))
            .allowsHitTesting(!center.isFloatingOut && !isClosing)
            .ignoresSafeArea()
    }

    /// Shows the bar, and hides it after a few seconds if the video is playing under it.
    private func passBar(over screen: CGSize, safeTop: CGFloat) async {
        withAnimation(.easeOut(duration: 0.2)) { showsBar = true }
        repeat {
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
        } while !isSettled || showsQueue || !center.progress.isPlaying || center.knownPictureAspect == nil || pointer.isBusy || UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
        guard VideoScreen.isCovered(top: safeTop + Self.barHeight, width: screen.width, height: screen.height, aspect: center.pictureAspect) else { return }
        withAnimation(.easeIn(duration: 0.3)) { showsBar = false }
    }

    var body: some View {
        GeometryReader { safe in
            let insets = safe.safeAreaInsets
            let screen = CGSize(width: safe.size.width + insets.leading + insets.trailing, height: safe.size.height + insets.top + insets.bottom)
            ZStack(alignment: .top) {
                picture
                bar
            }
            .task(id: BarMoment(asks: barAsks, isPlaying: isPlaying, video: center.item?.id, screen: screen)) { await passBar(over: screen, safeTop: insets.top) }
        }
        // (A mouse has no need to click for it.)
        .onContinuousHover { phase in
            guard case .active = phase else { return }
            pointer.lastMoved = Date()
            if !showsBar { barAsks += 1 }
        }
        .onReceive(center.progress.$isPlaying.removeDuplicates()) { isPlaying = $0 }
        .errorPopoverHost()
        .background(Color.black.ignoresSafeArea().modifier(VideoPullFade(pull: pull)))
        // (The black is faded by the pull, so the cover itself has none: the page behind shows through.)
        .presentationBackground(.clear)
        .preferredColorScheme(.dark)
        .statusBarHidden(false)
        .sheet(isPresented: $showsQueue) { QueueSheet(playback: playback) }
        .accessibilityAction(.escape) { close() }
    }

    /// The picture shrinks back to where it came from, and the video goes on there (or ends, if that was no player).
    private func close(then finish: @escaping () -> Void = {}) {
        guard !isClosing else { return }
        isClosing = true
        pull.follows = false
        let id = center.item?.id
        let done = {
            // (Something else may have been opened, or this one ended, on the way.)
            if center.item?.id == id { center.dismissViewer() }
            finish()
        }
        withAnimation(.easeInOut(duration: 0.3)) {
            pull.shown = 0
            pull.offset = .zero
        }
        guard let controller = stage.controller else { return done() }
        controller.close(to: center.closingFrame, then: done)
    }

    private func released(_ lift: (dragged: CGFloat, velocity: CGFloat)?) {
        guard let lift, VideoPull.floats(dragged: lift.dragged, velocity: lift.velocity, height: pull.size.height) else { return putBack() }
        // (Nothing playing to carry on, or no Picture in Picture on this device: the same as the close button.)
        guard center.canFloatOut else { return close() }
        // The window opens from here, and only the system knows where it goes: it is not kept waiting, and the picture drifts on meanwhile.
        withAnimation(.easeOut(duration: 0.25)) { pull.offset.height += VideoPull.coast(velocity: lift.velocity) }
        floatOut()
    }

    private func floatOut() {
        guard center.canFloat, !center.isFloatingOut else { return }
        pull.follows = false
        withAnimation(.easeOut(duration: 0.25)) { pull.shown = 0 }
        Task { @MainActor in
            let floated = await center.floatOut()
            pull.follows = true
            if !floated { putBack() }
        }
    }

    private func putBack() {
        withAnimation(.spring(duration: 0.3)) {
            pull.offset = .zero
            pull.shown = 1
        } completion: {
            // (Unless it was caught again on the way.)
            if pull.offset == .zero { center.isPulled = false }
        }
    }

    private func barButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).foregroundStyle(.white).frame(width: 40, height: 44) }
            .accessibilityLabel(label)
    }
}

// MARK: Inline video

private struct VideoRoomKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    /// The height a page of videos shows at once, for the cards that take the shape of their video (0: not known yet).
    var videoRoom: CGFloat {
        get { self[VideoRoomKey.self] }
        set { self[VideoRoomKey.self] = newValue }
    }
}

/// An inline player's bounds: as wide as it is offered and the shape of its video (nil: all it is offered). `room`: with one, no taller
/// than that.
private struct VideoCardShape: ViewModifier {
    let ratio: Double?
    let room: CGFloat?

    func body(content: Content) -> some View {
        if let ratio, let room {
            Bounds(ratio: ratio, room: room) { content }
        } else if let ratio {
            content.aspectRatio(ratio, contentMode: .fit).frame(maxWidth: .infinity)
        } else {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private struct Bounds: Layout {
        let ratio: Double
        let room: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let offered = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 180)).width
            let width = offered.isFinite ? offered : 320
            return CGSize(width: width, height: VideoShape.height(width: width, ratio: ratio, room: room))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for subview in subviews { subview.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(bounds.size)) }
        }
    }
}

/// Hosts `VideoCenter.inlineLayer`: the app's one picture, drawn wherever the playing video is. It has it when it `claim`s it, until another
/// host does, so the picture goes from one place to the next without ever being nowhere.
final class LayerHostView: UIView {
    private(set) var hosted: AVPlayerLayer?

    func claim(_ picture: AVPlayerLayer) {
        if let hosted, hosted !== picture { release() }
        hosted = picture
        guard picture.superlayer !== layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.addSublayer(picture)
        picture.frame = bounds
        CATransaction.commit()
    }

    /// (Only if it is still here: another host may have taken it since.)
    func release() {
        if let hosted, hosted.superlayer === layer { hosted.removeFromSuperlayer() }
        hosted = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let hosted, hosted.superlayer === layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hosted.frame = bounds
        CATransaction.commit()
    }
}

/// A player's picture that stays where it is (the media editor's).
struct PlayerLayerView: UIViewRepresentable {
    let layer: AVPlayerLayer

    func makeUIView(context: Context) -> LayerHostView { LayerHostView() }
    func updateUIView(_ view: LayerHostView, context: Context) {
        view.backgroundColor = .black
        view.claim(layer)
    }
    static func dismantleUIView(_ view: LayerHostView, coordinator: ()) { view.release() }
}

/// The open video's picture in a post, the small window or the player's sheet.
struct InlineVideoSurface: UIViewRepresentable {
    @ObservedObject var video: VideoCenter
    /// Whose player this is.
    let host: String
    /// Whether what the picture leaves of its frame is black.
    var hasBars = true

    func makeUIView(context: Context) -> LayerHostView { LayerHostView() }

    func updateUIView(_ view: LayerHostView, context: Context) {
        // (Clear until there is a picture, for the poster under it.)
        view.backgroundColor = hasBars && video.hasPicture ? .black : .clear
        video.surfaceAppeared(view, host: host)
        // While the viewer is up the picture is its, and this is where it comes back to.
        if video.presented == nil { view.claim(video.inlineLayer) }
    }

    static func dismantleUIView(_ view: LayerHostView, coordinator: ()) { view.release() }
}

/// A video in a post (Rellm's own, Mastodon's, Bluesky's) or on the Video page: it plays right there -- the poster until it is started, then the video
/// with simple controls -- and, as the web app's inline player does when its post scrolls away, a video that is playing moves into
/// Picture in Picture (the system's window) as its post leaves the screen. Expand (or the PiP window's restore) grows it into the
/// full-screen viewer; coming back to the post from PiP puts the video back in it. Only one video plays at a time.
struct InlineVideoPlayer: View {
    let item: MediaItem
    /// Names this player: the post (and page) it is in and the attachment's position, kept by the view's owner rather than the
    /// view itself, so a post the lazy list rebuilds is still the one that is playing, and the same video in two posts is two
    /// players.
    let hostKey: String
    /// The poster's own proportions (width over height), where the network told us; otherwise 16:9.
    var aspectRatio: Double?
    var alt = ""
    /// Takes the video's own shape, however long or tall, as far as the page has room (`\.videoRoom`): the Video page's cards. The
    /// preview is then drawn just as the video will be.
    var ownShape = false
    /// What "full screen" does: the post's gallery (the post's photos and videos, swiped through), which the post gives it. Without
    /// one it opens the video's own viewer.
    var onExpand: (() -> Void)?
    /// Shown as a page of that gallery: already full screen (no expand button; it fills the page, over the gallery's own black), and not
    /// tied to a scroll view -- the gallery pauses the video when the reader swipes to another page.
    var inGallery = false
    /// What the controls stay clear of at the edges, where the picture reaches those of the screen.
    var controlInsets = EdgeInsets()
    /// Whose media it is, when it isn't being watched as the server's active account.
    var accountId: String?
    /// The poster's menu, if there is more to do with it than queue it.
    var actions: MediaActions?
    @EnvironmentObject private var video: VideoCenter
    @EnvironmentObject private var playback: PlaybackCenter
    @Environment(\.mediaAuthorizer) private var authorizer
    @Environment(\.tabIsSelected) private var tabIsSelected
    /// Whether the scroll view has the player in view (false once it has gone).
    @State private var inViewport = true
    @Environment(\.videoRoom) private var room
    /// The preview's shape, where nothing else tells the video's.
    @State private var previewShape: Double?

    private var ratio: Double {
        if ownShape { return VideoShape.ratio(aspectRatio) ?? previewShape ?? video.previewShapes[item.id] ?? VideoShape.usual }
        return aspectRatio.map { min(max($0, 0.5), 2.4) } ?? 16 / 9
    }
    private var isCurrent: Bool { video.inlineHost == hostKey && video.item?.id == item.id }

    var body: some View {
        ZStack {
            if isCurrent {
                // (One surface whatever becomes of the video, so the picture always has here to come back to.)
                if !video.hasPicture { posterImage }
                InlineVideoSurface(video: video, host: hostKey, hasBars: !inGallery)
                if video.presented != nil || video.isFloatingOut {
                    // The viewer has the picture, or it is on its way to its window.
                    EmptyView()
                } else if video.isPictureInPicture {
                    pictureInPicturePlaceholder
                } else {
                    InlineControls(item: item, canExpand: !inGallery, showsQueue: inGallery ? nil : { playback.showsFullPlayer = true }, expand: onExpand ?? { video.expand() }, insets: controlInsets, progress: video.progress)
                }
            } else {
                poster
            }
        }
        .modifier(VideoCardShape(ratio: inGallery ? nil : ratio, room: ownShape ? room : nil))
        .background(inGallery ? Color.clear : Color.black)
        .clipped()
        // A playing video whose post has left the window carries on in Picture in Picture (or in the small window).
        .modifier(ScrolledAway { if !inGallery { inViewport = $0 } })
        // In view = in the scroll view's window *and* on the tab that is showing (a tab that is no longer the one showing stays
        // built, off to the side).
        .onChange(of: inViewport && tabIsSelected, initial: true) { _, visible in
            video.inlineVisibility(host: hostKey, visible: visible)
        }
        // On screen for a moment and not started: its header is read ahead.
        .task(id: inViewport && tabIsSelected && !isCurrent) {
            guard inViewport, tabIsSelected, !isCurrent else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { video.warm(item, authorizer: authorizer) }
        }
        .onAppear { video.inlineHostMounted(hostKey) }
        .onDisappear { video.inlineHostUnmounted(hostKey) }
        .accessibilityElement(children: .contain)
    }

    private var poster: some View {
        Button {
            guard !TabSwipeGuard.swallowsTap else { return }
            video.playInline(item, authorizer: authorizer, accountId: accountId, stopping: playback, host: hostKey)
        } label: {
            ZStack {
                posterImage
                VStack(spacing: 6) {
                    Image(systemName: "play.circle.fill").font(.system(size: 44)).foregroundStyle(.white).shadow(radius: 4)
                    if item.isProcessing {
                        Text(VideoProcessing.note).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.black.opacity(0.6), in: Capsule())
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { if let actions { actions } else { QueueActions(item: item) } }
        .accessibilityLabel(alt.isEmpty ? "Play video" : "Play video: " + alt)
        .accessibilityValue(item.isProcessing ? VideoProcessing.note : "")
    }

    @ViewBuilder private var posterImage: some View {
        if let preview = item.thumbnailURL {
            MediaImage(url: preview) { phase in
                if case .success(let image) = phase {
                    if ownShape {
                        image.resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background { if VideoShape.ratio(aspectRatio) == nil { shapeReader(image) } }
                    } else if inGallery {
                        image.resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        image.filling()
                    }
                } else {
                    blank
                }
            }
        } else {
            blank
        }
    }

    private var blank: Color { inGallery ? .clear : .secondary.opacity(0.2) }

    /// Reads the preview's own size, for its shape. (Out of sight, and nobody's size but its own.)
    private func shapeReader(_ image: Image) -> some View {
        // measurement-ok: the picture's own size, which nothing it is laid out in changes
        image.fixedSize().hidden().onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            guard let shape = VideoShape.ratio(Double(size.width), over: Double(size.height)), previewShape == nil else { return }
            video.previewShapes[item.id] = shape
            previewShape = shape
        }
    }

    private var pictureInPicturePlaceholder: some View {
        Button {
            guard !TabSwipeGuard.swallowsTap else { return }
            video.returnFromPictureInPicture()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "pip").font(.title)
                Text("Playing in Picture in Picture").font(.footnote.weight(.semibold))
                Text("Tap to bring it back here").font(.caption)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Play/pause, a scrubber, the time, Picture in Picture and expand, over the inline video. A tap on the picture toggles play.
/// A wide player has them in one row; a narrow one (a tile of a two-column grid) puts the scrubber on a thin row of its own above
/// the buttons, so neither the scrubber nor the times are squeezed to nothing (the times are one line, never wrapped).
struct InlineControls: View {
    let item: MediaItem
    var canExpand = true
    /// Opens the player with the queue (nil where there is another way to it).
    var showsQueue: (() -> Void)?
    var expand: () -> Void = {}
    /// Kept clear at the edges, where the picture is under the system's own things.
    var insets = EdgeInsets()
    @EnvironmentObject private var video: VideoCenter
    @ObservedObject var progress: VideoProgress
    @State private var scrubbing: Double?

    /// Below this width (points) the scrubber gets its own row.
    private static let narrowWidth: CGFloat = 300
    /// And below this there is no room for the queue button.
    private static let queueWidth: CGFloat = 230

    var body: some View {
        GeometryReader { geometry in
            let room = geometry.size.width - insets.leading - insets.trailing
            let narrow = room < Self.narrowWidth
            ZStack {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture {
                        guard !TabSwipeGuard.swallowsTap else { return }
                        video.togglePlay()
                    }
                if !progress.isPlaying {
                    Image(systemName: "play.circle.fill").font(.system(size: 44)).foregroundStyle(.white).shadow(radius: 4)
                        .allowsHitTesting(false)
                }
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    VStack(spacing: 0) {
                        if narrow {
                            if progress.duration > 0 { scrubber.padding(.horizontal, 6).frame(height: 18) }
                            HStack(spacing: 4) {
                                playButton
                                Text(pairClock).font(.caption2.monospacedDigit()).lineLimit(1).fixedSize()
                                Spacer(minLength: 0)
                                trailingButtons(room: room)
                            }
                        } else {
                            HStack(spacing: 8) {
                                playButton
                                Text(clock(scrubbing ?? progress.seconds)).font(.caption2.monospacedDigit()).lineLimit(1).fixedSize()
                                if progress.duration > 0 {
                                    scrubber
                                    Text(clock(progress.duration)).font(.caption2.monospacedDigit()).lineLimit(1).fixedSize()
                                } else {
                                    Spacer(minLength: 0)
                                }
                                trailingButtons(room: room)
                            }
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .padding(EdgeInsets(top: 0, leading: insets.leading, bottom: insets.bottom, trailing: insets.trailing))
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
                    .blocksTabSwipe()
                }
            }
        }
    }

    private var playButton: some View {
        Button { video.togglePlay() } label: {
            Image(systemName: progress.isPlaying ? "pause.fill" : "play.fill").frame(width: 30, height: 30)
        }
        .accessibilityLabel(progress.isPlaying ? "Pause" : "Play")
    }

    @ViewBuilder private func trailingButtons(room: CGFloat) -> some View {
        // (A tile too small for it has the full-screen button, whose gallery or viewer has the queue.)
        if let showsQueue, room >= Self.queueWidth {
            Button { showsQueue() } label: {
                Image(systemName: "list.bullet").frame(width: 30, height: 30)
            }
            .accessibilityLabel("Queue")
        }
        if video.canPictureInPicture {
            Button { video.startPictureInPicture() } label: {
                Image(systemName: "pip.enter").frame(width: 30, height: 30)
            }
            .accessibilityLabel("Picture in Picture")
        }
        if canExpand {
            Button { expand() } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 30, height: 30)
            }
            .accessibilityLabel("Full screen")
        }
    }

    private var scrubber: some View {
        Slider(
            value: Binding(get: { min(scrubbing ?? progress.seconds, progress.duration) }, set: { scrubbing = $0 }),
            in: 0...max(progress.duration, 1)
        ) { editing in
            if !editing, let target = scrubbing {
                video.seek(to: target)
                scrubbing = nil
            }
        }
        .controlSize(.mini)
        .tint(.white)
        .frame(minWidth: 40)
        .accessibilityLabel("Position")
    }

    /// "0:09 / 0:11" (just the elapsed time until the length is known).
    private var pairClock: String {
        let elapsed = clock(scrubbing ?? progress.seconds)
        return progress.duration > 0 ? elapsed + " / " + clock(progress.duration) : elapsed
    }

    private func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let whole = Int(seconds)
        let h = whole / 3600, m = (whole % 3600) / 60, s = whole % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// The player behind a `GifvPlayer`: a muted, repeating clip with a player of its own (it shares nothing with `VideoCenter`), made
/// only while the clip is wanted on screen and released as soon as it is not, so a feed of GIFs never decodes them all at once.
/// The clip is checked (playable, a real duration) *before* a looper is made: `AVPlayerLooper` raises an Objective-C exception
/// for a zero-length item, which a remote server could otherwise use to crash the app.
@MainActor
private final class GifvLoop: ObservableObject {
    enum State { case idle, loading, playing, failed }

    /// The shortest clip that is looped: zero would raise in `AVPlayerLooper`, and one of a few microseconds would make it restart
    /// continuously (a remote server chooses the length). A GIF frame is never shorter than 0.01 s, so no real clip is affected.
    static let minimumDuration = 0.01

    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var checking: Task<Void, Never>?
    private var statusWatch: AnyCancellable?
    @Published private(set) var state = State.idle
    @Published private(set) var isPaused = false

    init() {
        player.isMuted = true
        // Silent and decorative: nothing about it should take over the screen, the audio session or AirPlay.
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.audiovisualBackgroundPlaybackPolicy = .pauses
    }

    /// Starts (or, after a failure, retries) the clip; does nothing while it is already loading or playing.
    func load(_ url: URL) {
        guard looper == nil, checking == nil else { return }
        state = .loading
        let asset = AVURLAsset(url: url)
        checking = Task { [weak self] in
            var usable = false
            do {
                let (playable, duration) = try await asset.load(.isPlayable, .duration)
                usable = playable && duration.isNumeric && duration.seconds.isFinite && duration.seconds >= GifvLoop.minimumDuration
            } catch {
                usable = false
            }
            // (Cancelled -- unloaded, scrolled away -- or released: a late answer starts nothing.)
            guard let self, !Task.isCancelled else { return }
            self.checking = nil
            guard usable else { self.state = .failed; return }
            let looper = AVPlayerLooper(player: self.player, templateItem: AVPlayerItem(asset: asset))
            self.looper = looper
            self.statusWatch = looper.publisher(for: \.status)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] status in
                    if status == .failed { self?.fail() }
                }
            self.state = .playing
            if !self.isPaused { self.player.play() }
        }
    }

    /// Pause or resume. While the clip is still being checked this only records what the reader wants (it starts, or stays
    /// still, when the check finishes); there is nothing queued to play or pause yet.
    func toggle() {
        guard state == .playing || state == .loading else { return }
        isPaused.toggle()
        guard state == .playing else { return }
        if isPaused { player.pause() } else { player.play() }
    }

    private func fail() {
        release()
        state = .failed
    }

    private func release() {
        checking?.cancel()
        checking = nil
        statusWatch = nil
        looper?.disableLooping()
        looper = nil
        player.pause()
        player.removeAllItems()
    }

    func unload() {
        release()
        state = .idle
    }
}

private final class GifvHostView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

private struct GifvSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> GifvHostView {
        let view = GifvHostView()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: GifvHostView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

/// A Mastodon `gifv` -- an animated GIF Mastodon converted to a silent MP4 -- the way the web app's `<video autoplay loop muted>`
/// plays it: it starts by itself once on screen, repeats, has no controls, no sound, no Picture in Picture, and doesn't touch the
/// app's audio (what is playing keeps playing). A tap pauses and resumes it. It stops while it is scrolled off, on another tab or
/// the app is in the background, and with Reduce Motion on it waits (poster, tap to play) as a GIF should.
struct GifvPlayer: View {
    let item: MediaItem
    var aspectRatio: Double?
    var alt = ""
    /// The post's sensitive-content warning is still up: nothing is fetched or decoded behind it.
    var concealed = false
    @StateObject private var loop = GifvLoop()
    @Environment(\.tabIsSelected) private var tabIsSelected
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inViewport = true
    /// The reader tapped it to play with Reduce Motion on (autoplaying never counts, so turning Reduce Motion on stops a clip
    /// that was only autoplaying).
    @State private var optedIn = false

    private var ratio: Double { aspectRatio.map { min(max($0, 0.5), 2.4) } ?? 16 / 9 }
    /// Whether the clip should be running now: on screen, on the showing tab, the app active, not under a warning, and -- with
    /// Reduce Motion -- only once the reader asked.
    private var wantsPlayback: Bool {
        inViewport && tabIsSelected && scenePhase == .active && !concealed && (!reduceMotion || optedIn)
    }
    private var showsSurface: Bool { loop.state == .playing || loop.state == .loading }

    var body: some View {
        ZStack {
            if let preview = item.thumbnailURL {
                MediaImage(url: preview) { phase in
                    if case .success(let image) = phase { image.resizable().scaledToFit() } else { Color.clear }
                }
            }
            if showsSurface { GifvSurface(player: loop.player) }
            if loop.state == .failed {
                Image(systemName: "arrow.clockwise.circle.fill").font(.system(size: 44)).foregroundStyle(.white).shadow(radius: 4)
            } else if (reduceMotion && !optedIn) || loop.isPaused {
                Image(systemName: "play.circle.fill").font(.system(size: 44)).foregroundStyle(.white).shadow(radius: 4)
            }
        }
        .aspectRatio(ratio, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .background(Color.secondary.opacity(0.2))
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture {
            guard !TabSwipeGuard.swallowsTap, !concealed, let url = item.fileURL else { return }
            if loop.state == .failed {
                // A failed clip tries again.
                loop.unload()
                loop.load(url)
            } else if reduceMotion && !optedIn {
                optedIn = true
            } else {
                loop.toggle()
            }
        }
        .modifier(ScrolledAway { inViewport = $0 })
        .onChange(of: wantsPlayback, initial: true) { _, run in
            if run, let url = item.fileURL { loop.load(url) } else { loop.unload() }
        }
        .onDisappear { loop.unload() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(alt.isEmpty ? "Animated image" : "Animated image: " + alt)
        .accessibilityHint("Double tap to pause or play")
        .accessibilityAddTraits(.isButton)
    }
}

/// Reports whether the view is in the scroll view's window: mostly there on iOS 18+ (`onScrollVisibilityChange`); on iOS 17,
/// while a lazy container has it built (`onAppear`/`onDisappear`).
private struct ScrolledAway: ViewModifier {
    let action: (Bool) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.onScrollVisibilityChange(threshold: 0.35) { visible in action(visible) }
        } else {
            content.onAppear { action(true) }.onDisappear { action(false) }
        }
    }
}
