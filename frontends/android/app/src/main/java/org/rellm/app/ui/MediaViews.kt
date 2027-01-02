package org.rellm.app.ui

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.provider.Settings
import android.view.LayoutInflater
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.VectorConverter
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.dismiss
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.IntSize
import kotlin.math.roundToInt
import kotlin.math.abs
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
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
import androidx.compose.material.icons.automirrored.filled.Article
import androidx.compose.material.icons.automirrored.filled.QueueMusic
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
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import coil3.compose.AsyncImage
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.drop
import org.rellm.app.R
import org.rellm.app.media.GALLERY_HOST_PREFIX
import org.rellm.app.media.PLAYER_HOST
import org.rellm.app.media.VideoCenter
import org.rellm.core.feed.VideoProcessing
import org.rellm.core.feed.VideoShape
import org.rellm.core.feed.VideoExpansion
import org.rellm.core.feed.VideoPull
import org.rellm.core.feed.MediaKind
import org.rellm.core.feed.marked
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

/** Where this is in the window, all of it (also what is scrolled out of sight). */
internal fun LayoutCoordinates.placeInWindow(): Rect? = if (isAttached && size.width > 0) Rect(positionInWindow(), Size(size.width.toFloat(), size.height.toFloat())) else null

/** The picture of a player: a texture view (so it scrolls, clips and moves between a post, the viewer and the mini player like any other view). */
@Composable
fun VideoSurface(
    player: ExoPlayer?, modifier: Modifier = Modifier, zoom: Boolean = false,
    /** Whether the player draws here now. While it doesn't, the last picture it drew here stays. */
    holds: Boolean = true,
    /** No black beside the picture: what is behind it shows. */
    clear: Boolean = false,
) {
    AndroidView(
        factory = {
            (LayoutInflater.from(it).inflate(R.layout.video_surface, null, false) as PlayerView).apply {
                if (clear) { setBackgroundColor(android.graphics.Color.TRANSPARENT); setShutterBackgroundColor(android.graphics.Color.TRANSPARENT) }
            }
        },
        update = { view ->
            view.resizeMode = if (zoom) androidx.media3.ui.AspectRatioFrameLayout.RESIZE_MODE_ZOOM else androidx.media3.ui.AspectRatioFrameLayout.RESIZE_MODE_FIT
            // The player draws into one view at a time: another (the viewer, the mini player) may have taken it while this one stayed and still has
            // the same player, so it takes it back when it is its turn again -- without letting go first, which would black it out.
            if (view.player !== player && (holds || player == null)) view.player = player
            else if (holds && view.tag == false) (view.videoSurfaceView as? android.view.TextureView)?.let { player?.setVideoTextureView(it) }
            view.tag = holds
        },
        onRelease = { it.player = null },
        modifier = modifier,
    )
}

@Composable
internal fun Poster(
    item: RellmMedia, modifier: Modifier = Modifier, play: Boolean = true,
    /** The whole picture, as the video will be drawn, instead of one that fills the space. */
    whole: Boolean = false,
) {
    val model = LocalModel.current
    Box(modifier.background(if (whole && item.thumbnailUrl != null) Color.Black else Color(0xFF222428)), contentAlignment = Alignment.Center) {
        item.thumbnailUrl?.let { url ->
            AsyncImage(
                model.authorize(item, url), null, Modifier.fillMaxSize(), contentScale = if (whole) ContentScale.Fit else ContentScale.Crop,
                onSuccess = { loaded ->
                    if (whole && VideoShape.ratio(item.aspectRatio) == null) loaded.result.image.let { VideoShape.ratio(it.width.toDouble(), it.height.toDouble()) }
                        ?.let { model.video.previewShapes[item.id] = it.toFloat() }
                },
            )
        }
        if (play) Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Icons.Filled.PlayArrow, null, tint = Color.White, modifier = Modifier.size(56.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.55f)).padding(8.dp))
            if (item.isProcessing) Text(
                VideoProcessing.NOTE, Modifier.padding(top = 6.dp).clip(RoundedCornerShape(50)).background(Color.Black.copy(alpha = 0.6f)).padding(horizontal = 8.dp, vertical = 3.dp),
                color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
            )
        }
    }
}

/**
 * A video in a post or on a page: its poster with a play button, then -- once started -- the one open video of the app ([VideoCenter]) drawn in
 * place, with play/pause, a scrubber, the time, Picture in Picture and full screen. Scroll it away and it carries on in the mini player;
 * [hostKey] names this player (the same video can be in two posts), kept by the caller so a post the lazy list rebuilds is still the one playing.
 */
