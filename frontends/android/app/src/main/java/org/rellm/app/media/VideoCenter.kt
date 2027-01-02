package org.rellm.app.media

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.Context
import android.os.Build
import android.util.Rational
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.VideoSize
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.Request
import org.rellm.app.Prefs
import org.rellm.core.feed.VideoExpansion
import org.rellm.core.feed.VideoStream
import org.rellm.core.feed.MediaItem as RellmMedia

/** Where the open video is -- its own object, so the clock's ticks redraw only the controls that show it. */
class VideoProgress {
    var positionMs by mutableLongStateOf(0L)
    var durationMs by mutableLongStateOf(0L)
    var isPlaying by mutableStateOf(false)
    var isBuffering by mutableStateOf(false)
    var ended by mutableStateOf(false)

    fun reset() { positionMs = 0; durationMs = 0; isPlaying = false; isBuffering = false; ended = false }
}

/**
 * The one video that is open: owns the player *outside* any composable, so the video survives the post that started it scrolling away (it carries
 * on in the in-app mini player, the web miniplayer's counterpart), moves between a post, the full-screen viewer and the mini player without
 * reloading, goes on in the system Picture in Picture window when the app is left, and remembers where it was. The same design as the iOS
 * app's `VideoCenter`. Only one thing plays at a time, from the one queue [PlaybackCenter] keeps: a video opened anywhere becomes the queue's current
 * entry, and what follows it starts when it ends.
 */
class VideoCenter(private val context: Context, private val prefs: Prefs, private val scope: CoroutineScope) {
    /** The video that is open (null: none). */
    /** What the video is fetched with (the UI tests bring their own). */
    var client = org.rellm.core.OkHttpTransport.defaultClient
    var item by mutableStateOf<RellmMedia?>(null)
        private set
    /** The player for [item]; a composable draws it by attaching a surface. */
    var player by mutableStateOf<ExoPlayer?>(null)
        private set
    /** Whether the full-screen viewer is showing. */
    var presented by mutableStateOf(false)
        private set
    /** Which on-screen player (an `InlineVideo`'s own key, not the media's identity: the same video can be in two posts) draws and controls the video. */
    var inlineHost by mutableStateOf<String?>(null)
        private set
    /** Whether that player is in view (scrolled into the window, on the tab that is showing): when it isn't, the mini player shows the video. */
    var hostVisible by mutableStateOf(true)
        private set
    var failed by mutableStateOf(false)
        private set
    /** In the system's Picture in Picture window (the whole app window shrinks to the video). */
    var inSystemPip by mutableStateOf(false)
        private set
    /** The video's own proportions (width over height), once known. */
    var aspect by mutableStateOf<Float?>(null)
        private set
    val progress = VideoProgress()

    // Handing the picture from one place to the next. The player draws into one view at a time; the one it leaves keeps the last picture it drew,
    // and stays until the next one has a picture of its own, so there is never a moment with none.

    /** Whether the open video has shown anything yet (until then its poster stands in). */
    var hasPicture by mutableStateOf(false)
        private set
    /** The on-screen player the video was handed on from. */
    var handedFrom by mutableStateOf<String?>(null)
        private set
    /** The viewer is about to go: the player under it already draws the video. */
    var handingBack by mutableStateOf(false)
        private set
    private var firstFrame: CompletableDeferred<Unit>? = null
    /** Where each on-screen player is, in the window's pixels. */
    val hostBounds = HashMap<String, Rect>()
    /** Where the viewer grows from: a place in the window's pixels, or the small window. Neither: it fades in. */
    var openedFrom: Rect? = null
        private set
    var openedFromMini = false
        private set
    /** The viewer comes up whole: the system's Picture in Picture window has just grown into the app. */
    var opensWhole = false
        private set
    /** Where the viewer is, in the window's pixels. */
    var viewerBounds: Rect? = null

    /** Waits for the view the video was just handed to to have its picture (not for long, and not for a video that has shown nothing yet). */
    suspend fun awaitPicture() {
        if (hasPicture) withTimeoutOrNull(300) { firstFrame?.await() }
    }

    private fun present(from: Rect?, mini: Boolean = false, whole: Boolean = false) {
        openedFrom = from; openedFromMini = mini; opensWhole = whole
        firstFrame = CompletableDeferred()
        presented = true
    }

    /** Where the viewer goes as it closes: to the player it came from, or the small window if that is out of view (the second of the pair). */
    fun closesTo(): Pair<Rect?, Boolean> {
        val host = inlineHost
        return when {
            inPlayerSheet -> null to false
            host == null -> openedFrom to false
            hostVisible && host in visibleHosts -> hostBounds[host] to false
            else -> null to true
        }
    }

