package org.rellm.app.ui

import androidx.compose.foundation.background
import org.rellm.core.ServerEndpoint
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Audiotrack
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.core.content.MarkdownParser
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.MarketProductItem
import org.rellm.core.feed.MediaKind
import org.rellm.core.feed.RellmDataSource
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.MediaItem as RellmMedia

/** One server's media library page by page, optionally one kind, optionally one person's own files. */
class MediaModel(private val app: AppModel, val host: String, val kind: MediaKind?, private val accountId: String?) {
    var items by mutableStateOf<List<RellmMedia>>(emptyList())
        private set
    var loading by mutableStateOf(true)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    var search by mutableStateOf("")
        private set
    var more by mutableStateOf(false)
        private set
    private var page = 0
    private var committed = ""
    private var generation = 0
    private val scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Main.immediate)

    private fun source(): RellmDataSource = app.dataSource(host, accountId)
    fun updateSearch(text: String) { search = text }
    fun commitSearch() { if (search != committed) reload() }

    fun reload() {
        val mine = ++generation
        committed = search; page = 0; loading = true; error = null
        scope.launch {
            try {
                val ds = source()
                val user = if (accountId != null) ds.activeAccount()?.userId else null
                val result = ds.media(RellmDataSource.MediaRequest(kind, user, committed.ifBlank { null }, 0))
                if (mine != generation) return@launch
                items = result.items; more = result.hasMore
            } catch (e: CancellationException) { throw e } catch (e: Exception) { if (mine == generation) error = FeedFailure.message(e) }
            if (mine == generation) loading = false
        }
    }

    fun loadMore() {
        if (loading || !more) return
        val mine = generation
        loading = true
        scope.launch {
            try {
                val ds = source()
                val user = if (accountId != null) ds.activeAccount()?.userId else null
                val result = ds.media(RellmDataSource.MediaRequest(kind, user, committed.ifBlank { null }, ++page))
                if (mine != generation) return@launch
                items = items + result.items.filter { n -> items.none { it.id == n.id } }; more = result.hasMore
            } catch (e: CancellationException) { throw e } catch (e: Exception) { if (mine == generation) { error = FeedFailure.message(e); more = false } }
            if (mine == generation) loading = false
        }
    }

    suspend fun delete(item: RellmMedia) { source().deleteMedia(item.mediaId); items = items.filter { it.id != item.id } }
    suspend fun rename(item: RellmMedia, name: String, description: String) {
        val updated = source().updateMedia(item.mediaId, name, description)
        items = items.map { if (it.id == item.id) updated else it }
    }
}

@Composable
fun MediaPage(key: String, kind: MediaKind?, host: String? = null, accountId: String? = null, title: String? = null) {
    val model = LocalModel.current
    val media = remember(key) { model.pageModel("media:$key") { MediaModel(model, host ?: model.endpoint.host, kind, accountId) } }
    val book by model.accounts.bookFlow.collectAsState()
    LaunchedEffect(book) { media.reload() }
    LaunchedEffect(media.search) { delay(311); media.commitSearch() }
    MediaGridView(media, editable = accountId != null, title = title)
}