@Composable
fun InlineVideo(
    item: RellmMedia, hostKey: String, modifier: Modifier = Modifier, aspect: Float = 16f / 9f,
    /** What the expand button does (a post opens its photos-and-videos gallery on this video); null: the full-screen viewer. */
    onExpand: (() -> Unit)? = null,
    /** Inside the gallery: already full screen, so no expand button. */
    inGallery: Boolean = false,
    /** Takes the video's own shape, however long or tall, but no taller than this: the Video page's cards. The preview is then drawn just as the video will be. */
    room: Dp? = null,
) {
    val center = LocalModel.current.video
    val playback = LocalModel.current.playback
    val current = center.inlineHost == hostKey && center.item?.id == item.id
    // Handed on to another player (the gallery's page, or back from it): the last picture stays here.
    val kept = !current && center.handedFrom == hostKey && center.item?.id == item.id && center.hasPicture
    var fraction by remember { mutableFloatStateOf(1f) }
    val visible = fraction >= 0.35f
    // In view = in the scroll view's window; a player that leaves composition (its page or tab went) is out of view as well.
    // (Reported even while another player has the video, so handing it back knows whether this one is in view.)
    LaunchedEffect(visible, current) { center.inlineVisibility(hostKey, visible) }
    DisposableEffect(hostKey) { onDispose { center.inlineVisibility(hostKey, false); center.hostBounds -= hostKey } }
    // On screen for a moment and not started: the server is asked for its beginning ahead.
    LaunchedEffect(visible, current, item.id) { if (visible && !current) { delay(400); center.warm(item) } }
    val shape = if (room == null) Modifier.fillMaxWidth().aspectRatio(aspect)
    else Modifier.ownShape((VideoShape.ratio(item.aspectRatio)?.toFloat() ?: center.previewShapes[item.id] ?: VideoShape.USUAL.toFloat()), room)
    Box(modifier.then(shape).clip(RoundedCornerShape(10.dp)).background(Color.Black).onGloballyPositioned { c -> c.placeInWindow()?.let { center.hostBounds[hostKey] = it } }.reportsVisibleFraction { fraction = it }) {
        when {
            !current && !kept -> QueueMenuBox(item, Modifier.fillMaxSize().semantics { contentDescription = "Play video ${item.title}" }, onClick = { center.open(item, inline = true, host = hostKey) }) { Poster(item, Modifier.fillMaxSize(), whole = room != null) }
            else -> {
                val away = center.inSystemPip || center.inPlayerSheet || (center.presented && !center.handingBack)
                if (!center.hasPicture) Poster(item, Modifier.fillMaxSize(), play = false, whole = room != null)
                VideoSurface(center.player, Modifier.fillMaxSize(), holds = current && visible && !away, clear = true)
                if (current && !away) InlineControls(center, if (inGallery) null else (onExpand ?: { center.expand() }), if (inGallery) null else ({ playback.showsFullPlayer = true }))
                // (A picture left behind still plays the video here when tapped.)
                else if (kept) Box(Modifier.fillMaxSize().clickable(onClickLabel = "Play") { center.open(item, inline = true, host = hostKey) })
            }
        }
    }
}

/** As wide as there is room for, and as tall as a video of [ratio] then is, up to [room]. */
private fun Modifier.ownShape(ratio: Float, room: Dp): Modifier = fillMaxWidth().layout { measurable, constraints ->
    val width = constraints.maxWidth
    val height = VideoShape.height(width.toFloat(), ratio, room.toPx(), 200.dp.toPx()).roundToInt()
    val placeable = measurable.measure(androidx.compose.ui.unit.Constraints.fixed(width, height))
    layout(width, height) { placeable.place(0, 0) }
}

/**
 * Play/pause, a scrubber, the time, Picture in Picture and expand over the inline video; a tap on the picture toggles play. In a player 300 dp
 * wide or more it is one row; in a narrower one (a tile of a two-column grid) a thin scrubber row sits above a row of play, one-line
 * "0:09 / 0:11" and the buttons -- one row would squeeze the scrubber to a blob and wrap the times.
 */
