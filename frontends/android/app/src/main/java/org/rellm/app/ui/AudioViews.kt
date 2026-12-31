package org.rellm.app.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.DragHandle
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.Forward10
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Replay10
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import coil3.compose.AsyncImage
import kotlinx.coroutines.delay
import org.rellm.core.feed.MediaKind
import org.rellm.core.feed.MediaItem as RellmMedia

/** A media item's cover, or a note glyph where it has none. */
@Composable
fun MediaCover(item: RellmMedia, modifier: Modifier = Modifier) {
    val model = LocalModel.current
    val theme = LocalAppTheme.current
    Box(modifier.background(theme.surfaceVariant), contentAlignment = Alignment.Center) {
        if (item.thumbnailUrl != null) AsyncImage(model.authorize(item, item.thumbnailUrl!!), null, Modifier.matchParentSize(), contentScale = ContentScale.Crop)
        else Icon(if (item.kind == MediaKind.VIDEO) Icons.Filled.Movie else Icons.Filled.MusicNote, null, tint = theme.muted, modifier = Modifier.fillMaxWidth(0.5f).aspectRatio(1f))
    }
}

/** The player bar for a track (a video has the small window instead), over the navigation bar: cover, title, play/pause and close, with the progress along its bottom edge. Tap it for the full player and the queue. */
@Composable
fun MiniPlayer(modifier: Modifier = Modifier) {
    val model = LocalModel.current
    val playback = model.playback
    val theme = LocalAppTheme.current
    val item = playback.current
    LaunchedEffect(item?.id) { while (item != null) { playback.tick(); delay(500) } }
    AnimatedVisibility(playback.showsMiniPlayer, modifier, enter = fadeIn() + slideInVertically { it }, exit = fadeOut() + slideOutVertically { it }) {
        val shown = item ?: return@AnimatedVisibility
        Column(
            Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp).shadow(4.dp, RoundedCornerShape(16.dp)).clip(RoundedCornerShape(16.dp)).background(theme.surfaceVariant)
                .clickable { playback.showsFullPlayer = true }.semantics { contentDescription = "Now playing ${shown.title}. Opens the player." },
        ) {
            Row(Modifier.padding(horizontal = 10.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                MediaCover(shown, Modifier.size(44.dp).clip(RoundedCornerShape(8.dp)))
                Column(Modifier.weight(1f)) {
                    Text(shown.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                    Text(if (playback.failed) "Couldn't play this" else shown.byline ?: " ", maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 12.sp, color = if (playback.failed) MaterialTheme.colorScheme.error else theme.muted)
                }
                if (playback.isBuffering && !playback.isPlaying) CircularProgressIndicator(Modifier.size(24.dp).padding(2.dp), strokeWidth = 2.dp)
                else IconButton({ playback.toggle() }) { Icon(if (playback.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (playback.isPlaying) "Pause" else "Play") }
                IconButton({ playback.close() }) { Icon(Icons.Filled.Close, "Stop, clear the queue and close the player") }
            }
            if (playback.durationMs > 0) LinearProgressIndicator({ (playback.positionMs.toFloat() / playback.durationMs).coerceIn(0f, 1f) }, Modifier.fillMaxWidth().padding(horizontal = 12.dp).padding(bottom = 4.dp), color = theme.tint, trackColor = theme.muted.copy(alpha = 0.2f))
        }
    }
}

/** The full player: the cover or the video, scrubber, transport, speed, the credits and the queue. */
@Composable
fun PlayerSheet() {
    val model = LocalModel.current
    val playback = model.playback
    val nav = LocalNav.current
    if (!playback.showsFullPlayer || playback.current == null) return
    val theme = LocalAppTheme.current
    ModalBottomSheet({ playback.showsFullPlayer = false }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = theme.background, contentColor = theme.text) {
        val item = playback.current ?: return@ModalBottomSheet
        LaunchedEffect(item.id) { while (true) { playback.tick(); delay(500) } }
        var scrubbing by remember { mutableStateOf<Float?>(null) }
        var speedMenu by remember { mutableStateOf(false) }
        var editing by remember { mutableStateOf<MediaEditTarget?>(null) }
        val editTarget = mediaEditTarget(item)
        ErrorHost { Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Box(Modifier.fillMaxWidth(), Alignment.Center) {
                Text("Now Playing", fontSize = 13.sp, color = theme.muted)
                editTarget?.let { IconButton({ editing = it }, Modifier.align(Alignment.CenterEnd)) { Icon(Icons.Filled.Edit, "Edit details", tint = theme.tint) } }
            }
            if (item.kind == MediaKind.VIDEO) SheetVideo(item)
            else MediaCover(item, Modifier.widthIn(max = 320.dp).fillMaxWidth().aspectRatio(1f).shadow(10.dp, RoundedCornerShape(18.dp)).clip(RoundedCornerShape(18.dp)))
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(item.title, fontSize = 20.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                item.byline?.let { Text(it, color = theme.muted, textAlign = TextAlign.Center) }
                item.postRoute?.let { route -> TextButton({ playback.showsFullPlayer = false; nav.push(route) }) { Text("View Post") } }
                MarkButtons(item)
                if (playback.failed) Text("This couldn't be played.", fontSize = 13.sp, color = MaterialTheme.colorScheme.error)
            }
            // (A video has its own scrubber, over the picture.)
            if (item.kind == MediaKind.AUDIO) Column(Modifier.fillMaxWidth()) {
                Slider(
                    scrubbing ?: playback.positionMs.toFloat().coerceAtMost(playback.durationMs.coerceAtLeast(1).toFloat()), { scrubbing = it }, Modifier.fillMaxWidth(),
                    enabled = playback.durationMs > 0, valueRange = 0f..playback.durationMs.coerceAtLeast(1).toFloat(),
                    onValueChangeFinished = { scrubbing?.let { playback.seekTo(it.toLong()) }; scrubbing = null },
                )
                Row(Modifier.fillMaxWidth()) {
                    Text(clock(scrubbing?.toLong() ?: playback.positionMs), fontSize = 12.sp, color = theme.muted)
                    Box(Modifier.weight(1f))
                    Text(if (playback.durationMs > 0) clock(playback.durationMs) else "--:--", fontSize = 12.sp, color = theme.muted)
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton({ playback.previous() }, Modifier.size(52.dp), enabled = true) { Icon(Icons.Filled.SkipPrevious, "Previous", Modifier.size(32.dp), tint = theme.tint) }
                IconButton({ playback.skip(-10_000) }) { Icon(Icons.Filled.Replay10, "Back 10 seconds", tint = theme.tint) }
                if (playback.isBuffering && !playback.isPlaying) CircularProgressIndicator(Modifier.size(64.dp).padding(14.dp))
                else IconButton({ playback.toggle() }, Modifier.size(72.dp)) { Icon(if (playback.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (playback.isPlaying) "Pause" else "Play", Modifier.size(56.dp), tint = theme.tint) }
                IconButton({ playback.skip(10_000) }) { Icon(Icons.Filled.Forward10, "Forward 10 seconds", tint = theme.tint) }
                IconButton({ playback.next() }, Modifier.size(52.dp), enabled = playback.hasNext) { Icon(Icons.Filled.SkipNext, "Next", Modifier.size(32.dp), tint = if (playback.hasNext) theme.tint else theme.muted) }
            }
            if (item.kind == MediaKind.AUDIO) Box {
                OutlinedButton({ speedMenu = true }) { Text("${playback.speed.let { if (it % 1f == 0f) it.toInt().toString() else it.toString() }}× speed") }
                DropdownMenu(speedMenu, { speedMenu = false }) {
                    for (s in listOf(0.75f, 1f, 1.25f, 1.5f, 2f)) DropdownMenuItem({ Text("$s×") }, { playback.chooseSpeed(s); speedMenu = false })
                }
            }
            if (item.credits.isNotEmpty()) Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                for (c in item.credits) Row { Text(c.label, Modifier.width(88.dp), fontSize = 13.sp, color = theme.muted); Text(c.value, fontSize = 13.sp) }
            }
            QueueList()
            Box(Modifier.heightIn(min = 24.dp))
        } }
        editing?.let { MediaEditorDialog(it, onClose = { editing = null }) }
    }
}

/** The video in the player sheet: the app's one video player, wherever it was playing before the sheet came up. */
@Composable
private fun SheetVideo(item: RellmMedia) {
    val model = LocalModel.current
    val center = model.video
    val open = center.isOpen && center.item?.id == item.id
    Box(Modifier.fillMaxWidth().aspectRatio((center.aspect?.takeIf { open } ?: (16f / 9f)).coerceIn(0.9f, 2.4f)).clip(RoundedCornerShape(14.dp)).background(Color.Black)) {
        // (The full-screen viewer and the system's window take the picture while they are up.)
        if (open && !center.inSystemPip) {
            VideoSurface(center.player, Modifier.fillMaxSize(), holds = !center.presented || center.handingBack)
            if (!center.presented) InlineControls(center, onExpand = { center.expand() })
        } else if (!open) Box(Modifier.fillMaxSize().clickable(onClickLabel = "Play") { model.playback.toggle() }) { Poster(item, Modifier.fillMaxSize()) }
    }
}

/** The queue by itself, over the full-screen video viewer or a gallery ([onChoose]: another entry than the one playing was tapped, and starts). */
@Composable
fun QueueSheet(onChoose: () -> Unit = {}, onDismiss: () -> Unit) {
    val theme = LocalAppTheme.current
    ModalBottomSheet(onDismiss, containerColor = theme.background, contentColor = theme.text) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp)) {
            QueueList(onChoose = onChoose)
            Box(Modifier.heightIn(min = 24.dp))
        }
    }
}

