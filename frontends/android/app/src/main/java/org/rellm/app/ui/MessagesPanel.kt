package org.rellm.app.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.PrimaryTabRow
import androidx.compose.material3.Tab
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.RellmDataSource
import rellm.VisibilityModeration

/** One account's inbox as last read. */
data class AccountInboxView(val accountId: String, val host: String, val name: String, val snapshot: RellmDataSource.InboxSnapshot)

/**
 * The Messages data: each signed-in Rellm account's inbox, read every 30 seconds while the app is open (the server also has a stream; the app polls instead).
 * Feeds the nav bar's badges.
 */
class InboxModel(private val app: AppModel) {
    var inboxes by mutableStateOf<List<AccountInboxView>>(emptyList())
        private set
    var error by mutableStateOf<String?>(null)
        private set
    var loading by mutableStateOf(true)
        private set

    suspend fun refresh() {
        val accounts = app.accounts.book.rellm.filter { it.enabled && !it.needsPassword }
        val result = ArrayList<AccountInboxView>()
        var failure: String? = null
        for (a in accounts) try { result += AccountInboxView(a.id, a.host, a.shownName, app.dataSource(a.host, a.id).inbox()) } catch (e: CancellationException) { throw e } catch (e: Exception) { failure = FeedFailure.message(e) }
        inboxes = result; error = failure; loading = false
        app.badges.value = app.badges.value.copy(
            messages = result.sumOf { it.snapshot.threads.sumOf { t -> t.unreadCount } },
            tags = result.sumOf { it.snapshot.tags.count { t -> t.moderation == VisibilityModeration.Moderation.PENDING } },
        )
    }

    suspend fun run() { while (true) { refresh(); delay(POLL_MS) } }

    companion object { const val POLL_MS = 30_000L }
}

@Composable
fun rememberInbox(): InboxModel {
    val model = LocalModel.current
    return remember { model.pageModel("inbox") { InboxModel(model) } }
}

@Composable
fun MessagesPanel() {
    val inbox = rememberInbox()
    var tab by remember { mutableStateOf(0) }
    var open by remember { mutableStateOf<Pair<AccountInboxView, RellmDataSource.MessageThread>?>(null) }
    val pendingTags = inbox.inboxes.sumOf { it.snapshot.tags.count { t -> t.moderation == VisibilityModeration.Moderation.PENDING } }
    Column(Modifier.fillMaxWidth().height(560.dp)) {
        val current = open
        if (current != null) { ThreadView(current.first, current.second, inbox) { open = null }; return@Column }
        PrimaryTabRow(tab, containerColor = androidx.compose.ui.graphics.Color.Transparent) {
            Tab(tab == 0, { tab = 0 }, text = { Text("Messages") })
            Tab(tab == 1, { tab = 1 }, text = { Text(if (pendingTags > 0) "Tags · $pendingTags" else "Tags") })
        }
        inbox.error?.let { ErrorLine(it) }
        if (inbox.inboxes.isEmpty() && !inbox.loading) EmptyState("Sign in to a Rellm server to see messages")
        if (tab == 0) ThreadList(inbox) { a, t -> open = a to t } else TagList(inbox)
    }
}

@Composable
private fun ThreadList(inbox: InboxModel, onOpen: (AccountInboxView, RellmDataSource.MessageThread) -> Unit) {
    val theme = LocalAppTheme.current
    val rows = inbox.inboxes.flatMap { a -> a.snapshot.threads.map { a to it } }.sortedByDescending { it.second.last.createdAt }
    if (rows.isEmpty() && !inbox.loading && inbox.inboxes.isNotEmpty()) EmptyState("No messages yet")
    LazyColumn(contentPadding = androidx.compose.foundation.layout.PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        items(rows, key = { "${it.first.accountId}/${it.second.id}" }) { (account, thread) ->
            val others = thread.others(account.snapshot.viewerId)
            SourceCard(org.rellm.core.feed.FeedSource(org.rellm.core.feed.SourceKind.RELLM, account.host), onClick = { onOpen(account, thread) }) { _ ->
                Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    others.firstOrNull()?.let { Avatar(it, 40.dp) }
                    Column(Modifier.weight(1f)) {
                        val unread = thread.unreadCount > 0
                        Text(thread.last.subject ?: others.joinToString { it.name }.ifBlank { "Conversation" }, fontWeight = if (unread) FontWeight.Bold else FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(thread.last.rawBody, fontSize = 13.sp, color = theme.muted, maxLines = 2, overflow = TextOverflow.Ellipsis, fontWeight = if (unread) FontWeight.SemiBold else FontWeight.Normal)
                        Text("${account.name} · ${timeAgo(thread.last.createdAt)}", fontSize = 11.sp, color = theme.muted)
                    }
                    if (thread.unreadCount > 0) Text("${thread.unreadCount}", color = theme.onTint, fontSize = 12.sp, modifier = Modifier.clip(CircleShape).background(theme.tint).padding(horizontal = 8.dp, vertical = 2.dp))
                }
            }
        }
    }
}

