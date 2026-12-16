package org.rellm.app.ui

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.animateColorAsState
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
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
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
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import java.time.Instant

private enum class StarredTab { DEVICE, SERVER }

/** One row of the list: a post starred on this device, a connected account's heading, one of its posts, or a note about its list. */
private sealed interface StarredRow {
    val id: String
    data class Device(val entry: StarredPost) : StarredRow { override val id get() = "device:${entry.key}" }
    data class Heading(val group: StarredModel.ServerGroup, val collapsed: Boolean) : StarredRow { override val id get() = "chip:${group.id}" }
    data class Server(val groupId: String, val post: FeedPost, val isLast: Boolean) : StarredRow { override val id get() = "server:$groupId:${post.id}" }
    data class Status(val groupId: String) : StarredRow { override val id get() = "status:$groupId" }
    data class Loading(val groupId: String) : StarredRow { override val id get() = "loading:$groupId" }
}

/**
 * Starred posts: those kept on this device and, under each connected Mastodon/Bluesky account, the ones starred there -- a device tab and a
 * "Server" tab (shown when both kinds exist), the server tab grouped per account under collapsible headings and read page by page.
 */
@Composable
fun StarredPanel() {
    val model = LocalModel.current
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    val starred = model.starredModel
    val book by model.accounts.bookFlow.collectAsState()
    var picked by remember { mutableStateOf(StarredTab.DEVICE) }
    var collapsed by remember { mutableStateOf<Set<String>>(emptySet()) }
    val device = remember { if (android.content.res.Resources.getSystem().configuration.smallestScreenWidthDp >= 600) "Tablet" else "Phone" }
    val deviceStars = model.stars.items.toList()

    LaunchedEffect(deviceStars.map { it.key }) { starred.load() }
    LaunchedEffect(book.enabledMastodon.map { it.id } + book.enabledBluesky.map { it.id }) { starred.loadServer() }

    val hasDevice = deviceStars.isNotEmpty()
    // With both kinds of star, the reader's pick; with only server-side ones, those; else this device's.
    val tab = when {
        hasDevice && starred.hasServerRows -> picked
        starred.hasServerRows || (!hasDevice && starred.serverLoading) -> StarredTab.SERVER
        else -> StarredTab.DEVICE
    }
    val rows = buildList<StarredRow> {
        when (tab) {
            StarredTab.DEVICE -> deviceStars.forEach { add(StarredRow.Device(it)) }
            StarredTab.SERVER -> for (group in starred.groups) {
                // An account with nothing starred isn't listed by a heading of its own while it is empty -- unless it failed, which says so.
                if (group.posts.isEmpty() && !group.failed && !group.loading) continue
                val isCollapsed = group.id in collapsed
                add(StarredRow.Heading(group, isCollapsed))
                if (isCollapsed) continue
                group.posts.forEachIndexed { i, post -> add(StarredRow.Server(group.id, post, i == group.posts.lastIndex && group.next != null)) }
                if (group.failed) add(StarredRow.Status(group.id))
                if (group.loading) add(StarredRow.Loading(group.id))
            }
        }
    }
    PullToRefreshBox(starred.loading || starred.serverLoading, { starred.load(true); starred.loadServer(true) }, Modifier.fillMaxWidth().fillMaxHeight(0.92f)) {
        LazyColumn(Modifier.fillMaxWidth(), contentPadding = PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (hasDevice && starred.hasServerRows) item("tabs") {
                Row(Modifier.animateContentSize(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    StarredTabChip(device, "${deviceStars.size}", tab == StarredTab.DEVICE) { picked = StarredTab.DEVICE }
                    StarredTabChip("Server", "${starred.serverCount}" + if (starred.serverHasMore) "+" else "", tab == StarredTab.SERVER) { picked = StarredTab.SERVER }
                }
            }
            if (!hasDevice && !starred.hasServerRows && !starred.groups.any { it.loading }) item("empty") {
                EmptyState("Nothing starred yet", "Tap the star on a post to keep it here. Stars on this device stay on this device; a connected Mastodon or Bluesky account's favourites and likes are listed here too.")
            }
            items(rows, key = { it.id }) { row ->
                Box(Modifier.animateItem()) {
                    when (row) {
                        is StarredRow.Device -> DeviceStar(row.entry, starred, nav)
                        is StarredRow.Heading -> AccountHeading(row.group, row.collapsed) { collapsed = if (row.group.id in collapsed) collapsed - row.group.id else collapsed + row.group.id }
                        is StarredRow.Server -> {
                            CompositionLocalProvider(LocalMediaScope provides "starred-server:${row.groupId}") {
                                PostCard(row.post, onOpen = { nav.closePanel(); nav.push(routeOf(row.post)) })
                            }
                            // The last row of a list with more behind it reads on when it comes into view.
                            if (row.isLast) LaunchedEffect(row.id) { starred.loadMore(row.groupId) }
                        }
                        is StarredRow.Status -> Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text("Couldn't load these stars.", Modifier.weight(1f), fontSize = 13.sp, color = theme.muted)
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
private fun StarredTabChip(title: String, count: String, selected: Boolean, onClick: () -> Unit) {
    val theme = LocalAppTheme.current
    val container by animateColorAsState(if (selected) theme.primary else theme.muted.copy(alpha = 0.14f), label = "starred-tab")
    val content = if (selected) theme.onPrimary else theme.text
    Row(
        Modifier.clip(RoundedCornerShape(10.dp)).background(container).clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 7.dp)
            .semantics { stateDescription = "$count starred" },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(title, color = content, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        Text(count, color = content, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.clip(CircleShape).background(if (selected) theme.onPrimary.copy(alpha = 0.25f) else theme.tint.copy(alpha = 0.2f)).padding(horizontal = 6.dp, vertical = 1.dp))
    }
}

/** A post starred on this device: the post itself once its server has answered, a note when it is gone or couldn't be read. */
@Composable
private fun DeviceStar(entry: StarredPost, starred: StarredModel, nav: Nav) {
    val model = LocalModel.current
    val theme = LocalAppTheme.current
    val post = starred.posts[entry.key]
    when {
        post != null -> CompositionLocalProvider(LocalMediaScope provides "starred-device") { PostCard(post, onOpen = { nav.closePanel(); nav.push(routeOf(post)) }) }
        entry.key in starred.missing -> StarNote("This post isn't available any more", "Remove", { model.stars.remove(entry.key); model.refreshStarBadges() })
        // A Mastodon/Bluesky bookmark shows what was saved of it while its network is read (or when it can't be) -- with a way to remove it.
        entry.kind != SourceKind.RELLM -> Row(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(theme.surfaceVariant).clickable {
                nav.closePanel(); nav.push(Route.Federated(FeedSource(entry.kind, entry.host), entry.sourceId))
            }.padding(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f)) {
                Text(entry.title ?: entry.text.take(80), fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text("${entry.author} · ${timeAgo(Instant.ofEpochMilli(entry.savedAt))}" + if (entry.key in starred.failed) " · couldn't load" else "", fontSize = 12.sp, color = theme.muted)
            }
            if (entry.key in starred.failed) TextButton({ starred.load() }) { Text("Retry") }
            IconButton({ model.stars.remove(entry.key); model.refreshStarBadges() }) { Icon(Icons.Filled.Close, "Remove") }
        }
        entry.key in starred.failed -> StarNote("Couldn't load this post", "Retry", { starred.load() }, "Remove") { model.stars.remove(entry.key); model.refreshStarBadges() }
        else -> Loading(Modifier.fillMaxWidth().padding(16.dp))
    }
}

@Composable
private fun StarNote(text: String, action: String, onClick: () -> Unit, secondary: String? = null, onSecondary: () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(LocalAppTheme.current.surfaceVariant).padding(start = 14.dp, end = 6.dp, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(text, Modifier.weight(1f), color = LocalAppTheme.current.muted)
        if (secondary != null) TextButton(onSecondary) { Text(secondary) }
        TextButton(onClick) { Text(action) }
    }
}

/** An account's heading on the Server tab: its picture, name and server, and an arrow that folds its posts away. */
@Composable
private fun AccountHeading(group: StarredModel.ServerGroup, collapsed: Boolean, toggle: () -> Unit) {
    val theme = LocalAppTheme.current
    val turn by animateFloatAsState(if (collapsed) -90f else 0f, label = "heading-arrow")
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(theme.tint.copy(alpha = 0.10f)).clickable(onClick = toggle).padding(horizontal = 12.dp, vertical = 8.dp)
            .semantics { contentDescription = "${group.title}, ${group.badge}"; stateDescription = if (collapsed) "Collapsed" else "Expanded" },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Avatar(group.avatarUrl, group.title, 34.dp)
        Column(Modifier.weight(1f)) {
            Text("⇄ ${group.title}", fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(group.badge, fontSize = 12.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Icon(Icons.Filled.ExpandMore, null, Modifier.rotate(turn))
    }
}