@Composable
internal fun InlineControls(
    center: VideoCenter, onExpand: (() -> Unit)?,
    /** Opens the player with the queue; null where there is another way to it. */
    onQueue: (() -> Unit)? = null,
) {
    val progress = center.progress
    val activity = LocalContext.current.findActivity()
    var scrubbing by remember { mutableStateOf<Float?>(null) }
    val sliderColors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White, inactiveTrackColor = Color.White.copy(alpha = 0.3f))
    androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxSize()) {
        val wide = maxWidth >= 300.dp
        val roomForQueue = maxWidth >= 250.dp
        Box(Modifier.fillMaxSize().clickable(indication = null, interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }) { center.togglePlay() })
        if (center.failed) Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally) {
            Text("Couldn't play this", color = Color.White, fontSize = 13.sp)
            Icon(Icons.Filled.Refresh, "Try again", tint = Color.White, modifier = Modifier.size(44.dp).clickable { center.togglePlay() })
        } else if (progress.isBuffering && !progress.isPlaying) CircularProgressIndicator(Modifier.align(Alignment.Center).size(36.dp), color = Color.White)
        else if (!progress.isPlaying) Icon(Icons.Filled.PlayArrow, null, tint = Color.White, modifier = Modifier.align(Alignment.Center).size(56.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)).padding(8.dp))
        @Composable
        fun playButton() = IconButton({ center.togglePlay() }, Modifier.size(36.dp)) { Icon(if (progress.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (progress.isPlaying) "Pause" else "Play", tint = Color.White) }
        @Composable
        fun scrubber(modifier: Modifier) = Slider(
            scrubbing ?: progress.positionMs.toFloat(), { scrubbing = it }, modifier.height(24.dp),
            valueRange = 0f..progress.durationMs.toFloat(), onValueChangeFinished = { scrubbing?.let { center.seekTo(it.toLong()) }; scrubbing = null }, colors = sliderColors,
        )
        @Composable
        fun buttons() {
            // (A tile too small for it has the full-screen button, whose gallery or viewer has the queue.)
            if (onQueue != null && roomForQueue) IconButton(onQueue, Modifier.size(36.dp)) { Icon(Icons.AutoMirrored.Filled.QueueMusic, "Queue", tint = Color.White) }
            if (center.canPictureInPicture && activity != null) IconButton({ center.enterSystemPip(activity) }, Modifier.size(36.dp)) { Icon(Icons.Filled.PictureInPictureAlt, "Picture in picture", tint = Color.White) }
            if (onExpand != null) IconButton(onExpand, Modifier.size(36.dp)) { Icon(Icons.Filled.Fullscreen, "Full screen", tint = Color.White) }
        }
        val shade = Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.65f))))
        val position = clock(scrubbing?.toLong() ?: progress.positionMs)
        if (wide) Row(shade.padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            playButton()
            Text(position, color = Color.White, fontSize = 11.sp, maxLines = 1)
            if (progress.durationMs > 0) {
                scrubber(Modifier.weight(1f).padding(horizontal = 6.dp))
                Text(clock(progress.durationMs), color = Color.White, fontSize = 11.sp, maxLines = 1)
            } else Spacer(Modifier.weight(1f))
            buttons()
        } else Column(shade.padding(horizontal = 4.dp)) {
            if (progress.durationMs > 0) scrubber(Modifier.fillMaxWidth().padding(horizontal = 8.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                playButton()
                Text(if (progress.durationMs > 0) "$position / ${clock(progress.durationMs)}" else position, color = Color.White, fontSize = 11.sp, maxLines = 1, softWrap = false)
                Spacer(Modifier.weight(1f))
                buttons()
            }
        }
    }
}

/**
 * Follows a pull down on what it wraps ([VideoPull]): [onPull] is how far the finger is from where it took hold ([from]), [onEnd] where and how fast
 * (px a second) it was let go, and the height it had to go; [onCancel] when another finger joins or the touch is taken away. Taps and sideways drags are left alone. It must be on
 * something that doesn't move with the finger, or its own positions would.
 */
private fun Modifier.pullsDown(enabled: () -> Boolean, onPull: (from: Offset, moved: Offset) -> Unit, onEnd: (dragged: Float, velocity: Float, height: Float) -> Unit, onCancel: () -> Unit): Modifier =
    pointerInput(Unit) {
        val slop = viewConfiguration.touchSlop
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            if (!enabled()) return@awaitEachGesture
            val tracker = VelocityTracker()
            tracker.addPosition(down.uptimeMillis, down.position)
            var pulling = false
            var ended = false
            try {
                while (true) {
                    val event = awaitPointerEvent()
                    val change = event.changes.firstOrNull { it.id == down.id }
                    if (change == null || event.changes.count { it.pressed } > 1) break
                    // (A control under the finger -- the scrubber -- has the drag.)
                    if (!pulling && change.isConsumed) break
                    val moved = change.position - down.position
                    tracker.addPosition(change.uptimeMillis, change.position)
                    if (!change.pressed) {
                        if (pulling) { change.consume(); ended = true; onEnd(moved.y, tracker.calculateVelocity().y, size.height.toFloat()) }
                        break
                    }
                    if (!pulling && moved.getDistance() > slop) { if (VideoPull.begins(moved.x, moved.y)) pulling = true else break }
                    if (pulling) { change.consume(); onPull(down.position, moved) }
                }
            } finally {
                if (pulling && !ended) onCancel()
            }
        }
    }

/** Where a full-screen picture is: under a pulling finger, and on its way from and to its place on the page. */
private class VideoPullState {
    var moved by mutableStateOf(Offset.Zero)
    private var from by mutableStateOf(Offset.Zero)
    /** 0 at [home], 1 full screen (or under the finger). */
    var grown by mutableFloatStateOf(0f)
    /** Its place on the page, in the window's pixels: null where it has none (it fades). */
    var home by mutableStateOf<Rect?>(null)
    var leaving by mutableStateOf(false)
    /** Settles a released pull: a new one cancels it, or it would overwrite the finger. */
    var settling: Job? = null

    fun follow(from: Offset, moved: Offset) {
        settling?.cancel(); settling = null
        this.from = from
        this.moved = Offset(moved.x, moved.y.coerceAtLeast(0f))
    }

    suspend fun putBack() = animate(Offset.VectorConverter, moved, Offset.Zero, animationSpec = spring(stiffness = Spring.StiffnessMedium)) { v, _ -> moved = v }

    suspend fun grow() = animate(grown, 1f, animationSpec = spring(dampingRatio = 0.9f, stiffness = 300f)) { v, _ -> grown = v }

    suspend fun shrinkTo(home: Rect?) {
        settling?.cancel(); settling = null
        this.home = home
        animate(grown, 0f, animationSpec = tween(260)) { v, _ -> grown = v }
    }