/** What is queued, playing and to come: tap an entry to play it, hold and drag it to reorder, or take it out. */
@Composable
fun QueueList(modifier: Modifier = Modifier, onChoose: () -> Unit = {}) {
    val playback = LocalModel.current.playback
    val theme = LocalAppTheme.current
    val items = playback.queue.items
    val reorder = rememberReorderState()
    // (Rows that are gone are no longer places to drop on.)
    LaunchedEffect(items) { reorder.bounds.keys.retainAll(items.mapTo(HashSet()) { it.id }) }
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Queue", fontWeight = FontWeight.Bold, fontSize = 16.sp)
            Text("${items.size}", fontSize = 14.sp, color = theme.muted, modifier = Modifier.weight(1f).semantics { contentDescription = if (items.size == 1) "1 item" else "${items.size} items" })
            if (items.size > 1) TextButton({ playback.clearQueue() }) { Text("Clear") }
        }
        if (items.isEmpty()) Text("Nothing is queued.", color = theme.muted, modifier = Modifier.padding(vertical = 12.dp))
        items.forEachIndexed { index, item ->
            key(item.id) {
                val now = item.id == playback.queue.currentId
                val moves = buildList {
                    if (index > 0) add(CustomAccessibilityAction("Move up") { playback.move(item.id, -1); true })
                    if (index < items.lastIndex) add(CustomAccessibilityAction("Move down") { playback.move(item.id, 1); true })
                }
                Row(
                    Modifier.fillMaxWidth().zIndex(if (reorder.dragging == item.id) 1f else 0f)
                        .reorderable(reorder, item.id, fixed = items.size < 2) { dragged, onto -> playback.moveOnto(dragged, onto) }
                        .clip(RoundedCornerShape(10.dp)).background(if (now) theme.surfaceVariant else theme.background)
                        .clickable(onClickLabel = "Play") { playback.choose(item.id); if (!now) onChoose() }
                        .semantics { customActions = moves; if (now) stateDescription = if (playback.isPlaying) "Playing" else "Paused" }
                        .padding(start = 6.dp, top = 6.dp, bottom = 6.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(Modifier.size(44.dp).clip(RoundedCornerShape(8.dp)), Alignment.Center) {
                        MediaCover(item, Modifier.fillMaxSize())
                        if (now) Icon(Icons.Filled.GraphicEq, null, tint = Color.White, modifier = Modifier.clip(CircleShape).background(Color.Black.copy(alpha = 0.5f)).padding(6.dp))
                    }
                    Column(Modifier.weight(1f)) {
                        Text(item.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = if (now) FontWeight.SemiBold else FontWeight.Normal, color = if (now) theme.tint else theme.text)
                        val line = listOfNotNull(if (item.kind == MediaKind.VIDEO) "Video" else "Audio", item.byline).joinToString(" · ")
                        Text(line, fontSize = 12.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    if (items.size > 1) Icon(Icons.Filled.DragHandle, null, tint = theme.muted)
                    IconButton({ playback.remove(item.id) }) { Icon(Icons.Filled.Close, "Remove ${item.title} from the queue", tint = theme.muted, modifier = Modifier.size(20.dp)) }
                }
            }
        }
    }
}
