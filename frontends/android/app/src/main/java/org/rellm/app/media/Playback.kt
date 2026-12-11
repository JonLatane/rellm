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
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.MoreExecutors

/** What the audio player is playing. */
data class NowPlaying(val id: String, val title: String, val subtitle: String?, val artworkUrl: String?, val url: String)

/**
 * The app's one audio player: a [MediaController] on the [PlaybackService], so audio goes on with the screen off and shows in the
 * media notification. Only one thing plays at a time: starting audio stops a video (see [VideoPlayback]) and vice versa.
 */
class PlaybackCenter(private val context: Context, private val prefs: org.rellm.app.Prefs) {
    var nowPlaying by mutableStateOf<NowPlaying?>(null)
        private set
    var isPlaying by mutableStateOf(false)
        private set
    var positionMs by mutableLongStateOf(0L)
        private set
    var durationMs by mutableLongStateOf(0L)
        private set
    var isBuffering by mutableStateOf(false)
        private set

    private var controller: MediaController? = null
    private var pending: (() -> Unit)? = null

    private val listener = object : Player.Listener {
        override fun onIsPlayingChanged(playing: Boolean) { isPlaying = playing; if (!playing) savePosition() }
        override fun onPlaybackStateChanged(state: Int) {
            isBuffering = state == Player.STATE_BUFFERING
            durationMs = controller?.duration?.takeIf { it > 0 } ?: durationMs
            if (state == Player.STATE_ENDED) { nowPlaying?.let { prefs.setVideoPosition(it.id, 0) }; isPlaying = false }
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

    private var connecting = false

    fun play(item: NowPlaying) {
        VideoPlayback.stopAll()
        connect {
            val c = controller ?: return@connect
            if (nowPlaying?.id == item.id && c.mediaItemCount > 0) { c.play(); return@connect }
            savePosition()
            nowPlaying = item
            val metadata = MediaMetadata.Builder().setTitle(item.title).setArtist(item.subtitle).setArtworkUri(item.artworkUrl?.let(Uri::parse)).build()
            c.setMediaItem(MediaItem.Builder().setUri(item.url).setMediaId(item.id).setMediaMetadata(metadata).build(), prefs.videoPosition(item.id))
            c.prepare()
            c.play()
            durationMs = 0
            positionMs = prefs.videoPosition(item.id)
        }
    }

    fun toggle() { controller?.let { if (it.isPlaying) it.pause() else it.play() } }
    fun pause() { controller?.pause() }
    fun seekTo(ms: Long) { controller?.seekTo(ms); positionMs = ms }
    fun skip(ms: Long) { controller?.let { seekTo((it.currentPosition + ms).coerceIn(0, it.duration.takeIf { d -> d > 0 } ?: Long.MAX_VALUE)) } }

    fun close() {
        savePosition()
        controller?.run { stop(); clearMediaItems() }
        nowPlaying = null
        isPlaying = false
    }

    /** Called about twice a second while something is on screen that shows progress. */
    fun tick() {
        val c = controller ?: return
        positionMs = c.currentPosition.coerceAtLeast(0)
        if (c.duration > 0) durationMs = c.duration
    }

    private fun savePosition() {
        val c = controller ?: return
        val id = nowPlaying?.id ?: return
        prefs.setVideoPosition(id, c.currentPosition)
    }
}

/** Keeps "only one thing plays at a time" across the audio player and every video on screen. */
object VideoPlayback {
    private val stoppers = LinkedHashSet<() -> Unit>()
    private var audioStopper: (() -> Unit)? = null

    fun register(stop: () -> Unit) { stoppers += stop }
    fun unregister(stop: () -> Unit) { stoppers -= stop }
    fun setAudioStopper(stop: () -> Unit) { audioStopper = stop }

    /** Stops every video (audio is starting). */
    fun stopAll() { stoppers.toList().forEach { it() } }

    /** A video is starting: stop the audio and every other video. */
    fun claim(owner: () -> Unit) {
        audioStopper?.invoke()
        stoppers.toList().filter { it !== owner }.forEach { it() }
    }
}