    /** Moves and shrinks the picture, [aspect] wide for its height and fitted into this layer, which is as big as the screen. */
    fun place(layer: GraphicsLayerScope, aspect: Float) = with(layer) {
        val held = VideoPull.scale(moved.y, size.height)
        // (It shrinks about the finger, so what is under the finger stays there.)
        put(held, moved + (from - Offset(size.width / 2, size.height / 2)) * (1f - held), aspect)
    }

    /** The same for what a finger has brought to [scale] and [shift]. */
    fun GraphicsLayerScope.put(scale: Float, shift: Offset, aspect: Float) {
        val spot = home?.let { VideoExpansion.place(it.left, it.top, it.width, it.height, 0f, 0f, size.width, size.height, aspect) }
        val small = spot?.scale ?: (scale * 0.85f)
        val there = spot?.let { Offset(it.x, it.y) } ?: shift
        val now = small + (scale - small) * grown
        scaleX = now; scaleY = now
        val at = there + (shift - there) * grown
        translationX = at.x; translationY = at.y
        alpha = if (spot == null) grown.coerceIn(0f, 1f) else 1f
    }
}

/** A full-screen dialog with an [ErrorHost] of its own, for what is refused while it is up. */
@Composable
private fun HostedDialog(onDismissRequest: () -> Unit, properties: DialogProperties, content: @Composable () -> Unit) =
    Dialog(onDismissRequest, properties) { ErrorHost(Modifier.fillMaxSize(), Modifier.statusBarsPadding(), content) }

/** Takes the system's own dimming and animation off a dialog that fades and moves by itself. */
@Composable
private fun PlainDialogWindow() {
    val window = (LocalView.current.parent as? DialogWindowProvider)?.window ?: return
    SideEffect { window.setDimAmount(0f); window.setWindowAnimations(0) }
}

/** The small window's place on the page, in the window's pixels. */
private fun miniWindow(center: VideoCenter, density: Density): Rect? = with(density) {
    val corner = center.miniCorner?.takeIf { !center.inPlayerSheet } ?: return null
    val margin = MINI_MARGIN.toPx()
    val width = MINI_WIDTH.toPx()
    Rect(corner.x - margin - width, corner.y - margin - width / miniAspect(center), corner.x - margin, corner.y - margin)
}

/** The small window's width; its height follows the video's shape ([miniAspect]). */
private val MINI_WIDTH = 200.dp
private val MINI_MARGIN = 12.dp
private fun miniAspect(center: VideoCenter): Float = (center.aspect ?: (16f / 9f)).coerceIn(0.6f, 2.2f)

/**
 * The video, full screen: the same player, carrying on from the same moment, grown from wherever it was and shrinking back there when it closes. Pull it down and it follows the finger, shrinking over the page behind it:
 * let go and it goes on in the small window (a paused one closes), or push it back up. The system's Picture in Picture keeps it playing over other apps.
 */
