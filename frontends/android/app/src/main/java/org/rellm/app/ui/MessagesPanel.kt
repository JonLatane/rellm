package org.rellm.app.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Drafts
import androidx.compose.material.icons.filled.MarkEmailUnread
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.withFrameNanos
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.launch
import org.rellm.core.accounts.NotificationTarget
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.RellmDataSource.MessageItem
import org.rellm.core.feed.RellmDataSource.MessageThread
import org.rellm.core.feed.RellmDataSource.TagItem
import rellm.VisibilityModeration
import kotlin.math.abs
import kotlin.math.roundToInt

@Composable
fun rememberInbox(): InboxModel {
    val model = LocalModel.current
    return remember { model.pageModel("inbox") { InboxModel(model) } }
}

/** Tracks whether the app is in front of the reader (resumed): nothing is read, and the inbox isn't polled, while it is not. */
@Composable
fun rememberAppActive(): Boolean {
    val owner = LocalLifecycleOwner.current
    var active by remember { mutableStateOf(owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) }
    DisposableEffect(owner) {
        val observer = LifecycleEventObserver { _, _ -> active = owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED) }
        owner.lifecycle.addObserver(observer)
        onDispose { owner.lifecycle.removeObserver(observer) }
    }
    return active
}

enum class MessagesTab(val title: String) { MESSAGES("Messages"), TAGS("Tags"), SUBSCRIPTIONS("Subscriptions"), FULFILLMENT("Fulfillment") }

private sealed interface OpenThread {
    data class Conversation(val accountId: String, val threadId: String) : OpenThread
    data class Chat(val accountId: String, val threadId: String, val admin: Boolean) : OpenThread
}

