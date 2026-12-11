package org.rellm.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.horizontalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.PrimaryTabRow
import androidx.compose.material3.Switch
import androidx.compose.material3.Tab
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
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
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.core.accounts.AccountBook
import org.rellm.core.accounts.AccountError
import org.rellm.core.accounts.AccountException
import org.rellm.core.accounts.AccountRow
import org.rellm.core.accounts.MastodonAuthRequest
import org.rellm.core.accounts.ServerChip
import org.rellm.core.feed.AccountDetails
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind

/** The sheets over the app: Accounts, Messages, Starred and Create. */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
fun Panels(model: AppModel) {
    val nav = LocalNav.current
    val inbox = rememberInbox()
    val book by model.accounts.bookFlow.collectAsState()
    // The inbox is read in the background so the nav bar's badges stay current.
    LaunchedEffect(book.rellm.map { it.id to (it.enabled && !it.needsPassword) }) { inbox.run() }
    val panel = nav.panel ?: return
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(onDismissRequest = { nav.closePanel() }, sheetState = state, containerColor = LocalAppTheme.current.background, contentColor = LocalAppTheme.current.text) {
        when (panel) {
            Panel.ACCOUNTS -> AccountsPanel()
            Panel.MESSAGES -> MessagesPanel()
            Panel.STARRED -> StarredPanel()
            Panel.CREATE -> CreatePanel()
        }
    }
}

/** The avatars of the accounts that are signed in and switched on, overlapped. */
@Composable
fun AccountsMenuIcon(book: AccountBook, model: AppModel) {
    val rows = book.menuAccounts.take(3)
    Row(horizontalArrangement = Arrangement.spacedBy((-10).dp)) {
        for (row in rows.reversed()) {
            when (row) {
                is AccountRow.Rellm -> book.rellm.firstOrNull { it.id == row.key }?.let { Avatar(it.avatarMediaId?.let { id -> org.rellm.core.ServerEndpoint(it.host)?.mediaUrl(id, "small")?.let(model::authorize) }, it.shownName, 28.dp) }
                is AccountRow.Mastodon -> book.mastodon.firstOrNull { it.id == row.key }?.let { Avatar(it.avatarUrl, it.displayName ?: it.username, 28.dp) }
                is AccountRow.Bluesky -> book.bluesky.firstOrNull { it.id == row.key }?.let { Avatar(it.avatarUrl, it.displayName ?: it.handle, 28.dp) }
            }
        }
    }
}

@Composable
fun AccountsPanel() {
    val model = LocalModel.current
    var tab by remember { mutableStateOf(0) }
    Column(Modifier.fillMaxWidth()) {
        PrimaryTabRow(tab, containerColor = androidx.compose.ui.graphics.Color.Transparent) {
            Tab(tab == 0, { tab = 0 }, text = { Text("Accounts & Servers") })
            Tab(tab == 1, { tab = 1 }, text = { Text("Settings") })
        }
        if (tab == 0) AccountsAndServers() else Column(Modifier.height(560.dp)) { SettingsPage() }
    }
}

@Composable
private fun AccountsAndServers() {
    val model = LocalModel.current
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    val book by model.accounts.bookFlow.collectAsState()
    val scope = rememberCoroutineScope()
    val main = model.endpoint.host
    var error by remember { mutableStateOf<String?>(null) }
    var adding by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        SectionHeader("Servers")
        val chips = book.serverChips(main)
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            for (chip in chips) {
                val source = when (chip) { is ServerChip.Rellm -> FeedSource(SourceKind.RELLM, chip.host); is ServerChip.Mastodon -> FeedSource(SourceKind.MASTODON, chip.host); ServerChip.Bluesky -> FeedSource.BLUESKY }
                val label = when (chip) { is ServerChip.Rellm -> chip.host; is ServerChip.Mastodon -> "Mastodon · ${chip.host}"; ServerChip.Bluesky -> "Bluesky" }
                FilterChip(!book.isPaused(source), { model.accounts.update { it.withServerShown(book.isPaused(source), source) } }, label = { Text(label) })
                IconButton({ book.movingServer(chip.key, -1, main)?.let { b -> model.accounts.update { b } } }, Modifier.size(28.dp)) { Icon(Icons.Filled.ArrowUpward, "Move earlier", Modifier.size(16.dp)) }
                IconButton({ book.movingServer(chip.key, 1, main)?.let { b -> model.accounts.update { b } } }, Modifier.size(28.dp)) { Icon(Icons.Filled.ArrowDownward, "Move later", Modifier.size(16.dp)) }
            }
        }
        HorizontalDivider()
        SectionHeader("Accounts")
        if (book.isEmpty) Text("Not signed in.", color = theme.muted)
        for (row in book.accountRows) AccountRowView(row, book) { error = it }
        error?.let { ErrorLine(it) }
        if (adding) AddAccountForm(onDone = { adding = false }) else Button({ adding = true }, Modifier.fillMaxWidth()) { Text("Add Account") }
        HorizontalDivider()
        OutlinedButton({ nav.closePanel(); nav.push(Route.Sessions) }, Modifier.fillMaxWidth()) { Text("Manage Sessions…") }
        OutlinedButton({ nav.closePanel(); nav.push(Route.MyMedia) }, Modifier.fillMaxWidth()) { Text("My Media") }
    }
}

