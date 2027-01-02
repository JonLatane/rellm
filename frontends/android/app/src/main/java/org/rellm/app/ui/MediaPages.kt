package org.rellm.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.lazy.staggeredgrid.LazyVerticalStaggeredGrid
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridCells
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridItemSpan
import androidx.compose.foundation.lazy.staggeredgrid.items
import androidx.compose.foundation.lazy.staggeredgrid.rememberLazyStaggeredGridState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Article
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.automirrored.filled.PlaylistPlay
import androidx.compose.material.icons.filled.Audiotrack
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.VolumeUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.core.content.MediaLink
import org.rellm.core.feed.ByteFormat
import org.rellm.core.feed.FeedFailure
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.feed.Mark
import org.rellm.core.feed.marked
import org.rellm.core.feed.MediaAdapter
import org.rellm.core.feed.Countabilibar
import org.rellm.core.feed.FeedAuthor
import org.rellm.core.feed.FeedLoader
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.MediaFeedState
import org.rellm.core.feed.MediaKind
import org.rellm.core.feed.PlaybackQueue
import org.rellm.core.feed.RellmDataSource
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.countable
import org.rellm.core.feed.isHidden
import org.rellm.core.feed.mediaPage
import org.rellm.core.feed.mediaSources
import org.rellm.core.feed.MediaItem as RellmMedia
import org.rellm.core.feed.VideoProcessing

/**
 * A list of media from every enabled Rellm server (or, for My Media, one account's own on its server) and, for a page of one kind, from the posts
 * of the reader's Mastodon instances and Bluesky ([org.rellm.core.feed.FederatedMedia]): a kind of media (video, audio, images, or all), a
 * search, and pages loaded as the reader scrolls. The paging and merging rules are [MediaFeedState]'s (core, tested); this loads the pages.
 * [host] null means "every server that is on".
 */
class MediaModel(private val app: AppModel, private val host: String?, val kind: MediaKind?, private val accountId: String?) {
    var items by mutableStateOf<List<RellmMedia>>(emptyList())
        private set
    var loading by mutableStateOf(true)
        private set
    var loaded by mutableStateOf(false)
        private set
    var failedHosts by mutableStateOf<List<String>>(emptyList())
        private set
    var search by mutableStateOf("")
        private set
    var more by mutableStateOf(false)
        private set
    /** The Countabilibar's chips: what each server and person has here (none on My Media). */
    var chips by mutableStateOf<List<Countabilibar.SourceCount>>(emptyList())
        private set
    /** Which listing [items] belong to: it changes with every reload (a new search, a refresh, another kind) and when a server starts over. */
    var listing by androidx.compose.runtime.mutableIntStateOf(0)
        private set
    /** Narrows My Media to one kind (the media pages themselves have a fixed one). */
    var kindFilter by mutableStateOf<MediaKind?>(null)
        private set

    /** What went wrong when nothing at all could be read (a partial failure is [failedHosts]). */
    val error: String? get() = if (loaded && items.isEmpty() && failedHosts.isNotEmpty()) "Couldn't load from ${failedHosts.joinToString(", ")}" else null

    private val state = MediaFeedState()
    private var generation = 0
    /** How each server was read when its pages were started (`AccountBook.context`), and a count bumped when one starts over. */
    private var contexts: Map<FeedSource, List<String>> = emptyMap()
    private val epochs = HashMap<FeedSource, Int>()
    private var inFlight = 0
    private var bar = Countabilibar()
    /** The sources being asked right now, each by which load: one is never asked for the same page twice. */
    private val asking = HashMap<FeedSource, Int>()
    private var loads = 0
    /** How long the list was when its end last asked for more by itself ([endInSight]). */
    private var readOnAt = -1
    private var activeSearch = ""
    private var activeKind: MediaKind? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val effectiveKind: MediaKind? get() = kind ?: kindFilter

    private fun sources(): List<FeedSource> {
        host?.let { return listOf(FeedSource(SourceKind.RELLM, it)) }
        val book = app.accounts.book
        return book.rellmServers(app.endpoint.host).map { FeedSource(SourceKind.RELLM, it) }.filter { !book.isPaused(it) } +
            FeedLoader.mediaSources(book, app.endpoint.host, kind)
    }

    /** What a change of accounts or servers would have to differ in for this list to read anything again. */
    fun readKey(): Map<FeedSource, List<String>> = app.accounts.book.contexts(sources())

    fun updateSearch(text: String) { search = text }
    fun commitSearch() { if (search.trim() != activeSearch) reload() }
    fun chooseKind(value: MediaKind?) { if (kindFilter != value) { kindFilter = value; reload() } }

    fun reload() {
        val mine = ++generation
        listing++
        activeSearch = search.trim()
        activeKind = effectiveKind
        val sources = sources()
        contexts = app.accounts.book.contexts(sources)
        inFlight = 0
        asking.clear()
        readOnAt = -1
        state.reset(sources, ranked = activeSearch.isNotEmpty())
        items = emptyList(); loaded = false; failedHosts = emptyList(); more = false
        scope.launch { loadPages(mine) }
    }

    /** Accounts or servers changed: only the servers now read differently start over; the others' media stays. */
    fun accountsChanged() {
        if (generation == 0) return reload()
        val sources = sources()
        val now = app.accounts.book.contexts(sources)
        val changed = sources.filterTo(HashSet()) { contexts[it] != now[it] }
        val removed = contexts.keys - now.keys
        contexts = now
        if (changed.isEmpty() && removed.isEmpty()) return
        for (source in changed + removed) { epochs[source] = (epochs[source] ?: 0) + 1; asking.remove(source) }
        // An open gallery keeps what it has: pages read as someone else must not join it.
        listing++
        state.resync(sources, changed)
        publish()
        val mine = generation
        if (changed.isNotEmpty()) scope.launch { loadPages(mine, changed) }
    }