/** The Messages panel: conversations, tags waiting for approval, and -- for those who have any -- the Subscriptions and Fulfillment chats. */
@Composable
fun MessagesPanel() {
    val inbox = rememberInbox()
    val model = LocalModel.current
    val nav = LocalNav.current
    var tab by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(MessagesTab.MESSAGES) }
    var open by remember { mutableStateOf<OpenThread?>(null) }
    // A conversation a tapped notification opened over the page the reader was on: its back arrow returns there, not to a list they never saw.
    var backCloses by remember { mutableStateOf(false) }
    val back: () -> Unit = { if (backCloses) { nav.closePanel() } else { open = null } }
    val active = rememberAppActive()
    LaunchedEffect(active) { inbox.isActive = active; if (active) inbox.refresh() }
    LaunchedEffect(Unit) { inbox.refresh() }
    // A tapped notification: its conversation, as the account it was sent to (`NotificationTarget.account`). Held while the inboxes that
    // could say whose it is are still loading.
    val target = nav.messagesTarget
    // What each account's server calls itself, asked before a tap is given up on.
    var serversAsked by remember(target) { mutableStateOf(false) }
    LaunchedEffect(target, inbox.accounts.map { it.host }) {
        if (target == null || inbox.accounts.isEmpty()) return@LaunchedEffect
        serversAsked = false
        model.refreshBrandings(inbox.accounts.map { it.host })
        serversAsked = true
    }
    LaunchedEffect(target, inbox.accounts.map { it.id }, inbox.snapshots, inbox.failed, serversAsked) {
        val asked = target ?: return@LaunchedEffect
        val wanted = asked.conversation
        val accounts = inbox.accounts
        if (accounts.isEmpty()) return@LaunchedEffect
        val account = asked.account(accounts, { it.host }, { it.userId }, { model.brandingOf(it.host)?.frontendHost }) { a ->
            when (wanted) {
                is NotificationTarget.Conversation.Messages -> inbox.messageThread(wanted.groupId, a.id) != null
                is NotificationTarget.Conversation.Subscription -> inbox.thread(wanted.id, a.id, wanted.admin) != null
            }
        }
        if (account == null && !serversAsked && accounts.any { !it.host.equals(asked.host, ignoreCase = true) }) return@LaunchedEffect
        if (account == null && accounts.any { it.id !in inbox.snapshots && it.id !in inbox.failed }) return@LaunchedEffect
        nav.messagesTarget = null
        // (A second notification tapped while the first one's conversation is still open keeps its way back.)
        if (account != null) backCloses = nav.messagesTargetOpensPanel || (backCloses && open != null)
        if (account != null) open = when (wanted) {
            is NotificationTarget.Conversation.Messages -> OpenThread.Conversation(account.id, wanted.groupId)
            is NotificationTarget.Conversation.Subscription -> OpenThread.Chat(account.id, wanted.id, wanted.admin)
        }
    }
    Column(Modifier.fillMaxWidth().fillMaxHeight(0.92f)) {
        when (val o = open) {
            // (Keyed: a tapped notification can show the same group as another account, which starts from its own read state.)
            is OpenThread.Conversation -> key(o) {
                val account = model.accounts.book.rellm.firstOrNull { it.id == o.accountId }
                // The inbox holds only the newest messages: an older conversation a notification names is read by its own history.
                var fetched by remember(o) { mutableStateOf<MessageThread?>(null) }
                val held = inbox.messageThread(o.threadId, o.accountId)
                LaunchedEffect(o, held == null) {
                    if (held != null || account == null) return@LaunchedEffect
                    fetched = try {
                        MessageThread.group(model.dataSource(account.host, account.id).messageHistory(o.threadId).messages).firstOrNull { it.id == o.threadId }
                    } catch (e: CancellationException) { throw e } catch (_: Exception) { null }
                }
                val thread = held ?: fetched
                if (account != null && thread != null) { MessageThreadPage(account, thread, inbox, onBack = back) }
                // (A notification can arrive ahead of the inbox: wait for it.)
                else if (account != null) AwaitedConversation(o, inbox, onBack = back, onGiveUp = { open = null })
                else open = null
            }
            // (Keyed: a tapped notification can swap one chat for another, and each keeps its own draft and sends.)
            is OpenThread.Chat -> key(o) {
                val account = model.accounts.book.rellm.firstOrNull { it.id == o.accountId }
                // (The chat page reads the chat as it opens, so it is built once the chat is loaded -- and stays built.)
                var found by remember { mutableStateOf(false) }
                if (account != null && (found || inbox.thread(o.threadId, o.accountId, o.admin) != null)) {
                    found = true
                    FulfillmentThreadPage(account, o.threadId, o.admin, inbox, onBack = back)
                } else if (account != null) {
                    AwaitedConversation(o, inbox, onBack = back, onGiveUp = { open = null })
                } else {
                    open = null
                }
            }
            null -> {}
        }
        if (open == null) MessagesContent(inbox, tab, { nav.messagesTarget = null; tab = it }, { nav.messagesTarget = null; backCloses = false; open = it })
    }
}

