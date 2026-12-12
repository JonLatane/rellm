package org.rellm.app.ui

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.provider.Settings
import android.view.LayoutInflater
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Forward10
import androidx.compose.material.icons.filled.Fullscreen
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PictureInPictureAlt
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Replay10
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import coil3.compose.AsyncImage
import kotlinx.coroutines.delay
import org.rellm.app.R
import org.rellm.app.media.VideoCenter
import org.rellm.core.feed.MediaKind
import org.rellm.core.feed.MediaItem as RellmMedia

internal fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

val LocalInPictureInPicture = compositionLocalOf { false }

/** Names the place media is drawn in (a tab, a page pushed over it): with a post's id and an attachment's position it names one player, so the same post in two places is two players. */
val LocalMediaScope = compositionLocalOf { "" }

/** "1:05" / "1:02:03". */
fun clock(ms: Long): String {
    val whole = (ms.coerceAtLeast(0) / 1000).toInt()
    val h = whole / 3600
    val m = whole % 3600 / 60
    val s = whole % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
}

/** Reports how much of the view is in the window (0..1, clipped by the scroll view it is in). */
fun Modifier.reportsVisibleFraction(report: (Float) -> Unit): Modifier = onGloballyPositioned { c ->
    if (!c.isAttached || c.size.height == 0) { report(0f); return@onGloballyPositioned }
    report((c.boundsInWindow().height.coerceAtLeast(0f) / c.size.height).coerceIn(0f, 1f))
}

/** The picture of a player: a texture view (so it scrolls, clips and moves between a post, the viewer and the mini player like any other view). */
@Composable
fun VideoSurface(player: ExoPlayer?, modifier: Modifier = Modifier, zoom: Boolean = false, rebindKey: Any? = null) {
    AndroidView(
        factory = { LayoutInflater.from(it).inflate(R.layout.video_surface, null, false) as PlayerView },
        update = { view ->
            view.resizeMode = if (zoom) androidx.media3.ui.AspectRatioFrameLayout.RESIZE_MODE_ZOOM else androidx.media3.ui.AspectRatioFrameLayout.RESIZE_MODE_FIT
            // The player draws into one surface at a time: another view (the mini player) may have taken it while this one stayed composed
            // and still holds the same player, so when a non-null [rebindKey] is new -- the post came back into view -- attach it again.
            if (rebindKey == null) {
                view.tag = null
                if (view.player !== player) view.player = player
            } else if (view.tag != rebindKey || view.player !== player) {
                view.tag = rebindKey
                view.player = null
                view.player = player
            }
        },
        onRelease = { it.player = null },
        modifier = modifier,
    )
}