    fun loadMore() {
        if (loading || !more) return
        val mine = generation
        scope.launch { loadPages(mine) }
    }

    /**
     * The end of the list is on screen: reads on, once per length of the list. (A network's next posts may hold nothing this page lists; the
     * list, still ending on screen, would otherwise go on asking for as long as it is open. "Load More" goes on from there.)
     */
    fun endInSight() {
        if (loading || !more || items.isEmpty() || readOnAt == items.size) return
        readOnAt = items.size
        loadMore()
    }

    /** For a gallery that wants more: loads pages until one brings more images (a mixed list's next page may hold none), or there are no more, or one fails. */
    fun loadMoreImages() {
        if (!more) return
        val mine = generation
        scope.launch {
            while (loading) delay(120)
            if (mine != generation) return@launch
            val before = items.count { it.kind == MediaKind.IMAGE }
            while (more && mine == generation) {
                loadPages(mine)
                if (items.count { it.kind == MediaKind.IMAGE } > before || failedHosts.isNotEmpty()) break
            }
        }
    }

    private suspend fun loadPages(mine: Int, only: Set<FeedSource>? = null) {
        val pending = state.pending.filter { (only == null || it in only) && bar.shouldFetch(it) && it !in asking }
        // (What is still on its way says so itself when it lands.)
        if (pending.isEmpty()) { if (inFlight == 0) loaded = true; publish(); loading = inFlight > 0; return }
        val load = ++loads
        for (source in pending) asking[source] = load
        inFlight++
        loading = true
        val asked = HashMap(epochs)
        val request = RellmDataSource.MediaRequest(activeKind, null, activeSearch.ifEmpty { null }, 0)
        var interrupted = false
        try {
            coroutineScope {
                pending.map { source ->
                    async {
                        // What to do with the answer, once it is known to be still wanted.
                        val record: () -> Unit = try {
                            if (source.kind == SourceKind.RELLM) {
                                val ds = app.dataSource(source.host, accountId)
                                val user = if (accountId != null) ds.activeAccount()?.userId else null
                                val found = ds.media(request.copy(userId = user, page = state.page(source)));
                                { state.record(found.items.map(::listed), found.hasMore, source) }
                            } else {
                                val found = app.loader.mediaPage(source, request.kind ?: MediaKind.OTHER, state.cursor(source), activeSearch);
                                { state.record(found.items, found.next, source) }
                            }
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Exception) {
                            { state.fail(source) }
                        }
                        if (mine != generation || asked[source] != epochs[source]) return@async
                        if (asking[source] == load) asking.remove(source)
                        record()
                        // (Shown as each source answers: reading through a network's posts takes longer than a library's page.)
                        publish()
                    }
                }.awaitAll()
            }
        } catch (e: CancellationException) {
            interrupted = true
            if (mine == generation) { asking.values.removeAll { it == load }; inFlight--; loading = inFlight > 0 }
            throw e
        }
        if (mine != generation) return
        inFlight--
        loading = inFlight > 0
        if (!interrupted) loaded = true
        publish()
    }

    private fun publish() {
        // A server may send more than was asked (a stale cache, an old server): the list shows what the kind says.
        val listed = state.items.filter { item -> effectiveKind?.let { item.kind == it } ?: true }
        items = listed.filter { !bar.isHidden(it) }
        more = state.pending.any(bar::shouldFetch)
        failedHosts = state.failedSources.map { it.title }
        if (host != null) return
        val counted = listed.mapNotNull { it.countable() }
        val sources = sources()
        bar = bar.registered(counted, sources)
        chips = bar.counts(counted, sources)
    }

    fun toggle(source: FeedSource) = barChanged(bar.toggle(source))
    fun toggle(author: FeedAuthor) = barChanged(bar.toggle(author))

    /** Only what is shown changes, except that a source checked again before it was ever read is read now. */
    private fun barChanged(changed: Countabilibar) {
        bar = changed
        publish()
        val unread = state.pending.filterTo(HashSet()) { bar.shouldFetch(it) && state.page(it) == 0 }
        val mine = generation
        if (unread.isNotEmpty()) scope.launch { loadPages(mine, unread) }
    }

    suspend fun delete(item: RellmMedia) {
        app.dataSource(item.source.host, accountId).deleteMedia(item.mediaId)
        // Everything after it moved up a place on the server, so the pages already loaded no longer line up with the next offset: start over.
        reload()
    }

    /** The editor changed an item: show it as it is now, in its place. */
    fun updated(item: RellmMedia) { state.update(listed(item)); publish() }

    /** My Media's files open (and stay queued) as the account whose they are. */
    private fun listed(item: RellmMedia) = if (accountId == null) item else item.copy(accountId = accountId)
}

/** What an item's menu offers besides queueing it: editing it (its owner or an admin), deleting it (My Media). */
private class Management(val edit: (() -> Unit)?, val delete: (() -> Unit)?)

/** The Video, Audio and Images tabs (a fixed kind), or the Media tab with its sections when [kind] is null. */
@Composable
fun MediaPage(key: String, kind: MediaKind?) {
    if (kind == null) { MediaTabPage(key); return }
    val model = LocalModel.current
    val media = remember(key) { model.pageModel("media:$key") { MediaModel(model, null, kind, null) } }
    MediaListPage(media, manage = false, title = null)
}

