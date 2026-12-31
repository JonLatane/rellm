package org.rellm.app.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.rellm.app.StarredPost
import org.rellm.core.feed.FederatedPostId
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.Mark
import org.rellm.core.feed.MarkedItem
import org.rellm.core.feed.SourceKind
import java.time.Instant

/** [mark]: the accounts' lists the tab shows; null for this device's own. */
private enum class StarredTab(val mark: Mark?) { DEVICE(null), SERVER(Mark.STAR), SAVED(Mark.SAVE) }

/** One row of the list: something starred on this device, a connected account's heading, something in its list, or a note about it. */
private sealed interface StarredRow {
    val id: String
    data class Device(val item: MarkedItem, val saved: String) : StarredRow { override val id get() = "device:${item.id}" }
    data class Heading(val group: StarredModel.AccountList, val collapsed: Boolean) : StarredRow { override val id get() = "chip:${group.id}" }
    data class Server(val groupId: String, val mark: Mark, val item: MarkedItem, val isLast: Boolean) : StarredRow { override val id get() = "server:$groupId:${item.id}" }
    data class Status(val groupId: String, val text: String) : StarredRow { override val id get() = "status:$groupId" }
    data class Loading(val groupId: String) : StarredRow { override val id get() = "loading:$groupId" }
}

private val StarredPost.marked: MarkedItem
    get() = FeedSource(kind, host).let { MarkedItem(FederatedPostId.of(it, sourceId, permalink), it, sourceId, Instant.ofEpochMilli(savedAt)) }

/**
 * The web app's Starred panel: what is starred on this device, what the connected accounts have starred (each under its own heading, posts, events
 * and media together), and what they have saved.
 */
