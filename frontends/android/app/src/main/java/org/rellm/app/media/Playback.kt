package org.rellm.app.media

import android.content.ComponentName
import android.content.Context
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import org.rellm.core.feed.MediaKind
import org.rellm.core.feed.PlaybackQueue
import org.rellm.core.feed.MediaItem as RellmMedia

/**
 * The app's one player and its one queue ([PlaybackQueue]), audio and video together. A track is played by a [MediaController] on the
 * [PlaybackService], so audio goes on with the screen off and shows in the media notification and on the lock screen; a video is played by the
 * [VideoCenter]. This starts whichever the queue's current entry needs, stops the other, and goes on to the next entry when one ends. The mini player
 * over the navigation bar and the full player sheet draw from it.
 */
class PlaybackCenter(private val context: Context, private val prefs: org.rellm.app.Prefs, private val video: VideoCenter) {
    var queue by mutableStateOf(PlaybackQueue())
        private set
    private var audioPlaying by mutableStateOf(false)
    private var audioBuffering by mutableStateOf(false)
    private var audioFailed by mutableStateOf(false)
    private var audioPositionMs by mutableLongStateOf(0L)
    private var audioDurationMs by mutableLongStateOf(0L)
    var speed by mutableStateOf(1f)
        private set
    /** The full player sheet (which draws the video while it is up, wherever that was). */
    var showsFullPlayer: Boolean
        get() = video.inPlayerSheet
        set(value) { video.inPlayerSheet = value }

    /** Called as a track is about to start (the media notification needs a permission). */
    var willStartAudio: (() -> Unit)? = null
    /** The current token for a media address (they last 15 minutes and ride in the URL), kept current by the app. */
    var authorizer: (RellmMedia, String) -> String = { _, url -> url }

    val current: RellmMedia? get() = queue.current
    private val currentIsVideo: Boolean get() = current?.kind == MediaKind.VIDEO
    /** Whether the current entry is a video the [VideoCenter] has open (one that couldn't be opened is still in the queue). */
    private val videoIsOpen: Boolean get() = video.isOpen && video.item?.id == queue.currentId

    val isPlaying: Boolean get() = if (currentIsVideo) videoIsOpen && video.progress.isPlaying else audioPlaying
    val isBuffering: Boolean get() = if (currentIsVideo) videoIsOpen && video.progress.isBuffering else audioBuffering
    val failed: Boolean get() = if (currentIsVideo) videoIsOpen && video.failed else audioFailed
    val positionMs: Long get() = if (currentIsVideo) (if (videoIsOpen) video.progress.positionMs else 0L) else audioPositionMs
    val durationMs: Long get() = if (currentIsVideo) (if (videoIsOpen) video.progress.durationMs else 0L) else audioDurationMs
    val hasNext: Boolean get() = queue.next != null
    val hasPrevious: Boolean get() = queue.previous != null

    /** The bar is for a track. A video has a picture of its own instead (its post's, the viewer's or the small window's), each with its way to the queue, as in the web app. */
    val showsMiniPlayer: Boolean get() = current?.kind == MediaKind.AUDIO

    private var controller: MediaController? = null
    private var pending: (() -> Unit)? = null
    private var connecting = false
    private var reauthorizations = 0

    init {
        video.onOpened = ::videoOpened
        video.onClosed = ::videoClosed
        video.onEnded = ::videoEnded
    }