@Composable
fun VideoViewer() {
    val center = LocalModel.current.video
    val playback = LocalModel.current.playback
    val nav = LocalNav.current
    var showsQueue by remember { mutableStateOf(false) }
    if (!center.presented || center.item == null) { if (showsQueue) showsQueue = false; return }
    val item = center.item!!
    val progress = center.progress
    val activity = LocalContext.current.findActivity()
    var controls by remember { mutableStateOf(true) }
    var scrubbing by remember { mutableStateOf<Float?>(null) }
    val density = LocalDensity.current
    val pull = remember {
        VideoPullState().apply {
            home = if (center.openedFromMini) miniWindow(center, density) else center.openedFrom
            if (center.opensWhole) grown = 1f
        }
    }
    val scope = rememberCoroutineScope()
    LaunchedEffect(controls, progress.isPlaying, scrubbing) { if (controls && progress.isPlaying && scrubbing == null) { delay(3500); controls = false } }
    fun close(then: () -> Unit = {}) {
        if (pull.leaving) return
        pull.leaving = true
        scope.launch {
            val (place, toMini) = center.closesTo()
            pull.shrinkTo(if (toMini) miniWindow(center, density) else place)
            // (First: the viewer's own scope ends as it goes.)
            then()
            center.handBack()
        }
    }
    HostedDialog(onDismissRequest = { close() }, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        PlainDialogWindow()
        LaunchedEffect(Unit) {
            // (Not before there is a picture here: until then the one it grows from is still on the page.)
            center.awaitPicture()
            if (!pull.leaving) pull.grow()
        }
        fun putBack() { pull.settling = scope.launch { pull.putBack() } }
        fun released(dragged: Float, velocity: Float, height: Float) {
            if (!VideoPull.floats(dragged / density.density, velocity / density.density, height / density.density)) return putBack()
            // (Nothing playing to carry on: the same as the close button.)
            if (!center.isUnderWay) return close()
            pull.leaving = true
            scope.launch {
                pull.shrinkTo(miniWindow(center, density))
                center.floatOut()
                center.handBack()
            }
        }
        Box(
            Modifier.fillMaxSize()
                .drawBehind { drawRect(Color.Black, alpha = VideoPull.backdrop(pull.moved.y / density.density) * pull.grown.coerceIn(0f, 1f)) }
                .onGloballyPositioned { center.viewerBounds = it.placeInWindow() }
                .pullsDown({ !pull.leaving }, pull::follow, ::released, ::putBack),
        ) {
            Box(Modifier.fillMaxSize().graphicsLayer { pull.place(this, center.aspect ?: (16f / 9f)) }) {
                if (!center.hasPicture) item.thumbnailUrl?.let { AsyncImage(LocalModel.current.authorize(item, it), null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit) }
                VideoSurface(center.player, Modifier.fillMaxSize(), holds = !center.handingBack, clear = true)
            }
            // (The controls go as soon as the video is pulled.)
            val pulled by remember { derivedStateOf { pull.moved.y > 0f || pull.leaving || pull.grown < 0.98f } }
            Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures(onTap = { controls = !controls }) })
            if (center.failed) Text("Couldn't play this", color = Color.White, modifier = Modifier.align(Alignment.Center))
            else if (progress.isBuffering) CircularProgressIndicator(Modifier.align(Alignment.Center), color = Color.White)
            AnimatedVisibility(controls && !pulled, Modifier.align(Alignment.TopStart), enter = fadeIn() + slideInVertically { -it }, exit = fadeOut() + slideOutVertically { -it }) {
                // (The title and close sit above the player's own controls, so the close button can't land on one of them.)
                Column(Modifier.fillMaxWidth().background(Color.Black.copy(alpha = 0.5f)).statusBarsPadding()) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    IconButton({ close() }) { Icon(Icons.Filled.Close, "Close", tint = Color.White) }
                    Text(item.title, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                    item.postRoute?.let { route ->
                        IconButton({ close { playback.showsFullPlayer = false; nav.push(route) } }) { Icon(Icons.AutoMirrored.Filled.Article, "View post", tint = Color.White) }
                    }
                    IconButton({ showsQueue = true }) { Icon(Icons.AutoMirrored.Filled.QueueMusic, "Queue", tint = Color.White) }
                    if (center.canPictureInPicture && activity != null) IconButton({ center.enterSystemPip(activity) }) { Icon(Icons.Filled.PictureInPictureAlt, "Picture in picture", tint = Color.White) }
                }
                MarkButtons(item, Modifier.align(Alignment.End).padding(horizontal = 8.dp), onDark = true, reportsErrors = false)
                }
            }
            // (Here, since the answer can come once the controls are gone.)
            item.marked?.let { (marked, _) -> MarkErrors(marked) }
            AnimatedVisibility(controls && !pulled, Modifier.align(Alignment.BottomStart), enter = fadeIn() + slideInVertically { it }, exit = fadeOut() + slideOutVertically { it }) {
                Column(Modifier.fillMaxWidth().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.7f)))).navigationBarsPadding().padding(horizontal = 12.dp, vertical = 8.dp)) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                        if (playback.queue.items.size > 1) IconButton({ playback.previous() }) { Icon(Icons.Filled.SkipPrevious, "Previous", tint = Color.White) }
                        IconButton({ center.skip(-10_000) }) { Icon(Icons.Filled.Replay10, "Back 10 seconds", tint = Color.White) }
                        IconButton({ center.togglePlay() }, Modifier.size(64.dp)) { Icon(if (progress.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (progress.isPlaying) "Pause" else "Play", tint = Color.White, modifier = Modifier.size(44.dp)) }
                        IconButton({ center.skip(10_000) }) { Icon(Icons.Filled.Forward10, "Forward 10 seconds", tint = Color.White) }
                        if (playback.queue.items.size > 1) IconButton({ playback.next() }, enabled = playback.hasNext) { Icon(Icons.Filled.SkipNext, "Next", tint = Color.White.copy(alpha = if (playback.hasNext) 1f else 0.4f)) }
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
        if (showsQueue) QueueSheet { showsQueue = false }
    }
}

/**
 * The video when its post has scrolled away (or its page was left), or when the queue started it: a small window over the app that carries on playing -- the web miniplayer's
 * counterpart, and what stands in for iOS's scroll-away Picture in Picture. Tap it for the full-screen viewer.
 */
