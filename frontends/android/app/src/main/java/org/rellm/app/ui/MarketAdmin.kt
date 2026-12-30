package org.rellm.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.feed.AIProviderChoice
import org.rellm.core.feed.AppStoreAdmin
import org.rellm.core.feed.ByteUnit
import org.rellm.core.feed.MarketAdmin
import org.rellm.core.feed.MarketProductDraft
import org.rellm.core.feed.Money
import org.rellm.core.feed.PermissionSet
import org.rellm.core.feed.ProfileMarket
import org.rellm.core.feed.ProfileSubdomain
import org.rellm.core.feed.ProfileSubscription
import org.rellm.core.feed.RellmDataSource
import org.rellm.core.feed.SubscriptionItem
import rellm.Market.AppleProductStatus
import rellm.Market.MarketProduct
import rellm.Market.PurchasePeriod
import rellm.Market.PurchaseType
import rellm.ServerConfigurationOuterClass.AppleConfig
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

// The Market's admin side (the iOS app's `MarketAdminViews.swift`, the web app's `Components/Pages/MarketPage.elm`): products added, edited and taken
// off sale, and where each stands in the App Store. The rules and words are `feed/MarketAdmin.kt` and `feed/AppStoreAdmin.kt` in `:core`.

private val Done = Color(0xFF2E9E5B)

internal fun appStoreFailure(e: Throwable): String = AppStoreAdmin.message(e) ?: writeFailure(e)
private fun marketFailure(e: Throwable): String = MarketAdmin.message(e) ?: writeFailure(e)

/** One server's Market as [actor], one of its admins, works on it. (Kept with the pages' state: a creation goes on while another page is open.) */
class MarketAdminModel(private val app: AppModel, val actor: RellmAccount) {
    /** How the last thing asked about a product went. */
    sealed interface Outcome {
        data object Running : Outcome
        data class Done(val text: String) : Outcome
        data class Failed(val text: String) : Outcome
    }

    var products by mutableStateOf<List<MarketProduct>?>(null)
        private set
    var loadError by mutableStateOf<String?>(null)
        private set
    /** The server's App Store settings, while it sells there. */
    var apple by mutableStateOf<AppleConfig?>(null)
        private set
    var statuses by mutableStateOf<List<AppleProductStatus>>(emptyList())
        private set
    var statusesAsked by mutableStateOf(false)
        private set
    var readingStatuses by mutableStateOf(false)
        private set
    var statusError by mutableStateOf<String?>(null)
        private set
    var creations by mutableStateOf<Map<String, Outcome>>(emptyMap())
        private set
    var prices by mutableStateOf<Map<String, Outcome>>(emptyMap())
        private set
    var listings by mutableStateOf<Map<String, Outcome>>(emptyMap())
        private set
    /** The products still to create, the one on its way first. */
    var queue by mutableStateOf<List<String>>(emptyList())
        private set
    /** Products whose price couldn't be set because the App Store doesn't have them. */
    private var missing by mutableStateOf<Set<String>>(emptySet())

    private val data: RellmDataSource get() = app.dataSource(actor.host, actor.id)

    suspend fun load() {
        coroutineScope {
            val configuration = async { runCatching { data.serverConfiguration() }.getOrNull() }
            try { products = data.adminProducts(); loadError = null } catch (e: CancellationException) { throw e } catch (e: Exception) { loadError = marketFailure(e) }
            configuration.await()?.let { apple = it.marketSettings.appleConfig.takeIf(AppleConfig::getAppleEnabled) }
        }
        app.scope.launch { readStatuses() }
    }

    /** Asks Apple how the products stand (nothing to ask while none has an App Store product ID). */
    suspend fun readStatuses() {
        if (apple == null || readingStatuses || products.orEmpty().none { it.appleProductId.isNotEmpty() }) return
        statusesAsked = true
        readingStatuses = true
        try {
            statuses = data.appleProductStatuses()
            statusError = null
        } catch (e: CancellationException) { throw e } catch (e: Exception) { statusError = appStoreFailure(e) } finally { readingStatuses = false }
    }