/** A spinner while the inbox may still bring the conversation, then back to the list. */
@Composable
private fun AwaitedConversation(key: Any, inbox: InboxModel, onBack: () -> Unit, onGiveUp: () -> Unit) {
    val giveUp by rememberUpdatedState(onGiveUp)
    LaunchedEffect(key) { inbox.refresh(force = true); delay(8000); giveUp() }
    Column(Modifier.fillMaxWidth()) {
        IconButton(onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
        Box(Modifier.fillMaxWidth().padding(32.dp), Alignment.Center) { CircularProgressIndicator(Modifier.size(24.dp)) }
    }
}

@Composable
private fun MessagesContent(inbox: InboxModel, tab: MessagesTab, setTab: (MessagesTab) -> Unit, open: (OpenThread) -> Unit) {
    val nav = LocalNav.current
    val accounts = inbox.accounts
    if (accounts.isEmpty()) {
        Column(Modifier.fillMaxWidth().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            EmptyState("Sign in to see your messages")
            Button({ nav.open(Panel.ACCOUNTS) }) { Text("Open Accounts") }
        }
        return
    }
    val shownTabs = MessagesTab.entries.filter { t -> when (t) { MessagesTab.SUBSCRIPTIONS -> inbox.hasSubscriptions; MessagesTab.FULFILLMENT -> inbox.hasFulfillment; else -> true } }
    val shown = if (tab in shownTabs) tab else MessagesTab.MESSAGES
    fun count(t: MessagesTab) = when (t) {
        MessagesTab.MESSAGES -> inbox.unreadMessages; MessagesTab.TAGS -> inbox.pendingTags
        MessagesTab.SUBSCRIPTIONS -> inbox.unreadSubscriptionNotes; MessagesTab.FULFILLMENT -> inbox.unreadFulfillmentNotes
    }
    val scope = rememberCoroutineScope()
    Column(Modifier.fillMaxWidth()) {
        TabChipRow(shownTabs, shown, ::count, setTab, Modifier.padding(vertical = 6.dp))
        if (shown == MessagesTab.MESSAGES) TextButton({ nav.compose(ComposerRequest.Message()) }, Modifier.padding(horizontal = 8.dp)) { Icon(Icons.Filled.Edit, null, Modifier.size(16.dp)); Text("  New Message") }
        PullToRefreshBox(inbox.loading, { scope.launch { inbox.refresh(force = true) } }, Modifier.weight(1f)) {
            // Fulfillment is the admin accounts' tab: another account's orders don't make a plain account's section an (empty) queue.
            val onTab = accounts.filter { a ->
                val s = inbox.snapshots[a.id]
                shown != MessagesTab.FULFILLMENT || s == null || s.isAdmin == true || s.fulfillment.isNotEmpty()
            }
            LazyColumn(Modifier.fillMaxWidth(), contentPadding = PaddingValues(bottom = 16.dp)) {
                for (account in onTab) {
                    // (No header at all with one account: an empty one still leaves a wide gap above the rows.)
                    if (accounts.size > 1) item("h-${account.id}") { SectionHeader("${account.shownName} · ${account.host}", Modifier.padding(horizontal = 16.dp)) }
                    val snapshot = inbox.snapshots[account.id]
                    when {
                        snapshot == null && account.id in inbox.failed -> item("f-${account.id}") { ErrorLine("Couldn't load. Pull down to try again.", Modifier.padding(16.dp)) }
                        snapshot == null -> item("l-${account.id}") { Box(Modifier.fillMaxWidth().padding(16.dp), Alignment.Center) { CircularProgressIndicator(Modifier.size(24.dp)) } }
                        shown == MessagesTab.MESSAGES -> if (snapshot.threads.isEmpty()) item("e-${account.id}") { Muted("No messages yet") } else items(snapshot.threads, key = { "t-${account.id}/${it.id}" }) { thread ->
                            ThreadRow(thread, account.userId) { open(OpenThread.Conversation(account.id, thread.id)) }
                            HorizontalDivider(Modifier.padding(start = 70.dp))
                        }
                        shown == MessagesTab.TAGS -> {
                            item("friend-${account.id}") { FriendTagSetting(account, snapshot.friendTagModeration, inbox) }
                            if (snapshot.tags.isEmpty()) item("e-${account.id}") { Muted("No tags") } else items(snapshot.tags, key = { "g-${account.id}/${it.postId}/${it.taggedUser.id}" }) { TagRow(it, account, inbox); HorizontalDivider() }
                        }
                        shown == MessagesTab.SUBSCRIPTIONS -> chatRows(snapshot.subscriptions, account, false, "No subscriptions", open)
                        else -> chatRows(snapshot.fulfillment, account, true, "No subscriptions to fulfill", open)
                    }
                }
            }
        }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.chatRows(threads: List<org.rellm.core.feed.FulfillmentThread>, account: RellmAccount, admin: Boolean, empty: String, open: (OpenThread) -> Unit) {
    if (threads.isEmpty()) item("e-${account.id}-$admin") { Muted(empty) }
    else items(threads, key = { "c-${account.id}/$admin/${it.id}" }) { thread ->
        FulfillmentRow(thread, account.userId, admin) { open(OpenThread.Chat(account.id, thread.id, admin)) }
        HorizontalDivider()
    }
}

@Composable
private fun Muted(text: String) = Text(text, color = LocalAppTheme.current.muted, modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp))

/**
 * The tabs as chips in a row that scrolls sideways when they don't all fit. The edge with more behind it fades out -- so a tab cut off at the
 * right (Fulfillment, for an admin) reads as "scroll for more" -- and the selected chip is scrolled into view.
 */
@Composable
private fun TabChipRow(tabs: List<MessagesTab>, selected: MessagesTab, count: (MessagesTab) -> Int, select: (MessagesTab) -> Unit, modifier: Modifier = Modifier) {
    val scroll = rememberScrollState()
    val fade = with(LocalDensity.current) { 36.dp.toPx() }
    val offsets = remember { mutableMapOf<MessagesTab, Int>() }
    LaunchedEffect(selected) { offsets[selected]?.let { scroll.animateScrollTo((it - 80).coerceAtLeast(0)) } }
    Row(
        modifier.fillMaxWidth()
            .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
            .drawWithContent {
                drawContent()
                val left = if (scroll.value > 4) 0f else 1f
                val right = if (scroll.value < scroll.maxValue - 4) 0f else 1f
                drawRect(Brush.horizontalGradient(listOf(Color.Black.copy(alpha = left), Color.Black), startX = 0f, endX = fade), size = androidx.compose.ui.geometry.Size(fade, size.height), blendMode = BlendMode.DstIn)
                drawRect(Brush.horizontalGradient(listOf(Color.Black, Color.Black.copy(alpha = right)), startX = size.width - fade, endX = size.width), topLeft = Offset(size.width - fade, 0f), size = androidx.compose.ui.geometry.Size(fade, size.height), blendMode = BlendMode.DstIn)
            }
            .horizontalScroll(scroll).padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        for (t in tabs) Box(Modifier.reportX { offsets[t] = it }) { MessagesTabChip(t, t == selected, count(t)) { select(t) } }
    }
}

private fun Modifier.reportX(report: (Int) -> Unit): Modifier = this.then(Modifier.onGloballyPositioned { report(it.positionInParent().x.roundToInt()) })

/** One tab of the Messages panel: its name and what is waiting in it. */
@Composable
private fun MessagesTabChip(tab: MessagesTab, selected: Boolean, count: Int, onClick: () -> Unit) {
    val theme = LocalAppTheme.current
    val container by animateColorAsState(if (selected) theme.primary else theme.muted.copy(alpha = 0.14f), label = "tab")
    val content = if (selected) theme.onPrimary else theme.text
    Row(
        Modifier.clip(RoundedCornerShape(10.dp)).background(container).clickable(onClick = onClick).padding(horizontal = 11.dp, vertical = 6.dp)
            .semantics { stateDescription = if (count > 0) "$count waiting" else "" },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(tab.title, color = content, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 1)
        if (count > 0) Text("$count", color = content, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.clip(CircleShape).background(if (selected) theme.onPrimary.copy(alpha = 0.25f) else theme.tint.copy(alpha = 0.2f)).padding(horizontal = 6.dp, vertical = 1.dp))
    }
}

@Composable
private fun ThreadRow(thread: MessageThread, viewerId: String, onClick: () -> Unit) {
    val theme = LocalAppTheme.current
    val others = thread.others(viewerId)
    val unread = thread.unreadCount > 0
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        others.firstOrNull()?.let { Avatar(it, 42.dp) } ?: Avatar(null, "?", 42.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(others.joinToString { it.name }.ifBlank { "Conversation" }, Modifier.weight(1f), fontWeight = if (unread) FontWeight.ExtraBold else FontWeight.SemiBold, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(timeAgo(thread.last.createdAt), fontSize = 11.sp, color = theme.muted)
            }
            thread.subject?.let { Text(it, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis) }
            Text(thread.last.rawBody, fontSize = 14.sp, color = if (unread) theme.text else theme.muted, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        if (unread) Text("${thread.unreadCount}", color = theme.onAccentAnchor, fontSize = 12.sp, fontWeight = FontWeight.Bold, modifier = Modifier.clip(CircleShape).background(theme.accentAnchor).padding(horizontal = 7.dp, vertical = 3.dp).semantics { contentDescription = "${thread.unreadCount} unread" })
    }
}

/** A conversation: its messages, newest at the bottom, and a box to reply. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun MessageThreadPage(account: RellmAccount, thread: MessageThread, inbox: InboxModel, onBack: () -> Unit) {
    val model = LocalModel.current
    val theme = LocalAppTheme.current
    val scope = rememberCoroutineScope()
    val thread0 = remember(thread.id) { thread }
    val tm = remember(thread.id, account.id) { ThreadModel(model, inbox, account, thread0, scope) }
    val active = rememberAppActive()
    // (Keyed: a tapped notification can swap the conversation under the page, and a draft stays with its own.)
    var reply by remember(thread.id, account.id) { mutableStateOf("") }
    var sending by remember(thread.id, account.id) { mutableStateOf(false) }
    var error by remember(thread.id, account.id) { mutableStateOf<String?>(null) }
    val list = rememberLazyListState()
    val others = thread.others(account.userId)
    LaunchedEffect(tm) { tm.load() }
    // The stream says something in this conversation changed (a new message, one read on another device): read it again, once, after a beat
    // (a read mark the thread already shows isn't a change).
    LaunchedEffect(tm) {
        inbox.messageChanges.filter { it.accountId == account.id && (it.groupId == null || it.groupId == thread.id) }
            .filter { change -> tm.messages.firstOrNull { it.id == change.messageId }?.let { it.read != change.read } ?: true }
            .collectLatest { delay(400); tm.load(force = true) }
    }
    // Nothing is read while the app isn't in front of the reader; messages still on screen start their time again.
    LaunchedEffect(active) { tm.setActive(active) }
    DisposableEffect(tm) { onDispose { tm.setActive(false) } }
    // A conversation sits at the bottom, as in any chat: a short one hugs the reply box (the list's arrangement below) and a long one opens at its
    // newest message. It follows a new newest message -- not the count, which older messages loaded above would change too -- but only when there is
    // something to scroll: scrolling a conversation that fits "to the bottom" moved the content away from its anchor until the first touch.
    LaunchedEffect(tm.messages.lastOrNull()?.id) {
        if (tm.messages.isEmpty()) return@LaunchedEffect
        // The new message is laid out a frame or two after this effect starts: judge "is there anything to scroll" on that layout, not the old one.
        withFrameNanos { }
        withFrameNanos { }
        if (list.canScrollBackward || list.canScrollForward) list.animateScrollToItem(list.layoutInfo.totalItemsCount)
    }
    // The history usually ends in the very message the inbox preview already showed, so the newest id doesn't change when it lands above it: land on the
    // newest message once it first loads.
    LaunchedEffect(tm.loadedHistory) { if (tm.loadedHistory && tm.messages.isNotEmpty()) list.scrollToItem(list.layoutInfo.totalItemsCount) }

    Column(Modifier.fillMaxWidth().fillMaxHeight().imePadding()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
            Text(others.joinToString { it.name }.ifBlank { "Conversation" }, Modifier.weight(1f), fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        LazyColumn(Modifier.weight(1f).fillMaxWidth(), state = list, contentPadding = PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp, Alignment.Bottom)) {
            if (tm.loading && tm.messages.isEmpty()) item("loading") { Box(Modifier.fillMaxWidth(), Alignment.Center) { CircularProgressIndicator(Modifier.size(24.dp)) } }
            // The history is read in pages and may be longer than the first ones: say so and offer the rest.
            if (tm.hasOlder) item("older") {
                Box(Modifier.fillMaxWidth(), Alignment.Center) {
                    OutlinedButton({ scope.launch { tm.loadOlder() } }, enabled = !tm.loadingOlder) { if (tm.loadingOlder) CircularProgressIndicator(Modifier.size(18.dp)) else Text("Load older messages") }
                }
            }
            items(tm.messages, key = { it.id }) { message ->
                val mine = message.sender?.id == account.userId
                // A message counts as read once it has been on screen for a few seconds (as in the web app), not the moment the conversation opens.
                DisposableEffect(message.id) { tm.appeared(message.id); onDispose { tm.disappeared(message.id) } }
                MessageBubble(message, mine, unread = !message.read, toggleRead = { scope.launch { if (message.read) tm.markUnread(message.id) else tm.markReadNow(message.id) } }, Modifier.animateItem())
            }
        }
        tm.error?.let { ErrorLine(it, Modifier.padding(horizontal = 12.dp)) }
        ReportError(error) { error = null }
        ReportError(tm.markError) { tm.markError = null }
        HorizontalDivider()
        Row(Modifier.padding(10.dp), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(reply, { reply = it }, Modifier.weight(1f), placeholder = { Text("Message") }, maxLines = 5)
            IconButton({
                val toIds = others.map { it.id }
                if (toIds.isEmpty()) return@IconButton
                sending = true; error = null
                scope.launch {
                    try {
                        model.dataSource(account.host, account.id).sendMessage(toIds, null, reply.trim())
                        reply = ""
                        tm.load(force = true)
                        inbox.refresh()
                    } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) } finally { sending = false }
                }
            }, enabled = reply.isNotBlank() && !sending) { if (sending) CircularProgressIndicator(Modifier.size(20.dp)) else Icon(Icons.AutoMirrored.Filled.Send, "Send") }
        }
    }
}

/**
 * One message. A message the reader hasn't read carries the accent-colored dot (it goes once the message has been on screen a few seconds,
 * `ThreadModel.READ_DELAY_MS`) and an outline; swiping a message to the left -- or a long press, or TalkBack's action -- marks it read or unread.
 * The message follows the finger a short way and eases back.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun MessageBubble(message: MessageItem, mine: Boolean, unread: Boolean, toggleRead: () -> Unit, modifier: Modifier = Modifier) {
    val theme = LocalAppTheme.current
    val density = LocalDensity.current
    val haptics = LocalHapticFeedback.current
    val trigger = with(density) { 56.dp.toPx() }
    val limit = with(density) { 80.dp.toPx() }
    val drag = remember { Animatable(0f) }
    val scope = rememberCoroutineScope()
    var menu by remember { mutableStateOf(false) }
    // (The gesture outlives recompositions: it must call what the message's state says now.)
    val toggle by rememberUpdatedState(toggleRead)
    // How far the finger has pulled, which the message follows less and less past the trigger.
    var pulled by remember { mutableStateOf(0f) }
    val actionName = if (unread) "Mark as read" else "Mark as unread"
    Box(
        modifier.fillMaxWidth()
            .semantics { stateDescription = if (unread) "Unread" else ""; customActions = listOf(CustomAccessibilityAction(actionName) { toggle(); true }) },
    ) {
        // What the swipe is for, revealed behind the message.
        if (drag.value < -8f) Text(
            if (unread) "Mark read" else "Mark unread", Modifier.align(Alignment.CenterEnd).padding(end = 4.dp).alpha((-drag.value / trigger).coerceIn(0f, 1f)),
            fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = if (drag.value <= -trigger) theme.tint else theme.muted,
        )
        Row(
            Modifier.fillMaxWidth().offset { IntOffset(drag.value.roundToInt(), 0) }
                .pointerInput(Unit) {
                    detectHorizontalDragGestures(
                        onDragStart = { pulled = 0f },
                        onDragEnd = { val hit = drag.value <= -trigger; scope.launch { drag.animateTo(0f, tween(300)) }; if (hit) { haptics.performHapticFeedback(HapticFeedbackType.LongPress); toggle() } },
                        onDragCancel = { scope.launch { drag.animateTo(0f, tween(300)) } },
                    ) { change, amount ->
                        change.consume()
                        pulled = (pulled - amount).coerceAtLeast(0f)
                        val follow = minOf(pulled, trigger) + (pulled - trigger).coerceAtLeast(0f) * 0.35f
                        scope.launch { drag.snapTo(-minOf(follow, limit)) }
                    }
                }
                .combinedClickable(onClick = {}, onLongClick = { menu = true }),
            horizontalArrangement = if (mine) Arrangement.End else Arrangement.Start,
        ) {
            Column(Modifier.widthIn(max = 300.dp), horizontalAlignment = if (mine) Alignment.End else Alignment.Start, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                if (!mine) message.sender?.let { sender ->
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        AnimatedVisibility(unread, enter = scaleIn() + fadeIn(), exit = scaleOut() + fadeOut()) { Box(Modifier.size(8.dp).clip(CircleShape).background(theme.accentAnchor)) }
                        Text(sender.name, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = theme.muted)
                    }
                }
                Column(
                    Modifier.clip(RoundedCornerShape(14.dp)).background(if (mine) theme.tint.copy(alpha = 0.18f) else theme.surfaceVariant)
                        // The unread message's bubble has an outline in the accent color as well, so it reads at a glance.
                        .then(if (unread) Modifier.border(1.5.dp, theme.tint.copy(alpha = 0.7f), RoundedCornerShape(14.dp)) else Modifier)
                        .padding(10.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    message.subject?.let { Text(it, fontWeight = FontWeight.SemiBold, fontSize = 14.sp) }
                    RichText(message.body, rememberRichActions())
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    // (The sender's own name isn't shown on their bubble, so their unread dot sits by the time instead.)
                    if (mine) AnimatedVisibility(unread, enter = scaleIn() + fadeIn(), exit = scaleOut() + fadeOut()) { Box(Modifier.size(8.dp).clip(CircleShape).background(theme.accentAnchor)) }
                    Text(formatDateTime(message.createdAt), fontSize = 10.sp, color = theme.muted)
                }
            }
        }
        DropdownMenu(menu, { menu = false }) { DropdownMenuItem({ Text(actionName) }, { menu = false; toggle() }, leadingIcon = { Icon(if (unread) Icons.Filled.Drafts else Icons.Filled.MarkEmailUnread, null) }) }
    }
}

/** A person tagged someone (maybe the reader) in a post: the reader approves or turns it away. */
@Composable
private fun TagRow(tag: TagItem, account: RellmAccount, inbox: InboxModel) {
    val model = LocalModel.current
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val pending = tag.moderation == VisibilityModeration.Moderation.PENDING
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        tag.taggedBy?.let { by -> Text("${by.name} tagged ${if (tag.taggedUser.id == account.userId) "you" else tag.taggedUser.name}", fontWeight = FontWeight.SemiBold, fontSize = 14.sp) }
        val open = { nav.closePanel(); nav.push(Route.Post(account.host, tag.postId)) }
        tag.post?.let { post -> Column(Modifier.clickable(onClick = open), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            post.title?.let { Text(it, fontWeight = FontWeight.Bold, fontSize = 16.sp) }
            if (post.content.isNotEmpty()) RichText(post.content, rememberRichActions(), maxBlocks = 3)
        } } ?: TextButton(open) { Text("View post") }
        if (pending && tag.taggedUser.id == account.userId) Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            fun answer(approve: Boolean) = scope.launch {
                busy = true; error = null
                try { model.dataSource(account.host, account.id).answerTag(tag, approve); inbox.removeTag(tag, account.id); inbox.refresh() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) } finally { busy = false }
            }
            Button({ answer(true) }, enabled = !busy) { Icon(Icons.Filled.Check, null, Modifier.size(18.dp)); Text(" Approve") }
            OutlinedButton({ answer(false) }, enabled = !busy) { Icon(Icons.Filled.Close, null, Modifier.size(18.dp)); Text(" Reject") }
            if (busy) CircularProgressIndicator(Modifier.size(18.dp))
        } else Text(when (tag.moderation) { VisibilityModeration.Moderation.APPROVED -> "Approved"; VisibilityModeration.Moderation.REJECTED -> "Rejected"; else -> "Pending" }, fontSize = 12.sp, color = theme.muted)
        ReportError(error) { error = null }
    }
}

/** Whether friends (people the reader follows and who follow back) can tag them without asking. */
@Composable
private fun FriendTagSetting(account: RellmAccount, current: VisibilityModeration.Moderation, inbox: InboxModel) {
    val model = LocalModel.current
    val scope = rememberCoroutineScope()
    var allows by remember(current) { mutableStateOf(current == VisibilityModeration.Moderation.UNMODERATED) }
    var error by remember { mutableStateOf<String?>(null) }
    Column(Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Let friends tag me without asking", Modifier.weight(1f))
            Switch(allows, { on ->
                allows = on; error = null
                scope.launch {
                    try { model.dataSource(account.host, account.id).setFriendTagModeration(if (on) VisibilityModeration.Moderation.UNMODERATED else VisibilityModeration.Moderation.PENDING); inbox.refresh() }
                    catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e); allows = !on }
                }
            })
        }
        ReportError(error) { error = null }
    }
}