@Composable
fun VideoMiniPlayer(modifier: Modifier = Modifier) {
    val playback = LocalModel.current.playback
    val center = LocalModel.current.video
    val item = center.item
    AnimatedVisibility(center.showsMini && item != null, modifier,
        // (A video that has just flown there is there already.)
        enter = if (center.handingBack || center.handedFrom?.startsWith(GALLERY_HOST_PREFIX) == true) EnterTransition.None else fadeIn() + slideInVertically { it / 2 }, exit = fadeOut() + slideOutVertically { it / 2 }) {
        Box(Modifier.padding(MINI_MARGIN).width(MINI_WIDTH).aspectRatio(miniAspect(center)).shadow(8.dp, RoundedCornerShape(12.dp)).clip(RoundedCornerShape(12.dp)).background(Color.Black).clickable { center.expand() }) {
            VideoSurface(center.player, Modifier.fillMaxSize(), holds = center.showsMini)
            Row(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(Color.Black.copy(alpha = 0.5f)), verticalAlignment = Alignment.CenterVertically) {
                IconButton({ center.togglePlay() }, Modifier.size(32.dp)) { Icon(if (center.progress.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (center.progress.isPlaying) "Pause" else "Play", tint = Color.White, modifier = Modifier.size(20.dp)) }
                Text(item?.title.orEmpty(), color = Color.White, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                IconButton({ playback.showsFullPlayer = true }, Modifier.size(32.dp)) { Icon(Icons.AutoMirrored.Filled.QueueMusic, "Queue", tint = Color.White, modifier = Modifier.size(18.dp)) }
                IconButton({ center.close() }, Modifier.size(32.dp)) { Icon(Icons.Filled.Close, "Close video", tint = Color.White, modifier = Modifier.size(18.dp)) }
            }
        }
    }
}

/** What the whole app window shows while the system's Picture in Picture window has the video. */
@Composable
fun PictureInPictureSurface() {
    val center = LocalModel.current.video
    val model = LocalModel.current
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        // (The queue may have gone on to a track while the window is up: its cover stands in.)
        if (center.isOpen) VideoSurface(center.player, Modifier.fillMaxSize()) else model.playback.current?.let { MediaCover(it, Modifier.fillMaxSize()) }
    }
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
            setMediaItem(MediaItem.fromUri(model.authorize(item, url)))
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
        item.thumbnailUrl?.let { AsyncImage(model.authorize(item, it), null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit) }
        if (playing) VideoSurface(player, Modifier.fillMaxSize())
        when {
            failed -> Icon(Icons.Filled.Refresh, "Try again", tint = Color.White, modifier = Modifier.align(Alignment.Center).size(44.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)).padding(6.dp))
            (reduce && !optedIn) || paused -> Icon(Icons.Filled.PlayArrow, "Play", tint = Color.White, modifier = Modifier.align(Alignment.Center).size(56.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)).padding(8.dp))
        }
        Text("GIF", color = Color.White, fontSize = 11.sp, modifier = Modifier.align(Alignment.BottomStart).padding(8.dp).background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(4.dp)).padding(horizontal = 6.dp, vertical = 2.dp))
    }
}

private const val MIN_GIF_MS = 10L

/**
 * Photos over the whole screen: swipe between a post's photos, pinch to zoom (and pan while zoomed, inside the photo's own edges), double-tap
 * to zoom and back, and swipe up or down to close -- the photo follows the finger and the black fades, as on iOS. Close, the position, the
 * extra actions and details each sit on a dark disc so they read over a white photo too; TalkBack's dismiss closes it.
 */