@Composable
private fun AccountRowView(row: AccountRow, book: AccountBook, onError: (String) -> Unit) {
    val model = LocalModel.current
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    val scope = rememberCoroutineScope()
    var details by remember(row.key) { mutableStateOf<AccountDetails?>(null) }
    var relogin by remember(row.key) { mutableStateOf(false) }
    when (row) {
        is AccountRow.Rellm -> {
            val a = book.rellm.firstOrNull { it.id == row.key } ?: return
            LaunchedEffect(a.id, a.enabled, a.needsPassword) {
                if (a.enabled && !a.needsPassword) details = try { model.dataSource(a.host, a.id).accountDetails() } catch (e: CancellationException) { throw e } catch (_: Exception) { null }
            }
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Avatar(a.avatarMediaId?.let { id -> org.rellm.core.ServerEndpoint(a.host)?.mediaUrl(id, "small")?.let(model::authorize) }, a.shownName, 40.dp)
                    Column(Modifier.weight(1f).let { m -> m }) {
                        Text(a.shownName, fontWeight = FontWeight.SemiBold)
                        Text("@${a.username}@${a.host}", fontSize = 12.sp, color = theme.muted)
                    }
                    Switch(a.enabled, { model.accounts.setEnabled(it, a.id) })
                }
                if (a.needsPassword) Row { Text("Signed out.", color = theme.warning, modifier = Modifier.weight(1f)); TextButton({ relogin = !relogin }) { Text("Sign in again") } }
                if (relogin) RellmSignIn(a.host, a.username, create = false) { relogin = false }
                details?.let { d ->
                    d.storageText?.let { t -> Text(t, fontSize = 12.sp, color = theme.muted); d.storageFraction?.let { LinearProgressIndicator(progress = { it.toFloat() }, Modifier.fillMaxWidth()) } }
                    for (s in d.subscriptions) Text("${s.title} · ${s.price}", fontSize = 12.sp)
                    val granted = d.aiModels.filter { it.granted }
                    if (granted.isNotEmpty()) Text("AI: " + granted.joinToString { it.name }, fontSize = 12.sp, color = theme.muted)
                }
                Row {
                    TextButton({ nav.closePanel(); nav.openProfile(org.rellm.core.content.ProfileRef.Rellm(a.username, a.host), model.endpoint.host) }) { Text("Profile") }
                    TextButton({ nav.closePanel(); nav.push(Route.EditProfile(a.id)) }) { Text("Edit") }
                    TextButton({ scope.launch { try { model.accounts.signOut(a.id) } catch (e: CancellationException) { throw e } catch (e: Exception) { onError(FeedFailure.message(e)) } } }) { Text("Sign out") }
                }
            }
        }
        is AccountRow.Mastodon -> {
            val a = book.mastodon.firstOrNull { it.id == row.key } ?: return
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Avatar(a.avatarUrl, a.displayName ?: a.username, 40.dp)
                Column(Modifier.weight(1f)) { Text(a.displayName ?: a.username, fontWeight = FontWeight.SemiBold); Text(if (a.needsReauth) "Needs signing in again" else a.handle, fontSize = 12.sp, color = theme.muted) }
                Switch(a.enabled, { model.accounts.setEnabled(it, a.id) })
                TextButton({ scope.launch { try { model.accounts.disconnectMastodon(a.id) } catch (e: CancellationException) { throw e } catch (e: Exception) { onError(FeedFailure.message(e)) } } }) { Text("Remove") }
            }
        }
        is AccountRow.Bluesky -> {
            val a = book.bluesky.firstOrNull { it.id == row.key } ?: return
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Avatar(a.avatarUrl, a.displayName ?: a.handle, 40.dp)
                Column(Modifier.weight(1f)) { Text(a.displayName ?: a.handle, fontWeight = FontWeight.SemiBold); Text(if (a.needsReauth) "Needs signing in again" else "@${a.handle}", fontSize = 12.sp, color = theme.muted) }
                Switch(a.enabled, { model.accounts.setEnabled(it, a.id) })
                TextButton({ model.accounts.remove(a.id) }) { Text("Remove") }
            }
        }
    }
}

