package org.rellm.app.ui

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.content.ProfileRef
import org.rellm.core.feed.FeedAuthor
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.FederatedAccountRef
import org.rellm.core.feed.FederatedProfileStatus
import org.rellm.core.feed.FederatedProfiles
import org.rellm.core.feed.FederatedRellmAuthor
import org.rellm.core.feed.SourceKind

/**
 * A Rellm person's linked ("federated") profiles on their profile page: the web app's `UserProfilePage` section. The links are listed
 * (each profile read from its own server, cross-checked: ✓ when it links back, ⚠ when it doesn't), the person's own posts and events can
 * include the linked profiles' (a switch, on by itself once every link checks out), and the owner links and unlinks their other signed-in
 * accounts. The rules (reciprocity, when the switch is on) are the core's [FederatedProfiles].
 */
class FederatedProfilesModel(private val app: AppModel, val host: String, val userId: String) {
    var profiles by mutableStateOf(FederatedProfiles(host, userId))
        private set
    var editing by mutableStateOf(false)
    var busy by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
    /** The links couldn't be read (not "there are none"): the section says so and offers a retry, and the links already shown stay. */
    var loadFailed by mutableStateOf(false)
        private set
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var started = false
    private var generation = 0

    /** The linked profiles the feeds should read along with the person's (nothing until they are loaded and the switch is on). */
    val authors: List<FederatedRellmAuthor> get() = profiles.authors

    /** The signed-in account that *is* this person, if any: the one that may edit the links. */
    val ownAccount: RellmAccount?
        get() = app.accounts.book.rellm.firstOrNull { FederatedProfiles.sameHost(it.host, host) && it.userId == userId && it.enabled && !it.needsPassword }

    /**
     * The reader's other signed-in accounts that could still be linked: not this person's own, not already listed. Switched-off ones too
     * (as on the web): another account on the same server is always off while this one is on.
     */
    val linkableAccounts: List<RellmAccount>
        get() = app.accounts.book.rellm.filter { account ->
            !account.needsPassword &&
                !(FederatedProfiles.sameHost(account.host, host) && account.userId == userId) &&
                profiles.accounts.none { FederatedProfiles.sameHost(it.host, account.host) && it.userId == account.userId }
        }

    fun setIncluded(included: Boolean) { profiles = profiles.copy(choice = included) }

    fun load(force: Boolean = false) { if (!started || force) scope.launch { read() } }

    /** Reads the person's links, then each linked profile from its own server (all at once, each landing as it arrives). */
    private suspend fun read(): Boolean {
        generation++
        val g = generation
        val accounts = try { app.dataSource(host).federatedAccounts(userId) } catch (e: CancellationException) { throw e } catch (e: Exception) {
            // A failed read is not "no links": keep what is shown, say so, and let the next load() (or the retry) ask again.
            if (g == generation) loadFailed = true
            return false
        }
        if (g != generation) return false
        started = true
        loadFailed = false
        // Every linked profile is read again (a link may have been taken away since, and its checkmark -- and the automatic "include" switch --
        // must not outlive it). What is shown meanwhile stays (a refresh doesn't blank it) until the new answer lands.
        val statuses = accounts.associate { it.key to (profiles.statuses[it.key] ?: FederatedProfileStatus.Loading) }
        profiles = profiles.copy(accounts = accounts, statuses = statuses)
        coroutineScope {
            for (account in accounts) launch {
                val status = try {
                    // A link whose host isn't a server address is never asked (and never answered by the app's own server in its place).
                    app.strictDataSource(account.host)?.federatedProfileInfo(account.userId)?.let { FederatedProfileStatus.Loaded(it) } ?: FederatedProfileStatus.Failed
                } catch (e: CancellationException) { throw e } catch (e: Exception) { FederatedProfileStatus.Failed }
                if (g == generation) profiles = profiles.copy(statuses = profiles.statuses + (account.key to status))
            }
        }
        return true
    }

    fun retry() { scope.launch { read() } }

    fun link(account: RellmAccount) = change { it.federate(FederatedAccountRef(account.host, account.userId)) }
    fun unlink(account: FederatedAccountRef) = change { it.defederate(account) }

    /** `FederateProfile`/`DefederateProfile` always act on the *caller's* own profile, so they are sent as this person's account. */
    private fun change(work: suspend (org.rellm.core.feed.RellmDataSource) -> Unit) {
        val account = ownAccount ?: return
        scope.launch {
            busy = true
            error = null
            try {
                work(app.dataSource(host, account.id))
                if (!read()) error = "Saved, but couldn't refresh the list. Try again."
            } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) } finally { busy = false }
        }
    }

    fun close() { scope.coroutineContext[kotlinx.coroutines.Job]?.cancel() }
}

