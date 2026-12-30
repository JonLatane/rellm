package org.rellm.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.FulfillmentNoteItem
import org.rellm.core.feed.FulfillmentThread
import org.rellm.core.feed.SubscriptionItem
import rellm.Market.FulfillmentStatus

private val Green = Color(0xFF2E9B4F)
private val Orange = Color(0xFFE08A1E)
private val Blue = Color(0xFF2F7DE1)
private val Gray = Color(0xFF8A8D94)

private fun stateTint(t: FulfillmentThread) = when (t.state) { SubscriptionItem.State.ACTIVE -> Green; SubscriptionItem.State.CANCELED -> Gray; else -> Orange }
private fun statusTint(t: FulfillmentThread) = when (t.status) { FulfillmentStatus.FULFILLMENT_STATUS_FULFILLED -> Green; FulfillmentStatus.FULFILLMENT_STATUS_IN_PROGRESS -> Blue; else -> Orange }

@Composable
private fun StatusPill(text: String, tint: Color) =
    Text(text, color = tint, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.clip(CircleShape).background(tint.copy(alpha = 0.15f)).padding(horizontal = 7.dp, vertical = 2.dp))

/** One row of the Subscriptions / Fulfillment lists: what was bought, where it stands and the last thing said about it. */
@Composable
fun FulfillmentRow(thread: FulfillmentThread, readerId: String, admin: Boolean, onClick: () -> Unit) {
    val theme = LocalAppTheme.current
    val unread = thread.unreadCount(readerId, admin)
    Column(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(thread.title, Modifier.weight(1f), fontWeight = FontWeight.SemiBold, fontSize = 16.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (unread > 0) Text("$unread", color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.Bold, modifier = Modifier.clip(CircleShape).background(Color(0xFFD32F2F)).padding(horizontal = 7.dp, vertical = 3.dp))
        }
        if (admin) thread.buyer?.let { Text(it.name, fontSize = 14.sp, color = theme.muted) }
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            StatusPill(thread.stateText, stateTint(thread))
            if (thread.isHosting) StatusPill(thread.statusText, statusTint(thread))
        }
        thread.notes.lastOrNull()?.takeIf { it.text.isNotEmpty() }?.let { Text(it.text, fontSize = 14.sp, color = theme.muted, maxLines = 2, overflow = TextOverflow.Ellipsis) }
    }
}

/**
 * A subscription's chat with the host admins. The buyer reads (only admins write); an admin on the Fulfillment tab also writes notes and, for a Rellm
 * hosting order, moves it along (opening one that is awaiting an admin marks it In Progress; "Send and mark as Fulfilled" finishes it) -- the same
 * rules as the web app's Fulfillment tab.
 */
