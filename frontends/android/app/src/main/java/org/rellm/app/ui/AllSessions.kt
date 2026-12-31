package org.rellm.app.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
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
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.core.RpcException
import org.rellm.core.ServerEndpoint
import org.rellm.core.accounts.AccountError
import org.rellm.core.accounts.AccountException
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.RellmDataSource
import org.rellm.core.feed.SessionsOverview
import org.rellm.core.feed.SessionsRefreshInterval
import org.rellm.core.feed.SourceKind

private enum class SessionsTab(val title: String) { MINE("My Sessions"), ADMIN("Admin") }

/**
 * Every signed-in account's sessions on one page: the web app's `/sessions`. "My Sessions" lists each Rellm account -- switched-off ones too,
 * since switching an account off only stops the app using it -- under its avatar and name, each device with when it was last active, renamed or
 * signed out; an admin also gets the "Admin" tab (`GetAccountSessions`, one server at a time). The lists are asked for again every 10 seconds
 * (5 s / 30 s / 1 min selectable, or paused) while the page is on screen, and show what the server says.
 */
@Composable
fun SessionsPage() {
    val app = LocalModel.current
    val theme = LocalAppTheme.current
    val book by app.accounts.bookFlow.collectAsState()
    val adminIds by app.adminAccountIds.collectAsState()
    val accounts = SessionsOverview.accounts(book)
    val admins = SessionsOverview.adminAccounts(book) { it.id in adminIds }
    val isAdmin = admins.isNotEmpty()
    val model = remember { AllSessionsModel(app) }
    var tab by remember { mutableStateOf(SessionsTab.MINE) }
    val shownTab = if (isAdmin) tab else SessionsTab.MINE
    var interval by remember { mutableStateOf(SessionsRefreshInterval.STANDARD) }
    var paused by remember { mutableStateOf(false) }
    // The server the Admin tab shows (when the reader is an admin on several); null = the first one.
    var adminHost by remember { mutableStateOf<String?>(null) }
    val adminAccount = admins.firstOrNull { it.host == adminHost } ?: admins.firstOrNull()
    // The admin listing's accounts that are unfolded (all start folded, as on the web). A server's local user IDs can repeat on the next one, so
    // what was unfolded on one server isn't on another.
    var expanded by remember(adminAccount?.host) { mutableStateOf<Set<String>>(emptySet()) }
    // The reader's own accounts that are folded away (all start open, as on the web).
    var collapsed by remember { mutableStateOf<Set<String>>(emptySet()) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val accountKey = accounts.map { it.id }
    LaunchedEffect(shownTab, interval, paused, accountKey, adminAccount?.id) {
        model.prune(accounts)
        if (paused) return@LaunchedEffect
        // Not while the app is in the background: the page stays built but reads nothing.
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            model.poll(shownTab == SessionsTab.ADMIN, accounts, adminAccount, interval)
        }
    }
    val scope = rememberCoroutineScope()
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (!isAdmin) Text("Sessions", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        else Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (option in SessionsTab.entries) FilterChip(shownTab == option, { tab = option }, label = { Text(option.title) })
        }
        Controls(model, interval, { interval = it }, paused, { paused = !paused })
        if (shownTab == SessionsTab.ADMIN && adminAccount != null) {
            if (admins.size > 1) ServerPicker(admins, adminAccount) { adminHost = it }
            AdminSessionsRows(model.admin(adminAccount), expanded, { scope.launch { model.refresh(true, accounts, adminAccount) } }) { id -> expanded = if (id in expanded) expanded - id else expanded + id }
        } else if (accounts.isEmpty()) {
            Text("No one is signed in.", color = theme.muted)
        } else {
            // (Keyed by account, so the rename dialog stays with the account that opened it when another's section disappears.)
            for (account in accounts) key(account.id) {
                AccountSessionsSection(
                    account, model.card(account), account.id !in collapsed,
                    { collapsed = if (account.id in collapsed) collapsed - account.id else collapsed + account.id },
                ) { scope.launch { model.refresh(false, accounts, adminAccount) } }
            }
        }
    }
}

