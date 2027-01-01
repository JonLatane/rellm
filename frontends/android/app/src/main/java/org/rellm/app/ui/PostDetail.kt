package org.rellm.app.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.RadioButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.saveable.rememberSaveable
import org.rellm.core.accounts.serverStarAccountId
import org.rellm.core.feed.BlueskyRules
import org.rellm.core.feed.editNetworkPost
import org.rellm.core.feed.networkEditAccountId
import org.rellm.core.feed.networkEditSource
import org.rellm.core.feed.reply
import org.rellm.core.feed.replyPrefill
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Send
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.markable
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedReply
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.FeedThread
import org.rellm.core.feed.RellmDataSource
import org.rellm.core.feed.SourceKind
import rellm.VisibilityModeration

private sealed interface Loaded<out T> {
    data object Loading : Loaded<Nothing>
    data class Ready<T>(val value: T) : Loaded<T>
    data class Failed(val message: String) : Loaded<Nothing>
    data object Missing : Loaded<Nothing>
}

/**
 * A Rellm post and its replies, with the reply box, and edit/delete for the author. An event's (or one occasion's) post opens on the event page
 * instead, as the web app's `/post/<id>` redirects to `/event/<id>`; when the event can't be read (no visible dates, moderated) the post is shown.
 */
@Composable
fun PostDetailPage(host: String, postId: String) {
    val model = LocalModel.current
    val book by model.accounts.bookFlow.collectAsState()
    // (Per account: another account, or none, may not be able to read the event -- it is looked up again for whoever is in use.)
    val accountId = book.activeRellmAccount(host)?.id
    var opensAsEvent by remember(host, postId, accountId) { mutableStateOf<RellmDataSource.EventDetail?>(null) }
    val event = opensAsEvent
    if (event != null) EventDetailPage(host, event.id, linkedOccasionId = postId, preloaded = event)
    else PostDetailContent(host, postId) { opensAsEvent = it }
}