@Composable
fun FederatedProfilesSection(model: FederatedProfilesModel) {
    val theme = LocalAppTheme.current
    val canEdit = model.ownAccount != null
    val profiles = model.profiles
    if (profiles.accounts.isEmpty() && !canEdit && !model.loadFailed) return
    Column(
        Modifier.padding(horizontal = 12.dp).fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(theme.surfaceVariant).padding(14.dp).animateContentSize(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text("Federated Profiles", style = MaterialTheme.typography.titleMedium)
        for (account in profiles.accounts) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(Modifier.weight(1f)) { FederatedEntry(model, account) }
                if (model.editing) IconButton(onClick = { model.unlink(account) }, enabled = !model.busy) { Icon(Icons.Filled.Close, "Unlink ${account.userId}@${account.host}") }
            }
        }
        if (model.loadFailed) ErrorLine("Couldn't load the linked profiles.", onRetry = { model.retry() })
        if (canEdit) FederatedEditControls(model)
        ReportError(model.error) { model.error = null }
        if (profiles.accounts.isNotEmpty()) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Include events and posts from federated profiles", Modifier.weight(1f), fontSize = 14.sp)
                Switch(profiles.isEnabled, { model.setIncluded(it) })
            }
            if (profiles.isEnabled && profiles.hasUnverified) {
                Text("Profiles that don't link back are marked with a warning on their posts and events.", fontSize = 12.sp, color = theme.muted)
            }
        }
    }
}

/** One linked profile: a button to it, in its own server's colors, with its avatar, `username@host`, real name and the cross-check once read -- else just `userId@host`. */
@Composable
private fun FederatedEntry(model: FederatedProfilesModel, account: FederatedAccountRef) {
    val nav = LocalNav.current
    SourceThemed(FeedSource(SourceKind.RELLM, account.host)) {
        val theme = LocalAppTheme.current
        val status = model.profiles.status(account)
        if (status is FederatedProfileStatus.Loaded) {
            val info = status.info
            val linksBack = model.profiles.reciprocated(info)
            Row(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(theme.primary)
                    .clickable { nav.push(Route.Profile(ProfileRef.Rellm(info.username, account.host))) }.padding(8.dp)
                    .semantics { contentDescription = "${info.username} on ${account.host}. " + if (linksBack) "Both profiles link to each other" else "This profile doesn't link back" },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Avatar(info.author, 34.dp)
                Column(Modifier.weight(1f)) {
                    Text("${info.username}@${account.host}", color = theme.onPrimary, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (info.realName.isNotBlank()) Text(info.realName, color = theme.onPrimary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                // ✓ when the linked profile links back, ⚠ when it doesn't (as the web app's `crossCheckBadge`).
                Box(Modifier.clip(CircleShape).background(Color.White.copy(alpha = 0.85f)).padding(3.dp)) {
                    Icon(if (linksBack) Icons.Filled.CheckCircle else Icons.Filled.Warning, null, tint = if (linksBack) Color(0xFF2E7D32) else Color(0xFFEF6C00), modifier = Modifier.size(18.dp))
                }
            }
        } else {
            Row(Modifier.fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (status == FederatedProfileStatus.Loading) CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 2.dp)
                Text("${account.userId}@${account.host}", fontSize = 14.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
private fun FederatedEditControls(model: FederatedProfilesModel) {
    if (!model.editing) { OutlinedButton({ model.editing = true }) { Text("Edit Federated Profiles") }; return }
    val available = model.linkableAccounts
    var selected by remember { mutableStateOf<String?>(null) }
    var open by remember { mutableStateOf(false) }
    if (available.isEmpty()) {
        Text("No other linkable accounts available.", fontSize = 12.sp, color = LocalAppTheme.current.muted)
    } else {
        val chosen = available.firstOrNull { it.id == selected } ?: available.first()
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.weight(1f)) {
                OutlinedButton({ open = true }, Modifier.fillMaxWidth()) { Text("${chosen.username}@${chosen.host}", maxLines = 1, overflow = TextOverflow.Ellipsis) }
                DropdownMenu(open, { open = false }) {
                    for (account in available) DropdownMenuItem(text = { Text("${account.username}@${account.host}") }, onClick = { selected = account.id; open = false })
                }
            }
            Button({ selected = null; model.link(chosen) }, enabled = !model.busy) { Text("Link Account") }
        }
    }
    OutlinedButton({ model.editing = false; model.error = null }) { Text("Done") }
}

// Unverified profiles on cards

/** The linked Rellm profiles (`host/userId`, host lower-cased) whose posts and events are shown on a profile page although they don't link back: their cards carry a warning. */
val LocalUnverifiedAuthors = compositionLocalOf<Set<String>> { emptySet() }

const val UNVERIFIED_TEXT = "Unverified federated profile: this account is linked from this user's profile, but doesn't link back to it, so it may not actually be the same person."

/** The ⚠ on a card by a linked profile that doesn't link back (`Components.FederatedAuthors.withWarningOverlay`). */
@Composable
fun UnverifiedWarning(author: FeedAuthor, modifier: Modifier = Modifier) {
    val unverified = LocalUnverifiedAuthors.current
    if (author.source.kind == SourceKind.RELLM && "${author.source.host.lowercase()}/${author.id}" in unverified) {
        Icon(Icons.Filled.Warning, null, tint = Color(0xFFEF6C00), modifier = modifier.padding(6.dp).size(18.dp).semantics { contentDescription = UNVERIFIED_TEXT })
    }
}