@Composable
private fun RellmSignIn(initialHost: String?, initialUser: String, create: Boolean, onDone: () -> Unit) {
    val model = LocalModel.current
    val scope = rememberCoroutineScope()
    var host by remember { mutableStateOf(initialHost ?: model.endpoint.host) }
    var user by remember { mutableStateOf(initialUser) }
    var password by remember { mutableStateOf("") }
    var making by remember { mutableStateOf(create) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (initialHost == null) OutlinedTextField(host, { host = it }, label = { Text("Server") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(user, { user = it }, label = { Text("Username") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(password, { password = it }, label = { Text("Password") }, singleLine = true, visualTransformation = PasswordVisualTransformation(), modifier = Modifier.fillMaxWidth())
        error?.let { ErrorLine(it) }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button({
                busy = true; error = null
                scope.launch {
                    try {
                        val endpoint = org.rellm.core.ServerEndpoint(host) ?: throw IllegalArgumentException("That doesn't look like a server address.")
                        if (making) model.accounts.createAccount(endpoint.host, user.trim(), password) else model.accounts.signIn(endpoint.host, user.trim(), password)
                        model.accounts.addServer(endpoint.host)
                        onDone()
                    } catch (e: CancellationException) { throw e } catch (e: AccountException) {
                        error = if (e.error == AccountError.VERIFICATION_REQUIRED) "This account needs verification on the web before it can sign in here." else FeedFailure.message(e)
                    } catch (e: Exception) { error = FeedFailure.message(e) } finally { busy = false }
                }
            }, enabled = !busy && user.isNotBlank() && password.isNotEmpty()) { Text(if (making) "Create Account" else "Sign In") }
            if (initialHost == null) TextButton({ making = !making }) { Text(if (making) "I have an account" else "Create one") }
            TextButton(onDone) { Text("Cancel") }
        }
    }
}

@Composable
private fun AddAccountForm(onDone: () -> Unit) {
    val model = LocalModel.current
    val nav = LocalNav.current
    var kind by remember { mutableStateOf(0) }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        PrimaryTabRow(kind, containerColor = androidx.compose.ui.graphics.Color.Transparent) {
            Tab(kind == 0, { kind = 0 }, text = { Text("Rellm") }); Tab(kind == 1, { kind = 1 }, text = { Text("Mastodon") }); Tab(kind == 2, { kind = 2 }, text = { Text("Bluesky") })
        }
        when (kind) {
            0 -> RellmSignIn(null, "", false, onDone)
            1 -> MastodonForm(onDone)
            else -> BlueskyForm(onDone)
        }
    }
}

@Composable
private fun MastodonForm(onDone: () -> Unit) {
    val model = LocalModel.current
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var instance by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val callback by model.mastodonCallback.collectAsState()
    LaunchedEffect(callback) {
        val uri = callback ?: return@LaunchedEffect
        val pending = model.pageModel("mastodon-auth") { arrayOfNulls<MastodonAuthRequest>(1) }[0] ?: return@LaunchedEffect
        model.consumeMastodonCallback()
        val query = uri.queryParameterNames.associateWith { uri.getQueryParameter(it).orEmpty() }
        try { model.accounts.finishMastodon(pending, query); model.pageModel("mastodon-auth") { arrayOfNulls<MastodonAuthRequest>(1) }[0] = null; onDone() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) }
    }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedTextField(instance, { instance = it }, label = { Text("Instance (e.g. mastodon.social)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        error?.let { ErrorLine(it) }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button({
                busy = true; error = null
                scope.launch {
                    try {
                        val redirect = "${org.rellm.app.BuildConfig.APPLICATION_ID}:/oauth/mastodon"
                        val request = model.accounts.beginMastodon(instance, redirect, model.appName, model.endpoint.origin)
                        model.pageModel("mastodon-auth") { arrayOfNulls<MastodonAuthRequest>(1) }[0] = request
                        nav.externalLink = request.authorizeUrl
                    } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) } finally { busy = false }
                }
            }, enabled = !busy && instance.isNotBlank()) { Text("Continue in Browser") }
            TextButton(onDone) { Text("Cancel") }
        }
    }
}

@Composable
private fun BlueskyForm(onDone: () -> Unit) {
    val model = LocalModel.current
    val scope = rememberCoroutineScope()
    var handle by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedTextField(handle, { handle = it }, label = { Text("Handle (e.g. you.bsky.social)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(password, { password = it }, label = { Text("App Password") }, singleLine = true, visualTransformation = PasswordVisualTransformation(), modifier = Modifier.fillMaxWidth())
        Text("Create an App Password in Bluesky's settings; your main password is never used.", fontSize = 12.sp, color = LocalAppTheme.current.muted)
        error?.let { ErrorLine(it) }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button({
                busy = true; error = null
                scope.launch { try { model.accounts.connectBluesky(handle, password); onDone() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) } finally { busy = false } }
            }, enabled = !busy && handle.isNotBlank() && password.isNotEmpty()) { Text("Connect") }
            TextButton(onDone) { Text("Cancel") }
        }
    }
}