    /** The viewer has shrunk to where the video goes on: once that has the picture, the viewer goes. */
    suspend fun handBack() {
        if (inlineHost != null && isOpen && presented) {
            firstFrame = CompletableDeferred()
            handingBack = true
            awaitPicture()
        }
        if (presented) dismissViewer()
        handingBack = false
    }

    /** The full player sheet is up: it draws the video, wherever that was playing. (Set through [PlaybackCenter.showsFullPlayer].) */
    var inPlayerSheet by mutableStateOf(false)

    /** Told when a video is opened (not by the queue itself), when the reader closes it, and when it has played to its end. */
    var onOpened: ((RellmMedia) -> RellmMedia)? = null
    var onClosed: ((RellmMedia) -> Unit)? = null
    var onEnded: ((RellmMedia) -> Unit)? = null
    /** The current token for a media address (they last 15 minutes and ride in the URL), kept current by the app. */
    var authorizer: (RellmMedia, String) -> String = { _, url -> url }

    /** Whether a Rellm server also serves its videos as HLS ([VideoStream]), set by the app from the server's settings. */
    var streamsVideo: (String) -> Boolean = { false }
    /** Videos whose stream failed here: they play from their file until the app is next started. */
    private val streamless = HashSet<String>()
    /** The open video is being played from its stream. */
    private var isStream = false
    private var patience: Job? = null
    /** How long the videos opened here are, in milliseconds: only a long one is streamed ([VideoStream]). */
    private val lengths = HashMap<String, Long>()
    /** The shapes of videos (by item ID) whose server doesn't say, as their previews have shown them. */
    val previewShapes = androidx.compose.runtime.mutableStateMapOf<String, Float>()
    /** The open video has been ready to play: it stays with the address it began from. */
    private var began = false
    private val warmed = HashSet<String>()

    private var ticker: Job? = null
    private var lastRemembered = 0L
    private var reauthorizations = 0
    private var presentedBeforePip = false
    /** The app is behind others (and not in Picture in Picture): nothing it opens starts by itself. */
    private var appStopped = false

    val isOpen: Boolean get() = item != null && player != null

    /** Whether the in-app mini player shows: the video's own player scrolled out of view (or its page left) while it carries on. */
    val showsMini: Boolean get() = isOpen && inlineHost != null && !hostVisible && (!presented || handingBack) && !inSystemPip && !inPlayerSheet

    private val listener = object : Player.Listener {
        override fun onIsPlayingChanged(playing: Boolean) { progress.isPlaying = playing; if (!playing) remember() }
        override fun onPlaybackStateChanged(state: Int) {
            progress.isBuffering = state == Player.STATE_BUFFERING
            progress.ended = state == Player.STATE_ENDED
            player?.duration?.takeIf { it > 0 }?.let { progress.durationMs = it }
            if (state == Player.STATE_READY) { began = true; failed = false; reauthorizations = 0; patience?.cancel() }
            if (state == Player.STATE_ENDED) item?.let { ended ->
                prefs.setVideoPosition(ended.id, 0)
                // (A video in a post's gallery stays put: what follows would play unseen behind it.)
                if (inlineHost?.startsWith(GALLERY_HOST_PREFIX) != true) onEnded?.invoke(ended)
            }
        }
        /** The file's header says how long it is: a long one goes to its stream instead, before it has begun. */
        override fun onTimelineChanged(timeline: Timeline, reason: Int) {
            val p = player ?: return
            val media = item ?: return
            if (isStream || began || p.duration <= 0) return
            lengths[media.id] = p.duration
            val url = addressOf(media) ?: return
            if (isStream) { replace(p, media, url); watchStream(p) }
        }
        override fun onVideoSizeChanged(size: VideoSize) { if (size.width > 0 && size.height > 0) aspect = size.width * size.pixelWidthHeightRatio / size.height }
        override fun onRenderedFirstFrame() { hasPicture = true; firstFrame?.complete(Unit) }
        override fun onPlayerError(error: PlaybackException) {
            // A stream that fails (the server has none of this video, or its token ran out) goes on from the file.
            if (isStream) return playFile()
            // A token lasts 15 minutes: reopen with the new one, at the same place, a couple of times, before giving up.
            val http = error.errorCode == PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS
            if (http && reauthorizations < 2) { reauthorizations++; reauthorize() } else failed = true
        }
    }