@Composable
private fun ThreadView(account: AccountInboxView, thread: RellmDataSource.MessageThread, inbox: InboxModel, onBack: () -> Unit) {
    val model = LocalModel.current
    val theme = LocalAppTheme.current
    val scope = rememberCoroutineScope()
    var messages by remember(thread.id) { mutableStateOf(thread.messages) }
    var older by remember(thread.id) { mutableStateOf<RellmDataSource.HistoryCursor?>(null) }
    var reply by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val ds = remember(account.accountId) { model.dataSource(account.host, account.accountId) }
    LaunchedEffect(thread.id) {
        try { val h = ds.messageHistory(thread.id); messages = h.messages; older = h.older } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) }
    }
    // Unread messages become read after being on screen for 3 seconds.
    val unreadIds = messages.filter { !it.read }.map { it.id }
    LaunchedEffect(unreadIds) {
        if (unreadIds.isEmpty()) return@LaunchedEffect
        delay(3000)
        try { ds.markMessages(unreadIds, unread = false); messages = messages.map { if (it.id in unreadIds) it.copy(read = true) else it }; inbox.refresh() } catch (e: CancellationException) { throw e } catch (_: Exception) { }
    }
    val others = thread.others(account.snapshot.viewerId)
    Column(Modifier.fillMaxWidth().height(560.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
            Text(others.joinToString { it.name }.ifBlank { "Conversation" }, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        LazyColumn(Modifier.weight(1f), contentPadding = androidx.compose.foundation.layout.PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            older?.let { cursor -> item { TextButton({ scope.launch { try { val h = ds.messageHistory(thread.id, cursor); messages = (h.messages + messages).distinctBy { it.id }; older = h.older } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) } } }) { Text("Load older messages") } } }
            items(messages, key = { it.id }) { m ->
                val mine = m.sender?.id == account.snapshot.viewerId
                Column(Modifier.fillMaxWidth(), horizontalAlignment = if (mine) Alignment.End else Alignment.Start) {
                    Column(Modifier.clip(RoundedCornerShape(14.dp)).background(if (mine) theme.tint else theme.surfaceVariant).padding(10.dp).then(if (!m.read && !mine) Modifier.clickable { } else Modifier)) {
                        if (!mine) m.sender?.let { Text(it.name, fontSize = 11.sp, fontWeight = FontWeight.Bold, color = theme.muted) }
                        RichText(m.body, rememberRichActions())
                    }
                    Text(timeAgo(m.createdAt) + if (!m.read && !mine) " · unread" else "", fontSize = 10.sp, color = theme.muted, modifier = Modifier.padding(horizontal = 4.dp))
                }
            }
        }
        error?.let { ErrorLine(it) }
        Row(Modifier.padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(reply, { reply = it }, Modifier.weight(1f), placeholder = { Text("Reply") }, maxLines = 4)
            IconButton({
                busy = true; error = null
                scope.launch {
                    try { val sent = ds.sendMessage(others.map { it.id }, thread.last.subject, reply.trim()); messages = messages + sent; reply = ""; inbox.refresh() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) } finally { busy = false }
                }
            }, enabled = !busy && reply.isNotBlank()) { Icon(Icons.AutoMirrored.Filled.Send, "Send") }
        }
    }
}

@Composable
private fun TagList(inbox: InboxModel) {
    val model = LocalModel.current
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    val tags = inbox.inboxes.flatMap { a -> a.snapshot.tags.filter { it.moderation == VisibilityModeration.Moderation.PENDING }.map { a to it } }
    var error by remember { mutableStateOf<String?>(null) }
    if (tags.isEmpty()) EmptyState("No tags waiting", "When someone tags you in a post, you approve it here.")
    error?.let { ErrorLine(it) }
    LazyColumn(contentPadding = androidx.compose.foundation.layout.PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        items(tags, key = { "${it.first.accountId}/${it.second.postId}" }) { (account, tag) ->
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("${tag.taggedBy?.name ?: "Someone"} tagged you", fontWeight = FontWeight.SemiBold)
                tag.post?.let { PostCard(it, onOpen = { nav.closePanel(); nav.push(routeOf(it)) }, compactBlocks = 3, showActions = false) }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    fun answer(approve: Boolean) = scope.launch { try { model.dataSource(account.host, account.accountId).answerTag(tag, approve); inbox.refresh() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) } }
                    Button({ answer(true) }) { Text("Approve") }
                    OutlinedButton({ answer(false) }) { Text("Reject") }
                }
            }
        }
    }
}
