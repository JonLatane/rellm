package org.rellm.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.rellm.core.FeedMode
import org.rellm.core.content.EmbedNetwork
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.RellmDataSource

/** Every signed-in account's sessions: this device first, rename or sign out any of them. */
@Composable
fun SessionsPage() {
    val model = LocalModel.current
    val theme = LocalAppTheme.current
    val book by model.accounts.bookFlow.collectAsState()
    val scope = rememberCoroutineScope()
    val accounts = book.rellm.filter { !it.needsPassword }
    var sessions by remember { mutableStateOf<Map<String, List<RellmDataSource.SessionItem>>>(emptyMap()) }
    var error by remember { mutableStateOf<String?>(null) }
    var tick by remember { mutableStateOf(0) }
    var renaming by remember { mutableStateOf<Pair<String, RellmDataSource.SessionItem>?>(null) }
    LaunchedEffect(book.rellm, tick) {
        error = null
        val result = HashMap<String, List<RellmDataSource.SessionItem>>()
        for (a in accounts) try { result[a.id] = model.dataSource(a.host, a.id).sessions() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) }
        sessions = result
    }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Sessions", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        error?.let { ErrorLine(it) { tick++ } }
        if (accounts.isEmpty()) EmptyState("Sign in to manage sessions")
        for (a in accounts) {
            SectionHeader("${a.shownName} · ${a.host}")
            val list = sessions[a.id]
            if (list == null) Loading(Modifier.fillMaxWidth())
            for (s in list.orEmpty()) SourceCard(org.rellm.core.feed.FeedSource(org.rellm.core.feed.SourceKind.RELLM, a.host)) { _ ->
                Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(s.deviceName.ifBlank { "Unnamed device" } + if (s.isThisDevice) " (this device)" else "", fontWeight = FontWeight.SemiBold)
                    s.lastActive?.let { Text("Last active ${timeAgo(it)}", fontSize = 12.sp, color = theme.muted) }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        TextButton({ renaming = a.id to s }) { Text("Rename") }
                        if (!s.isThisDevice) TextButton({ scope.launch { try { model.dataSource(a.host, a.id).signOutSession(s.id); tick++ } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) } } }) { Text("Sign out") }
                    }
                }
            }
            if ((list?.size ?: 0) > 1) OutlinedButton({ scope.launch { try { model.dataSource(a.host, a.id).signOutOtherSessions(); tick++ } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) } } }) { Text("Sign out all other devices") }
        }
    }
    renaming?.let { (accountId, s) ->
        var name by remember(s) { mutableStateOf(s.deviceName) }
        val account = accounts.first { it.id == accountId }
        AlertDialog(
            onDismissRequest = { renaming = null }, title = { Text("Rename device") },
            text = { OutlinedTextField(name, { name = it.take(100) }, singleLine = true) },
            confirmButton = { TextButton({ scope.launch { try { model.dataSource(account.host, account.id).renameSession(if (s.isThisDevice) null else s.id, name); renaming = null; tick++ } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e); renaming = null } } }) { Text("Save") } },
            dismissButton = { TextButton({ renaming = null }) { Text("Cancel") } },
        )
    }
}

/** Reader preferences: the default feed, social embeds, the events layout, and the debug switches. */
@Composable
fun SettingsPage() {
    val model = LocalModel.current
    val prefs = model.prefs
    val branding by model.branding.collectAsState()
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("Settings", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        SectionHeader("Default Posts Feed")
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(prefs.defaultFeed == null, { prefs.chooseDefaultFeed(null) }, label = { Text("Server's (${branding.defaultFeedMode.title})") })
            for (mode in FeedMode.entries) FilterChip(prefs.defaultFeed == mode, { prefs.chooseDefaultFeed(mode) }, label = { Text(mode.title) })
        }
        SectionHeader("Events")
        ToggleRow("Open Events as a calendar", prefs.prefersCalendar) { prefs.choosePrefersCalendar(it) }
        SectionHeader("Embed Social Links")
        for (network in EmbedNetwork.entries) ToggleRow("Embed ${network.title} links", network !in prefs.disabledEmbeds) { prefs.setEmbedEnabled(network, it) }
        SectionHeader("Debug")
        ToggleRow("Show posts linked to custom tabs", prefs.showFeaturedPosts) { prefs.showFeaturedPosts = it }
        ToggleRow("Show Mastodon/Bluesky posts with sensitive media", prefs.showSensitiveMedia) { prefs.showSensitiveMedia = it }
        Text("Debug switches last until the app is closed.", fontSize = 12.sp, color = LocalAppTheme.current.muted)
    }
}

@Composable
fun ToggleRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Switch(checked, onChange)
    }
}