@Composable
fun FulfillmentThreadPage(account: RellmAccount, threadId: String, admin: Boolean, inbox: InboxModel, onBack: () -> Unit) {
    val model = LocalModel.current
    val theme = LocalAppTheme.current
    val scope = rememberCoroutineScope()
    val thread = inbox.thread(threadId, account.id, admin)
    var draft by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var opened by remember(threadId) { mutableStateOf(false) }
    /** Opening or reading the chat failed: offer "Try Again". */
    var needsRetry by remember { mutableStateOf(false) }
    /** A note landed while something else held `busy`: read once that is done. */
    var readPending by remember { mutableStateOf(false) }
    /** The chat is on screen right now (as opposed to `opened`, which only records that it was opened once): only then is a note read. */
    var visible by remember { mutableStateOf(false) }
    val appActive = rememberAppActive()
    val shown = visible && appActive
    val ds = remember(account.id) { model.dataSource(account.host, account.id) }

    fun fail(what: String, cause: Throwable) { error = "$what: ${FeedFailure.message(cause)}"; needsRetry = true }

    /** Moves the reader's marker past what's shown. A note that lands while that is in flight is caught by looking again. Call only while holding `busy`. */
    suspend fun markRead() {
        for (attempt in 0 until 3) {
            readPending = false
            val current = inbox.thread(threadId, account.id, admin)
            if (!shown || current == null || current.unreadCount(account.userId, admin) == 0) return
            try {
                val saved = ds.markFulfillmentNotesRead(current, admin)
                inbox.replace(saved, account.id, admin)
                if (needsRetry) { needsRetry = false; error = null }
            } catch (e: CancellationException) { throw e } catch (e: Exception) { fail("Couldn't mark this chat as read", e); return }
        }
    }

    /** For notes that arrive while the page is open. One that lands while another write holds `busy` is read when that ends. */
    suspend fun readWhileOpen() {
        if (!opened || !shown) return
        if (busy) { readPending = true; return }
        busy = true
        try { markRead() } finally { busy = false }
        // A note that landed during the read asked for another.
        if (readPending && !busy) { readPending = false; readWhileOpen() }
    }

    /** Ends the exclusive section, and starts the read a note asked for while it was held. */
    suspend fun release() {
        busy = false
        if (readPending) { readPending = false; readWhileOpen() }
    }

    /**
     * Opening a chat reads it (the buyer's marker, or the admin's own), and a hosting order still awaiting an admin moves to In Progress -- once per time the
     * page opens. Opening, retrying, reading and sending share the one `busy` guard, so two writes never start from the same copy of the chat.
     */
    suspend fun open() {
        val t = inbox.thread(threadId, account.id, admin)
        if (busy || opened || t == null) return
        busy = true; error = null; needsRetry = false
        try {
            if (admin && t.isHosting && t.status == FulfillmentStatus.FULFILLMENT_STATUS_AWAITING_HOST_ADMIN) {
                inbox.replace(ds.appendFulfillmentNote(t, account.userId, "", FulfillmentStatus.FULFILLMENT_STATUS_IN_PROGRESS), account.id, true)
            }
            opened = true
        } catch (e: CancellationException) { busy = false; throw e } catch (e: Exception) {
            // Not opened: the status didn't change (a dropped connection, or another admin adding a note first). Bring the thread up to date and let the reader try again.
            fail("Couldn't open this order", e)
            busy = false
            inbox.refresh()
            return
        }
        try { markRead() } finally { release() }
    }

    suspend fun send(t: FulfillmentThread, status: FulfillmentStatus) {
        if (busy) return
        val text = draft.trim()
        busy = true; error = null
        try {
            inbox.replace(ds.appendFulfillmentNote(t, account.userId, text, status), account.id, admin)
            draft = ""
            inbox.refresh()
            // Whatever the refresh brought in (another admin's or the buyer's note) is read too.
            if (opened && shown) markRead()
        } catch (e: CancellationException) { throw e } catch (e: Exception) {
            error = FeedFailure.message(e)
            // The note was refused because the chat moved on (another admin wrote first): show it as it is now, keeping the draft, so the next send is against the current history.
            inbox.refresh()
        } finally { release() }
    }

    DisposableEffect(Unit) { visible = true; onDispose { visible = false; readPending = false } }
    LaunchedEffect(threadId) { open() }
    // What came in while the chat was out of view (or before it was shown), and a note that lands while the chat is open, is read as it arrives.
    LaunchedEffect(shown, opened, thread?.notes?.size) { readWhileOpen() }
    val list = rememberLazyListState()
    LaunchedEffect(thread?.notes?.size) { if (thread != null && thread.notes.isNotEmpty()) list.animateScrollToItem(list.layoutInfo.totalItemsCount) }

    Column(Modifier.fillMaxWidth().fillMaxHeight().imePadding()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
            Text(thread?.title ?: "Subscription", Modifier.weight(1f), fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        ReportError(error.takeIf { !needsRetry }) { error = null }
        if (thread == null) { EmptyState("This subscription is gone"); return@Column }
        LazyColumn(Modifier.weight(1f).fillMaxWidth(), state = list, contentPadding = PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            item("header") { Header(thread, admin) }
            if (needsRetry && error != null) item("retry") {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    ErrorLine(error ?: "", Modifier.weight(1f))
                    OutlinedButton({ scope.launch { if (opened) readWhileOpen() else open() } }, enabled = !busy) { Text("Try Again") }
                }
            }
            items(thread.notes, key = { it.id }) { note -> NoteBubble(note, thread, note.userId == account.userId, thread.isHosting) }
            if (thread.notes.isEmpty()) item("none") { Text("No notes yet.", fontSize = 14.sp, color = theme.muted) }
        }
        if (admin) {
            HorizontalDivider()
            Column(Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(draft, { draft = it }, Modifier.weight(1f), placeholder = { Text("Write a note…") }, maxLines = 5)
                    IconButton({ scope.launch { send(thread, thread.status) } }, enabled = !busy && draft.isNotBlank()) {
                        if (busy) CircularProgressIndicator(Modifier.size(20.dp)) else Icon(Icons.AutoMirrored.Filled.Send, "Send note")
                    }
                }
                if (thread.isHosting) OutlinedButton(
                    { scope.launch { send(thread, FulfillmentStatus.FULFILLMENT_STATUS_FULFILLED) } }, Modifier.fillMaxWidth(),
                    enabled = !busy && !(thread.status == FulfillmentStatus.FULFILLMENT_STATUS_FULFILLED && draft.isBlank()),
                ) { Text("Send and mark as Fulfilled") }
            }
        }
    }
}

@Composable
private fun Header(thread: FulfillmentThread, admin: Boolean) {
    val theme = LocalAppTheme.current
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(theme.cardWash).padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            StatusPill(thread.stateText, stateTint(thread))
            if (thread.isHosting) StatusPill(thread.statusText, statusTint(thread))
            Text(thread.price, fontSize = 12.sp, color = theme.muted)
        }
        if (admin) thread.buyer?.let { Text("Bought by ${it.name}", fontSize = 14.sp) }
        thread.renewsAt?.takeIf { thread.state != SubscriptionItem.State.CANCELED }?.let { Text("${if (thread.state == SubscriptionItem.State.ENDS_AT_RENEWAL) "Ends" else "Renews"} ${formatDateTime(it)}", fontSize = 12.sp, color = theme.muted) }
        Text(thread.processHint(admin), fontSize = 13.sp, color = theme.muted)
    }
}

@Composable
private fun NoteBubble(note: FulfillmentNoteItem, thread: FulfillmentThread, mine: Boolean, showStatus: Boolean) {
    val theme = LocalAppTheme.current
    val author = if (mine) "You" else if (note.userId == thread.buyerUserId) (thread.buyer?.name ?: "Buyer") else "Host admin"
    Row(Modifier.fillMaxWidth(), horizontalArrangement = if (mine) Arrangement.End else Arrangement.Start) {
        Column(Modifier.widthIn(max = 300.dp), horizontalAlignment = if (mine) Alignment.End else Alignment.Start, verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(author, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = theme.muted)
            Column(Modifier.clip(RoundedCornerShape(14.dp)).background(if (mine) theme.tint.copy(alpha = 0.18f) else theme.surfaceVariant).padding(10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (note.text.isNotEmpty()) Text(note.text)
                if (showStatus) Text(when (note.status) { FulfillmentStatus.FULFILLMENT_STATUS_FULFILLED -> "Marked Fulfilled"; FulfillmentStatus.FULFILLMENT_STATUS_IN_PROGRESS -> "In progress"; else -> "Awaiting host admin" }, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = theme.muted)
            }
            note.createdAt?.let { Text(formatDateTime(it), fontSize = 10.sp, color = theme.muted) }
        }
    }
}
