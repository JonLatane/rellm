package org.rellm.app.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.PrimaryTabRow
import androidx.compose.material3.Tab
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import java.time.Instant

private const val MAX_SERVER_STARS = 300
private const val MAX_SERVER_PAGES = 10

/** Starred posts: those kept on this device, and those the signed-in accounts starred on their servers. */
@Composable
fun StarredPanel() {
    val model = LocalModel.current
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    val book by model.accounts.bookFlow.collectAsState()
    var tab by remember { mutableStateOf(0) }
    val device = android.os.Build.MODEL.let { if (it.contains("Tablet", true)) "Tablet" else "Phone" }
    var server by remember { mutableStateOf<List<Pair<String, List<FeedPost>>>>(emptyList()) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val hasServer = book.enabledMastodon.isNotEmpty() || book.enabledBluesky.isNotEmpty()
    LaunchedEffect(book) {
        if (!hasServer) { server = emptyList(); return@LaunchedEffect }
        loading = true; error = null
        val groups = ArrayList<Pair<String, List<FeedPost>>>()
        var total = 0
        try {
            for (a in book.enabledMastodon) try {
                val posts = ArrayList<FeedPost>(); var cursor: String? = null; var n = 0
                do { val p = model.loader.favourites(a, cursor); posts += p.posts; cursor = p.next; n++ } while (cursor != null && n < MAX_SERVER_PAGES && posts.size < MAX_SERVER_STARS)
                groups += a.handle to posts
            } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) }
            for (a in book.enabledBluesky) try {
                val posts = ArrayList<FeedPost>(); var cursor: String? = null; var n = 0
                do { val p = model.loader.likes(a, cursor); posts += p.posts; cursor = p.next; n++ } while (cursor != null && n < MAX_SERVER_PAGES && posts.size < MAX_SERVER_STARS)
                groups += "@${a.handle}" to posts
            } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) }
        } finally {
            server = groups; loading = false
            total = groups.sumOf { it.second.size }
            model.badges.value = model.badges.value.copy(starsServer = total)
        }
    }
    Column(Modifier.fillMaxWidth().height(560.dp)) {
        PrimaryTabRow(tab, containerColor = androidx.compose.ui.graphics.Color.Transparent) {
            Tab(tab == 0, { tab = 0 }, text = { Text("$device · ${model.stars.items.size}") })
            if (hasServer) Tab(tab == 1, { tab = 1 }, text = { Text("Server · ${server.sumOf { it.second.size }.let { if (it >= MAX_SERVER_STARS) "$MAX_SERVER_STARS+" else "$it" }}") })
        }
        if (tab == 0 || !hasServer) {
            if (model.stars.items.isEmpty()) EmptyState("No starred posts on this device", "Tap ☆ on a post to keep it here.")
            LazyColumn(contentPadding = androidx.compose.foundation.layout.PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(model.stars.items.toList(), key = { it.key }) { s ->
                    Row(Modifier.fillMaxWidth().clickable {
                        val route = if (s.kind == SourceKind.RELLM) Route.Post(s.host, s.sourceId) else Route.Federated(FeedSource(s.kind, s.host), s.sourceId)
                        nav.closePanel(); nav.push(route)
                    }, verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(s.title ?: s.text.take(80), fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            Text("${s.author} · ${timeAgo(Instant.ofEpochMilli(s.savedAt))}", fontSize = 12.sp, color = theme.muted)
                        }
                        IconButton({ model.stars.remove(s.key); model.refreshStarBadges() }) { Icon(Icons.Filled.Close, "Remove") }
                    }
                }
            }
        } else {
            error?.let { ErrorLine(it) }
            if (loading) Loading(Modifier.fillMaxWidth().padding(8.dp))
            LazyColumn(contentPadding = androidx.compose.foundation.layout.PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for ((heading, posts) in server) {
                    item(heading) { SectionHeader(heading) }
                    items(posts, key = { it.id }) { p -> PostCard(p, onOpen = { nav.closePanel(); nav.push(routeOf(p)) }, compactBlocks = 3, showActions = false) }
                }
            }
        }
    }
}