@Composable
fun ImageGallery(
    urls: List<String>, alts: List<String>, start: Int,
    /** Told which photo is showing (so more can load as the end nears). */
    onPage: (Int) -> Unit = {},
    /** Extra buttons in the top row for the photo showing. */
    actions: (@Composable (Int) -> Unit)? = null,
    /** A details panel for the photo showing, behind an info button. */
    details: (@Composable (Int) -> Unit)? = null,
    /** A page that is a video (the item, and the key of the player that draws it) rather than a photo -- a post's gallery pages through both. */
    videoAt: ((Int) -> Pair<RellmMedia, String>?)? = null,
    /** Where on the page a video of the gallery is, in the window's pixels: it grows from there and shrinks back. */
    tileOf: (Int) -> Rect? = { null },
    onClose: suspend () -> Unit,
) {
    val model = LocalModel.current
    val center = model.video
    // The list it was opened on can empty under it (a search committed meanwhile): nothing left to show, so it closes.
    if (urls.isEmpty()) {
        LaunchedEffect(Unit) { onClose() }
        return
    }
    var page by remember { mutableIntStateOf(start) }
    val stage = remember { VideoPullState().apply { home = tileOf(start) } }
    val leaving = rememberCoroutineScope()
    val closeNow by rememberUpdatedState(onClose)
    /** Shrinks what is on show to [home] (or fades it), then goes. */
    fun close(home: Rect? = tileOf(page), first: () -> Unit = {}) {
        if (stage.leaving) return
        stage.leaving = true
        leaving.launch { stage.shrinkTo(home); first(); closeNow() }
    }
    HostedDialog(onDismissRequest = { close() }, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        PlainDialogWindow()
        LaunchedEffect(Unit) {
            // (Not before a video has its picture here: until then the one it grows from is still on the page.)
            if (videoAt?.invoke(start)?.second?.let { it == center.inlineHost } == true) center.awaitPicture()
            if (!stage.leaving) stage.grow()
        }
        val density = LocalDensity.current
        val scope = rememberCoroutineScope()
        /** How far the photo has followed a closing swipe (px). */
        var closeDrag by remember { mutableFloatStateOf(0f) }
        /** The spring that settles a released swipe: a new drag cancels it, or it would overwrite the finger. */
        var springBack by remember { mutableStateOf<Job?>(null) }
        val closeDistance = with(density) { 110.dp.toPx() }
        val fadeBlack = 1f - (abs(closeDrag) / with(density) { 300.dp.toPx() }).coerceIn(0f, 1f) * 0.75f
        val fadeChrome = 1f - (abs(closeDrag) / with(density) { 120.dp.toPx() }).coerceIn(0f, 1f)
        Box(
            Modifier.fillMaxSize().drawBehind { drawRect(Color.Black, alpha = fadeBlack * stage.grown.coerceIn(0f, 1f)) }
                .semantics { dismiss { close(); true } },
        ) {
            val pager = rememberPagerState(initialPage = start.coerceIn(0, urls.lastIndex)) { urls.size }
            var showDetails by remember { mutableStateOf(false) }
            var showsQueue by remember { mutableStateOf(false) }
            LaunchedEffect(pager.currentPage) { page = pager.currentPage; onPage(pager.currentPage) }
            // The queue went on to another video (what was playing was taken out): it plays in the small window over the page, not behind this.
            LaunchedEffect(Unit) { snapshotFlow { center.inlineHost }.drop(1).collect { if (it == PLAYER_HOST) close(null) } }
            val shownVideo = videoAt?.invoke(pager.currentPage)
            val videoShown by rememberUpdatedState(shownVideo)
            fun putBack() { if (!stage.leaving) springBack = scope.launch { animate(closeDrag, 0f, animationSpec = spring(stiffness = Spring.StiffnessMedium)) { v, _ -> closeDrag = v } } }
            // A video page is pulled down as the full-screen viewer is: one that is playing goes on in the small window, a paused one goes back to its post.
            Box(
                Modifier.fillMaxSize().pullsDown(
                    { videoShown != null && !stage.leaving },
                    onPull = { _, moved -> if (!stage.leaving) { springBack?.cancel(); springBack = null; closeDrag = moved.y.coerceAtLeast(0f) } },
                    onEnd = { dragged, velocity, height ->
                        if (stage.leaving || !VideoPull.floats(dragged / density.density, velocity / density.density, height / density.density)) putBack()
                        else if (center.inlineHost == videoShown?.second && center.isUnderWay) close(miniWindow(center, density)) { center.floatOut() }
                        else close()
                    },
                    onCancel = ::putBack,
                ),
            ) { HorizontalPager(
                pager,
                Modifier.fillMaxSize().graphicsLayer {
                    val shrink = 1f - (abs(closeDrag) / (1500f * density.density)).coerceAtMost(0.15f)
                    with(stage) { put(shrink, Offset(0f, closeDrag), (center.aspect?.takeIf { videoShown != null }) ?: (16f / 9f)) }
                },
            ) { page ->
                val video = videoAt?.invoke(page)
                if (video != null) GalleryVideoPage(video.first, video.second, page == pager.currentPage)
                else ZoomablePhoto(
                    model.authorize(urls[page]), alts.getOrNull(page)?.ifEmpty { null },
                    onCloseDrag = { dy -> if (!stage.leaving) { springBack?.cancel(); springBack = null; closeDrag += dy } },
                    onCloseDragCancel = ::putBack,
                    onCloseDragEnd = { velocity ->
                        // Past a distance, or a flick the same way: close; otherwise it springs back.
                        val away = abs(closeDrag) > closeDistance || (abs(velocity) > 1500f && velocity * closeDrag > 0f)
                        if (away) close()
                        else putBack()
                    },
                )
            } }
            Row(
                Modifier.statusBarsPadding().fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp).graphicsLayer { alpha = fadeChrome * stage.grown.coerceIn(0f, 1f) },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                GalleryDisc({ close() }, "Close") { Icon(Icons.Filled.Close, null, tint = Color.White) }
                androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
                if (urls.size > 1) Text(
                    "${pager.currentPage + 1} / ${urls.size}", color = Color.White, fontSize = 13.sp,
                    modifier = Modifier.height(36.dp).background(Color.Black.copy(alpha = 0.5f), CircleShape).padding(horizontal = 12.dp).wrapContentHeight(Alignment.CenterVertically),
                )
                androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
                if (shownVideo != null) GalleryDisc({ showsQueue = true }, "Queue") { Icon(Icons.AutoMirrored.Filled.QueueMusic, null, tint = Color.White) }
                actions?.invoke(pager.currentPage)
                if (details != null) GalleryDisc({ showDetails = !showDetails }, "Details") { Icon(Icons.Filled.Info, null, tint = if (showDetails) Color(0xFFFFD54F) else Color.White) }
            }
            // (Something else to play, a track or a video, isn't in the gallery: choosing it leaves.)
            if (showsQueue) QueueSheet(onChoose = { close(null) }) { showsQueue = false }
            if (showDetails && details != null) Box(Modifier.align(Alignment.BottomCenter).navigationBarsPadding()) { details(pager.currentPage) }
            if (!showDetails) alts.getOrNull(pager.currentPage)?.takeIf { it.isNotEmpty() }?.let {
                Text(it, color = Color.White, fontSize = 13.sp, modifier = Modifier.align(Alignment.BottomStart).graphicsLayer { alpha = fadeChrome * stage.grown.coerceIn(0f, 1f) }.padding(16.dp).padding(bottom = 28.dp).background(Color.Black.copy(alpha = 0.5f), RoundedCornerShape(6.dp)).padding(8.dp))
            }
        }
    }
}

/**
 * A video page of a post's gallery: the post's own inline player (poster, then the controls) without an expand button, since it is already full
 * screen. Swiping to another page pauses it.
 */
@Composable
private fun GalleryVideoPage(item: RellmMedia, hostKey: String, active: Boolean) {
    val center = LocalModel.current.video
    LaunchedEffect(active) { if (!active && center.inlineHost == hostKey) center.player?.pause() }
    Box(Modifier.fillMaxSize(), Alignment.Center) {
        InlineVideo(item, hostKey, aspect = (center.aspect?.takeIf { center.item?.id == item.id } ?: (16f / 9f)).coerceIn(0.5f, 2.4f), inGallery = true)
    }
}