@Composable
private fun Poster(item: RellmMedia, modifier: Modifier = Modifier, play: Boolean = true) {
    val model = LocalModel.current
    Box(modifier.background(Color(0xFF222428)), contentAlignment = Alignment.Center) {
        item.thumbnailUrl?.let { AsyncImage(model.authorize(it), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
        if (play) Icon(Icons.Filled.PlayArrow, null, tint = Color.White, modifier = Modifier.size(56.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.55f)).padding(8.dp))
    }
}

/**
 * A video in a post or on a page: its poster with a play button, then -- once started -- the one open video of the app ([VideoCenter]) drawn in
 * place, with play/pause, a scrubber, the time, Picture in Picture and full screen. Scroll it away and it carries on in the mini player;
 * [hostKey] names this player (the same video can be in two posts), kept by the caller so a post the lazy list rebuilds is still the one playing.
 */
@Composable
fun InlineVideo(item: RellmMedia, hostKey: String, modifier: Modifier = Modifier, aspect: Float = 16f / 9f) {
    val center = LocalModel.current.video
    val current = center.inlineHost == hostKey && center.item?.id == item.id
    var fraction by remember { mutableFloatStateOf(1f) }
    val visible = fraction >= 0.35f
    // In view = in the scroll view's window; a player that leaves composition (its page or tab went) is out of view as well.
    LaunchedEffect(visible, current) { if (current) center.inlineVisibility(hostKey, visible) }
    DisposableEffect(hostKey) { onDispose { center.inlineVisibility(hostKey, false) } }
    Box(modifier.fillMaxWidth().aspectRatio(aspect).clip(RoundedCornerShape(10.dp)).background(Color.Black).reportsVisibleFraction { fraction = it }) {
        when {
            !current -> Box(Modifier.fillMaxSize().clickable { center.open(item, inline = true, host = hostKey) }.semantics { contentDescription = "Play video ${item.title}" }) { Poster(item, Modifier.fillMaxSize()) }
            center.inSystemPip || center.presented -> Box(Modifier.fillMaxSize().background(Color.Black))
            else -> {
                VideoSurface(center.player, Modifier.fillMaxSize(), rebindKey = if (visible) "in view" else null)
                InlineControls(center)
            }
        }
    }
}

/** Play/pause, a scrubber, the time, Picture in Picture and expand over the inline video. A tap on the picture toggles play. */
@Composable
private fun InlineControls(center: VideoCenter) {
    val progress = center.progress
    val activity = LocalContext.current.findActivity()
    var scrubbing by remember { mutableStateOf<Float?>(null) }
    Box(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxSize().clickable(indication = null, interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }) { center.togglePlay() })
        if (center.failed) Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally) {
            Text("Couldn't play this", color = Color.White, fontSize = 13.sp)
            Icon(Icons.Filled.Refresh, "Try again", tint = Color.White, modifier = Modifier.size(44.dp).clickable { center.togglePlay() })
        } else if (progress.isBuffering && !progress.isPlaying) CircularProgressIndicator(Modifier.align(Alignment.Center).size(36.dp), color = Color.White)
        else if (!progress.isPlaying) Icon(Icons.Filled.PlayArrow, null, tint = Color.White, modifier = Modifier.align(Alignment.Center).size(56.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)).padding(8.dp))
        Row(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.65f)))).padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton({ center.togglePlay() }, Modifier.size(36.dp)) { Icon(if (progress.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (progress.isPlaying) "Pause" else "Play", tint = Color.White) }
            Text(clock(scrubbing?.toLong() ?: progress.positionMs), color = Color.White, fontSize = 11.sp)
            if (progress.durationMs > 0) {
                Slider(
                    scrubbing ?: progress.positionMs.toFloat(), { scrubbing = it }, Modifier.weight(1f).height(24.dp).padding(horizontal = 6.dp),
                    valueRange = 0f..progress.durationMs.toFloat(), onValueChangeFinished = { scrubbing?.let { center.seekTo(it.toLong()) }; scrubbing = null },
                    colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White, inactiveTrackColor = Color.White.copy(alpha = 0.3f)),
                )
                Text(clock(progress.durationMs), color = Color.White, fontSize = 11.sp)
            } else Spacer(Modifier.weight(1f))
            if (center.canPictureInPicture && activity != null) IconButton({ center.enterSystemPip(activity) }, Modifier.size(36.dp)) { Icon(Icons.Filled.PictureInPictureAlt, "Picture in picture", tint = Color.White) }
            IconButton({ center.expand() }, Modifier.size(36.dp)) { Icon(Icons.Filled.Fullscreen, "Full screen", tint = Color.White) }
        }
    }
}

/** The video, full screen: the same player, carrying on from the same moment. The system's Picture in Picture keeps it playing over other apps. */
@Composable
fun VideoViewer() {
    val center = LocalModel.current.video
    if (!center.presented || center.item == null) return
    val item = center.item!!
    val progress = center.progress
    val activity = LocalContext.current.findActivity()
    var controls by remember { mutableStateOf(true) }
    var scrubbing by remember { mutableStateOf<Float?>(null) }
    LaunchedEffect(controls, progress.isPlaying, scrubbing) { if (controls && progress.isPlaying && scrubbing == null) { delay(3500); controls = false } }
    Dialog(onDismissRequest = { center.dismissViewer() }, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            VideoSurface(center.player, Modifier.fillMaxSize())
            Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures(onTap = { controls = !controls }) })
            if (center.failed) Text("Couldn't play this", color = Color.White, modifier = Modifier.align(Alignment.Center))
            else if (progress.isBuffering) CircularProgressIndicator(Modifier.align(Alignment.Center), color = Color.White)
            AnimatedVisibility(controls, Modifier.align(Alignment.TopStart), enter = fadeIn() + slideInVertically { -it }, exit = fadeOut() + slideOutVertically { -it }) {
                // (The title and close sit above the player's own controls, so the close button can't land on one of them.)
                Row(Modifier.fillMaxWidth().background(Color.Black.copy(alpha = 0.5f)).statusBarsPadding(), verticalAlignment = Alignment.CenterVertically) {
                    IconButton({ center.dismissViewer() }) { Icon(Icons.Filled.Close, "Close", tint = Color.White) }
                    Text(item.title, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                    if (center.canPictureInPicture && activity != null) IconButton({ center.enterSystemPip(activity) }) { Icon(Icons.Filled.PictureInPictureAlt, "Picture in picture", tint = Color.White) }
                }
            }
            AnimatedVisibility(controls, Modifier.align(Alignment.BottomStart), enter = fadeIn() + slideInVertically { it }, exit = fadeOut() + slideOutVertically { it }) {
                Column(Modifier.fillMaxWidth().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.7f)))).navigationBarsPadding().padding(horizontal = 12.dp, vertical = 8.dp)) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                        IconButton({ center.skip(-10_000) }) { Icon(Icons.Filled.Replay10, "Back 10 seconds", tint = Color.White) }
                        IconButton({ center.togglePlay() }, Modifier.size(64.dp)) { Icon(if (progress.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (progress.isPlaying) "Pause" else "Play", tint = Color.White, modifier = Modifier.size(44.dp)) }
                        IconButton({ center.skip(10_000) }) { Icon(Icons.Filled.Forward10, "Forward 10 seconds", tint = Color.White) }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(clock(scrubbing?.toLong() ?: progress.positionMs), color = Color.White, fontSize = 12.sp)
                        Slider(
                            scrubbing ?: progress.positionMs.toFloat(), { scrubbing = it }, Modifier.weight(1f).padding(horizontal = 8.dp), enabled = progress.durationMs > 0,
                            valueRange = 0f..progress.durationMs.coerceAtLeast(1).toFloat(), onValueChangeFinished = { scrubbing?.let { center.seekTo(it.toLong()) }; scrubbing = null },
                            colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White, inactiveTrackColor = Color.White.copy(alpha = 0.3f)),
                        )
                        Text(if (progress.durationMs > 0) clock(progress.durationMs) else "--:--", color = Color.White, fontSize = 12.sp)
                    }
                }
            }
        }
    }
}