/** How often the page refreshes, and pause/resume. The spinner is always laid out and only fades, so it never shifts the rest. */
@Composable
private fun Controls(model: AllSessionsModel, interval: SessionsRefreshInterval, onInterval: (SessionsRefreshInterval) -> Unit, paused: Boolean, togglePaused: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val spinner by animateFloatAsState(if (model.refreshing) 1f else 0f, label = "sessions-refreshing")
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        CircularProgressIndicator(Modifier.size(18.dp).alpha(spinner).semantics { contentDescription = if (model.refreshing) "Refreshing" else "" }, strokeWidth = 2.dp)
        androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
        androidx.compose.foundation.layout.Box {
            OutlinedButton({ menu = true }) { Text(interval.label, fontSize = 13.sp) }
            DropdownMenu(menu, { menu = false }) {
                for (option in SessionsRefreshInterval.entries) DropdownMenuItem(text = { Text(option.label) }, onClick = { menu = false; onInterval(option) })
            }
        }
        IconButton(togglePaused) { Icon(if (paused) Icons.Filled.PlayArrow else Icons.Filled.Pause, if (paused) "Resume refreshing" else "Pause refreshing") }
    }
}

@Composable
private fun ServerPicker(admins: List<RellmAccount>, selected: RellmAccount, onPick: (String) -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (admin in admins) FilterChip(admin.host == selected.host, { onPick(admin.host) }, label = { Text(admin.host) })
    }
}

/** One account's card: its avatar and name, folding open to its devices as the Admin tab's accounts do, with the rename dialog for them. */
@Composable
private fun AccountSessionsSection(account: RellmAccount, model: SessionsModel, unfolded: Boolean, toggle: () -> Unit, refresh: () -> Unit) {
    val app = LocalModel.current
    val theme = LocalAppTheme.current
    val scope = rememberCoroutineScope()
    var renaming by remember { mutableStateOf<RellmDataSource.SessionItem?>(null) }
    val avatar = account.avatarMediaId?.let { ServerEndpoint(account.host)?.mediaUrl(it, "small") }?.let { app.authorize(it) }
    val items = model.items
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            Modifier.fillMaxWidth().clickable(onClickLabel = if (unfolded) "Collapse" else "Expand", onClick = toggle).padding(vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Avatar(avatar, account.shownName, 32.dp)
            Column {
                Text(account.shownName, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text("@${account.username}@${account.host}" + if (account.enabled) "" else " · switched off", fontSize = 12.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val count = items?.let { if (it.size == 1) "1 session" else "${it.size} sessions" }
                Text(listOfNotNull(count, if (unfolded) "▲" else "▼").joinToString(" "), fontSize = 12.sp, color = theme.muted)
            }
        }
        ReportError(model.refused) { model.refused = null }
        if (!unfolded) return@Column
        model.error?.let { ErrorLine(it, onRetry = refresh) }
        if (items == null && model.error == null) Loading(Modifier.fillMaxWidth())
        // The inactive ones are last anyway: the button that signs them out stands above the first of them.
        val now = java.time.Instant.now()
        val firstInactive = items?.firstOrNull { it.isInactive(now) }
        for (s in items.orEmpty()) {
            if (s == firstInactive) {
                OutlinedButton({ scope.launch { model.signOutInactive() } }, enabled = !model.signingOutInactive) { Text("Sign Out Sessions Inactive For A Month") }
            }
            SourceCard(FeedSource(SourceKind.RELLM, account.host)) { _ ->
                Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(s.deviceName.ifBlank { "Unnamed device" } + if (s.isThisDevice) " (this device)" else "", fontWeight = FontWeight.SemiBold)
                    s.lastActive?.let { Text("Last active ${timeAgo(it)}", fontSize = 12.sp, color = theme.muted) }
                    org.rellm.core.feed.SessionPush.summary(s.push)?.let { Text(it, fontSize = 12.sp, color = theme.muted) }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        TextButton({ renaming = s }) { Text("Rename") }
                        if (!s.isThisDevice) TextButton({ scope.launch { model.signOut(s) } }) { Text("Sign out") }
                    }
                }
            }
        }
        if ((items?.size ?: 0) > 1) OutlinedButton({ scope.launch { model.signOutOthers() } }) { Text("Sign out all other devices") }
    }
    renaming?.let { s ->
        var name by remember(s) { mutableStateOf(s.deviceName) }
        AlertDialog(
            onDismissRequest = { renaming = null }, title = { Text("Rename device") },
            text = { OutlinedTextField(name, { name = it.take(100) }, singleLine = true) },
            confirmButton = { TextButton({ val target = s; renaming = null; scope.launch { model.rename(target, name) } }) { Text("Save") } },
            dismissButton = { TextButton({ renaming = null }) { Text("Cancel") } },
        )
    }
}