private enum class MediaSection(val title: String, val kind: MediaKind?) { VIDEO("Video", MediaKind.VIDEO), AUDIO("Audio", MediaKind.AUDIO), IMAGES("Images", MediaKind.IMAGE), MINE("My Media", null) }

/** The Media tab: Video, Audio and Images side by side, and (when signed in) My Media. */
@Composable
private fun MediaTabPage(key: String) {
    val model = LocalModel.current
    val book by model.accounts.bookFlow.collectAsState()
    val signedIn = book.rellm.any { it.enabled && !it.needsPassword }
    var section by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(MediaSection.VIDEO) }
    if (!signedIn && section == MediaSection.MINE) section = MediaSection.VIDEO
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.padding(horizontal = 12.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (s in MediaSection.entries.filter { signedIn || it != MediaSection.MINE }) FilterChip(section == s, { section = s }, label = { Text(s.title) })
        }
        androidx.compose.runtime.key(section) {
            if (section == MediaSection.MINE) MyMediaPage(title = null)
            else MediaPage("$key:${section.name}", section.kind)
        }
    }
}

/** The signed-in person's own files, on the server they were uploaded to. */
@Composable
fun MyMediaPage(title: String? = "My Media") {
    val model = LocalModel.current
    val book by model.accounts.bookFlow.collectAsState()
    val accounts = book.rellm.filter { it.enabled && !it.needsPassword }
    var chosen by remember { mutableStateOf<String?>(null) }
    val account = accounts.firstOrNull { it.id == chosen } ?: accounts.firstOrNull()
    if (account == null) { EmptyState("Sign in to see your media"); return }
    Column(Modifier.fillMaxSize()) {
        if (accounts.size > 1) Row(Modifier.padding(horizontal = 12.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (a in accounts) FilterChip(a.id == account.id, { chosen = a.id }, label = { Text("${a.shownName} · ${a.host}") })
        }
        val uploader = remember { MediaUploader(model) }
        val scope = rememberCoroutineScope()
        val mediaModel = remember(account.id) { model.pageModel("media:mine:${account.id}") { MediaModel(model, account.host, null, account.id) } }
        fun upload(uris: List<android.net.Uri>) {
            if (uris.isEmpty()) return
            scope.launch { if (uploader.upload(uris, account).isNotEmpty()) mediaModel.reload() }
        }
        val photos = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.PickMultipleVisualMedia(20)) { upload(it) }
        val files = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.OpenMultipleDocuments()) { upload(it) }
        val busy = uploader.state is MediaUploader.State.Uploading
        // Null: the account's own uploads; else what it has starred or saved.
        var mark by remember { mutableStateOf<Mark?>(null) }
        Row(Modifier.padding(horizontal = 12.dp, vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for ((label, value) in listOf("My Media" to null, "Starred" to Mark.STAR, "Saved" to Mark.SAVE)) FilterChip(mark == value, { mark = value }, label = { Text(label) })
        }
        if (mark == null) Row(Modifier.padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton({ photos.launch(androidx.activity.result.PickVisualMediaRequest(androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.ImageAndVideo)) }, enabled = !busy) { Text("Upload Photos & Videos") }
            OutlinedButton({ files.launch(arrayOf("*/*")) }, enabled = !busy) { Text("Upload Files") }
        }
        if (mark == null) UploadStatus(uploader, Modifier.padding(horizontal = 12.dp, vertical = 4.dp))
        Row(Modifier.padding(horizontal = 12.dp, vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(mediaModel.kindFilter == null, { mediaModel.chooseKind(null) }, label = { Text("All") })
            for ((label, kind) in listOf("Video" to MediaKind.VIDEO, "Audio" to MediaKind.AUDIO, "Images" to MediaKind.IMAGE)) FilterChip(mediaModel.kindFilter == kind, { mediaModel.chooseKind(kind) }, label = { Text(label) })
        }
        mark?.let { MarkedMediaList(account, it, mediaModel.kindFilter) } ?: MediaListPage(mediaModel, manage = true, title = title)
    }
}

/** The media an account has starred or saved, latest first. */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun MarkedMediaList(account: RellmAccount, mark: Mark, kind: MediaKind?) {
    val starred = LocalModel.current.starredModel
    val list = starred.accountLists(mark).firstOrNull { it.accountId == account.id }
    val media = list?.items.orEmpty().filter { it.isMedia } + list?.olderMedia.orEmpty()
    val arrivals = key(mark, account.id) { rememberArrivals(media.map { it.id }) }
    val items = media.filter { item ->
        // (What an item only named here is, is known once it has been read.)
        (kind == null || (starred.detail(item) as? StarredModel.Detail.Media)?.media?.kind?.let { it == kind } ?: true)
    }
    PullToRefreshBox(starred.refreshing, starred::refresh, Modifier.fillMaxSize()) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            items(items, key = { it.id }) {
                Box(Modifier.animateItem(null, arrivals.slide(), ArrivalState.fadeOut).arriving(arrivals, it.id)) { MarkedItemRow(mark, it) }
            }
            item("end") {
                when {
                    list?.failed == true -> ErrorLine("Couldn't load these.", onRetry = { starred.retry(list.id) })
                    list != null && (list.loading || !list.loaded) -> Loading()
                    items.isEmpty() -> EmptyState(if (mark == Mark.STAR) "Nothing starred yet" else "Nothing saved yet", "${if (mark == Mark.STAR) "Star" else "Save"} a video, track or image anywhere to find it here.")
                }
            }
        }
    }
}

