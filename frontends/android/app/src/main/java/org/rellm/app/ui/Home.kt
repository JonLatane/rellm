package org.rellm.app.ui

import androidx.compose.animation.EnterTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.heightIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import org.rellm.core.HomeConfig
import org.rellm.core.NavigationTab
import org.rellm.core.PredefinedPage
import org.rellm.core.feed.Arrivals
import org.rellm.core.feed.EventLayout
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.OpenInFull
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.rellm.core.FeedMode
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.mergeSourceCounts

/**
 * The Home tab as the server configured it: posts the admin pinned (collapsible), then -- by default -- an Events strip (a row or a short
 * calendar) over the Posts feed, one search box and one Countabilibar over everything on it. A server can instead make Home its Events,
 * its Posts, or one post.
 */
@Composable
fun HomePage() {
    val model = LocalModel.current
    val branding by model.branding.collectAsState()
    val home = branding.tabs.home ?: HomeConfig()
    val book by model.accounts.bookFlow.collectAsState()
    val pinned = remember { PinnedPostsModel(model) }
    // The pinned posts are the app's own server's: switching accounts elsewhere doesn't ask for them again.
    LaunchedEffect(home.pinnedPostIds, book.context(FeedSource(SourceKind.RELLM, model.endpoint.host))) { pinned.load(home.pinnedPostIds) }
    // The strip starts as the server says (a change of it makes a new strip; the reader's later choices live in the model).
    val strip = remember(home.stripAsRow, home.stripCalendarSpan, home.showsEventsStrip) {
        model.pageModel("events:home-strip:${home.stripAsRow}:${home.stripCalendarSpan}") {
            EventsModel(model, embedded = true, remembersLayout = false, span = home.stripCalendarSpan, layout = if (home.stripAsRow) EventLayout.ROW else EventLayout.CALENDAR)
        }
    }
    LaunchedEffect(branding.hidesStartedOrLongEventsByDefault) { strip.applyFilterDefault(branding.hidesStartedOrLongEventsByDefault) }
    val search = remember { mutableStateOf("") }

    when (val target = home.target) {
        HomeConfig.Target.Events -> {
            val events = remember { model.pageModel("events:home") { EventsModel(model) } }
            LaunchedEffect(branding.hidesStartedOrLongEventsByDefault) { events.applyFilterDefault(branding.hidesStartedOrLongEventsByDefault) }
            Column(Modifier.fillMaxSize()) {
                if (home.pinnedPostIds.isNotEmpty()) PinnedPostsSection(pinned, Modifier.heightIn(max = 280.dp))
                Box(Modifier.weight(1f)) { EventsView(events) }
            }
        }
        HomeConfig.Target.Posts -> {
            val posts = remember { model.pageModel("posts:home") { PostsModel(model, followsDefaultFeed = true) } }
            LaunchedEffect(book, "home") { posts.start() }
            LaunchedEffect(posts.search) { delay(311); posts.commitSearch() }
            PostsList(posts, showHeader = true, pinBar = true, leading = { PinnedPostsSection(pinned) }, onRefresh = { posts.reload(); scopeLoad(pinned, home) })
        }
        is HomeConfig.Target.Post -> Column(Modifier.fillMaxSize()) {
            // No Countabilibar on this Home to carry the strip's failures: the strip shows them itself.
            if (home.showsEventsStrip) HomeStrip(strip, search, Modifier.heightIn(max = 420.dp), showsErrors = true)
            Box(Modifier.weight(1f).fillMaxWidth()) { PostDetailPage(model.endpoint.host, target.id) }
        }
        HomeConfig.Target.Feed -> {
            val posts = remember { model.pageModel("posts:home") { PostsModel(model, followsDefaultFeed = true) } }
            LaunchedEffect(book) { posts.start() }
            LaunchedEffect(branding.defaultFeedMode) { posts.applyServerDefault() }
            // The one search box drives every list Home shows; each waits for the typing to settle.
            LaunchedEffect(search.value) {
                posts.updateSearch(search.value); strip.updateSearch(search.value)
                delay(311); posts.commitSearch(); if (home.showsEventsStrip) strip.commitSearch()
            }
            LaunchedEffect(Unit) { posts.clearBefore() }
            PostsList(
                posts, showHeader = false, pinBar = true,
                leading = {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        PageSearchField(search.value, { search.value = it }, "Search posts and events", onSubmit = { posts.commitSearch(); strip.commitSearch() })
                        PinnedPostsSection(pinned)
                        if (home.showsEventsStrip) HomeStrip(strip, search, Modifier)
                        HomePostsHeader(posts)
                    }
                },
                bar = { HomeCountabilibar(posts, strip, home.showsEventsStrip) },
                onRefresh = { posts.reload(); if (home.showsEventsStrip) strip.reload(); scopeLoad(pinned, home) },
            )
        }
    }
}

private fun scopeLoad(pinned: PinnedPostsModel, home: HomeConfig) { pinned.reloadSoon(home.pinnedPostIds) }