@Composable
private fun PostDetailContent(host: String, postId: String, onOpensAsEvent: (RellmDataSource.EventDetail) -> Unit) {
    val model = LocalModel.current
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var state by remember(host, postId) { mutableStateOf<Loaded<RellmDataSource.PostThread>>(Loaded.Loading) }
    var viewer by remember(host) { mutableStateOf<RellmDataSource.Viewer?>(null) }
    var refreshing by remember { mutableStateOf(false) }
    var replyTo by remember(postId) { mutableStateOf<RellmDataSource.PostThread?>(null) }
    var editing by remember { mutableStateOf<RellmDataSource.PostThread?>(null) }
    var deleting by remember { mutableStateOf<RellmDataSource.PostThread?>(null) }
    var tagging by remember { mutableStateOf<RellmDataSource.PostThread?>(null) }
    var actionError by remember { mutableStateOf<String?>(null) }
    val book by model.accounts.bookFlow.collectAsState()
    val account = book.activeRellmAccount(host)
    val data = remember(host, account?.id) { model.dataSource(host) }

    suspend fun load() {
        try {
            val thread = data.thread(postId)
            // An event's post: its event page, when that can be read (a failure to read it just leaves the post).
            if (thread != null && thread.editable.isEventPost) {
                val event = try { data.eventDetail(postId) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { null }
                if (event != null) { onOpensAsEvent(event); return }
            }
            state = if (thread == null) Loaded.Missing else Loaded.Ready(thread)
        } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { if (state !is Loaded.Ready) state = Loaded.Failed(FeedFailure.message(e)) }
    }
    LaunchedEffect(host, postId, account?.id) { load() }
    LaunchedEffect(account?.id) { viewer = if (account != null) runCatching { data.viewer() }.getOrNull() else null }

    Column(Modifier.fillMaxSize()) {
        Box(Modifier.weight(1f)) {
            when (val s = state) {
                Loaded.Loading -> Loading()
                Loaded.Missing -> EmptyState("Post not found", "It may have been deleted, or you may not have access to it.")
                is Loaded.Failed -> ErrorLine(s.message, onRetry = { state = Loaded.Loading; scope.launch { load() } })
                is Loaded.Ready -> PullToRefreshBox(isRefreshing = refreshing, onRefresh = { scope.launch { refreshing = true; load(); refreshing = false } }) {
                    LazyColumn(Modifier.fillMaxSize()) {
                        item("post") {
                            SourceCard(s.value.post.source) { _ ->
                                Column { PostBody(s.value.post, Int.MAX_VALUE, showActions = false); DetailActions(s.value, viewer, onTags = { tagging = s.value }, onModerate = { status -> actionError = null; scope.launch { try { data.moderate(s.value.editable.id, status); load() } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { actionError = writeFailure(e) } } }, onReply = { replyTo = s.value }, onEdit = { editing = s.value }, onDelete = { deleting = s.value }); StarredByList(s.value.post.markable, Modifier.padding(horizontal = 16.dp).padding(bottom = 8.dp)) }
                            }
                        }
                        item("replies-title") { if (s.value.replies.isNotEmpty()) SectionHeader("${s.value.replyTotal} ${if (s.value.replyTotal == 1) "Reply" else "Replies"}") }
                        replyItems(s.value.replies, 0, viewer, { replyTo = it }, { editing = it }, { deleting = it })
                        item("end") { Box(Modifier.padding(40.dp)) }
                    }
                }
            }
        }
        val ready = (state as? Loaded.Ready)?.value
        if (ready != null && account != null) ReplyBox(replyTo ?: ready, ready, onCancel = { replyTo = null }) { text ->
            val target = replyTo ?: ready
            data.createPost(RellmDataSource.PostDraft(content = text, replyToPostId = target.editable.id, visibility = target.editable.visibility ?: VisibilityModeration.Visibility.GLOBAL_PUBLIC))
            replyTo = null
            load()
        } else if (ready != null) Text("Sign in to reply.", Modifier.fillMaxWidth().padding(12.dp), color = LocalAppTheme.current.muted)
    }

    editing?.let { target ->
        PostEditDialog(target.editable, "Edit post", onDismiss = { editing = null }) { edited ->
            data.updatePost(edited)
            editing = null
            load()
        }
    }
    ReportError(actionError) { actionError = null }
    tagging?.let { target ->
        if (account != null) {
            val tagged = remember(target.id) { androidx.compose.runtime.mutableStateListOf<org.rellm.core.feed.FeedAuthor>().also { list -> list.addAll(target.post.tags.filter { it.status != org.rellm.core.feed.FeedTag.Status.REJECTED }.map { it.user }) } }
            UserPickerDialog(account, setOf(target.editable.authorId), tagged, "Edit Tags", onCancel = { tagging = null }) {
                tagging = null; actionError = null
                scope.launch { try { data.setTags(target.editable.id, tagged.map { it.id }); load() } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { actionError = writeFailure(e) } }
            }
        } else tagging = null
    }
    deleting?.let { target ->
        AlertDialog(
            onDismissRequest = { deleting = null }, title = { Text("Delete this post?") }, text = { Text("This can't be undone.") },
            confirmButton = {
                TextButton(onClick = {
                    deleting = null; actionError = null
                    scope.launch {
                        try {
                            data.deletePost(target.editable.id)
                            if (target.editable.id != postId) load()
                            // Only this page is closed. A tab that is the post (Home can be one) has nothing to go back to: it shows what the server
                            // kept, an empty post and its replies.
                            else if (nav.current.lastOrNull() == Route.Post(host, postId)) nav.pop()
                            else { state = Loaded.Loading; load() }
                        } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { actionError = writeFailure(e) }
                    }
                }) { Text("Delete") }
            },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text("Cancel") } },
        )
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.replyItems(
    replies: List<RellmDataSource.PostThread>, depth: Int, viewer: RellmDataSource.Viewer?,
    onReply: (RellmDataSource.PostThread) -> Unit, onEdit: (RellmDataSource.PostThread) -> Unit, onDelete: (RellmDataSource.PostThread) -> Unit,
) {
    for (reply in replies) {
        item("reply:${reply.id}") {
            Box(Modifier.padding(start = (minOf(depth, 4) * 14).dp)) {
                SourceCard(reply.post.source) { _ ->
                    Column { PostBody(reply.post, 12, showActions = false); DetailActions(reply, viewer, { onReply(reply) }, { onEdit(reply) }, { onDelete(reply) }) }
                }
            }
        }
        replyItems(reply.replies, depth + 1, viewer, onReply, onEdit, onDelete)
    }
}

@Composable
private fun DetailActions(
    thread: RellmDataSource.PostThread, viewer: RellmDataSource.Viewer?, onReply: () -> Unit, onEdit: () -> Unit, onDelete: () -> Unit,
    onTags: (() -> Unit)? = null, onModerate: ((VisibilityModeration.Moderation) -> Unit)? = null,
) {
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) { PostActions(thread.post, onReply = onReply) }
        // A moderator who isn't the author (or an admin) can't edit or delete the post, but can still moderate it.
        val canEditPost = viewer != null && viewer.canEdit(thread.editable.authorId)
        val canModerate = viewer != null && onModerate != null && (viewer.can(rellm.Permissions.Permission.MODERATE_POSTS) ||
            (thread.editable.isEventPost && viewer.can(rellm.Permissions.Permission.MODERATE_EVENTS)))
        if (canEditPost || canModerate) Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.Filled.MoreVert, "More") }
            DropdownMenu(menu, { menu = false }) {
                if (canEditPost) DropdownMenuItem(text = { Text("Edit") }, leadingIcon = { Icon(Icons.Filled.Edit, null) }, onClick = { menu = false; onEdit() })
                if (canEditPost && onTags != null) DropdownMenuItem(text = { Text("Edit Tags") }, onClick = { menu = false; onTags() })
                if (canModerate && onModerate != null) {
                    for ((label, status) in listOf("Unmoderated" to VisibilityModeration.Moderation.UNMODERATED, "Pending" to VisibilityModeration.Moderation.PENDING, "Approved" to VisibilityModeration.Moderation.APPROVED, "Rejected" to VisibilityModeration.Moderation.REJECTED)) {
                        DropdownMenuItem(text = { Text("Moderation: $label") }, onClick = { menu = false; onModerate(status) })
                    }
                }
                if (canEditPost) DropdownMenuItem(text = { Text("Delete") }, leadingIcon = { Icon(Icons.Filled.Delete, null) }, onClick = { menu = false; onDelete() })
            }
        }
    }
}