/**
 * The video when its post has scrolled away (or its page was left): a small window over the app that carries on playing -- the web miniplayer's
 * counterpart, and what stands in for iOS's scroll-away Picture in Picture. Tap it for the full-screen viewer.
 */
@Composable
fun VideoMiniPlayer(modifier: Modifier = Modifier) {
    val center = LocalModel.current.video
    val item = center.item
    AnimatedVisibility(center.showsMini && item != null, modifier, enter = fadeIn() + slideInVertically { it / 2 }, exit = fadeOut() + slideOutVertically { it / 2 }) {
        val ratio = (center.aspect ?: (16f / 9f)).coerceIn(0.6f, 2.2f)
        Box(Modifier.padding(12.dp).width(200.dp).aspectRatio(ratio).shadow(8.dp, RoundedCornerShape(12.dp)).clip(RoundedCornerShape(12.dp)).background(Color.Black).clickable { center.expand() }) {
            VideoSurface(center.player, Modifier.fillMaxSize())
            Row(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(Color.Black.copy(alpha = 0.5f)), verticalAlignment = Alignment.CenterVertically) {
                IconButton({ center.togglePlay() }, Modifier.size(32.dp)) { Icon(if (center.progress.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (center.progress.isPlaying) "Pause" else "Play", tint = Color.White, modifier = Modifier.size(20.dp)) }
                Text(item?.title.orEmpty(), color = Color.White, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                IconButton({ center.close() }, Modifier.size(32.dp)) { Icon(Icons.Filled.Close, "Close video", tint = Color.White, modifier = Modifier.size(18.dp)) }
            }
        }
    }
}

/** What the whole app window shows while the system's Picture in Picture window has the video. */
@Composable
fun PictureInPictureSurface() {
    val center = LocalModel.current.video
    Box(Modifier.fillMaxSize().background(Color.Black)) { VideoSurface(center.player, Modifier.fillMaxSize()) }
}

private fun reduceMotion(context: Context): Boolean =
    runCatching { Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }.getOrDefault(false)

/**
 * A Mastodon GIF (an animated GIF the server converted to a silent video), the way the web app plays `<video autoplay loop muted>`: it starts by
 * itself once on screen, repeats, has no controls and no sound, and doesn't touch the app's audio. A tap pauses and resumes it. It stops while it
 * is scrolled off, the app is in the background, or the post's warning is still up; with animations off it waits (poster, tap to play).
 * It has a player of its own -- nothing shared with [VideoCenter] -- made only while the clip is wanted on screen and released as soon as it is not,
 * so a feed of GIFs never decodes them all at once; a clip is checked (playable, a real duration) before it loops.
 */
@Composable
fun GifvPlayer(item: RellmMedia, modifier: Modifier = Modifier, aspect: Float = 16f / 9f, concealed: Boolean = false) {
    val context = LocalContext.current
    val model = LocalModel.current
    val url = item.fileUrl ?: return
    val resumed = rememberAppActive()
    var fraction by remember { mutableFloatStateOf(1f) }
    var optedIn by remember { mutableStateOf(false) }
    var paused by remember { mutableStateOf(false) }
    var failed by remember(url) { mutableStateOf(false) }
    var playing by remember(url) { mutableStateOf(false) }
    val reduce = remember { reduceMotion(context) }
    val wants = fraction >= 0.35f && resumed && !concealed && (!reduce || optedIn) && !failed
    var player by remember { mutableStateOf<ExoPlayer?>(null) }
    // The player exists only while the clip is wanted.
    DisposableEffect(wants, url) {
        if (!wants) return@DisposableEffect onDispose {}
        val made = ExoPlayer.Builder(context).build().apply {
            volume = 0f; repeatMode = Player.REPEAT_MODE_ONE
            // Silent and decorative: nothing about it should take over the audio or other apps' playback.
            setAudioAttributes(androidx.media3.common.AudioAttributes.DEFAULT, false)
            addListener(object : Player.Listener {
                override fun onPlaybackStateChanged(state: Int) {
                    if (state == Player.STATE_READY) {
                        // A finite length of at least 0.01 s (no GIF frame is shorter): zero or a few microseconds would make the loop restart
                        // continuously, an unknown length (C.TIME_UNSET, a stream) never loops at all -- and a remote server chooses it.
                        if (duration == androidx.media3.common.C.TIME_UNSET || duration < MIN_GIF_MS) { failed = true } else playing = true
                    }
                }
                override fun onPlayerError(error: androidx.media3.common.PlaybackException) { failed = true }
            })
            setMediaItem(MediaItem.fromUri(model.authorize(url)))
            prepare()
            playWhenReady = !paused
        }
        player = made
        onDispose { player = null; playing = false; made.release() }
    }
    LaunchedEffect(paused, player) { player?.playWhenReady = !paused }
    Box(
        modifier.fillMaxWidth().aspectRatio(aspect).clip(RoundedCornerShape(10.dp)).background(Color(0xFF333)).reportsVisibleFraction { fraction = it }
            .clickable {
                if (concealed) return@clickable
                when { failed -> { failed = false; paused = false }; reduce && !optedIn -> optedIn = true; else -> paused = !paused }
            }
            .semantics { contentDescription = "Animated image. Tap to pause or play." },
    ) {
        item.thumbnailUrl?.let { AsyncImage(model.authorize(it), null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit) }
        if (playing) VideoSurface(player, Modifier.fillMaxSize())
        when {
            failed -> Icon(Icons.Filled.Refresh, "Try again", tint = Color.White, modifier = Modifier.align(Alignment.Center).size(44.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)).padding(6.dp))
            (reduce && !optedIn) || paused -> Icon(Icons.Filled.PlayArrow, "Play", tint = Color.White, modifier = Modifier.align(Alignment.Center).size(56.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)).padding(8.dp))
        }
        Text("GIF", color = Color.White, fontSize = 11.sp, modifier = Modifier.align(Alignment.BottomStart).padding(8.dp).background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(4.dp)).padding(horizontal = 6.dp, vertical = 2.dp))
    }
}