/** The admin listing's rows (observing the model, so each poll redraws them). */
@Composable
private fun AdminSessionsRows(model: AdminSessionsModel, expanded: Set<String>, retry: () -> Unit, toggle: (String) -> Unit) {
    val theme = LocalAppTheme.current
    SectionHeader(model.account.host)
    model.error?.let { ErrorLine(it, onRetry = retry) }
    val current = model.listing
    if (current == null) { if (model.error == null) Loading(Modifier.fillMaxWidth()); return }
    if (current.accounts.isEmpty()) Text("No one is signed in.", color = theme.muted)
    for (entry in current.accounts) {
        val unfolded = entry.id in expanded
        Column(Modifier.fillMaxWidth().clickable { toggle(entry.id) }.padding(vertical = 6.dp)) {
            Text(entry.author.handle.ifEmpty { entry.author.name }, fontWeight = FontWeight.SemiBold, maxLines = 1)
            Text(
                (if (entry.sessions.size == 1) "1 session" else "${entry.sessions.size} sessions") + (entry.lastActive?.let { " · ${timeAgo(it)}" } ?: "") + if (unfolded) " ▲" else " ▼",
                fontSize = 12.sp, color = theme.muted,
            )
            if (unfolded) for (s in entry.sessions) Column(Modifier.padding(start = 12.dp, top = 6.dp)) {
                Text(s.deviceName.ifBlank { "Unnamed device" } + if (s.isThisDevice) " (this device)" else "", fontSize = 14.sp, fontWeight = FontWeight.Medium)
                s.lastActive?.let { Text("Last active ${timeAgo(it)}", fontSize = 12.sp, color = theme.muted) }
                org.rellm.core.feed.SessionPush.summary(s.push)?.let { Text(it, fontSize = 12.sp, color = theme.muted) }
            }
        }
    }
    if (current.hasMore) Text("Only the 100 most recently active accounts are shown.", fontSize = 12.sp, color = theme.muted)
}

/** One account's own devices. Acts as exactly that account -- switched off or not: its devices stay signed in either way, and are the reader's to manage. */
@Stable
class SessionsModel(private val app: AppModel, val account: RellmAccount) {
    var items by mutableStateOf<List<RellmDataSource.SessionItem>?>(null)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    private var sequence = 0

    private fun data() = app.dataSource(account.host, account.id, includesSwitchedOff = true)

    /** Counts reads, so only the newest one's answer (or failure) is shown: a slower, older poll never lands over a refresh. */
    suspend fun load() {
        val mine = ++sequence
        try {
            val latest = data().sessions()
            // A read whose coroutine was cancelled (paused, the page left) after the reply arrived must not publish it.
            if (mine != sequence || !currentCoroutineContext().isActive) return
            if (latest != items) items = latest
            error = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (mine != sequence) return
            error = FeedFailure.message(e)
        }
    }

    /** What the last rename or sign-out was refused for (apart from [error], which the next successful read clears). */
    var refused by mutableStateOf<String?>(null)