    private val listener = object : Player.Listener {
        override fun onIsPlayingChanged(playing: Boolean) { audioPlaying = playing; if (!playing) savePosition() }
        override fun onPlaybackStateChanged(state: Int) {
            audioBuffering = state == Player.STATE_BUFFERING
            audioDurationMs = controller?.duration?.takeIf { it > 0 } ?: audioDurationMs
            if (state == Player.STATE_READY) { audioFailed = false; reauthorizations = 0 }
            if (state == Player.STATE_ENDED && holdsCurrent) {
                current?.let { prefs.setVideoPosition(it.id, 0) }
                audioPlaying = false
                // (The system's player goes through a run of tracks by itself; it ends where the queue does, or where a video follows.)
                queue.next?.let { select(it.id) }
            }
        }
        override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
            // The system's player went on to another track of the run it was given (or was told to, from the notification).
            val id = mediaItem?.mediaId ?: return
            if (id == queue.currentId || currentIsVideo || queue.items.none { it.id == id && it.kind == MediaKind.AUDIO }) return
            queue = queue.select(id)
            audioPositionMs = 0; audioDurationMs = 0
        }
        override fun onPlayerError(error: PlaybackException) {
            // A token lasts 15 minutes: a track (or a seek, or a retry) after that is refused. Reopen it with the new one, at the same place, a couple of times.
            val http = error.errorCode == PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS || error.errorCode == PlaybackException.ERROR_CODE_IO_INVALID_HTTP_CONTENT_TYPE
            if (http && reauthorizations < 2) { reauthorizations++; reauthorizeCurrent() } else audioFailed = true
        }
    }

    private fun connect(then: () -> Unit) {
        controller?.let { then(); return }
        pending = then
        if (connecting) return
        connecting = true
        val token = SessionToken(context, ComponentName(context, PlaybackService::class.java))
        val future = MediaController.Builder(context, token).buildAsync()
        future.addListener({
            connecting = false
            runCatching { future.get() }.getOrNull()?.let { c ->
                controller = c
                c.addListener(listener)
                pending?.invoke()
                pending = null
            }
        }, ContextCompat.getMainExecutor(context))
    }

    /** The addresses, tokens included, the system's player was last given, by item. */
    private val handed = HashMap<String, String>()

    private fun mediaItemOf(item: RellmMedia): MediaItem {
        val metadata = MediaMetadata.Builder().setTitle(item.title).setArtist(item.byline).setArtworkUri(item.thumbnailUrl?.let { Uri.parse(authorizer(item, it)) }).build()
        val url = authorizer(item, item.fileUrl ?: "")
        handed[item.id] = url
        return MediaItem.Builder().setUri(url).setMediaId(item.id).setMediaMetadata(metadata).build()
    }

    /** Whether the system's player is on the current track. */
    private val holdsCurrent: Boolean get() = controller?.currentMediaItem?.mediaId.let { it != null && it == queue.currentId }

    // Loading

    /** Hands the current entry to the player for its kind, and stops the other one. */
    private fun startCurrent(autoplay: Boolean = true) {
        val item = queue.current ?: return
        if (item.kind == MediaKind.VIDEO) {
            stopAudio()
            video.openFromQueue(item, autoplay)
            return
        }
        video.end()
        willStartAudio?.invoke()
        connect {
            // (Something else was chosen while the service was starting.)
            if (queue.currentId != item.id) return@connect
            val c = controller ?: return@connect
            val run = queue.audioRun
            val at = run.indexOfFirst { it.id == item.id }.coerceAtLeast(0)
            val position = prefs.videoPosition(item.id)
            audioFailed = false; reauthorizations = 0
            audioDurationMs = 0; audioPositionMs = position
            handed.clear()
            c.setMediaItems(run.map(::mediaItemOf), at, position)
            c.prepare()
            c.playWhenReady = autoplay
        }
    }

    private fun stopAudio() {
        savePosition()
        controller?.run { stop(); clearMediaItems() }
        audioPlaying = false; audioBuffering = false; audioFailed = false; audioPositionMs = 0; audioDurationMs = 0
    }

    /** The queue changed around the current track: the system's player gets the new run without the track missing a beat. */
    private fun syncRun() {
        val c = controller ?: return
        if (!holdsCurrent) return
        val run = queue.audioRun
        // (The same tracks may need other addresses: one queued again as its owner, or the reader now someone else. The server answers an old token too,
        // with a preview, so no error would tell.)
        if (run.map { it.id } == (0 until c.mediaItemCount).map { c.getMediaItemAt(it).mediaId } &&
            run.all { it.id == queue.currentId || handed[it.id] == authorizer(it, it.fileUrl ?: "") }) return
        val at = c.currentMediaItemIndex
        if (at + 1 < c.mediaItemCount) c.removeMediaItems(at + 1, c.mediaItemCount)
        if (at > 0) c.removeMediaItems(0, at)
        val index = run.indexOfFirst { it.id == queue.currentId }
        c.addMediaItems(run.drop(index + 1).map(::mediaItemOf))
        c.addMediaItems(0, run.take(index).map(::mediaItemOf))
    }

    private fun select(id: String, autoplay: Boolean = true) {
        savePosition()
        queue = queue.select(id)
        startCurrent(autoplay)
    }

    // Controls

    /** Plays the track `items[start]`, then the audio after it in the list, then what was already queued. */
    fun play(items: List<RellmMedia>, start: Int) {
        val item = items.drop(start.coerceAtLeast(0)).firstOrNull { it.kind == MediaKind.AUDIO && PlaybackQueue.accepts(it) } ?: return
        savePosition()
        queue = queue.playNow(item, items.drop(items.indexOf(item) + 1).filter { it.kind == MediaKind.AUDIO })
        startCurrent()
    }

    /** Queues an item to play next, or last. An empty queue starts with it. */
    fun enqueue(item: RellmMedia, placement: PlaybackQueue.Placement) {
        val starts = current == null
        queue = queue.enqueue(item, placement)
        if (starts) startCurrent() else syncRun()
    }

    /** Plays an entry of the queue. */
    fun choose(id: String) { if (id == queue.currentId && (holdsCurrent || videoIsOpen)) { if (!isPlaying) toggle() } else select(id) }

    fun move(id: String, offset: Int) { queue = queue.move(id, offset); syncRun() }
    fun moveOnto(id: String, target: String) { queue = queue.moveOnto(id, target); syncRun() }

    /** Takes an entry out. Taking out what is playing goes on with what followed it (playing only if that was). */
    fun remove(id: String) {
        val replaces = id == queue.currentId
        val wasPlaying = isPlaying
        if (replaces) savePosition()
        val left = queue.remove(id)
        when {
            left.current == null -> close()
            replaces -> { queue = left; startCurrent(autoplay = wasPlaying) }
            else -> { queue = left; syncRun() }
        }
    }

    /** Takes out everything but what is playing. */
    fun clearQueue() { queue = queue.clearOthers(); syncRun() }

    /** The media tokens changed: the tracks around the current one are opened with the new ones. (The current one goes on; see [reauthorizeCurrent].) */
    fun tokensChanged() = syncRun()

    /** An item was edited: the player and the queue show it as it is now. */
    fun itemUpdated(item: RellmMedia) { queue = queue.update(item) }

    fun isCurrent(id: String) = queue.currentId == id

    fun toggle() {
        if (currentIsVideo) { if (videoIsOpen) video.togglePlay() else startCurrent(); return }
        val c = controller
        when {
            c == null || !holdsCurrent -> startCurrent()
            c.isPlaying -> c.pause()
            audioFailed -> { reauthorizeCurrent(); c.play() }
            else -> { if (c.playbackState == Player.STATE_ENDED) c.seekTo(0); c.play() }
        }
    }

    fun pause() { controller?.pause(); video.player?.pause() }

    fun next() {
        val next = queue.next ?: return
        // (Within a run the system's player steps along itself; the transition moves the queue.)
        if (next.kind == MediaKind.AUDIO && holdsCurrent && controller?.hasNextMediaItem() == true) { savePosition(); controller?.seekToNextMediaItem(); controller?.play() } else select(next.id)
    }

    fun previous() {
        val previous = queue.previous
        // Past the first few seconds, "previous" restarts what is playing, as everywhere.
        if (positionMs > 3000 || previous == null) seekTo(0)
        else if (previous.kind == MediaKind.AUDIO && holdsCurrent && controller?.hasPreviousMediaItem() == true) { savePosition(); controller?.seekToPreviousMediaItem(); controller?.play() }
        else select(previous.id)
    }

    fun seekTo(ms: Long) { if (currentIsVideo) { if (videoIsOpen) video.seekTo(ms) } else { controller?.seekTo(ms); audioPositionMs = ms } }
    fun skip(ms: Long) {
        if (currentIsVideo) { if (videoIsOpen) video.skip(ms); return }
        controller?.let { seekTo((it.currentPosition + ms).coerceIn(0, it.duration.takeIf { d -> d > 0 } ?: Long.MAX_VALUE)) }
    }

    fun chooseSpeed(value: Float) { speed = value; controller?.setPlaybackSpeed(value) }

    /** Stops everything and empties the queue. */
    fun close() {
        stopAudio()
        video.end()
        queue = PlaybackQueue()
        showsFullPlayer = false
    }

    // What the video player reports

    /** A video was opened from somewhere else (a post, a list): it goes in front of what was queued. */
    private fun videoOpened(item: RellmMedia): RellmMedia {
        stopAudio()
        queue = queue.playNow(item)
        return current?.takeIf { it.id == item.id } ?: item
    }

    private fun videoEnded(item: RellmMedia) {
        if (queue.currentId == item.id) queue.next?.let { select(it.id) }
    }

    /** The reader closed the video: it leaves the queue, and a queued track waits in the mini player ([PlaybackQueue.closeVideo]). */
    private fun videoClosed(item: RellmMedia) {
        if (queue.currentId != item.id) return
        queue = queue.closeVideo(item.id)
        if (current == null) showsFullPlayer = false
    }

    /** Called about twice a second while something is on screen that shows progress. (A video keeps its own clock.) */
    fun tick() {
        val c = controller ?: return
        if (!holdsCurrent) return
        audioPositionMs = c.currentPosition.coerceAtLeast(0)
        if (c.duration > 0) audioDurationMs = c.duration
    }

    /** The tokens were renewed (or one was refused): reopen the current track with the current one, at the same place. */
    fun reauthorizeCurrent() {
        val c = controller ?: return
        val item = current?.takeIf { holdsCurrent } ?: return
        val at = c.currentMediaItemIndex
        val position = c.currentPosition
        val wasPlaying = c.playWhenReady
        c.replaceMediaItem(at, mediaItemOf(item))
        c.seekTo(at, position)
        c.prepare()
        c.playWhenReady = wasPlaying
        audioFailed = false
    }

    private fun savePosition() {
        val c = controller ?: return
        val item = current?.takeIf { holdsCurrent } ?: return
        prefs.setVideoPosition(item.id, c.currentPosition, c.duration.takeIf { it > 0 })
    }
}
