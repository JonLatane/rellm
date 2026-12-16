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
import org.rellm.core.feed.MediaItem as RellmMedia

/**
 * The app's one audio player -- one queue, one player -- as a [MediaController] on the [PlaybackService], so audio goes on with the screen off and
 * shows in the media notification and on the lock screen. The mini player over the navigation bar and the full player sheet draw from it. Only one
 * thing plays at a time: starting a track ends a video ([willStart]) and starting a video ends the track ([VideoCenter] calls [close]).
 */
class PlaybackCenter(private val context: Context, private val prefs: org.rellm.app.Prefs) {
    var queue by mutableStateOf<List<RellmMedia>>(emptyList())
        private set
    var index by mutableStateOf<Int?>(null)
        private set
    var isPlaying by mutableStateOf(false)
        private set
    var isBuffering by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set
    var positionMs by mutableLongStateOf(0L)
        private set
    var durationMs by mutableLongStateOf(0L)
        private set
    var speed by mutableStateOf(1f)
        private set
    var showsFullPlayer by mutableStateOf(false)

    /** Called as a track is about to start (the video player ends itself). */
    var willStart: (() -> Unit)? = null
    /** The current token for a media address (they last 15 minutes and ride in the URL), kept current by the app. */
    var authorizer: (String) -> String = { it }

    val current: RellmMedia? get() = index?.let { queue.getOrNull(it) }
    val hasNext: Boolean get() = index?.let { it + 1 < queue.size } ?: false
    val hasPrevious: Boolean get() = (index ?: 0) > 0

    private var controller: MediaController? = null
    private var pending: (() -> Unit)? = null
    private var connecting = false
    private var reauthorizations = 0

    private val listener = object : Player.Listener {
        override fun onIsPlayingChanged(playing: Boolean) { isPlaying = playing; if (!playing) savePosition() }
        override fun onPlaybackStateChanged(state: Int) {
            isBuffering = state == Player.STATE_BUFFERING
            durationMs = controller?.duration?.takeIf { it > 0 } ?: durationMs
            if (state == Player.STATE_READY) { failed = false; reauthorizations = 0 }
            if (state == Player.STATE_ENDED) {
                current?.let { prefs.setVideoPosition(it.id, 0) }
                isPlaying = false
            }
        }
        override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
            val c = controller ?: return
            index = c.currentMediaItemIndex.takeIf { it in queue.indices }
            positionMs = 0; durationMs = 0
        }
        override fun onPlayerError(error: PlaybackException) {
            // A token lasts 15 minutes: a track (or a seek, or a retry) after that is refused. Reopen it with the new one, at the same place, a couple of times.
            val http = error.errorCode == PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS || error.errorCode == PlaybackException.ERROR_CODE_IO_INVALID_HTTP_CONTENT_TYPE
            if (http && reauthorizations < 2) { reauthorizations++; reauthorizeCurrent() } else failed = true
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

    private fun mediaItemOf(item: RellmMedia): MediaItem {
        val metadata = MediaMetadata.Builder().setTitle(item.title).setArtist(item.byline).setArtworkUri(item.thumbnailUrl?.let { Uri.parse(authorizer(it)) }).build()
        return MediaItem.Builder().setUri(authorizer(item.fileUrl ?: "")).setMediaId(item.id).setMediaMetadata(metadata).build()
    }

    // Controls

    /** Plays the audio items of `items` from `start` (the others are skipped over). */
    fun play(items: List<RellmMedia>, start: Int) {
        val audio = items.withIndex().filter { it.value.kind == MediaKind.AUDIO && it.value.fileUrl != null }
        val first = audio.firstOrNull { it.index >= start } ?: audio.firstOrNull() ?: return
        // One thing plays at a time: a video ends when a track starts.
        willStart?.invoke()
        val list = audio.map { it.value }
        val at = audio.indexOfFirst { it.index == first.index }.coerceAtLeast(0)
        connect {
            val c = controller ?: return@connect
            savePosition()
            // The track already playing from the same queue just continues.
            if (queue.map { it.id } == list.map { it.id } && index == at && c.mediaItemCount > 0) { c.play(); return@connect }
            queue = list; index = at; failed = false; reauthorizations = 0
            c.setMediaItems(list.map(::mediaItemOf), at, prefs.videoPosition(list[at].id))
            c.prepare(); c.play()
            durationMs = 0; positionMs = prefs.videoPosition(list[at].id)
            showsFullPlayer = false
        }
    }

    fun playOne(item: RellmMedia) = play(listOf(item), 0)

    fun isCurrent(id: String) = current?.id == id

    fun toggle() {
        val c = controller ?: return
        if (c.isPlaying) c.pause() else if (failed) reauthorizeCurrent() else c.play()
    }

    fun pause() { controller?.pause() }

    fun next() { controller?.let { if (it.hasNextMediaItem()) { savePosition(); it.seekToNextMediaItem() } } }

    fun previous() {
        val c = controller ?: return
        // Past the first few seconds, "previous" restarts the track, as everywhere.
        if (c.currentPosition > 3000 || !c.hasPreviousMediaItem()) seekTo(0) else { savePosition(); c.seekToPreviousMediaItem() }
    }

    fun jumpTo(position: Int) { controller?.let { if (position in queue.indices) { savePosition(); it.seekTo(position, prefs.videoPosition(queue[position].id)); it.play() } } }

    fun seekTo(ms: Long) { controller?.seekTo(ms); positionMs = ms }
    fun skip(ms: Long) { controller?.let { seekTo((it.currentPosition + ms).coerceIn(0, it.duration.takeIf { d -> d > 0 } ?: Long.MAX_VALUE)) } }

    fun chooseSpeed(value: Float) { speed = value; controller?.setPlaybackSpeed(value) }

    fun close() {
        savePosition()
        controller?.run { stop(); clearMediaItems() }
        queue = emptyList(); index = null
        isPlaying = false; failed = false; positionMs = 0; durationMs = 0
        showsFullPlayer = false
    }

    /** Called about twice a second while something is on screen that shows progress. */
    fun tick() {
        val c = controller ?: return
        positionMs = c.currentPosition.coerceAtLeast(0)
        if (c.duration > 0) durationMs = c.duration
    }

    /** The tokens were renewed (or one was refused): reopen the current item with the current one, at the same place. */
    fun reauthorizeCurrent() {
        val c = controller ?: return
        val at = index ?: return
        val item = queue.getOrNull(at) ?: return
        val position = c.currentPosition
        val wasPlaying = c.playWhenReady
        c.replaceMediaItem(at, mediaItemOf(item))
        c.seekTo(at, position)
        c.prepare()
        c.playWhenReady = wasPlaying
        failed = false
    }

    private fun savePosition() {
        val c = controller ?: return
        val item = current ?: return
        prefs.setVideoPosition(item.id, c.currentPosition, c.duration.takeIf { it > 0 })
    }
}