    fun canCreate(product: MarketProduct): Boolean =
        AppStoreAdmin.canCreate(product, statuses) || (product.currency == AppStoreAdmin.USD && (product.id in missing || creations[product.id] is Outcome.Failed))

    val creatable: List<MarketProduct> get() = AppStoreAdmin.creatable(products.orEmpty(), statuses)

    /** Creates products in the App Store one at a time, stopping at the first that fails, then asks how they stand. */
    fun create(list: List<MarketProduct>) {
        if (queue.isNotEmpty() || list.isEmpty()) return
        queue = list.map { it.id }
        app.scope.launch {
            for (id in queue) {
                creations = creations + (id to Outcome.Running)
                prices = prices - id
                try {
                    val response = data.createAppleProduct(id)
                    creations = creations + (id to Outcome.Done(AppStoreAdmin.createdText(response)))
                    missing = missing - id
                    if (response.hasMarketProduct()) replace(response.marketProduct)
                    queue = queue.drop(1)
                } catch (e: CancellationException) { throw e } catch (e: Exception) {
                    creations = creations + (id to Outcome.Failed(appStoreFailure(e)))
                    break
                }
            }
            queue = emptyList()
            readStatuses()
        }
    }

    fun setPrice(product: MarketProduct) {
        if (prices[product.id] == Outcome.Running) return
        prices = prices + (product.id to Outcome.Running)
        app.scope.launch {
            try {
                val response = data.syncApplePrice(product.id)
                prices = prices + (product.id to Outcome.Done(AppStoreAdmin.priceSetText(response, product.currency)))
                missing = missing - product.id
            } catch (e: CancellationException) { throw e } catch (e: Exception) {
                prices = prices + (product.id to Outcome.Failed(appStoreFailure(e)))
                if (AppStoreAdmin.isMissing(e)) missing = missing + product.id
            }
            readStatuses()
        }
    }

    fun setDelisted(product: MarketProduct, delisted: Boolean) {
        if (listings[product.id] == Outcome.Running) return
        listings = listings + (product.id to Outcome.Running)
        app.scope.launch {
            listings = try {
                replace(data.updateProduct(MarketAdmin.delisting(product, delisted)))
                listings - product.id
            } catch (e: CancellationException) { throw e } catch (e: Exception) { listings + (product.id to Outcome.Failed(marketFailure(e))) }
        }
    }

    /** Saves the form: a new product, or [existing] changed. */
    suspend fun save(draft: MarketProductDraft, existing: MarketProduct?) {
        // Edited from the product as the page has it now (an App Store product ID may have come in while the form was open).
        val base = existing?.let { e -> products.orEmpty().firstOrNull { it.id == e.id } ?: e }
        val saved = if (base != null) data.updateProduct(draft.product(base, opened = existing)) else data.createProduct(draft.product())
        replace(saved)
        prices = prices - saved.id
        creations = creations - saved.id
        missing = missing - saved.id
        // Another App Store product ID is another product there.
        if (saved.appleProductId.isNotEmpty() && AppStoreAdmin.statusOf(saved, statuses) == null) app.scope.launch { readStatuses() }
    }

    suspend fun aiProviders(): List<AIProviderChoice> = data.ownAIProviders()

    private fun replace(product: MarketProduct) {
        val now = products.orEmpty()
        products = if (now.any { it.id == product.id }) now.map { if (it.id == product.id) product else it } else now + product
    }
}

/** What the product form is opened for. */
data class ProductFormRequest(val existing: MarketProduct? = null, val type: PurchaseType = PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE)

/** Links to App Store Connect and Apple's help, each opened in the browser. */
@Composable
internal fun AppStoreLinks(vararg links: AppStoreAdmin.Link) {
    val nav = LocalNav.current
    Column { for (link in links) TextButton({ nav.externalLink = link.url }, contentPadding = PaddingValues(0.dp)) { Text("${link.title} ↗\uFE0E", fontSize = 13.sp) } }
}

@Composable
private fun Hint(text: String) = Text(text, color = LocalAppTheme.current.muted, fontSize = 12.sp)

@Composable
private fun OutcomeLine(outcome: MarketAdminModel.Outcome?) {
    when (outcome) {
        is MarketAdminModel.Outcome.Done -> Text("✓ ${outcome.text}", color = Done, fontSize = 13.sp)
        is MarketAdminModel.Outcome.Failed -> ErrorLine(outcome.text)
        else -> {}
    }
}

