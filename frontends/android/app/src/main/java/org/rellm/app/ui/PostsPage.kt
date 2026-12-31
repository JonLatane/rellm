package org.rellm.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.RssFeed
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import org.rellm.core.FeedMode
import org.rellm.core.feed.ExportLinks
import org.rellm.core.feed.FeedExportTarget
import org.rellm.core.feed.SourceKind

/** The Posts tab: search, sort, a "before" cutoff, the Countabilibar, and the merged feed of every source that is on. */
@Composable
fun PostsPage(key: String, initialSearch: String = "", showHeader: Boolean = true, embedded: Boolean = false) {
    val model = LocalModel.current
    val posts = remember(key) { model.pageModel("posts:$key") { PostsModel(model, followsDefaultFeed = true, initialSearch = initialSearch) } }
    val book by model.accounts.bookFlow.collectAsState()
    LaunchedEffect(book, key) { posts.start() }
    // The search box waits 311 ms after typing stops.
    LaunchedEffect(posts.search) { delay(311); posts.commitSearch() }
    PostsList(posts, showHeader = showHeader, headerTitle = null, pinBar = !embedded)
}

@Composable
fun PostsList(
    posts: PostsModel, showHeader: Boolean = true, headerTitle: String? = null, extraHeader: @Composable () -> Unit = {}, listPadding: Boolean = true,
    /** Replaces the list's own Countabilibar (Home shows one bar for everything on it). */
    bar: (@Composable () -> Unit)? = null,
    onRefresh: () -> Unit = { posts.reload() },
    /** Pins the Countabilibar under the app bar instead of scrolling it with the list (the tabs' pages do; a profile keeps it inline). */
    pinBar: Boolean = false,
    /** Shown above the list's own header: Home's pinned posts and events strip. */
    leading: @Composable () -> Unit = {},
) {
    val model = LocalModel.current
    val theme = LocalAppTheme.current
    val state = posts.state
    val listState = rememberLazyListState()
    val nav = LocalNav.current
    val arrivals = rememberArrivals(state.posts.map { it.id })
    if (pinBar) TopBarAccessory { if (bar != null) bar() else CountabilibarView(state.chips, posts::toggle, posts::toggle) }
    LaunchedEffect(listState, state.posts.size) {
        snapshotFlow { if (arrivals.growing) 0 else listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }.distinctUntilChanged().collect { last ->
            if (last >= listState.layoutInfo.totalItemsCount - 4) posts.revealMore()
        }
    }
    PullToRefreshBox(isRefreshing = state.loading && state.posts.isEmpty().not(), onRefresh = onRefresh, modifier = Modifier.fillMaxSize()) {
        LazyColumn(Modifier.fillMaxSize(), state = listState) {
            item("leading") { leading() }
            if (showHeader) {
                item("search") { PageSearchField(posts.search, posts::updateSearch, "Search posts", onSubmit = posts::commitSearch) }
                item("controls") {
                    Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        for (mode in FeedMode.entries) FilterChip(selected = posts.effectiveMode == mode, onClick = { posts.chooseMode(mode) }, label = { Text(mode.title) })
                        Box(Modifier.weight(1f))
                        PostsExportButton()
                    }
                }
                item("cutoff") { CutoffRow("Posts Before", posts.before, posts::updateBefore) }
            }
            item("extra") { extraHeader() }
            if (!pinBar) item("bar") { if (bar != null) bar() else CountabilibarView(state.chips, posts::toggle, posts::toggle) }
            for ((source, message) in state.failures) item("failure:${source.id}") { ErrorLine("${if (source.kind == SourceKind.BLUESKY) "Bluesky" else source.host}: $message", onRetry = posts::reload) }
            items(state.posts, key = { it.id }) { post ->
                Box(Modifier.animateItem(null, arrivals.slide(), ArrivalState.fadeOut).arriving(arrivals, post.id)) { PostCard(post) }
            }
            item("footer") {
                when {
                    state.loading || state.hasMoreToReveal -> Loading()
                    state.posts.isEmpty() -> EmptyState(if (posts.search.isNotBlank()) "No posts found" else "No posts yet", if (posts.effectiveMode == FeedMode.FOLLOWING) "Sign in and follow people to see their posts here." else null)
                    else -> Box(Modifier.padding(24.dp))
                }
            }
        }
    }
}

/** Subscribe/download: the server's RSS and Atom feeds of its posts. */
@Composable
fun PostsExportButton(target: FeedExportTarget? = null) {
    val model = LocalModel.current
    var open by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val to = target ?: FeedExportTarget(model.endpoint.host, null)
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Filled.RssFeed, "Subscribe") }
        DropdownMenu(open, { open = false }) {
            for (feed in ExportLinks.PostFeed.entries) {
                val link = ExportLinks.posts(feed, to.host, to.userId) ?: continue
                DropdownMenuItem(text = { Text("${feed.label} feed") }, onClick = { open = false; copyAndToast(context, link) })
            }
        }
    }
}

fun copyAndToast(context: android.content.Context, link: String) {
    val clipboard = context.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
    clipboard.setPrimaryClip(android.content.ClipData.newPlainText("link", link))
    android.widget.Toast.makeText(context, "Link copied", android.widget.Toast.LENGTH_SHORT).show()
}
