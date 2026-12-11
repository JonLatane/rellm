package org.rellm.app.ui

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.Context
import android.content.ContextWrapper
import android.os.Build
import android.util.Rational
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Fullscreen
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PictureInPictureAlt
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Replay10
import androidx.compose.material.icons.filled.Forward10
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.height
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.PlayerView
import coil3.compose.AsyncImage
import kotlinx.coroutines.delay
import org.rellm.app.media.VideoPlayback
import org.rellm.core.feed.MediaItem as RellmMedia

private fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

private fun newPlayer(context: Context): ExoPlayer =
    ExoPlayer.Builder(context)
        .setMediaSourceFactory(DefaultMediaSourceFactory(DefaultDataSource.Factory(context, OkHttpDataSource.Factory(okhttp3.OkHttpClient()))))
        .build()

/**
 * A video in a post or on the Media page: its poster with a play button, then the video with the system player's controls
 * (play/pause, scrubber, time). It remembers where it was left, and stops when it leaves the screen or something else starts.
 */
@Composable
fun InlineVideo(item: RellmMedia, modifier: Modifier = Modifier, aspect: Float = 16f / 9f, onFullScreen: (RellmMedia, Long) -> Unit) {
    val model = LocalModel.current
    val context = LocalContext.current
    val url = item.fileUrl?.let(model::authorize) ?: return
    var started by remember(url) { mutableStateOf(false) }
    Box(modifier.fillMaxWidth().aspectRatio(aspect).clip(RoundedCornerShape(10.dp)).background(Color.Black)) {
        if (!started) {
            item.thumbnailUrl?.let { AsyncImage(model.authorize(it), item.title, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
            Box(Modifier.align(Alignment.Center).size(56.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.55f)).clickable { started = true }, contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.PlayArrow, "Play ${item.title}", tint = Color.White, modifier = Modifier.size(34.dp))
            }
        } else {
            val player = remember(url) { newPlayer(context) }
            val stop = remember(player) { { player.pause() } }
            DisposableEffect(player) {
                VideoPlayback.register(stop)
                player.setMediaItem(MediaItem.fromUri(url), model.prefs.videoPosition(item.id))
                player.prepare()
                VideoPlayback.claim(stop)
                player.play()
                onDispose {
                    model.prefs.setVideoPosition(item.id, player.currentPosition)
                    VideoPlayback.unregister(stop)
                    player.release()
                }
            }
            AndroidView(factory = { PlayerView(it).apply { this.player = player; useController = true; setShowBuffering(PlayerView.SHOW_BUFFERING_WHEN_PLAYING) } }, modifier = Modifier.fillMaxSize())
            IconButton(onClick = { val at = player.currentPosition; player.pause(); onFullScreen(item, at) }, modifier = Modifier.align(Alignment.TopEnd)) {
                Icon(Icons.Filled.Fullscreen, "Full screen", tint = Color.White)
            }
        }
    }
}

/** A Mastodon GIF: a muted, looping video that plays only while it is on screen and the app is in front. */
@Composable
fun GifLoop(item: RellmMedia, modifier: Modifier = Modifier, aspect: Float = 16f / 9f) {
    val context = LocalContext.current
    val url = item.fileUrl ?: return
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    var resumed by remember { mutableStateOf(lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.RESUMED)) }
    DisposableEffect(lifecycle) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, _ -> resumed = lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.RESUMED) }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    Box(modifier.fillMaxWidth().aspectRatio(aspect).clip(RoundedCornerShape(10.dp)).background(Color.Black)) {
        val player = remember(url) { newPlayer(context).apply { volume = 0f; repeatMode = Player.REPEAT_MODE_ONE; setMediaItem(MediaItem.fromUri(url)); prepare() } }
        DisposableEffect(player) { onDispose { player.release() } }
        LaunchedEffect(resumed, player) { player.playWhenReady = resumed }
        AndroidView(factory = { PlayerView(it).apply { this.player = player; useController = false; resizeMode = androidx.media3.ui.AspectRatioFrameLayout.RESIZE_MODE_ZOOM } }, modifier = Modifier.fillMaxSize())
        Text("GIF", color = Color.White, fontSize = 11.sp, modifier = Modifier.align(Alignment.BottomStart).padding(8.dp).background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(4.dp)).padding(horizontal = 6.dp, vertical = 2.dp))
    }
}