/** A starred or saved media item, which opens where it stands: a track in the player, a video or picture over the whole screen. */
@Composable
fun MarkedMediaCard(item: RellmMedia) {
    val model = LocalModel.current
    var viewing by remember(item.id) { mutableStateOf(false) }
    var editing by remember(item.id) { mutableStateOf<MediaEditTarget?>(null) }
    SourceCard(item.source) {
        Box(Modifier.padding(12.dp)) {
            MediaRow(item, showsServer = true, Management(mediaEditTarget(item)?.let { target -> { editing = target } }, null)) { from ->
                when (item.kind) {
                    MediaKind.AUDIO -> if (model.playback.isCurrent(item.id)) model.playback.toggle() else model.playback.play(listOf(item), 0)
                    MediaKind.VIDEO -> model.video.open(item, from = from)
                    MediaKind.IMAGE -> viewing = true
                    MediaKind.OTHER -> Unit
                }
            }
        }
    }
    if (viewing) MediaGallery(listOf(item), 0, 0, false, {}, {}) { viewing = false }
    editing?.let { target -> MediaEditorDialog(target, onChanged = {}, onClose = { editing = null }) }
}

@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun MediaListPage(media: MediaModel, manage: Boolean, title: String?) {
    val model = LocalModel.current
    val book by model.accounts.bookFlow.collectAsState()
    val scope = rememberCoroutineScope()
    var viewing by remember { mutableStateOf<RellmMedia?>(null) }
    var editing by remember { mutableStateOf<MediaEditTarget?>(null) }
    var deleting by remember { mutableStateOf<RellmMedia?>(null) }
    // Arriving on the page reads the list; a change of accounts or servers while on it reads only what that changes.
    LaunchedEffect(media) { media.reload() }
    val readKey = remember(media, book) { media.readKey() }
    LaunchedEffect(readKey) { media.accountsChanged() }
    LaunchedEffect(media.search) { delay(311); media.commitSearch() }
    val fixedKind = media.kind
    // (Staggered: each video is as tall as its own shape makes it, and a tall one in a row would leave holes beside it.)
    val narrowest = when (fixedKind) { MediaKind.VIDEO -> 220.dp; MediaKind.IMAGE -> 150.dp; else -> null }
    val columns = narrowest?.let { StaggeredGridCells.Adaptive(it) } ?: StaggeredGridCells.Fixed(1)
    val gap = if (fixedKind == MediaKind.IMAGE) 6.dp else 12.dp
    val arrivals = rememberArrivals(media.items.map { it.id })
    val state = rememberLazyStaggeredGridState()
    val showsServers = remember(media.items) { media.items.map { it.source.host }.distinct().size > 1 }
    LaunchedEffect(state, media) {
        androidx.compose.runtime.snapshotFlow { Triple(if (arrivals.growing) 0 else state.layoutInfo.visibleItemsInfo.maxOfOrNull { it.index } ?: 0, media.items.size, media.loading) }
            .collect { (last, count, _) -> if (last >= count - 6) media.endInSight() }
    }
    if (!manage) TopBarAccessory { CountabilibarView(media.chips, media::toggle, media::toggle) }
    val admins by model.adminAccountIds.collectAsState()
    fun management(item: RellmMedia) =
        Management(mediaEditTarget(book, admins, item)?.let { target -> { editing = target } }, if (manage) ({ deleting = item }) else null)
    PullToRefreshBox(media.loading && !media.loaded, media::reload, Modifier.fillMaxSize()) { BoxWithConstraints {
        val room = maxHeight
        // (Side by side, a card opens where it is: the grid gives each to the column that is shortest as it is made, and cards with no height
        // yet would all go to the first.)
        val inPlace = narrowest != null && maxWidth - 24.dp >= narrowest * 2 + gap
        LazyVerticalStaggeredGrid(columns, Modifier.fillMaxSize(), state = state, contentPadding = PaddingValues(12.dp), horizontalArrangement = Arrangement.spacedBy(gap)) {
            // (The gap under each item is its own, so that it grows with it.)
            title?.let { item(span = StaggeredGridItemSpan.FullLine) { Text(it, Modifier.padding(bottom = gap), style = androidx.compose.material3.MaterialTheme.typography.titleMedium) } }
            item(span = StaggeredGridItemSpan.FullLine) {
                PageSearchField(media.search, media::updateSearch, "Search ${when (fixedKind) { MediaKind.IMAGE -> "images"; null -> "media"; else -> fixedKind.label }}", Modifier.padding(bottom = gap))
            }
            if (media.failedHosts.isNotEmpty() && media.items.isNotEmpty()) item(span = StaggeredGridItemSpan.FullLine) {
                Text("Couldn't load from ${media.failedHosts.joinToString(", ")}", fontSize = 12.sp, color = Color(0xFFE08A1E), modifier = Modifier.padding(bottom = gap))
            }
            media.error?.let { error -> item(span = StaggeredGridItemSpan.FullLine) { Box(Modifier.padding(bottom = gap)) { ErrorLine(error, onRetry = media::reload) } } }
            items(media.items, key = { it.id }, contentType = { it.kind }) { item ->
                Box(Modifier.animateItem(null, arrivals.slide(inPlace), ArrivalState.fadeOut).arriving(arrivals, item.id, inPlace = inPlace).padding(bottom = gap)) {
                    when (item.kind) {
                        MediaKind.VIDEO if fixedKind == MediaKind.VIDEO -> VideoCard(item, showsServers, management(item), room)
                        MediaKind.IMAGE if fixedKind == MediaKind.IMAGE -> ImageCell(item, showsServers, management(item)) { viewing = item }
                        else -> MediaRow(item, showsServers, management(item)) { from ->
                            when (item.kind) {
                                MediaKind.IMAGE -> viewing = item
                                MediaKind.VIDEO -> model.video.open(item, from = from)
                                MediaKind.AUDIO -> if (model.playback.isCurrent(item.id)) model.playback.toggle() else {
                                    val audio = media.items.filter { it.kind == MediaKind.AUDIO }
                                    model.playback.play(audio, audio.indexOfFirst { it.id == item.id }.coerceAtLeast(0))
                                }
                                MediaKind.OTHER -> Unit
                            }
                        }
                    }
                }
            }
            if (media.loading) item(span = StaggeredGridItemSpan.FullLine) { Loading(Modifier.fillMaxWidth().padding(16.dp)) }
            else if (media.loaded && media.more) item(span = StaggeredGridItemSpan.FullLine) {
                // The list reads on by itself as it is scrolled, but a network's next posts may have had nothing for it to scroll to.
                Column(Modifier.fillMaxWidth().padding(12.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (media.items.isEmpty()) Text("Nothing in the latest posts.", fontSize = 14.sp, color = LocalAppTheme.current.muted)
                    OutlinedButton({ media.loadMore() }) { Text(if (media.items.isEmpty()) "Keep Looking" else "Load More") }
                }
            } else if (media.loaded && media.items.isEmpty() && media.error == null) item(span = StaggeredGridItemSpan.FullLine) {
                EmptyState(if (media.search.isBlank()) "Nothing here yet" else "No matches", if (media.search.isBlank()) "Pull down to refresh." else "Try another search.")
            } else if (media.loaded && !media.more && media.items.isNotEmpty()) item(span = StaggeredGridItemSpan.FullLine) {
                Text("That's everything", fontSize = 12.sp, color = LocalAppTheme.current.muted, modifier = Modifier.fillMaxWidth().padding(12.dp), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            }
        }
    } }
    viewing?.let { current ->
        // (Reads the model's items as they stand, so what loads while swiping in the gallery joins it.)
        val images = media.items.filter { it.kind == MediaKind.IMAGE }
        val start = images.indexOfFirst { it.id == current.id }.coerceAtLeast(0)
        MediaGallery(images, media.listing, start, media.more, media::loadMoreImages, media::updated) { viewing = null }
    }
    editing?.let { target -> MediaEditorDialog(target, onChanged = media::updated, onClose = { editing = null }) }
    deleting?.let { item ->
        AlertDialog(
            onDismissRequest = { deleting = null }, title = { Text("Delete ${item.title}?") }, text = { Text("This can't be undone.") },
            confirmButton = { TextButton({ scope.launch { try { media.delete(item) } catch (e: CancellationException) { throw e } catch (_: Exception) { }; deleting = null } }) { Text("Delete") } },
            dismissButton = { TextButton({ deleting = null }) { Text("Cancel") } },
        )
    }
}

@Composable
private fun ManageMenu(item: RellmMedia, management: Management, modifier: Modifier = Modifier, tint: Color = androidx.compose.material3.LocalContentColor.current) {
    val nav = LocalNav.current
    val context = LocalContext.current
    // (Not in My Media, where everything is the reader's own.)
    val profile = item.author?.profile?.takeIf { item.accountId == null }
    // What "Copy Link" copies: the item's own address on its server (none for a file from another network's post).
    val link = MediaLink.url(item)
    if (!PlaybackQueue.accepts(item) && item.postRoute == null && profile == null && link == null && management.edit == null && management.delete == null && item.marked == null) return
    var open by remember { mutableStateOf(false) }
    Box(modifier) {
        IconButton({ open = true }, Modifier.size(36.dp)) { Icon(Icons.Filled.MoreVert, "More", tint = tint) }
        DropdownMenu(open, { open = false }) {
            QueueMenuItems(item) { open = false }
            MarkMenuItems(item) { open = false }
            item.postRoute?.let { route -> DropdownMenuItem(text = { Text("View Post") }, leadingIcon = { Icon(Icons.AutoMirrored.Filled.Article, null) }, colors = menuItemColors(), onClick = { open = false; nav.push(route) }) }
            profile?.let { ref -> DropdownMenuItem(text = { Text("View Profile") }, leadingIcon = { Icon(Icons.Filled.Person, null) }, colors = menuItemColors(), onClick = { open = false; nav.push(Route.Profile(ref)) }) }
            management.edit?.let { edit -> DropdownMenuItem(text = { Text("Edit Details") }, leadingIcon = { Icon(Icons.Filled.Edit, null) }, colors = menuItemColors(), onClick = { open = false; edit() }) }
            link?.let { url -> DropdownMenuItem(text = { Text("Copy Link") }, leadingIcon = { Icon(Icons.Filled.Link, null) }, colors = menuItemColors(), onClick = { open = false; copyAndToast(context, url) }) }
            management.delete?.let { delete -> DropdownMenuItem(text = { Text("Delete") }, leadingIcon = { Icon(Icons.Filled.Delete, null) }, colors = menuItemColors(androidx.compose.material3.MaterialTheme.colorScheme.error), onClick = { open = false; delete() }) }
        }
    }
}

/** A menu item whose glyph and words are one color: the text's, or a destructive item's red. */
@Composable
fun menuItemColors(color: Color = androidx.compose.material3.MaterialTheme.colorScheme.onSurface) =
    androidx.compose.material3.MenuDefaults.itemColors(textColor = color, leadingIconColor = color)

/** "Play Next" and "Add to Queue" in a track's or video's menu (nothing for anything else, or for what is playing). */
@Composable
private fun QueueMenuItems(item: RellmMedia, onDone: () -> Unit) {
    val playback = LocalModel.current.playback
    val context = LocalContext.current
    if (!PlaybackQueue.accepts(item) || playback.isCurrent(item.id)) return
    fun enqueue(placement: PlaybackQueue.Placement, said: String) {
        onDone()
        // (An empty queue starts with it, which speaks for itself.)
        if (playback.current != null) android.widget.Toast.makeText(context, said, android.widget.Toast.LENGTH_SHORT).show()
        playback.enqueue(item, placement)
    }
    DropdownMenuItem(text = { Text("Play Next") }, leadingIcon = { Icon(Icons.AutoMirrored.Filled.PlaylistPlay, null) }, colors = menuItemColors(), onClick = { enqueue(PlaybackQueue.Placement.NEXT, "Plays next") })
    DropdownMenuItem(text = { Text("Add to Queue") }, leadingIcon = { Icon(Icons.AutoMirrored.Filled.PlaylistAdd, null) }, colors = menuItemColors(), onClick = { enqueue(PlaybackQueue.Placement.LAST, "Added to the queue") })
}

/** A tile of a post's track or video: a tap plays it, a long press opens its queue menu. */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun QueueMenuBox(item: RellmMedia, modifier: Modifier = Modifier, onClick: () -> Unit, content: @Composable androidx.compose.foundation.layout.BoxScope.() -> Unit) {
    var open by remember { mutableStateOf(false) }
    val queueable = PlaybackQueue.accepts(item) && !LocalModel.current.playback.isCurrent(item.id)
    Box(
        modifier.combinedClickable(enabled = item.fileUrl != null, onLongClickLabel = if (queueable) "Queue options" else null, onLongClick = if (queueable) ({ open = true }) else null, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        content()
        DropdownMenu(open, { open = false }) { QueueMenuItems(item) { open = false } }
    }
}

/** The gallery's "Edit Details" button, for the photo or video on show, when the reader can. */
@Composable
fun GalleryEditButton(item: RellmMedia, onChanged: (RellmMedia) -> Unit = {}) {
    val video = LocalModel.current.video
    val target = mediaEditTarget(item) ?: return
    var editing by remember(item.id) { mutableStateOf<MediaEditTarget?>(null) }
    IconButton({ video.player?.pause(); editing = target }, Modifier.size(44.dp).background(Color.Black.copy(alpha = 0.5f), CircleShape)) { Icon(Icons.Filled.Edit, "Edit details", tint = Color.White) }
    editing?.let { MediaEditorDialog(it, onChanged) { editing = null } }
}

@Composable
private fun Thumbnail(item: RellmMedia, modifier: Modifier = Modifier) {
    val model = LocalModel.current
    Box(modifier.background(LocalAppTheme.current.surfaceVariant), Alignment.Center) {
        if (item.thumbnailUrl != null) AsyncImage(model.authorize(item, item.thumbnailUrl!!), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        else Text(when (item.kind) { MediaKind.VIDEO -> "🎬"; MediaKind.AUDIO -> "🎵"; MediaKind.IMAGE -> "🖼️"; else -> "📄" }, fontSize = 30.sp)
    }
}

/** The page of the Mastodon or Bluesky post the item came in. */
val RellmMedia.postRoute: Route? get() = postId?.let { Route.Federated(source, it) }

private fun day(at: java.time.Instant): String =
    java.time.format.DateTimeFormatter.ofLocalizedDate(java.time.format.FormatStyle.MEDIUM).withZone(java.time.ZoneId.systemDefault()).format(at)

/** The small lines under a video: whose it is (a way to their page), from when, and from where when several places are merged. */
@Composable
private fun MediaByline(item: RellmMedia, showsServer: Boolean) {
    val nav = LocalNav.current
    val muted = LocalAppTheme.current.muted
    val profile = item.author?.profile
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        val person = if (profile == null) Modifier else Modifier.clip(RoundedCornerShape(6.dp)).clickable(onClickLabel = "Open their profile") { nav.push(Route.Profile(profile)) }
        Row(Modifier.weight(1f, fill = false).then(person), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            item.author?.let { Avatar(it, 18.dp) }
            item.byline?.let { Text(it, fontSize = 12.sp, color = muted, maxLines = 1, overflow = TextOverflow.Ellipsis) }
        }
        item.createdAt?.let { Text(day(it), fontSize = 12.sp, color = muted, maxLines = 1) }
    }
    if (showsServer) Text(item.source.title, fontSize = 12.sp, color = muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
}

/** Names a [VideoCard]'s player ([InlineVideo]). */
private fun videoCardKey(scope: String, item: RellmMedia) = "$scope/media/${item.id}"

/** A video on the Video page: it plays right there, as in a post, and grows to full screen from there. [room]: the height the page shows at once. */
@Composable
private fun VideoCard(item: RellmMedia, showsServer: Boolean, management: Management, room: Dp) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        InlineVideo(item, videoCardKey(LocalMediaScope.current, item), room = room)
        Row(verticalAlignment = Alignment.Top) {
            Column(Modifier.weight(1f)) {
                Text(item.title, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                MediaByline(item, showsServer)
                MarkButtons(item)
            }
            ManageMenu(item, management)
        }
    }
}

/** A photo-gallery tile: square, captioned with its title, author and (when several servers are merged) server, as the web tile is. */
@Composable
private fun ImageCell(item: RellmMedia, showsServer: Boolean, management: Management, open: () -> Unit) {
    val licensed = item.visibility == rellm.VisibilityModeration.Visibility.LICENSED
    val description = buildString {
        append(item.title); item.authorName?.let { append(", by $it") }; if (showsServer) append(", on ${item.source.host}"); if (licensed) append(", licensed")
    }
    Box(Modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(10.dp)).clickable(onClick = open).semantics { contentDescription = description }) {
        Thumbnail(item, Modifier.fillMaxSize())
        Column(
            Modifier.align(Alignment.BottomStart).fillMaxWidth().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.6f)))).padding(start = 8.dp, end = 8.dp, top = 18.dp, bottom = 6.dp),
        ) {
            Text(item.title, color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            val line = listOfNotNull(item.authorName, item.source.host.takeIf { showsServer }).joinToString("  ")
            if (line.isNotEmpty()) Text(line, color = Color.White.copy(alpha = 0.88f), fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            MarkButtons(item, onDark = true)
        }
        if (licensed) Text("Licensed", fontSize = 10.sp, fontWeight = FontWeight.SemiBold, color = Color.Black, modifier = Modifier.align(Alignment.TopStart).padding(6.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.8f)).padding(horizontal = 6.dp, vertical = 2.dp))
        ManageMenu(item, management, Modifier.align(Alignment.TopEnd), tint = Color.White)
    }
}