/** The admin's controls over the whole Market: a new product, and the App Store at large. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun MarketAdminBar(admin: MarketAdminModel, add: () -> Unit) {
    val scope = rememberCoroutineScope()
    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Button(add) { Text("+ New Product") }
        if (admin.statusesAsked) OutlinedButton({ scope.launch { admin.readStatuses() } }, enabled = !admin.readingStatuses) {
            Text(if (admin.readingStatuses) "Asking App Store Connect…" else "Refresh App Store Status")
        }
        if (admin.apple != null && (admin.creatable.size > 1 || admin.queue.size > 1)) OutlinedButton({ admin.create(admin.creatable) }, enabled = admin.queue.isEmpty()) {
            Text(if (admin.queue.isEmpty()) "Create All ${admin.creatable.size} In App Store" else "Creating In App Store… (${admin.queue.size} to go)")
        }
    }
    admin.statusError?.let { ErrorLine("Couldn't read the App Store status. $it") }
}

/** In a product's card: what an admin can do with it. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun MarketAdminControls(admin: MarketAdminModel, product: MarketProduct, edit: () -> Unit) {
    val inAppStore = product.appleProductId.isNotEmpty()
    val creating = admin.creations[product.id] == MarketAdminModel.Outcome.Running
    val pricing = admin.prices[product.id] == MarketAdminModel.Outcome.Running
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        if (inAppStore) SelectionContainer {
            Hint("${Money.format(product.appleAmount, product.currency)} in the App Store · App Store product ID ${product.appleProductId}")
        }
        AppStoreAdmin.statusOf(product, admin.statuses)?.let { read ->
            val status = AppStoreAdmin.productStatus(product, read)
            Text("App Store: ${status.state}", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
            status.price?.let { Hint(it) }
            status.next?.let { Hint(it) }
            if (status.needsSubmitting) AppStoreLinks(AppStoreAdmin.reviewHelpLink)
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(edit) { Text("Edit") }
            OutlinedButton({ admin.setDelisted(product, !product.hasDelistedAt()) }, enabled = admin.listings[product.id] != MarketAdminModel.Outcome.Running) {
                Text(if (product.hasDelistedAt()) "Relist" else "Delist")
            }
            if (admin.apple != null && admin.canCreate(product)) OutlinedButton({ admin.create(listOf(product)) }, enabled = admin.queue.isEmpty()) {
                Text(if (creating) "Creating In App Store…" else "Create In App Store")
            }
            if (inAppStore) OutlinedButton({ admin.setPrice(product) }, enabled = !pricing) { Text(if (pricing) "Setting App Store Price…" else "Set App Store Price") }
        }
        if (creating) Hint("This can take a few minutes: a price is set for every country.")
        if (inAppStore && product.period == PurchasePeriod.PURCHASE_PERIOD_INDEFINITE) Hint(AppStoreAdmin.PRICE_NOTE)
        OutcomeLine(admin.listings[product.id])
        OutcomeLine(admin.creations[product.id])
        OutcomeLine(admin.prices[product.id])
        val apple = admin.apple
        if (inAppStore && apple != null) AppStoreLinks(AppStoreAdmin.productsLink(apple.appleAppId, product.period))
    }
}

private val PlainKeyboard = KeyboardOptions(autoCorrectEnabled = false, capitalization = KeyboardCapitalization.None)
private val NumberKeyboard = KeyboardOptions(keyboardType = KeyboardType.Number)

/** A new product, or an edit of one. */
@Composable
internal fun ProductFormDialog(admin: MarketAdminModel, request: ProductFormRequest, onDismiss: () -> Unit) {
    val existing = request.existing
    var draft by remember(request) { mutableStateOf(existing?.let(MarketProductDraft::of) ?: MarketProductDraft(type = request.type)) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    Dialog({ if (!saving) onDismiss() }, DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = false)) {
        Surface(Modifier.fillMaxWidth().padding(12.dp).imePadding(), shape = MaterialTheme.shapes.large) {
            ErrorHost { Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(if (existing == null) "New Product" else "Edit Product", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (existing == null) {
                        Choice("Type", draft.type, MarketAdmin.types, MarketAdmin::label) { draft = draft.copy(type = it) }
                        Choice("Period", draft.period, MarketAdmin.periods, MarketAdmin::label) { draft = draft.copy(period = it) }
                    } else {
                        Text("${MarketAdmin.label(draft.type)} · ${MarketAdmin.label(draft.period)}", fontWeight = FontWeight.SemiBold)
                        Hint("A product's type and period can't be changed. Delist it and add another instead.")
                    }
                    OutlinedTextField(draft.amountText, { draft = draft.copy(amountText = it) }, Modifier.fillMaxWidth(), label = { Text(MarketAdmin.amountLabel(draft.currency)) }, singleLine = true, keyboardOptions = NumberKeyboard)
                    Choice("Currency", draft.currency, MarketAdmin.currencies.map { it.first }, MarketAdmin::currencyLabel) { draft = draft.copy(currency = it) }
                    OutlinedTextField(draft.slotsText, { draft = draft.copy(slotsText = it) }, Modifier.fillMaxWidth(), label = { Text("Available slots (blank = unlimited)") }, singleLine = true, keyboardOptions = NumberKeyboard)
                    OutlinedTextField(draft.appleProductId, { draft = draft.copy(appleProductId = it) }, Modifier.fillMaxWidth(), label = { Text("App Store product ID (blank = not sold there yet)") }, singleLine = true, keyboardOptions = PlainKeyboard)
                    draft.applePriceHint?.let { Hint(it) }
                    ProductDetailsFields(admin, draft) { draft = it }
                }
                ReportError(error) { error = null }
                draft.problem?.let { Hint(it) }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    TextButton(onDismiss, enabled = !saving) { Text("Cancel") }
                    Button({
                        val product = draft
                        saving = true; error = null
                        scope.launch {
                            try { admin.save(product, existing); onDismiss() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = marketFailure(e) } finally { saving = false }
                        }
                    }, enabled = !saving && draft.problem == null) { Text(if (saving) "Saving…" else if (existing == null) "Add Product" else "Save") }
                }
            } }
        }
    }
}