/** A 44 dp dark disc with a button on it: the gallery's controls, readable over any photo. */
@Composable
private fun GalleryDisc(onClick: () -> Unit, description: String, content: @Composable () -> Unit) {
    IconButton(onClick, Modifier.size(44.dp).background(Color.Black.copy(alpha = 0.5f), CircleShape).semantics { contentDescription = description }) { content() }
}

/**
 * One photo in the gallery. A pinch zooms it (up to 6x) and a drag while it is zoomed pans it, never past the photo's own edges (a wide photo in a
 * tall frame can't be pulled off its edge to show black); a double tap zooms to 2.5x and back. At 1x a sideways drag belongs to the pager and a
 * mostly-vertical one is the closing swipe, reported through [onCloseDrag]/[onCloseDragEnd] -- a zoomed photo is panned instead, so it never closes.
 */
@Composable
private fun ZoomablePhoto(model: Any?, description: String?, onCloseDrag: (Float) -> Unit, onCloseDragCancel: () -> Unit, onCloseDragEnd: (Float) -> Unit) {
    var scale by remember { mutableFloatStateOf(1f) }
    var offsetX by remember { mutableFloatStateOf(0f) }
    var offsetY by remember { mutableFloatStateOf(0f) }
    var frame by remember { mutableStateOf(IntSize.Zero) }
    /** The photo's own pixel size (0 until it loads): with the frame, the size it is shown at before zooming. */
    var natural by remember { mutableStateOf(Size.Zero) }
    val closeDrag by rememberUpdatedState(onCloseDrag)
    val closeEnd by rememberUpdatedState(onCloseDragEnd)
    val closeCancel by rememberUpdatedState(onCloseDragCancel)

    /** The pan limit along one axis: how far the zoomed photo (not the frame around it) is bigger than the frame, halved. */
    fun limit(frameSide: Int, naturalSide: Float, naturalOther: Float, frameOther: Int): Float {
        val fit = if (naturalSide > 0f && naturalOther > 0f) minOf(frameSide / naturalSide, frameOther / naturalOther) else 0f
        val shown = if (fit > 0f) naturalSide * fit else frameSide.toFloat()
        return ((shown * scale - frameSide) / 2f).coerceAtLeast(0f)
    }
    fun clampPan() {
        offsetX = offsetX.coerceIn(-limit(frame.width, natural.width, natural.height, frame.height), limit(frame.width, natural.width, natural.height, frame.height))
        offsetY = offsetY.coerceIn(-limit(frame.height, natural.height, natural.width, frame.width), limit(frame.height, natural.height, natural.width, frame.width))
    }

    AsyncImage(
        model, description, contentScale = ContentScale.Fit,
        onSuccess = { natural = it.painter.intrinsicSize },
        modifier = Modifier.fillMaxSize()
            .onSizeChanged { frame = it }
            .pointerInput(Unit) {
                val slop = viewConfiguration.touchSlop
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false)
                    val tracker = VelocityTracker()
                    var moved = Offset.Zero
                    // 0 = undecided, 1 = the closing swipe, 2 = the pager's or a zoom/pan
                    var axis = 0
                    do {
                        val event = awaitPointerEvent()
                        event.changes.firstOrNull { it.pressed }?.let { tracker.addPosition(it.uptimeMillis, it.position) }
                        val pointers = event.changes.count { it.pressed }
                        if (pointers > 1 || scale > 1f) {
                            // A second finger turns a closing swipe into a pinch: the photo goes back to where it was, not left half-dragged.
                            if (axis == 1) closeCancel()
                            axis = 2
                            val zoom = event.calculateZoom()
                            val pan = event.calculatePan()
                            if (zoom != 1f || pan != Offset.Zero) {
                                scale = (scale * zoom).coerceIn(1f, 6f)
                                if (scale <= 1.01f) { scale = 1f; offsetX = 0f; offsetY = 0f } else { offsetX += pan.x; offsetY += pan.y; clampPan() }
                                event.changes.forEach { if (it.positionChanged()) it.consume() }
                            }
                        } else if (pointers == 1 && axis != 2) {
                            val pan = event.calculatePan()
                            moved += pan
                            if (axis == 0 && moved.getDistance() > slop) {
                                axis = if (abs(moved.y) > abs(moved.x) * 1.2f) 1 else 2
                                if (axis == 1) closeDrag(moved.y)
                            } else if (axis == 1) closeDrag(pan.y)
                            if (axis == 1) event.changes.forEach { if (it.positionChanged()) it.consume() }
                        }
                    } while (event.changes.any { it.pressed })
                    if (axis == 1) closeEnd(tracker.calculateVelocity().y)
                }
            }
            .pointerInput(Unit) {
                detectTapGestures(onDoubleTap = {
                    if (scale > 1f) { scale = 1f; offsetX = 0f; offsetY = 0f } else { scale = 2.5f; offsetX = 0f; offsetY = 0f }
                })
            }
            .graphicsLayer(scaleX = scale, scaleY = scale, translationX = offsetX, translationY = offsetY),
    )
}