    suspend fun rename(item: RellmDataSource.SessionItem, name: String) = write { data().renameSession(if (item.isThisDevice) null else item.id, name) }
    suspend fun signOut(item: RellmDataSource.SessionItem) = write { data().signOutSession(item.id) }
    suspend fun signOutOthers() = write { data().signOutOtherSessions() }

    /** The inactive devices are being signed out, one after another: the button waits. */
    var signingOutInactive by mutableStateOf(false)
        private set

    suspend fun signOutInactive() {
        if (signingOutInactive) return
        signingOutInactive = true
        try { write { data().signOutInactiveSessions() } } finally { signingOutInactive = false }
    }

    private suspend fun write(work: suspend () -> Unit) {
        refused = null
        try { work() } catch (e: CancellationException) { throw e } catch (e: Exception) { refused = FeedFailure.message(e) }
        // After a failure too: some of several devices may have been signed out before it.
        load()
    }
}

/** An admin's view of every account with sessions on [account]'s server (`GetAccountSessions`, read-only). */
@Stable
class AdminSessionsModel(private val app: AppModel, val account: RellmAccount) {
    var listing by mutableStateOf<RellmDataSource.AccountSessionsListing?>(null)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    private var sequence = 0

    suspend fun load() {
        val mine = ++sequence
        try {
            val latest = app.dataSource(account.host, account.id).accountSessions()
            if (mine != sequence || !currentCoroutineContext().isActive) return
            listing = latest
            error = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (mine != sequence) return
            error = FeedFailure.message(e)
            // Access taken away (not a hiccup): what was privileged is no longer shown.
            if ((e as? RpcException)?.isPermissionDenial == true) { listing = null; app.forgetAdminStatus(account) }
            if ((e as? AccountException)?.error == AccountError.SESSION_ENDED) listing = null
        }
    }
}

/** The page's models: one [SessionsModel] per account and one [AdminSessionsModel] per account that asks as an admin, kept while the page is up so a poll updates what is on screen. */
@Stable
class AllSessionsModel(private val app: AppModel) {
    var refreshing by mutableStateOf(false)
        private set
    private val cards = HashMap<String, SessionsModel>()
    private val admins = HashMap<String, AdminSessionsModel>()
    /** Reads in flight, so the spinner stays up until the last one is done. */
    private var inFlight = 0

    fun card(account: RellmAccount): SessionsModel = cards.getOrPut(account.id) { SessionsModel(app, account) }

    // Per account, not per server: the first eligible admin on a server can change, and a model pins the account it acts as.
    fun admin(account: RellmAccount): AdminSessionsModel = admins.getOrPut(account.id) { AdminSessionsModel(app, account) }

    /** Forgets the models of accounts that are gone (signed out, session ended), so a later sign-in starts from the server. */
    fun prune(accounts: List<RellmAccount>) {
        val ids = accounts.map { it.id }.toSet()
        cards.keys.retainAll(ids)
        admins.keys.retainAll(ids)
    }

    /** Reads what the tab shows now (every account's devices, or the admin server's accounts), each in a coroutine of its own so a slow server doesn't hold up the others. */
    suspend fun refresh(admin: Boolean, accounts: List<RellmAccount>, adminAccount: RellmAccount?) {
        val loads: List<suspend () -> Unit> =
            if (admin) listOfNotNull(adminAccount?.let { a -> { admin(a).load() } }) else accounts.map { a -> { card(a).load() } }
        if (loads.isEmpty()) return
        inFlight++
        refreshing = true
        try {
            coroutineScope { for (load in loads) launch { load() } }
        } finally {
            inFlight--
            if (inFlight == 0) refreshing = false
        }
    }

    /** Reads now and then every [interval] until cancelled. */
    suspend fun poll(admin: Boolean, accounts: List<RellmAccount>, adminAccount: RellmAccount?, interval: SessionsRefreshInterval) {
        while (true) {
            refresh(admin, accounts, adminAccount)
            delay(interval.seconds * 1000L)
            currentCoroutineContext().ensureActive()
        }
    }
}