@Composable
private fun ProductDetailsFields(admin: MarketAdminModel, draft: MarketProductDraft, change: (MarketProductDraft) -> Unit) {
    when (draft.type) {
        PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE -> SizeRow("Storage", draft.storage) { change(draft.copy(storage = it)) }
        PurchaseType.PURCHASE_TYPE_AI_GRANTS -> AIFields(admin, draft, change)
        PurchaseType.PURCHASE_TYPE_RELLM_HOSTING -> {
            SizeRow("Database size", draft.databaseSize) { change(draft.copy(databaseSize = it)) }
            SizeRow("Object storage size", draft.objectStorageSize) { change(draft.copy(objectStorageSize = it)) }
            OutlinedTextField(draft.hostingDescription, { change(draft.copy(hostingDescription = it)) }, Modifier.fillMaxWidth(), label = { Text("Additional description (Markdown)") }, minLines = 3, maxLines = 10)
        }
        PurchaseType.PURCHASE_TYPE_PERMISSIONS_ACCESS -> {
            OutlinedTextField(draft.name, { change(draft.copy(name = it)) }, Modifier.fillMaxWidth(), label = { Text("Name") }, singleLine = true)
            OutlinedTextField(draft.permissionsDescription, { change(draft.copy(permissionsDescription = it)) }, Modifier.fillMaxWidth(), label = { Text("Description (Markdown)") }, minLines = 3, maxLines = 10)
            for (permission in draft.permissions) Row(verticalAlignment = Alignment.CenterVertically) {
                Text(PermissionSet.label(permission), Modifier.weight(1f))
                IconButton({ change(draft.copy(permissions = draft.permissions - permission)) }) { Icon(Icons.Filled.Delete, "Remove ${PermissionSet.label(permission)}") }
            }
            var adding by remember { mutableStateOf(false) }
            Box {
                OutlinedButton({ adding = true }) { Text("+ Add Permission") }
                DropdownMenu(adding, { adding = false }) {
                    for (permission in draft.addablePermissions) DropdownMenuItem(text = { Text(PermissionSet.label(permission)) }, onClick = { adding = false; change(draft.copy(permissions = draft.permissions + permission)) })
                }
            }
        }
        PurchaseType.PURCHASE_TYPE_SUBDOMAIN -> Hint("A subdomain has no settings of its own: the buyer's username becomes the subdomain.")
        else -> {}
    }
}