@Composable
private fun ReplyBox(target: RellmDataSource.PostThread, root: RellmDataSource.PostThread, onCancel: () -> Unit, onSend: suspend (String) -> Unit) {
    var text by remember { mutableStateOf("") }
    var sending by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    Column(Modifier.fillMaxWidth().imePadding().padding(8.dp)) {
        HorizontalDivider()
        if (target.id != root.id) Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Replying to ${target.post.author.name}", Modifier.weight(1f).padding(start = 8.dp), color = LocalAppTheme.current.muted)
            TextButton(onClick = onCancel) { Text("Cancel") }
        }
        ReportError(error) { error = null }
        Row(verticalAlignment = Alignment.Bottom) {
            OutlinedTextField(text, { text = it }, Modifier.weight(1f), placeholder = { Text("Write a reply") }, maxLines = 5)
            IconButton(
                enabled = text.isNotBlank() && !sending,
                onClick = {
                    sending = true; error = null
                    scope.launch {
                        try { onSend(text.trim()); text = "" } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { error = writeFailure(e) }
                        sending = false
                    }
                },
            ) { Icon(Icons.Filled.Send, "Send") }
        }
    }
}

/** The server's refusal codes an admin can meet while saving the push keys (or a host), in words. */
private val KNOWN_REFUSALS = mapOf(
    "account_has_purchases" to "This account has purchases or subscriptions, so it can't be deleted here. Ask the server's admin to delete it.",
    "apns_team_id_invalid" to "A team ID is 10 letters or digits.",
    "apns_key_id_invalid" to "A key ID is 10 letters or digits.",
    "apns_team_id_required" to "Enter a team ID (here, or in the shared key) to go with that key.",
    "apns_key_id_required" to "Enter the key's ID to go with its private key.",
    "apns_private_key_required" to "Paste the private key (.p8) too: a key's IDs can only change together with its private key.",
    "apns_key_required" to "Add a key ID and private key (.p8): a team ID alone can't sign pushes.",
    "apns_private_key_invalid" to "That isn't a usable Apple private key. Paste the contents of the .p8 file.",
    "failed_to_save_apns" to "The server couldn't save the Apple Push keys. Try again.",
    "fcm_service_account_not_json" to "That isn't a JSON file. Paste the contents of the service account's .json key file.",
    "fcm_service_account_invalid" to "That isn't a Firebase service account key: it needs a type of service_account, a project_id, a client_email and a private_key. (An app's google-services.json won't do.)",
    "fcm_private_key_invalid" to "The private key in that file can't be used to sign. Generate a new key in the Firebase console.",
    "fcm_service_account_too_large" to "That's too large to be a service account key file.",
    "app_store_connect_ids_required" to "Enter the App Store Connect key's issuer ID and key ID.",
    "app_store_connect_key_required" to "Paste the App Store Connect private key (.p8) too.",
    "app_store_connect_key_invalid" to "That isn't a usable App Store Connect private key. Paste the contents of the .p8 file.",
    "apple_bundle_id_required" to "Enter the iOS app's bundle ID to turn the App Store on.",
    "failed_to_save_fcm" to "The server couldn't save the Firebase Push key. Try again.",
    "client_domain_too_long" to "A frontend or backend host can be at most 253 characters.",
)