private const val MIN_GIF_MS = 10L

/** Photos over the whole screen: swipe between a post's photos, pinch to zoom, double-tap to reset. */
@Composable
fun ImageGallery(
    urls: List<String>, alts: List<String>, start: Int,
    /** Told which photo is showing (so more can load as the end nears). */
    onPage: (Int) -> Unit = {},
    /** Extra buttons in the top row for the photo showing. */
    actions: (@Composable (Int) -> Unit)? = null,
    /** A details panel for the photo showing, behind an info button. */
    details: (@Composable (Int) -> Unit)? = null,
    onClose: () -> Unit,
) {
    val model = LocalModel.current
    // The list it was opened on can empty under it (a search committed meanwhile): nothing left to show, so it closes.
    if (urls.isEmpty()) {
        LaunchedEffect(Unit) { onClose() }
        return
    }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            val pager = rememberPagerState(initialPage = start.coerceIn(0, urls.lastIndex)) { urls.size }
            var showDetails by remember { mutableStateOf(false) }
            LaunchedEffect(pager.currentPage) { onPage(pager.currentPage) }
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
            Row(Modifier.statusBarsPadding().fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = onClose) { Icon(Icons.Filled.Close, "Close", tint = Color.White) }
                androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
                actions?.invoke(pager.currentPage)
                if (details != null) IconButton(onClick = { showDetails = !showDetails }) { Icon(Icons.Filled.Info, "Details", tint = if (showDetails) Color(0xFFFFD54F) else Color.White) }
            }
            if (showDetails && details != null) Box(Modifier.align(Alignment.BottomCenter).navigationBarsPadding()) { details(pager.currentPage) }
            if (urls.size > 1 && !showDetails) Text("${pager.currentPage + 1} / ${urls.size}", color = Color.White, modifier = Modifier.align(Alignment.BottomCenter).padding(16.dp))
            if (!showDetails) alts.getOrNull(pager.currentPage)?.takeIf { it.isNotEmpty() }?.let {
                Text(it, color = Color.White, fontSize = 13.sp, modifier = Modifier.align(Alignment.BottomStart).padding(16.dp).padding(bottom = 28.dp).background(Color.Black.copy(alpha = 0.5f), RoundedCornerShape(6.dp)).padding(8.dp))
            }
        }
    }
}

