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
import androidx.compose.material3.HorizontalDivider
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
import org.rellm.core.AboutRellm
import org.rellm.core.content.MarkdownParser
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.MarketProductItem
import org.rellm.core.feed.MediaKind
import org.rellm.core.feed.RellmDataSource
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.MediaItem as RellmMedia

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
    // An admin of the server shown also gets what is delisted, and the controls for all of it.
    val adminIds by model.adminAccountIds.collectAsState()
    val admin = account?.takeIf { it.id in adminIds }?.let { a -> remember(host, a.id) { model.pageModel("market-admin:$host:${a.id}") { MarketAdminModel(model, a) } } }
    var editing by remember(host, account?.id) { mutableStateOf<ProductFormRequest?>(null) }
    suspend fun load() {
        error = null
        val data = model.dataSource(host)
        try { products = data.products() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) }
        admin?.load()
        open = runCatching { data.marketEnabled() }.getOrDefault(true)
        // Subscriptions only mean something to someone signed in; a failure here just leaves the list out.
        subscriptions = if (account != null) runCatching { data.mySubscriptions().filter { it.state != org.rellm.core.feed.SubscriptionItem.State.CANCELED } }.getOrDefault(emptyList()) else emptyList()
    }
    LaunchedEffect(host, account?.id, attempt, admin) { load() }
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
                    // Only the App Store can end it, so the way there is offered here too.
                    if (item.billedByApple) TextButton({ nav.externalLink = org.rellm.core.feed.SubscriptionItem.APP_STORE_MANAGEMENT_URL }) { Text("Manage at Apple", fontSize = 12.sp) }
                }
            }
            if (admin == null) Text("Products", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
            error?.let { ErrorLine(it) { attempt++ } }
            if (products == null && error == null) Loading(Modifier.fillMaxWidth().padding(16.dp))
            @Composable
            fun card(p: MarketProductItem, controls: @Composable () -> Unit = {}) = SourceCard(FeedSource(SourceKind.RELLM, host)) { t ->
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
                            p.delisted -> Text("Delisted", color = t.muted)
                            p.soldOut -> Text("Sold out", color = t.muted)
                            !open -> {}
                            account == null -> OutlinedButton({ nav.open(Panel.ACCOUNTS) }) { Text("Sign in to buy") }
                            else -> Button({ web?.let { nav.externalLink = it } }) { Text(if (p.needsWebForm) "Set up on the web" else "Buy on the web") }
                        }
                    }
                    p.stockText?.let { Text(it, fontSize = 12.sp, color = t.muted) }
                    controls()
                }
            }
            if (admin != null) {
                MarketAdminBar(admin) { editing = ProductFormRequest() }
                admin.loadError?.let { ErrorLine(it) { attempt++ } }
                for (section in org.rellm.core.feed.MarketAdmin.sections(admin.products.orEmpty())) {
                    SectionHeader(section.title) { TextButton({ editing = ProductFormRequest(type = section.type) }) { Text("+ New") } }
                    if (section.products.isEmpty() && admin.products != null) Text("You have not added any products of this type yet.", fontSize = 13.sp, color = theme.muted)
                    for (product in section.products) androidx.compose.runtime.key(product.id) {
                        card(org.rellm.core.feed.MarketAdapter.product(product)) { MarketAdminControls(admin, product) { editing = ProductFormRequest(product) } }
                    }
                }
            } else products?.let { list ->
                if (list.isEmpty() && error == null) EmptyState("Nothing for sale", "This server has no products listed.")
                for (p in list) card(p)
                Text("Purchases are completed on $host; they show up in your account once paid.", fontSize = 12.sp, color = theme.muted)
            }
        }
    }
    val request = editing
    if (admin != null && request != null) ProductFormDialog(admin, request) { editing = null }
}

private fun kindGlyph(kind: org.rellm.core.feed.PurchaseKind) = when (kind) {
    org.rellm.core.feed.PurchaseKind.MEDIA_STORAGE -> "💾"
    org.rellm.core.feed.PurchaseKind.AI_GRANTS -> "✨"
    org.rellm.core.feed.PurchaseKind.HOSTING -> "🌐"
    org.rellm.core.feed.PurchaseKind.PERMISSIONS -> "🔑"
    org.rellm.core.feed.PurchaseKind.SUBDOMAIN -> "🏷️"
    org.rellm.core.feed.PurchaseKind.UNKNOWN -> "🛒"
}

/** About: the server's description, then the "About Rellm" blurb. */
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
        HorizontalDivider()
        Text(AboutRellm.TITLE, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        RichText(remember { MarkdownParser(model.endpoint.origin).parse(AboutRellm.markdown) }, actions)
        HorizontalDivider()
        OutlinedButton({ nav.externalLink = (model.endpoint.url("/about")) }) { Text("Open About on the web") }
    }
}

/** A tab that is one post (a custom page). */
@Composable
fun PostTabPage(id: String) {
    val model = LocalModel.current
    PostDetailPage(model.endpoint.host, id)
}