@Composable
private fun SizeRow(title: String, size: MarketProductDraft.Size, change: (MarketProductDraft.Size) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, Modifier.weight(1f))
        OutlinedTextField(size.text, { change(size.copy(text = it)) }, Modifier.width(120.dp), singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
        Box {
            OutlinedButton({ open = true }) { Text(size.unit.label) }
            DropdownMenu(open, { open = false }) { for (unit in ByteUnit.entries) DropdownMenuItem(text = { Text(unit.label) }, onClick = { open = false; change(size.copy(unit = unit)) }) }
        }
    }
}

@Composable
private fun AIFields(admin: MarketAdminModel, draft: MarketProductDraft, change: (MarketProductDraft) -> Unit) {
    var providers by remember { mutableStateOf<List<AIProviderChoice>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var attempt by remember { mutableStateOf(0) }
    LaunchedEffect(attempt) {
        error = null
        try { providers = admin.aiProviders() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = writeFailure(e) }
    }
    val list = providers
    when {
        error != null -> ErrorLine(error!!, onRetry = { attempt++ })
        list == null -> Hint("Loading your AI providers…")
        list.isEmpty() && draft.aiProviderId.isEmpty() -> Hint("You have no AI providers configured yet. Add one on your profile first.")
        else -> {
            // (Another admin's provider: what the product has stays until another is chosen.)
            fun name(id: String) = if (id.isEmpty()) "Select an AI Provider" else list.firstOrNull { it.id == id }?.name ?: "Provider $id"
            Choice("AI provider", draft.aiProviderId, list.map { it.id }, ::name) { change(draft.choosingProvider(it)) }
            val models = (list.firstOrNull { it.id == draft.aiProviderId }?.models.orEmpty() + draft.aiModels).distinct()
            if (models.isEmpty() && draft.aiProviderId.isNotEmpty()) Hint("This provider has no models yet.")
            for (model in models) Row(Modifier.fillMaxWidth().clickable { change(draft.togglingModel(model)) }, verticalAlignment = Alignment.CenterVertically) {
                Checkbox(model in draft.aiModels, { change(draft.togglingModel(model)) })
                Text(model)
            }
        }
    }
    OutlinedTextField(draft.aiTokensText, { change(draft.copy(aiTokensText = it)) }, Modifier.fillMaxWidth(), label = { Text("Tokens") }, singleLine = true, keyboardOptions = NumberKeyboard)
}

// A person's subscriptions

private val shortDate: DateTimeFormatter = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)
private fun dateText(at: Instant): String = shortDate.format(at.atZone(ZoneId.systemDefault()))

/**
 * What a person holds on the Market, on their profile: their subscriptions and their subdomain. Shown to them, and to the server's admins, who may
 * cancel a subscription or let the person have a subdomain without one. [actorId]: whose request it is, the person's own account or an admin's.
 */