/** What went wrong with a write, in words for the reader. */
fun writeFailure(e: Throwable): String = when {
    e is org.rellm.core.RpcException && e.code == org.rellm.core.RpcException.PERMISSION_DENIED -> "You don't have permission to do that."
    e is org.rellm.core.RpcException && e.code == org.rellm.core.RpcException.UNAUTHENTICATED -> "Sign in again to do that."
    e is org.rellm.core.RpcException && KNOWN_REFUSALS.containsKey(e.serverMessage.orEmpty()) -> KNOWN_REFUSALS.getValue(e.serverMessage.orEmpty())
    e is org.rellm.core.RpcException -> "The server refused: ${e.serverMessage ?: "error ${e.code}"}"
    e is org.rellm.core.accounts.AccountException -> "Sign in again to do that."
    else -> FeedFailure.message(e)
}

@Composable
internal fun PostEditDialog(editable: RellmDataSource.EditablePost, heading: String, onDismiss: () -> Unit, onSave: suspend (RellmDataSource.EditablePost) -> Unit) {
    var title by remember { mutableStateOf(editable.title) }
    var content by remember { mutableStateOf(editable.content) }
    var link by remember { mutableStateOf(editable.link) }
    var visibility by remember { mutableStateOf(org.rellm.core.feed.VisibilityChoice.of(editable.visibility) ?: org.rellm.core.feed.VisibilityChoice.SERVER_PUBLIC) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    AlertDialog(
        onDismissRequest = { if (!saving) onDismiss() }, title = { Text(heading) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(title, { title = it }, Modifier.fillMaxWidth(), label = { Text("Title") }, singleLine = true)
                OutlinedTextField(content, { content = it }, Modifier.fillMaxWidth(), label = { Text("Content (Markdown)") }, minLines = 4, maxLines = 10)
                OutlinedTextField(link, { link = it }, Modifier.fillMaxWidth(), label = { Text("Link") }, singleLine = true)
                VisibilityField(visibility) { visibility = it }
                error?.let { Text(it, color = androidx.compose.material3.MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {
            TextButton(enabled = !saving, onClick = {
                saving = true; error = null
                scope.launch {
                    try { onSave(editable.copy(title = title, content = content, link = link, visibility = visibility.proto)) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { error = writeFailure(e); saving = false }
                }
            }) { Text(if (saving) "Saving…" else "Save") }
        },
        dismissButton = { TextButton(enabled = !saving, onClick = onDismiss) { Text("Cancel") } },
    )
}

/** A Mastodon status or Bluesky post with what is around it, read from its network. */
@Composable
fun FederatedPostPage(source: FeedSource, id: String) {
    val model = LocalModel.current
    val scope = rememberCoroutineScope()
    var state by remember(source, id) { mutableStateOf<Loaded<FeedThread>>(Loaded.Loading) }
    var refreshing by remember { mutableStateOf(false) }
    val loader = remember { org.rellm.core.feed.FederatedPostLoader(model.accounts) }
    suspend fun load() {
        try {
            val thread = loader.load(source, id)
            state = if (thread == null) Loaded.Missing else Loaded.Ready(thread)
        } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { if (state !is Loaded.Ready) state = Loaded.Failed(FeedFailure.message(e)) }
    }
    LaunchedEffect(source, id) { load() }
    var writing by remember(source, id) { mutableStateOf<NetworkWrite?>(null) }
    writing?.let { write -> NetworkWriteDialog(write, onDismiss = { writing = null }) {
        writing = null
        scope.launch {
            load()
            // Bluesky takes a write a moment before it shows it: read again.
            if (source.kind == SourceKind.BLUESKY) for (wait in listOf(1_500L, 4_000L)) { kotlinx.coroutines.delay(wait); load() }
        }
    } }
    when (val s = state) {
        Loaded.Loading -> Loading()
        Loaded.Missing -> EmptyState("Post not found", "It may have been deleted, or its server may not be sharing it.")
        is Loaded.Failed -> ErrorLine(s.message, onRetry = { state = Loaded.Loading; scope.launch { load() } })
        is Loaded.Ready -> PullToRefreshBox(isRefreshing = refreshing, onRefresh = { scope.launch { refreshing = true; load(); refreshing = false } }) {
            LazyColumn(Modifier.fillMaxSize()) {
                items(s.value.ancestors, key = { "a:" + it.id }) { PostCard(it, compactBlocks = 6) }
                item("post") { SourceCard(s.value.post.source) { _ -> PostBody(s.value.post, Int.MAX_VALUE, showActions = true) } }
                item("starred-by") { StarredByList(s.value.post.markable, Modifier.padding(horizontal = 16.dp)) }
                item("post-write") { NetworkWriteActions(s.value.post) { writing = it } }
                if (s.value.replies.isNotEmpty()) item("title") { SectionHeader("${s.value.replyTotal} ${if (s.value.replyTotal == 1) "Reply" else "Replies"}") }
                federatedReplies(s.value.replies, 0) { writing = it }
                if (s.value.repliesTruncated) item("more") { Text("More replies on ${if (source.kind == SourceKind.BLUESKY) "Bluesky" else source.host}.", Modifier.padding(16.dp), color = LocalAppTheme.current.muted) }
                item("end") { Box(Modifier.padding(40.dp)) }
            }
        }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.federatedReplies(replies: List<FeedReply>, depth: Int, onWrite: (NetworkWrite) -> Unit) {
    for (reply in replies) {
        item("r:${reply.id}") {
            Column(Modifier.padding(start = (minOf(depth, 4) * 14).dp)) {
                PostCard(reply.post, compactBlocks = 12)
                NetworkWriteActions(reply.post, onWrite)
            }
        }
        federatedReplies(reply.replies, depth + 1, onWrite)
    }
}

/** A reply to [post], or (with [editAccountId]) a change to it. */
private data class NetworkWrite(val post: FeedPost, val editAccountId: String? = null)

/** Reply and Edit, as far as the connected accounts and the network allow. */
@Composable
private fun NetworkWriteActions(post: FeedPost, onWrite: (NetworkWrite) -> Unit) {
    val book = LocalModel.current.accounts.book
    val canReply = book.serverStarAccountId(post.source) != null
    val editor = book.networkEditAccountId(post)
    if (!canReply && editor == null) return
    Row(Modifier.padding(horizontal = 8.dp)) {
        if (canReply) TextButton(onClick = { onWrite(NetworkWrite(post)) }) { Text("Reply") }
        if (editor != null) TextButton(onClick = { onWrite(NetworkWrite(post, editor)) }) { Text("Edit") }
    }
}

@Composable
private fun NetworkWriteDialog(write: NetworkWrite, onDismiss: () -> Unit, onDone: () -> Unit) {
    val model = LocalModel.current
    val scope = rememberCoroutineScope()
    val post = write.post
    val editing = write.editAccountId != null
    val bluesky = post.source.kind == SourceKind.BLUESKY
    val book = model.accounts.book
    // Which accounts can reply: any connected Mastodon one, or the Bluesky account that is on.
    val repliers = if (bluesky) book.enabledBluesky.map { it.id to "@${it.handle}" } else book.enabledMastodon.map { it.id to it.handle }
    var accountId by remember(write) { mutableStateOf(write.editAccountId ?: book.serverStarAccountId(post.source).orEmpty()) }
    var text by rememberSaveable(write.post.id, write.editAccountId) { mutableStateOf(if (editing) "" else book.replyPrefill(post)) }
    // An edit starts from the post's own source, which has to be read first.
    var ready by remember(write) { mutableStateOf(!editing) }
    var busy by remember(write) { mutableStateOf(false) }
    var error by remember(write) { mutableStateOf<String?>(null) }
    LaunchedEffect(write) {
        if (!editing) return@LaunchedEffect
        try {
            val source = model.accounts.networkEditSource(post, accountId)
            if (text.isEmpty()) text = source
            ready = true
        } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) }
    }
    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text(if (editing) "Edit Post" else "Reply") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                if (!editing && repliers.size > 1) for ((id, label) in repliers) {
                    Row(Modifier.fillMaxWidth().clickable { accountId = id }, verticalAlignment = Alignment.CenterVertically) {
                        RadioButton(selected = accountId == id, onClick = { accountId = id })
                        Text(label)
                    }
                }
                OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(), enabled = ready && !busy, minLines = 4)
                if (bluesky) Text(if (editing) "Bluesky allows one edit, within five minutes of posting. Only the text changes." else "Up to ${BlueskyRules.MAX_LENGTH} characters.")
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {
            TextButton(enabled = ready && !busy && text.isNotBlank(), onClick = {
                busy = true
                error = null
                scope.launch {
                    try {
                        if (editing) model.accounts.editNetworkPost(post, text.trim(), accountId) else model.accounts.reply(post, text.trim(), accountId)
                        onDone()
                    } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) } finally { busy = false }
                }
            }) { Text(if (editing) "Save" else "Reply") }
        },
        dismissButton = { TextButton(enabled = !busy, onClick = onDismiss) { Text("Cancel") } },
    )
}