/** The events strip with its header: filter, layout picker, subscribe, "maximize" -- and its failures, when [showsErrors] (no Countabilibar shows them). */
@Composable
private fun HomeStrip(strip: EventsModel, search: androidx.compose.runtime.MutableState<String>, modifier: Modifier, showsErrors: Boolean = false) {
    val model = LocalModel.current
    val book by model.accounts.bookFlow.collectAsState()
    LaunchedEffect(book, model.contentRevision) { strip.ensure() }
    Column(modifier.fillMaxWidth()) {
        HomeSectionHeader("Events", maximizes = PredefinedPage.EVENTS) {
            EventFilterButtons(strip)
            EventLayoutButtons(strip)
            ExportButton(org.rellm.core.feed.FeedExportTarget.of(false, null, null, model.endpoint.host))
        }
        if (strip.loading) LinearProgressIndicator(Modifier.fillMaxWidth().height(2.dp))
        // However many servers fail, the lines take at most a little of the room (and scroll), so the post below keeps its space.
        if (showsErrors && strip.failedHosts.isNotEmpty()) Column(Modifier.heightIn(max = 96.dp).verticalScroll(rememberScrollState())) {
            for (host in strip.failedHosts) ErrorLine(strip.failureLine(host), onRetry = strip::reload)
        }
        EventsBody(strip, Modifier.fillMaxWidth().height(if (strip.layout == EventLayout.CALENDAR) 360.dp else 230.dp))
    }
}

/** Posts' header on Home: the sort as a dropdown standing in for the heading, subscribe, then "maximize". */
@Composable
private fun HomePostsHeader(posts: PostsModel) {
    var open by remember { mutableStateOf(false) }
    HomeSectionHeader("", maximizes = PredefinedPage.POSTS, titleContent = {
        Box {
            TextButton(onClick = { open = true }) {
                Text(posts.effectiveMode.postsTitle, style = MaterialTheme.typography.titleMedium)
                Icon(Icons.Filled.ArrowDropDown, null)
            }
            DropdownMenu(open, { open = false }) {
                for (mode in FeedMode.entries) DropdownMenuItem(text = { Text(mode.title) }, onClick = { open = false; posts.chooseMode(mode) })
            }
        }
    }) { PostsExportButton() }
}

/** One Countabilibar for everything Home shows (the strip's events and the posts), their chips merged. */
@Composable
private fun HomeCountabilibar(posts: PostsModel, strip: EventsModel, usesStrip: Boolean) {
    val chips = mergeSourceCounts(listOfNotNull(posts.state.chips, if (usesStrip) strip.chips else null))
    Column {
        CountabilibarView(
            chips,
            onToggleSource = { source ->
                // Hidden anywhere reads as hidden, so one tap shows it everywhere (or hides it everywhere).
                val hide = !(chips.firstOrNull { it.source == source }?.isHidden ?: false)
                posts.setHidden(hide, source)
                if (usesStrip) strip.setHidden(hide, source)
            },
            onToggleAuthor = { author ->
                val current = chips.firstOrNull { it.source == author.source }?.authors?.firstOrNull { it.author.id == author.id }?.isHidden ?: false
                posts.setHidden(!current, author)
                if (usesStrip) strip.setHidden(!current, author)
            },
        )
        // The strip's failures, whatever its layout (the calendar has no place of its own for them), with the reason and a retry.
        if (usesStrip) for (host in strip.failedHosts) ErrorLine(strip.failureLine(host), onRetry = strip::reload)
    }
}

/** A heading that can maximize into the tab showing the same thing in full. */
@Composable
private fun HomeSectionHeader(
    title: String, maximizes: PredefinedPage?, modifier: Modifier = Modifier, titleContent: (@Composable () -> Unit)? = null, trailing: @Composable () -> Unit = {},
) {
    val nav = LocalNav.current
    val tabs = tabsOf(LocalModel.current.branding.collectAsState().value)
    val index = maximizes?.let { page -> tabs.indexOfFirst { (it.target as? NavigationTab.Target.Page)?.page == page } } ?: -1
    Row(modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        if (titleContent != null) {
            titleContent()
            Box(Modifier.weight(1f))
        } else {
            WholeTitle(title, Modifier.weight(1f))
        }
        trailing()
        if (index >= 0) IconButton(onClick = { nav.select(index) }) { Icon(Icons.Filled.OpenInFull, "Show all ${title.ifEmpty { "posts" }.lowercase()}") }
    }
}