@Composable
fun StarredPanel() {
    val model = LocalModel.current
    val theme = LocalAppTheme.current
    val starred = model.starredModel
    var picked by remember { mutableStateOf(StarredTab.DEVICE) }
    var collapsed by remember { mutableStateOf<Set<String>>(emptySet()) }
    val device = remember { if (android.content.res.Resources.getSystem().configuration.smallestScreenWidthDp >= 600) "Tablet" else "Phone" }
    val deviceStars = model.stars.items.toList()

    LaunchedEffect(Unit) { starred.loadLists() }

    // The tabs there is something for: this device's stars, the accounts' once they have any, and Saved as soon as some account can save.
    val tabs = buildList {
        if (deviceStars.isNotEmpty()) add(StarredTab.DEVICE)
        if (starred.hasRows(Mark.STAR) || (isEmpty() && starred.isLoading(Mark.STAR))) add(StarredTab.SERVER)
        if (starred.accountLists(Mark.SAVE).isNotEmpty()) add(StarredTab.SAVED)
    }
    // The reader's pick, else the first there is.
    val tab = if (picked in tabs) picked else tabs.firstOrNull() ?: StarredTab.DEVICE
    val rows = buildList<StarredRow> {
        val mark = tab.mark
        // (A name for what can't be read just now. One status can have been starred through two instances: it is one row.)
        if (mark == null) deviceStars.distinctBy { it.marked.id }.forEach { add(StarredRow.Device(it.marked, listOf(it.title ?: it.text.take(80), it.author).filter(String::isNotBlank).joinToString(" · "))) }
        else for (group in starred.accountLists(mark)) {
            // An account with nothing in its list isn't shown by a heading of its own, unless it couldn't be read, which says so.
            if (group.items.isEmpty() && !group.failed && !group.loading) continue
            val isCollapsed = group.id in collapsed
            add(StarredRow.Heading(group, isCollapsed))
            if (isCollapsed) continue
            group.items.forEachIndexed { i, item -> add(StarredRow.Server(group.id, mark, item, i == group.items.lastIndex && group.next != null)) }
            if (group.failed) add(StarredRow.Status(group.id, "Couldn't load ${if (mark == Mark.STAR) "these stars" else "what's saved"}."))
            if (group.loading) add(StarredRow.Loading(group.id))
        }
    }
    PullToRefreshBox(starred.refreshing, { starred.refresh() }, Modifier.fillMaxWidth().fillMaxHeight(0.92f)) {
        LazyColumn(Modifier.fillMaxWidth(), contentPadding = PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (tabs.size > 1) item("tabs") {
                Row(Modifier.animateContentSize(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (one in tabs) {
                        val count = one.mark?.let { "${starred.count(it)}" + if (starred.hasMore(it)) "+" else "" } ?: "${deviceStars.size}"
                        val title = when (one) { StarredTab.DEVICE -> device; StarredTab.SERVER -> "Server"; StarredTab.SAVED -> "Saved" }
                        StarredTabChip(title, count, "$count ${if (one == StarredTab.SAVED) "saved" else "starred"}", tab == one) { picked = one }
                    }
                }
            }
            if (rows.isEmpty()) item("empty") {
                if (tab == StarredTab.SAVED) EmptyState("Nothing saved yet", "Tap the bookmark on a post, event or media to keep it here. Only you can see what you save.")
                else EmptyState("Nothing starred yet", "Tap the star on a post, event or media to keep it here.")
            }
            items(rows, key = { it.id }) { row ->
                Box(Modifier.animateItem()) {
                    when (row) {
                        is StarredRow.Device -> CompositionLocalProvider(LocalMediaScope provides "starred-device") { MarkedItemRow(Mark.STAR, row.item, row.saved) }
                        is StarredRow.Heading -> AccountHeading(row.group, row.collapsed) { collapsed = if (row.group.id in collapsed) collapsed - row.group.id else collapsed + row.group.id }
                        is StarredRow.Server -> {
                            CompositionLocalProvider(LocalMediaScope provides "starred-server:${row.groupId}") { MarkedItemRow(row.mark, row.item) }
                            // The last row of a list with more behind it reads on when it comes into view.
                            if (row.isLast) LaunchedEffect(row.id) { starred.loadMore(row.groupId) }
                        }
                        is StarredRow.Status -> Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(row.text, Modifier.weight(1f), fontSize = 13.sp, color = theme.muted)
                            TextButton({ starred.retry(row.groupId) }) { Text("Retry") }
                        }
                        is StarredRow.Loading -> Loading(Modifier.fillMaxWidth().padding(8.dp))
                    }
                }
            }
            item("end") { Box(Modifier.padding(24.dp)) }
        }
    }
}

@Composable
private fun StarredTabChip(title: String, count: String, description: String, selected: Boolean, onClick: () -> Unit) {
    val theme = LocalAppTheme.current
    val container by animateColorAsState(if (selected) theme.primary else theme.muted.copy(alpha = 0.14f), label = "starred-tab")
    val content = if (selected) theme.onPrimary else theme.text
    Row(
        Modifier.clip(RoundedCornerShape(10.dp)).background(container).clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 7.dp)
            .semantics { stateDescription = description },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(title, color = content, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        Text(count, color = content, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.clip(CircleShape).background(if (selected) theme.onPrimary.copy(alpha = 0.25f) else theme.tint.copy(alpha = 0.2f)).padding(horizontal = 6.dp, vertical = 1.dp))
    }
}

/**
 * One thing starred or saved: a post, an event or a media item, read first if its list only named it. [mark]: which list it is in; [name]: what to
 * call it when it can't be read.
 */
@Composable
fun MarkedItemRow(mark: Mark, item: MarkedItem, name: String = "") {
    val starred = LocalModel.current.starredModel
    val nav = LocalNav.current
    fun open(route: Route) { nav.closePanel(); nav.push(route) }
    LaunchedEffect(starred.revision, item.id) { starred.read(item) }
    val remove = { starred.toggle(mark, item.markable, item.post) }
    when (val detail = starred.detail(item)) {
        is StarredModel.Detail.Post -> PostCard(detail.post, onOpen = { open(routeOf(detail.post)) })
        is StarredModel.Detail.Event -> EventCard(detail.event, onClick = { open(routeOf(detail.event)) })
        is StarredModel.Detail.Media -> MarkedMediaCard(detail.media)
        StarredModel.Detail.Gone -> StarNote(name, "This isn't available any more", null, remove)
        // (What can never be read again -- its server gone, say -- mustn't strand its entry.)
        StarredModel.Detail.Failed -> StarNote(name, "Couldn't load this", { starred.read(item, again = true) }, remove)
        null -> Loading(Modifier.fillMaxWidth().padding(16.dp))
    }
}

@Composable
private fun StarNote(name: String, text: String, onRetry: (() -> Unit)?, onRemove: () -> Unit) {
    val muted = LocalAppTheme.current.muted
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(LocalAppTheme.current.surfaceVariant).padding(start = 14.dp, end = 6.dp, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            if (name.isNotEmpty()) Text(name, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(text, color = muted, fontSize = if (name.isEmpty()) 14.sp else 12.sp)
        }
        if (onRetry != null) TextButton(onRetry) { Text("Retry") }
        TextButton(onRemove) { Text("Remove") }
    }
}

/** An account's heading: its picture, name and server, and an arrow that folds its list away. */
@Composable
private fun AccountHeading(group: StarredModel.AccountList, collapsed: Boolean, toggle: () -> Unit) {
    val theme = LocalAppTheme.current
    val turn by animateFloatAsState(if (collapsed) -90f else 0f, label = "heading-arrow")
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(theme.tint.copy(alpha = 0.10f)).clickable(onClick = toggle).padding(horizontal = 12.dp, vertical = 8.dp)
            .semantics { contentDescription = "${group.title}, ${group.badge}"; stateDescription = if (collapsed) "Collapsed" else "Expanded" },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Avatar(group.avatarUrl, group.title, 34.dp)
        Column(Modifier.weight(1f)) {
            Text(if (group.kind == SourceKind.RELLM) group.title else "⇄ ${group.title}", fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(group.badge, fontSize = 12.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Icon(Icons.Filled.ExpandMore, null, Modifier.rotate(turn))
    }
}