@Composable
internal fun ProfileMarketSection(host: String, userId: String, actorId: String, isSelf: Boolean, isAdmin: Boolean) {
    val app = LocalModel.current
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    val scope = rememberCoroutineScope()
    var open by remember(userId) { mutableStateOf(false) }
    var market by remember(host, userId, actorId) { mutableStateOf<ProfileMarket?>(null) }
    var failed by remember(host, userId, actorId) { mutableStateOf(false) }
    var error by remember(host, userId, actorId) { mutableStateOf<String?>(null) }
    /** The subscription (or "subdomain") something is being asked about. */
    var busy by remember(host, userId, actorId) { mutableStateOf<String?>(null) }
    var canceling by remember { mutableStateOf<ProfileSubscription?>(null) }
    suspend fun load() {
        failed = false
        try { market = app.dataSource(host, actorId).profileMarket(userId); failed = market == null } catch (e: CancellationException) { throw e } catch (e: Exception) { failed = market == null }
    }
    fun act(id: String, work: suspend (RellmDataSource) -> Unit) {
        if (busy != null) return
        busy = id; error = null
        scope.launch {
            try {
                try { work(app.dataSource(host, actorId)) } catch (e: CancellationException) { throw e } catch (e: Exception) { error = marketFailure(e) }
                load()
            } finally { busy = null }
        }
    }
    // Read only once it is opened.
    LaunchedEffect(open, host, userId, actorId) { if (open) load() }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth().clickable { open = !open }.padding(vertical = 6.dp)) {
            Text("Subscriptions", Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
            Text(if (open) "▲" else "▼", color = theme.muted)
        }
        ReportError(error) { error = null }
        if (!open) return@Column
        val shown = market
        if (shown == null) {
            if (failed) ErrorLine("Couldn't load the subscriptions.", onRetry = { scope.launch { load() } }) else Loading(Modifier.fillMaxWidth().padding(8.dp))
            return@Column
        }
        if (shown.subscriptions.isEmpty()) Hint("No subscriptions.")
        for (subscription in shown.subscriptions) Column(Modifier.fillMaxWidth().background(theme.surfaceVariant, MaterialTheme.shapes.medium).padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(subscription.title, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
            Hint(stateText(subscription, isSelf))
            for (billing in subscription.billing) Hint("${dateText(billing.date)} · ${billing.text}")
            when {
                subscription.canCancel -> OutlinedButton({ canceling = subscription }, enabled = busy == null) { Text(if (busy == subscription.id) "Canceling…" else "Cancel Subscription") }
                subscription.managedByApple && isSelf -> TextButton({ nav.externalLink = SubscriptionItem.APP_STORE_MANAGEMENT_URL }, contentPadding = PaddingValues(0.dp)) { Text("Manage at Apple") }
                subscription.managedByApple -> Hint("Billed by the App Store: only its owner can cancel it.")
            }
        }
        val subdomain = shown.subdomain
        if (subdomain != null && (isAdmin || subdomain.enabled)) SubdomainRow(subdomain, isAdmin, busy) { act("subdomain") { it.setSubdomain(userId, !subdomain.grantedByAdmin) } }
    }
    canceling?.let { subscription ->
        AlertDialog(
            onDismissRequest = { canceling = null }, title = { Text("Cancel this subscription?") },
            text = { Text(subscription.item.renewsAt?.let { "It goes on until ${dateText(it)}, then ends." } ?: "It ends right away.") },
            confirmButton = { TextButton({ canceling = null; act(subscription.id) { it.cancelSubscription(subscription.id) } }) { Text("Cancel Subscription", color = MaterialTheme.colorScheme.error) } },
            dismissButton = { TextButton({ canceling = null }) { Text("Keep It") } },
        )
    }
}

private fun stateText(subscription: ProfileSubscription, isSelf: Boolean): String {
    val renews = subscription.item.renewsAt?.let(::dateText)
    return when (subscription.item.state) {
        SubscriptionItem.State.ACTIVE -> "Active" + (renews?.let { " · renews $it" } ?: "")
        SubscriptionItem.State.CANCELED -> "Canceled" + (subscription.canceledAt?.let { " ${dateText(it)}" } ?: "") + (subscription.endedAt?.let { " · service ended ${dateText(it)}" } ?: "")
        else -> "Canceled: service continues" + (renews?.let { " until $it" } ?: "") + "." +
            if (isSelf && !subscription.item.billedByApple) " Resume it on the web Market any time before then at no charge." else ""
    }
}

@Composable
private fun SubdomainRow(subdomain: ProfileSubdomain, isAdmin: Boolean, busy: String?, toggle: () -> Unit) {
    Column(Modifier.fillMaxWidth().background(LocalAppTheme.current.surfaceVariant, MaterialTheme.shapes.medium).padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text("Rellm Subdomain", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        SelectionContainer { Hint("Address: ${subdomain.address ?: "None"}") }
        Hint(subdomain.why)
        if (isAdmin) OutlinedButton(toggle, enabled = busy == null) { Text(if (busy == "subdomain") "Saving…" else subdomain.adminActionTitle) }
    }
}