/** What a [MediaItemPage] has read, for as long as the page is in a tab's stack (it leaves the composition while another is pushed over it). */
internal class MediaItemState {
    var item by mutableStateOf<RellmMedia?>(null)
    var failure by mutableStateOf<String?>(null)
    /** Whether it has opened by itself (once: coming back to the page doesn't start it again). */
    var opened = false
    /** Who [item] was read as (null: a guest). */
    var readAs: String? = null
}

/**
 * The page a link to one media item ([MediaLink]) opens: the item with its menu, which opens by itself once it has been read -- a video or photo
 * over the whole screen, a track in the player. (Any other file is a tap away: opening it means downloading it.)
 */
@Composable
fun MediaItemPage(route: Route.Media) {
    val model = LocalModel.current
    val book by model.accounts.bookFlow.collectAsState()
    val admins by model.adminAccountIds.collectAsState()
    val nav = LocalNav.current
    val mediaScope = LocalMediaScope.current
    val account = book.activeRellmAccount(route.host)?.id
    // Kept with this page of the stack, not by the item: the same link can be open twice, and each page opens it once.
    val page = remember { nav.page() }
    val state = remember { nav.overlay(page) as? MediaItemState ?: MediaItemState() }
    LaunchedEffect(Unit) { if (nav.isOnScreen(page)) nav.setOverlay(page, state) }
    var attempt by remember { mutableStateOf(0) }
    var viewing by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<MediaEditTarget?>(null) }
    fun open(item: RellmMedia) {
        when (item.kind) {
            // (Closing it leaves it in its card.)
            MediaKind.VIDEO -> model.video.open(item, host = videoCardKey(mediaScope, item))
            MediaKind.AUDIO -> if (model.playback.isCurrent(item.id)) model.playback.toggle() else model.playback.play(listOf(item), 0)
            MediaKind.IMAGE -> viewing = true
            MediaKind.OTHER -> Unit
        }
    }
    // (Read again as someone else when the account in use changes: a private item may only now be readable, or no longer.)
    LaunchedEffect(route, account, attempt) {
        state.failure = null
        // What another account could see isn't this one's: only the same reader's copy stays up while it is read again.
        if (state.readAs != account) { state.item = null; viewing = false; editing = null }
        state.readAs = account
        try {
            val data = model.dataSource(route.host)
            val item = data.mediaToEdit(route.id)?.let(MediaAdapter(data.endpoint)::item)
            state.item = item
            if (item == null) { viewing = false; editing = null; state.failure = "It may have been deleted, or you may not be allowed to see it." }
            else if (!state.opened && item.kind != MediaKind.OTHER) {
                state.opened = true
                // (A track that is already in the player plays on from where it is.)
                if (item.kind == MediaKind.AUDIO && model.playback.isCurrent(item.id)) model.playback.choose(item.id) else open(item)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (state.item == null) state.failure = FeedFailure.message(e)
        }
    }
    SourceThemed(FeedSource(SourceKind.RELLM, route.host)) { BoxWithConstraints {
        val room = maxHeight
        Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(12.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            val item = state.item
            val failure = state.failure
            when {
                item != null -> Box(Modifier.widthIn(max = 700.dp)) {
                    val management = Management(mediaEditTarget(book, admins, item)?.let { target -> { editing = target } }, null)
                    when (item.kind) {
                        MediaKind.VIDEO -> VideoCard(item, false, management, room)
                        MediaKind.IMAGE -> ImageCell(item, false, management) { open(item) }
                        MediaKind.AUDIO, MediaKind.OTHER -> MediaRow(item, false, management) { open(item) }
                    }
                }
                failure != null -> { EmptyState("Can't open this media", failure); OutlinedButton({ attempt++ }) { Text("Try Again") } }
                else -> Loading()
            }
        }
        val photo = state.item?.takeIf { viewing }
        if (photo != null) MediaGallery(listOf(photo), 0, 0, false, {}, { state.item = it }) { viewing = false }
        editing?.let { target -> MediaEditorDialog(target, onChanged = { state.item = it }, onClose = { editing = null }) }
    } }
}