@Composable
private fun MediaGridView(media: MediaModel, editable: Boolean, title: String?) {
    val theme = LocalAppTheme.current
    val model = LocalModel.current
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    val state = rememberLazyGridState()
    var viewing by remember { mutableStateOf<RellmMedia?>(null) }
    var editing by remember { mutableStateOf<RellmMedia?>(null) }
    var deleting by remember { mutableStateOf<RellmMedia?>(null) }
    LaunchedEffect(state, media.items.size) {
        androidx.compose.runtime.snapshotFlow { state.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }.collect { if (it >= media.items.size - 6) media.loadMore() }
    }
    Column(Modifier.fillMaxSize()) {
        title?.let { Text(it, style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(start = 16.dp, top = 12.dp)) }
        PageSearchField(media.search, media::updateSearch, "Search media", Modifier.padding(horizontal = 12.dp, vertical = 8.dp))
        media.error?.let { ErrorLine(it, onRetry = media::reload) }
        if (media.items.isEmpty() && !media.loading && media.error == null) EmptyState("Nothing here yet")
        LazyVerticalGrid(GridCells.Adaptive(150.dp), Modifier.fillMaxSize(), state = state, contentPadding = androidx.compose.foundation.layout.PaddingValues(12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            items(media.items, key = { it.id }) { item ->
                Column(Modifier.clip(RoundedCornerShape(12.dp)).background(theme.surfaceVariant).clickable {
                    when (item.kind) {
                        MediaKind.IMAGE -> viewing = item
                        MediaKind.VIDEO -> model.video.open(item)
                        MediaKind.AUDIO -> if (model.playback.isCurrent(item.id)) model.playback.toggle() else media.items.let { all -> model.playback.play(all, all.indexOfFirst { it.id == item.id }.coerceAtLeast(0)) }
                        MediaKind.OTHER -> item.fileUrl?.let { nav.externalLink = it }
                    }
                }) {
                    Box(Modifier.fillMaxWidth().aspectRatio(1.4f), Alignment.Center) {
                        if (item.thumbnailUrl != null) AsyncImage(model.authorize(item.thumbnailUrl!!), item.title, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                        else Text(when (item.kind) { MediaKind.VIDEO -> "🎬"; MediaKind.AUDIO -> "🎵"; MediaKind.IMAGE -> "🖼️"; else -> "📄" }, fontSize = 34.sp)
                        if (item.kind == MediaKind.VIDEO) Icon(Icons.Filled.PlayCircle, null, tint = androidx.compose.ui.graphics.Color.White.copy(alpha = 0.9f), modifier = Modifier.padding(4.dp))
                        if (item.kind == MediaKind.AUDIO && item.thumbnailUrl != null) Icon(Icons.Filled.Audiotrack, null, tint = androidx.compose.ui.graphics.Color.White)
                    }
                    Column(Modifier.padding(8.dp)) {
                        Text(item.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Medium, fontSize = 13.sp)
                        item.byline?.let { Text(it, maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 11.sp, color = theme.muted) }
                        if (editable) Row {
                            IconButton({ editing = item }, Modifier.padding(0.dp)) { Icon(Icons.Filled.Edit, "Rename") }
                            IconButton({ deleting = item }) { Icon(Icons.Filled.Delete, "Delete") }
                        }
                    }
                }
            }
            if (media.loading) item(span = { GridItemSpan(maxLineSpan) }) { Loading(Modifier.fillMaxWidth().padding(16.dp)) }
        }
    }
    viewing?.let { current ->
        val images = media.items.filter { it.kind == MediaKind.IMAGE }
        ImageGallery(images.map { model.authorize(it.viewUrl ?: it.fileUrl ?: "") }, images.map { it.title }, images.indexOfFirst { it.id == current.id }.coerceAtLeast(0)) { viewing = null }
    }
    editing?.let { item ->
        var name by remember(item) { mutableStateOf(item.name ?: "") }
        var description by remember(item) { mutableStateOf(item.description ?: "") }
        var error by remember(item) { mutableStateOf<String?>(null) }
        AlertDialog(
            onDismissRequest = { editing = null }, title = { Text("Rename") },
            text = { Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(name, { name = it }, label = { Text("Name") }, singleLine = true)
                OutlinedTextField(description, { description = it }, label = { Text("Description") })
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            } },
            confirmButton = { TextButton({ scope.launch { try { media.rename(item, name, description); editing = null } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) } } }) { Text("Save") } },
            dismissButton = { TextButton({ editing = null }) { Text("Cancel") } },
        )
    }
    deleting?.let { item ->
        AlertDialog(
            onDismissRequest = { deleting = null }, title = { Text("Delete ${item.title}?") }, text = { Text("This can't be undone.") },
            confirmButton = { TextButton({ scope.launch { try { media.delete(item) } catch (e: CancellationException) { throw e } catch (_: Exception) { }; deleting = null } }) { Text("Delete") } },
            dismissButton = { TextButton({ deleting = null }) { Text("Cancel") } },
        )
    }
}


/** The signed-in person's own files, on the server they were uploaded to. */
@Composable
fun MyMediaPage() {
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
        Row(Modifier.padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton({ photos.launch(androidx.activity.result.PickVisualMediaRequest(androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.ImageAndVideo)) }, enabled = !busy) { Text("Upload Photos & Videos") }
            OutlinedButton({ files.launch(arrayOf("*/*")) }, enabled = !busy) { Text("Upload Files") }
        }
        UploadStatus(uploader, Modifier.padding(horizontal = 12.dp, vertical = 4.dp))
        MediaPage("mine:${account.id}", null, account.host, account.id, "My Media")
    }
}

/**
 * Market: what a server sells, and the reader's own subscriptions to it. The app never takes payment (there is no Google Play
 * billing on the server): buying finishes on the web, signed in as the same account there.
 */