/** A video over the whole screen, continuing from where the inline player was. Picture in Picture keeps it playing over other apps. */
@Composable
fun FullScreenVideo(item: RellmMedia, startMs: Long, onClose: () -> Unit) {
    val model = LocalModel.current
    val context = LocalContext.current
    val url = item.fileUrl?.let(model::authorize) ?: return
    val player = remember(url) { newPlayer(context) }
    val stop = remember(player) { { player.pause() } }
    DisposableEffect(player) {
        VideoPlayback.register(stop)
        player.setMediaItem(MediaItem.fromUri(url), startMs)
        player.prepare()
        VideoPlayback.claim(stop)
        player.play()
        onDispose {
            model.prefs.setVideoPosition(item.id, player.currentPosition)
            VideoPlayback.unregister(stop)
            player.release()
        }
    }
    val inPip = LocalInPictureInPicture.current
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            AndroidView(factory = { PlayerView(it).apply { this.player = player; useController = true } }, modifier = Modifier.fillMaxSize())
            if (!inPip) Row(Modifier.statusBarsPadding().fillMaxWidth().background(Color.Black.copy(alpha = 0.45f)), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = onClose) { Icon(Icons.Filled.Close, "Close", tint = Color.White) }
                Text(item.title, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) IconButton(onClick = {
                    context.findActivity()?.enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(Rational(16, 9)).build())
                }) { Icon(Icons.Filled.PictureInPictureAlt, "Picture in picture", tint = Color.White) }
            }
        }
    }
}

val LocalInPictureInPicture = androidx.compose.runtime.compositionLocalOf { false }

/** Photos over the whole screen: swipe between a post's photos, pinch to zoom, double-tap to reset. */
@Composable
fun ImageGallery(urls: List<String>, alts: List<String>, start: Int, onClose: () -> Unit) {
    val model = LocalModel.current
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            val pager = rememberPagerState(initialPage = start.coerceIn(0, urls.lastIndex)) { urls.size }
            HorizontalPager(pager, Modifier.fillMaxSize()) { page ->
                var scale by remember { mutableFloatStateOf(1f) }
                var offsetX by remember { mutableFloatStateOf(0f) }
                var offsetY by remember { mutableFloatStateOf(0f) }
                AsyncImage(
                    model.authorize(urls[page]), alts.getOrNull(page)?.ifEmpty { null }, contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxSize()
                        .pointerInput(Unit) {
                            detectTransformGestures { _, pan, zoom, _ ->
                                scale = (scale * zoom).coerceIn(1f, 5f)
                                if (scale > 1f) { offsetX += pan.x; offsetY += pan.y } else { offsetX = 0f; offsetY = 0f }
                            }
                        }
                        .pointerInput(Unit) { detectTapGestures(onDoubleTap = { scale = 1f; offsetX = 0f; offsetY = 0f }) }
                        .graphicsLayer(scaleX = scale, scaleY = scale, translationX = offsetX, translationY = offsetY),
                )
            }
            IconButton(onClick = onClose, modifier = Modifier.statusBarsPadding().align(Alignment.TopStart)) { Icon(Icons.Filled.Close, "Close", tint = Color.White) }
            if (urls.size > 1) Text("${pager.currentPage + 1} / ${urls.size}", color = Color.White, modifier = Modifier.align(Alignment.BottomCenter).padding(16.dp))
            alts.getOrNull(pager.currentPage)?.takeIf { it.isNotEmpty() }?.let {
                Text(it, color = Color.White, fontSize = 13.sp, modifier = Modifier.align(Alignment.BottomStart).padding(16.dp).padding(bottom = 28.dp).background(Color.Black.copy(alpha = 0.5f), RoundedCornerShape(6.dp)).padding(8.dp))
            }
        }
    }
}

/** The audio player bar above the tab bar: title, play/pause, a scrubber, skip back/forward 10 seconds, and close. */
@Composable
fun MiniPlayer(modifier: Modifier = Modifier) {
    val model = LocalModel.current
    val playback = model.playback
    val now = playback.nowPlaying ?: return
    val theme = LocalAppTheme.current
    LaunchedEffect(now.id) { while (true) { playback.tick(); delay(500) } }
    var scrubbing by remember { mutableStateOf<Float?>(null) }
    Column(modifier.fillMaxWidth().background(theme.surfaceVariant)) {
        Row(Modifier.padding(horizontal = 8.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            now.artworkUrl?.let { AsyncImage(model.authorize(it), null, Modifier.size(40.dp).clip(RoundedCornerShape(6.dp)), contentScale = ContentScale.Crop) }
            Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                Text(now.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 14.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.Medium)
                now.subtitle?.let { Text(it, maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 12.sp, color = theme.muted) }
            }
            IconButton(onClick = { playback.skip(-10_000) }) { Icon(Icons.Filled.Replay10, "Back 10 seconds") }
            if (playback.isBuffering) CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
            else IconButton(onClick = { playback.toggle() }) { Icon(if (playback.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (playback.isPlaying) "Pause" else "Play") }
            IconButton(onClick = { playback.skip(10_000) }) { Icon(Icons.Filled.Forward10, "Forward 10 seconds") }
            IconButton(onClick = { playback.close() }) { Icon(Icons.Filled.Close, "Close player") }
        }
        val fraction = if (playback.durationMs > 0) (playback.positionMs.toFloat() / playback.durationMs).coerceIn(0f, 1f) else 0f
        Slider(
            value = scrubbing ?: fraction, onValueChange = { scrubbing = it },
            onValueChangeFinished = { scrubbing?.let { playback.seekTo((it * playback.durationMs).toLong()) }; scrubbing = null },
            modifier = Modifier.padding(horizontal = 12.dp).height(18.dp), enabled = playback.durationMs > 0,
        )
    }
}