/** Audio, and every kind mixed (My Media): a row with the title, byline, kind and size. Files are fetched by the app and handed to the share sheet. */
@Composable
private fun MediaRow(item: RellmMedia, showsServer: Boolean, management: Management, open: (from: Rect?) -> Unit) {
    val model = LocalModel.current
    val theme = LocalAppTheme.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    /** Where the thumbnail is, for what opens to grow from. */
    val place = remember { arrayOfNulls<Rect>(1) }
    var downloading by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    val current = model.playback.current?.id == item.id
    Row(Modifier.fillMaxWidth().clickable {
        if (item.kind == MediaKind.OTHER) {
            if (!downloading) {
                downloading = true; failed = false
                scope.launch {
                    val uri = MediaShare.export(context, model, item)
                    downloading = false
                    if (uri == null) failed = true else MediaShare.share(context, uri, item.contentType)
                }
            }
        } else open(place[0])
    }, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(54.dp).onGloballyPositioned { place[0] = it.placeInWindow() }.clip(RoundedCornerShape(8.dp))) {
            Thumbnail(item, Modifier.fillMaxSize())
            if (current) Icon(if (model.playback.isPlaying) Icons.Filled.VolumeUp else Icons.Filled.Audiotrack, null, tint = Color.White, modifier = Modifier.align(Alignment.Center).clip(CircleShape).background(Color.Black.copy(alpha = 0.5f)).padding(6.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(item.title, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, color = if (current) theme.tint else theme.text)
            item.byline?.let { Text(it, fontSize = 12.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis) }
            // (Nobody says how big a file from a post is.)
            val facts = listOfNotNull(
                if (item.kind == MediaKind.OTHER) "File" else item.kind.label.replaceFirstChar { it.uppercase() },
                VideoProcessing.NOTE.takeIf { item.isProcessing },
                if (item.postId == null) ByteFormat.string(item.originalBytes) else item.createdAt?.let(::day),
                item.source.title.takeIf { showsServer },
            )
            Text(facts.joinToString(" · "), fontSize = 11.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            MarkButtons(item)
            if (failed) Text("Couldn't open the file", fontSize = 11.sp, color = androidx.compose.material3.MaterialTheme.colorScheme.error)
        }
        if (downloading) androidx.compose.material3.CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
        ManageMenu(item, management)
    }
}

/** Photos over the whole screen, with each one's details and a share button; more load as the end nears. */
@Composable
private fun MediaGallery(latest: List<RellmMedia>, listing: Int, start: Int, hasMore: Boolean, loadMore: () -> Unit, onChanged: (RellmMedia) -> Unit, onClose: () -> Unit) {
    // The photos in the order they had when the gallery opened, newly loaded ones after them: another server's next page can sort a photo in
    // ahead of the one being looked at, which would otherwise move every page (and Details/Share) one along under the reader. Only pages of the
    // listing it opened on join it: once a search (or a refresh) replaces that listing, the gallery keeps what it has and pages no further.
    val openedOn = remember { listing }
    val current = listing == openedOn
    var images by remember { mutableStateOf(latest) }
    LaunchedEffect(latest) {
        if (listing != openedOn) return@LaunchedEffect
        val current = latest.associateBy { it.id }
        val known = images.mapTo(HashSet()) { it.id }
        images = images.map { current[it.id] ?: it } + latest.filter { it.id !in known }
    }
    val model = LocalModel.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var sharing by remember { mutableStateOf(false) }
    ImageGallery(
        images.map { it.viewUrl ?: it.fileUrl ?: "" }, images.map { it.title }, start,
        onPage = { page -> if (current && hasMore && page >= images.size - 3) loadMore() },
        actions = { page ->
            val item = images.getOrNull(page)
            if (item != null) MarkButtons(item, Modifier.background(Color.Black.copy(alpha = 0.5f), CircleShape), onDark = true)
            if (item != null) GalleryEditButton(item, onChanged)
            if (item != null) IconButton(onClick = {
                if (!sharing) { sharing = true; scope.launch { val uri = MediaShare.export(context, model, item); sharing = false; if (uri != null) MediaShare.share(context, uri, item.contentType) } }
            }) { if (sharing) androidx.compose.material3.CircularProgressIndicator(Modifier.size(20.dp), color = Color.White, strokeWidth = 2.dp) else Icon(Icons.Filled.Share, "Share", tint = Color.White) }
        },
        details = { page -> images.getOrNull(page)?.let { MediaDetails(it) } },
        onClose = onClose,
    )
}

/** A media item's details: who, when, what it costs, its credits and description. */
@Composable
private fun MediaDetails(item: RellmMedia) {
    Column(Modifier.fillMaxWidth().background(Color.Black.copy(alpha = 0.72f)).padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(item.title, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
        item.description?.takeIf { it.isNotBlank() }?.let { Text(it, color = Color.White, fontSize = 13.sp) }
        @Composable
        fun row(label: String, value: String) = Row { Text(label, color = Color.White.copy(alpha = 0.65f), fontSize = 12.sp, modifier = Modifier.width(72.dp)); Text(value, color = Color.White, fontSize = 12.sp) }
        item.authorName?.let { row("By", it) }
        item.createdAt?.let { row("Added", it.atZone(java.time.ZoneId.systemDefault()).toLocalDate().toString()) }
        // (No network says how big its files are.)
        if (item.originalBytes > 0) row("Size", ByteFormat.string(item.originalBytes))
        for (credit in item.credits) row(credit.label, credit.value)
        row("Server", item.source.host)
        Spacer(Modifier.size(2.dp))
    }
}