    private fun build(): ExoPlayer =
        ExoPlayer.Builder(context)
            .setMediaSourceFactory(
                DefaultMediaSourceFactory(DefaultDataSource.Factory(context, OkHttpDataSource.Factory(client)))
                    .setLoadErrorHandlingPolicy(RefusalsAreFinal()),
            )
            .setAudioAttributes(AudioAttributes.Builder().setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).setUsage(C.USAGE_MEDIA).build(), true)
            .setHandleAudioBecomingNoisy(true)
            .build()

    /**
     * Opens `media`. The same video that is already open just comes back. `inline`: it plays in the post that started it (`host` names that player)
     * instead of the full-screen viewer, which otherwise goes back to it when it closes. `from`: where the viewer grows from, in the window's pixels.
     */
    fun open(media: RellmMedia, inline: Boolean = false, host: String? = null, from: Rect? = null) {
        val current = player
        if (item?.id == media.id && current != null) {
            // In the small window, and tapped in a page: the window grows into the viewer. (A gallery's page is full screen already, so it goes there.)
            if (inline && showsMini && host?.startsWith(GALLERY_HOST_PREFIX) != true) { current.play(); expand() }
            else if (inline) { handedFrom = null; inlineHost = host; hostVisible = true; current.play() } else expand(from)
            return
        }
        if (media.fileUrl == null) return
        end()
        // (The queue answers with its own entry: a video queued as its owner is opened as them.)
        start(onOpened?.invoke(media) ?: media, inlineHost = host, visible = true, presented = false, autoplay = true)
        if (!inline && isOpen) present(from ?: host?.let { hostBounds[it] })
    }

    /**
     * The queue reached this video: it plays in the full-screen viewer if that is up, else in the small window over the page (or the player sheet), which
     * stand in for a post's own player.
     */
    fun openFromQueue(media: RellmMedia, autoplay: Boolean) {
        val viewer = presented
        val pip = inSystemPip
        end()
        start(media, inlineHost = PLAYER_HOST, visible = false, presented = viewer && !pip, autoplay = autoplay && !appStopped)
        presentedBeforePip = pip
    }

    private fun start(media: RellmMedia, inlineHost: String?, visible: Boolean, presented: Boolean, autoplay: Boolean) {
        val url = addressOf(media) ?: return
        val made = build()
        made.addListener(listener)
        made.setMediaItem(mediaItemOf(media, url), prefs.videoPosition(media.id))
        made.prepare()
        item = media; player = made; began = false; failed = false; reauthorizations = 0; aspect = null; hasPicture = false
        this.inlineHost = inlineHost
        hostVisible = visible
        this.presented = presented
        progress.reset()
        made.playWhenReady = autoplay
        startClock(made)
        if (isStream) watchStream(made)
    }

    /** A stream that doesn't open in time gives way to the file. */
    private fun watchStream(p: ExoPlayer) {
        patience?.cancel()
        patience = scope.launch { delay(VideoStream.PATIENCE_MS); if (player === p && isStream) playFile() }
    }

    /** Where [media] is opened from: its stream if it is known to be long and its server has one, else its file ([isStream] says which). */
    private fun addressOf(media: RellmMedia): String? {
        val playlist = playlistOf(media)
        isStream = playlist != null
        return playlist ?: media.fileUrl
    }

    private fun playlistOf(media: RellmMedia): String? =
        if (media.id !in streamless && streamsVideo(media.source.host)) VideoStream.playlist(media, lengths[media.id]) else null

    private fun playFile() {
        patience?.cancel()
        item?.let { streamless += it.id }
        isStream = false
        reauthorize()
    }

    /**
     * Asks for the beginning of a Rellm video that is on screen, not yet started, so that starting it is quicker: the server fetches a file from its
     * storage the first time it is asked for it, which is most of the wait. (What comes back isn't kept.)
     */
    fun warm(media: RellmMedia) {
        if (item?.id == media.id || VideoStream.mediaId(media) == null || !warmed.add(media.id)) return
        val playlist = playlistOf(media)
        val url = authorizer(media, playlist ?: media.fileUrl ?: return)
        scope.launch(Dispatchers.IO) {
            runCatching {
                val request = Request.Builder().url(url).apply { if (playlist == null) header("Range", "bytes=0-65535") }.build()
                client.newCall(request).execute().use { it.body?.source()?.request(65_536) }
            }
        }
    }

    private fun mediaItemOf(media: RellmMedia, url: String): MediaItem =
        MediaItem.Builder().setUri(authorizer(media, url)).setMediaId(media.id).setMediaMetadata(MediaMetadata.Builder().setTitle(media.title).build()).build()

    private fun reauthorize() {
        val p = player ?: return
        val media = item ?: return
        replace(p, media, media.fileUrl ?: return)
    }

    /** The open video goes on from another address, where it is. */
    private fun replace(p: ExoPlayer, media: RellmMedia, url: String) {
        val at = p.currentPosition
        val playing = p.playWhenReady
        p.setMediaItem(mediaItemOf(media, url), at)
        p.prepare()
        p.playWhenReady = playing
    }

    /** Position and length, twice a second while a video is open; the place is remembered every few seconds. */
    private fun startClock(p: ExoPlayer) {
        ticker?.cancel()
        ticker = scope.launch {
            while (player === p) {
                progress.positionMs = p.currentPosition.coerceAtLeast(0)
                p.duration.takeIf { it > 0 }?.let { progress.durationMs = it }
                if (p.isPlaying && progress.positionMs - lastRemembered !in 0..5000) remember()
                delay(500)
            }
        }
    }

    // Inline playback

    fun togglePlay() {
        val p = player ?: return
        if (p.isPlaying || p.playWhenReady && p.playbackState != Player.STATE_ENDED) p.pause()
        else {
            // A video that played to its end starts over; one that failed tries again.
            if (p.playbackState == Player.STATE_ENDED) p.seekTo(0)
            if (failed) reauthorize()
            p.play()
        }
    }

    fun seekTo(ms: Long) { player?.seekTo(ms); progress.positionMs = ms }
    fun skip(ms: Long) { player?.let { seekTo((it.currentPosition + ms).coerceIn(0, it.duration.takeIf { d -> d > 0 } ?: Long.MAX_VALUE)) } }

    /** The inline player's "expand": the full-screen viewer, carrying on from the same moment. */
    fun expand(from: Rect? = null) {
        if (!isOpen || presented) return
        when {
            from != null -> present(from)
            inPlayerSheet -> present(null)
            showsMini -> present(null, mini = true)
            else -> present(inlineHost?.let { hostBounds[it] })
        }
    }

    /** Whether the video is under way (buffering included), so there is something to carry on in the small window: not paused, over or failed. */
    val isUnderWay: Boolean get() = player?.playWhenReady == true && !progress.ended && !failed

    /**
     * The full-screen video (the viewer's, or a gallery page's) was pulled down: it goes on in the small window over the page, whether or not its post is
     * in view. What showed it goes away once the window has the picture ([handBack], [awaitPicture]).
     */
    fun floatOut() {
        if (!isOpen) return
        // (From a gallery page: the viewer's [handBack] sees to its own.)
        if (!presented) { handedFrom = inlineHost; firstFrame = CompletableDeferred() }
        inlineHost = PLAYER_HOST
        hostVisible = false
    }

    /** Where the small window's corner goes (the bottom right of the page, in the window's pixels), for a video on its way there. */
    var miniCorner: Offset? = null

    /** The post showing the video came into view or left it (scrolled, its page left, its tab deselected). */
    fun inlineVisibility(host: String, visible: Boolean) {
        // (Kept for every player, not only the one drawing the video, so a video handed back to a post knows whether the post is in view.)
        if (visible) visibleHosts += host else visibleHosts -= host
        if (inlineHost == host) hostVisible = visible
    }

    private val visibleHosts = HashSet<String>()

    /**
     * Hands the open video to another on-screen player without stopping it: the gallery opening over the post's tile, and closing back to it. If
     * the player it goes back to is out of view (its post scrolled away, or no longer composed) the mini player carries it on.
     */
    fun moveInline(host: String?) {
        if (!isOpen || inlineHost == host) return
        handedFrom = inlineHost
        firstFrame = CompletableDeferred()
        inlineHost = host
        hostVisible = host == null || host in visibleHosts
    }

    /**
     * A page that was pushed over a tab was closed. A video still playing inline *in that page* ([host] starts with its scope) ends with it, as a
     * video does on iOS when its page is popped. Not one that already carried on in the mini player (it was scrolled away, which keeps it going), one
     * in system Picture in Picture, or one open in the full-screen viewer.
     */
    fun pageClosed(scope: String) {
        val host = inlineHost ?: return
        // (A video open in a post's gallery is hosted as `gallery:<tile key>`: it belongs to the same page.)
        if (host.removePrefix(GALLERY_HOST_PREFIX).startsWith(scope) && hostVisible && !inSystemPip && !presented) close()
    }

    /** The viewer's close button: with the video in Picture in Picture closing just hides the viewer; one opened from a post's own player goes back to the post still playing (the mini player carries it on if the post has scrolled away); otherwise it ends the video. */
    fun dismissViewer() {
        when {
            inSystemPip -> presented = false
            inlineHost != null -> presented = false
            else -> close()
        }
    }

    /** The reader closes the video. */
    fun close() {
        val closed = item
        end()
        closed?.let { onClosed?.invoke(it) }
    }

    /** Ends the video: the viewer closes, the place is remembered. */
    fun end() {
        remember()
        ticker?.cancel(); ticker = null
        patience?.cancel(); patience = null; isStream = false
        player?.run { removeListener(listener); release() }
        player = null; item = null; presented = false; inlineHost = null; hostVisible = true; failed = false; aspect = null; presentedBeforePip = false
        hasPicture = false; handedFrom = null; handingBack = false; openedFrom = null; openedFromMini = false; opensWhole = false
        progress.reset()
    }

    /** The app went to the background without Picture in Picture: a video stops (its place is kept). */
    fun onAppStopped() { appStopped = !inSystemPip; if (!inSystemPip) player?.pause() }
    fun onAppStarted() { appStopped = false }

    private fun remember() {
        val p = player ?: return
        val media = item ?: return
        lastRemembered = p.currentPosition
        prefs.setVideoPosition(media.id, p.currentPosition, p.duration.takeIf { it > 0 })
    }

    // System Picture in Picture

    val canPictureInPicture: Boolean get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O

    /** [exact]: the window is opening now, so where a post's player is counts. */
    fun pipParams(exact: Boolean = false): PictureInPictureParams? {
        if (!canPictureInPicture) return null
        val ratio = (aspect ?: (16f / 9f)).coerceIn(0.42f, 2.38f)
        val b = PictureInPictureParams.Builder().setAspectRatio(Rational((ratio * 1000).toInt(), 1000))
        // With a video playing, leaving the app (Home, another app) goes straight into the window.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) b.setAutoEnterEnabled(isOpen && progress.isPlaying).setSeamlessResizeEnabled(true)
        // The window opens out of the picture itself. (The viewer's is always in the same place; a post's is only asked for by its button, as it scrolls.)
        val shown = if (presented) viewerBounds else inlineHost?.takeIf { exact && hostVisible }?.let { hostBounds[it] }
        b.setSourceRectHint(shown?.let { box ->
            val width = VideoExpansion.fittedWidth(ratio, box.width, box.height)
            val height = width / ratio
            android.graphics.Rect(
                (box.center.x - width / 2).toInt(), (box.center.y - height / 2).toInt(), (box.center.x + width / 2).toInt(), (box.center.y + height / 2).toInt(),
            )
        })
        return b.build()
    }

    /** The inline/viewer PiP button, and the system leaving the app (< Android 12). */
    fun enterSystemPip(activity: Activity) {
        if (!isOpen || !progress.isPlaying) return
        val params = pipParams(exact = true) ?: return
        presentedBeforePip = presented
        runCatching { activity.enterPictureInPictureMode(params) }
    }

    /** The activity's PiP mode changed (`onPictureInPictureModeChanged`); `stopped`: its window is gone (the PiP window's close button). */
    fun onPipChanged(inPip: Boolean, stopped: Boolean) {
        inSystemPip = inPip
        if (inPip) { presentedBeforePip = presented || presentedBeforePip; presented = false; return }
        // Left Picture in Picture: the window was closed (the video ends) or expanded back (the viewer, if that's where it came from).
        if (stopped) close() else if (presentedBeforePip && isOpen) present(null, whole = true)
        presentedBeforePip = false
    }
}

/** A server's "no" (404 for a stream it doesn't have, 401 for a token that ran out) is an answer: only what may pass is asked again. */
private class RefusalsAreFinal : DefaultLoadErrorHandlingPolicy() {
    override fun getRetryDelayMsFor(info: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
        val status = (info.exception as? HttpDataSource.InvalidResponseCodeException)?.responseCode
        return if (status != null && status in 400..499 && status != 408 && status != 429) C.TIME_UNSET else super.getRetryDelayMsFor(info)
    }
}

/** The host-key prefix of the player a post's gallery draws a video in (the tile's own key follows it). */
const val GALLERY_HOST_PREFIX = "gallery:"

/** The host key of a video the queue started, or one pulled down out of full screen: no post's player draws it. */
const val PLAYER_HOST = "player"