@Composable
fun MarketPage() {
    val model = LocalModel.current
    val theme = LocalAppTheme.current
    val nav = LocalNav.current
    val book by model.accounts.bookFlow.collectAsState()
    val servers = remember(book) { book.rellmServers(model.endpoint.host).filter { !book.isPaused(FeedSource(SourceKind.RELLM, it)) } }
    var host by remember { mutableStateOf(model.endpoint.host) }
    if (host !in servers && servers.isNotEmpty()) host = servers.first()
    val account = book.activeRellmAccount(host)
    var products by remember(host) { mutableStateOf<List<MarketProductItem>?>(null) }
    var subscriptions by remember(host) { mutableStateOf<List<org.rellm.core.feed.SubscriptionItem>>(emptyList()) }
    var open by remember(host) { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var attempt by remember { mutableStateOf(0) }
    var refreshing by remember { mutableStateOf(false) }
    var pickingServer by remember { mutableStateOf(false) }
    suspend fun load() {
        error = null
        val data = model.dataSource(host)
        try { products = data.products() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) }
        open = runCatching { data.marketEnabled() }.getOrDefault(true)
        // Subscriptions only mean something to someone signed in; a failure here just leaves the list out.
        subscriptions = if (account != null) runCatching { data.mySubscriptions().filter { it.state != org.rellm.core.feed.SubscriptionItem.State.CANCELED } }.getOrDefault(emptyList()) else emptyList()
    }
    LaunchedEffect(host, account?.id, attempt) { load() }
    val scope = rememberCoroutineScope()
    val web = ServerEndpoint(host)?.url("/market")
    PullToRefreshBox(refreshing, { scope.launch { refreshing = true; load(); refreshing = false } }, Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (servers.size > 1) Box {
                OutlinedButton({ pickingServer = true }) { Text("Server: $host") }
                DropdownMenu(pickingServer, { pickingServer = false }) {
                    for (server in servers) DropdownMenuItem(text = { Text(server) }, onClick = { host = server; pickingServer = false })
                }
            }
            if (!open) Text("This server's Market is closed.", Modifier.fillMaxWidth().background(theme.surfaceVariant, MaterialTheme.shapes.medium).padding(10.dp), fontSize = 13.sp)
            if (subscriptions.isNotEmpty()) {
                Text("Your Subscriptions", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                for (item in subscriptions) Row(
                    Modifier.fillMaxWidth().background(theme.surfaceVariant, MaterialTheme.shapes.medium).padding(12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(kindGlyph(item.kind), fontSize = 20.sp)
                    Column(Modifier.weight(1f)) {
                        Text(item.title, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                        Text(item.detail(), fontSize = 12.sp, color = theme.muted)
                    }
                    if (item.billedByApple) Text("Billed by Apple", fontSize = 12.sp, color = theme.muted)
                }
            }
            Text("Products", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
            error?.let { ErrorLine(it) { attempt++ } }
            if (products == null && error == null) Loading(Modifier.fillMaxWidth().padding(16.dp))
            products?.let { list ->
                if (list.isEmpty() && error == null) EmptyState("Nothing for sale", "This server has no products listed.")
                for (p in list) SourceCard(FeedSource(SourceKind.RELLM, host)) { t ->
                    Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(kindGlyph(p.kind), fontSize = 24.sp)
                            Column(Modifier.weight(1f)) {
                                Text(p.title, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
                                if (p.summary.isNotBlank()) Text(p.summary, color = t.muted)
                            }
                        }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(p.price, fontWeight = FontWeight.SemiBold, fontSize = 18.sp, modifier = Modifier.weight(1f))
                            when {
                                p.soldOut -> Text("Sold out", color = t.muted)
                                !open -> {}
                                account == null -> OutlinedButton({ nav.open(Panel.ACCOUNTS) }) { Text("Sign in to buy") }
                                else -> Button({ web?.let { nav.externalLink = it } }) { Text(if (p.needsWebForm) "Set up on the web" else "Buy on the web") }
                            }
                        }
                        p.stockText?.let { Text(it, fontSize = 12.sp, color = t.muted) }
                    }
                }
                Text("Purchases are completed on $host; they show up in your account once paid.", fontSize = 12.sp, color = theme.muted)
            }
        }
    }
}

private fun kindGlyph(kind: org.rellm.core.feed.PurchaseKind) = when (kind) {
    org.rellm.core.feed.PurchaseKind.MEDIA_STORAGE -> "💾"
    org.rellm.core.feed.PurchaseKind.AI_GRANTS -> "✨"
    org.rellm.core.feed.PurchaseKind.HOSTING -> "🌐"
    org.rellm.core.feed.PurchaseKind.PERMISSIONS -> "🔑"
    org.rellm.core.feed.PurchaseKind.SUBDOMAIN -> "🏷️"
    org.rellm.core.feed.PurchaseKind.UNKNOWN -> "🛒"
}

/** About: the server's description. */
@Composable
fun AboutPage() {
    val model = LocalModel.current
    val nav = LocalNav.current
    val branding by model.branding.collectAsState()
    val theme = LocalAppTheme.current
    val actions = rememberRichActions()
    val blocks = remember(branding.description) { MarkdownParser(model.endpoint.origin).parse(branding.description ?: "").map { it.resolvingLocalHost(model.endpoint.host) } }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(branding.name ?: model.appName, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
        if (blocks.isEmpty()) Text("No description yet.", color = theme.muted) else RichText(blocks, actions)
        OutlinedButton({ nav.externalLink = (model.endpoint.url("/about")) }) { Text("Open About on the web") }
    }
}

/** A tab that is one post (a custom page). */
@Composable
fun PostTabPage(id: String) {
    val model = LocalModel.current
    PostDetailPage(model.endpoint.host, id)
}