/** The posts an admin pinned to Home (`pinned_post_ids`), loaded one by one, in the admin's order; one that can't be had is left out. */
class PinnedPostsModel(private val app: org.rellm.app.AppModel) {
    var posts by mutableStateOf<List<FeedPost>>(emptyList())
        private set
    var loading by mutableStateOf(false)
        private set
    private var generation = 0
    private var loadedFor: List<String>? = null
    private val scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Main.immediate)

    fun reloadSoon(ids: List<String>) { scope.launch { load(ids) } }

    suspend fun load(ids: List<String>) {
        generation++
        val g = generation
        if (ids.isEmpty()) { posts = emptyList(); loading = false; return }
        loading = true
        val data = app.dataSource(app.endpoint.host)
        val found = kotlinx.coroutines.coroutineScope {
            ids.map { id -> async { id to runCatching { data.post(id) }.getOrNull() } }.awaitAll().toMap()
        }
        if (g != generation) return
        posts = ids.mapNotNull { found[it] }
        loading = false
        loadedFor = ids
    }
}

@Composable
private fun PinnedPostsSection(pinned: PinnedPostsModel, modifier: Modifier = Modifier) {
    val model = LocalModel.current
    val arrivals = rememberArrivals(pinned.posts.map { it.id })
    // (Not a lazy list, so the posts just unpinned are kept here until they have faded out.)
    var settled by remember { mutableStateOf(pinned.posts) }
    LaunchedEffect(pinned.posts) {
        delay(Arrivals.DURATION_MILLIS + 100L)
        settled = pinned.posts
    }
    val rows = Arrivals.withLeaving(pinned.posts, settled) { it.id }
    if (rows.isEmpty() && !pinned.loading) return
    var collapsed by remember { mutableStateOf(model.prefs.homePinnedCollapsed) }
    Column(modifier) {
        Row(
            Modifier.fillMaxWidth().clickable { collapsed = !collapsed; model.prefs.chooseHomePinnedCollapsed(collapsed) }.padding(start = 16.dp, end = 12.dp, top = 8.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("Pinned", style = MaterialTheme.typography.titleMedium)
            Box(Modifier.weight(1f))
            if (pinned.posts.isNotEmpty()) Text("${pinned.posts.size}", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = LocalAppTheme.current.muted)
            Icon(if (collapsed) Icons.Filled.ExpandMore else Icons.Filled.ExpandLess, if (collapsed) "Show pinned posts" else "Hide pinned posts")
        }
        androidx.compose.animation.AnimatedVisibility(!collapsed) {
            Column {
                if (pinned.loading && pinned.posts.isEmpty()) Loading()
                CompositionLocalProvider(LocalMediaScope provides "pinned") {
                    for (post in rows) key(post.id) {
                        androidx.compose.animation.AnimatedVisibility(
                            pinned.posts.any { it.id == post.id },
                            enter = EnterTransition.None,
                            exit = shrinkVertically(tween(Arrivals.DURATION_MILLIS)) + fadeOut(ArrivalState.fadeOut),
                        ) { Box(Modifier.arriving(arrivals, post.id)) { PostCard(post) } }
                    }
                }
            }
        }
    }
}

@Composable
fun TabContent(tab: AppTab) {
    val target = tab.target
    val key = tab.id
    when (target) {
        is NavigationTab.Target.Page -> when (target.page) {
            PredefinedPage.HOME -> HomePage()
            PredefinedPage.EVENTS -> EventsPage(key)
            PredefinedPage.POSTS -> PostsPage(key)
            PredefinedPage.PEOPLE -> PeoplePage(key)
            PredefinedPage.ABOUT -> AboutPage()
            PredefinedPage.MARKET -> MarketPage()
            PredefinedPage.MEDIA -> MediaPage(key, null)
            PredefinedPage.VIDEO -> MediaPage(key, org.rellm.core.feed.MediaKind.VIDEO)
            PredefinedPage.AUDIO -> MediaPage(key, org.rellm.core.feed.MediaKind.AUDIO)
            PredefinedPage.IMAGES -> MediaPage(key, org.rellm.core.feed.MediaKind.IMAGE)
        }
        is NavigationTab.Target.Post -> PostTabPage(target.id)
        null -> HomePage()
        NavigationTab.Target.Profile -> ProfilePage(org.rellm.core.content.ProfileRef.Rellm(tab.tab?.path.orEmpty(), model().endpoint.host))
    }
}

@Composable private fun model() = LocalModel.current

@Composable
fun RouteContent(route: Route) {
    when (route) {
        is Route.Post -> PostDetailPage(route.host, route.id)
        is Route.Federated -> FederatedPostPage(route.source, route.id)
        is Route.Event -> EventDetailPage(route.host, route.id)
        is Route.Profile -> ProfilePage(route.ref)
        is Route.Media -> MediaItemPage(route)
        is Route.UserList -> UserListPage(route)
        is Route.Search -> PostsPage("search:${route.text}", initialSearch = route.text)
        Route.MyMedia -> MyMediaPage()
        Route.Sessions -> SessionsPage()
        is Route.EditProfile -> EditProfilePage(route.accountId)
        is Route.ServerSettings -> ServerSettingsPage(route.host, route.accountId)
        is Route.ServerInfo -> ServerInfoPage(route.host)
        Route.Settings -> SettingsPage()
    }
}
