package org.rellm.app.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.protobuf.Timestamp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.rellm.app.AppModel
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.feed.FulfillmentThread
import org.rellm.core.feed.InboxContents
import org.rellm.core.feed.InboxStreamLoop
import org.rellm.core.feed.StreamState
import org.rellm.core.feed.RellmDataSource
import org.rellm.core.feed.RellmDataSource.InboxSnapshot
import org.rellm.core.feed.RellmDataSource.MessageItem
import org.rellm.core.feed.RellmDataSource.MessageThread
import org.rellm.core.feed.RellmDataSource.TagItem

/**
 * The reader's messages, tag approvals and subscription chats, for every account they have signed in: one `StreamInbox` stream per account
 * (a snapshot, then an event per change -- see [InboxStreamLoop] for how it reconnects and resumes), reduced into [InboxContents]. Nothing polls
 * while the stream is live, and nothing reloads when the reader opens the panel. A stream is closed after the app has been in the background for a
 * minute and reopened, resuming, when it is back. A server that predates `StreamInbox` (and any account whose stream isn't up) is asked for the
 * `GetInbox` snapshot on a timer instead, as before; pulling the panel down asks every account.
 */
class InboxModel(private val app: AppModel) {
    var snapshots by mutableStateOf<Map<String, InboxSnapshot>>(emptyMap())
        private set
    var failed by mutableStateOf<Set<String>>(emptySet())
        private set
    /** Pull-to-refresh is reading. */
    var loading by mutableStateOf(false)
        private set
    var hasLoaded by mutableStateOf(false)
        private set
    /** Where each account's stream stands (no entry: not started). */
    var states by mutableStateOf<Map<String, StreamState>>(emptyMap())
        private set

    /** Some account's stream is opening and has nothing to show yet: the nav button's spinner. */
    val connecting: Boolean get() = accounts.any { states[it.id] == StreamState.CONNECTING && snapshots[it.id] == null }

    /** A message changed in this conversation: an open thread reads it again. */
    class MessageChange(val accountId: String, val groupId: String?, val messageId: String, val read: Boolean?) {
        companion object {
            /** Everything in the account's inbox was replaced (a snapshot): any open conversation may be out of date. */
            fun everything(accountId: String) = MessageChange(accountId, null, "", null)
        }
    }
    val messageChanges = MutableSharedFlow<MessageChange>(extraBufferCapacity = 64)

    private val active = MutableStateFlow(true)

    /** The app is in front of the reader: a stream is only held open (and a polled server asked) while it is, and a minute after it isn't. */
    var isActive: Boolean
        get() = active.value
        set(value) { active.value = value }

    /**
     * How many local changes (read marks, resolved tags) each account has had: a `GetInbox` answer that was asked for before one is out of date and is
     * dropped, so a slow read can't bring back what the reader just read or resolved.
     */
    private var generation = 0
    private val localChanges = HashMap<String, Int>()
    /** How many stream frames each account's contents have taken in: a `GetInbox` answer asked for before the stream moved on is out of date too. */
    private val streamRevisions = HashMap<String, Int>()
    private val adminCheckedAt = HashMap<String, Long>()
    private val contents = HashMap<String, InboxContents>()
    private val cursors = HashMap<String, Timestamp>()
    private val admins = HashMap<String, Boolean>()

    val accounts: List<RellmAccount> get() = app.accounts.book.rellm.filter { it.enabled && !it.needsPassword }

    val unreadMessages: Int get() = snapshots.values.sumOf { it.unreadMessages }
    val pendingTags: Int get() = snapshots.values.sumOf { it.pendingTags }
    /** Unread notes on the reader's own subscriptions (their marker), and, for admins, on any subscription (their own marker). */
    val unreadSubscriptionNotes: Int get() = snapshots.values.sumOf { it.unreadSubscriptionNotes }
    val unreadFulfillmentNotes: Int get() = snapshots.values.sumOf { it.unreadFulfillmentNotes }

    /** As in the web app, the Subscriptions and Fulfillment tabs only exist for readers who have any. */
    val hasSubscriptions: Boolean get() = snapshots.values.any { it.subscriptions.isNotEmpty() }
    /** Any signed-in account that is an admin (even with no orders yet). */
    val hasFulfillment: Boolean get() = snapshots.values.any { it.isAdmin == true || it.fulfillment.isNotEmpty() }

    /** A subscription chat as it is now (it changes under an open page: a note arrives, a marker moves). */
    fun thread(id: String, accountId: String, admin: Boolean): FulfillmentThread? =
        snapshots[accountId]?.let { s -> (if (admin) s.fulfillment else s.subscriptions).firstOrNull { it.id == id } }

    fun messageThread(id: String, accountId: String): MessageThread? = snapshots[accountId]?.threads?.firstOrNull { it.id == id }

    /** Follows every signed-in account until cancelled (the caller restarts it when the accounts change). */
    suspend fun run() {
        val accounts = accounts
        forget(accounts.map { it.id }.toSet())
        if (accounts.isEmpty()) { hasLoaded = true; publishBadges(); return }
        coroutineScope { for (account in accounts) launch { follow(account) } }
    }

    private fun forget(keep: Set<String>) {
        snapshots = snapshots.filterKeys { it in keep }
        failed = failed.filter { it in keep }.toSet()
        states = states.filterKeys { it in keep }
        contents.keys.retainAll(keep); cursors.keys.retainAll(keep); streamRevisions.keys.retainAll(keep); admins.keys.retainAll(keep); adminCheckedAt.keys.retainAll(keep)
    }

    /** One account's stream, held open while the app is in front of the reader and for a minute after. */
    private suspend fun follow(account: RellmAccount) = coroutineScope {
        var job: Job? = null
        active.collectLatest { isActive ->
            if (isActive) {
                if (job?.isActive != true) job = launch { stream(account) }
            } else {
                // A glance at another app never costs a reconnect.
                delay(PAUSE_AFTER_MS)
                job?.cancel(); job = null
                setState(account.id, StreamState.PAUSED)
            }
        }
    }

    private suspend fun stream(account: RellmAccount) = coroutineScope {
        val data = app.dataSource(account.host, account.id)
        launch {
            while (true) { checkAdmin(account, data); delay(ADMIN_RECHECK_MS) }
        }
        val loop = InboxStreamLoop(
            connect = { resume, verify -> data.openInbox(resume, verify) },
            onState = { setState(account.id, it) },
            onFrame = { frame -> handle(account, data, frame) },
            // Resuming needs the contents it continues from: with none held (a snapshot that was never taken in) the stream starts over.
            initialCursor = cursors[account.id]?.takeIf { contents[account.id] != null },
        )
        loop.run()
        // A server without `StreamInbox`: ask for the snapshot on a timer, as before.
        while (true) {
            refreshAccounts(listOf(account), force = true)
            delay(POLL_MS)
        }
    }

    private fun setState(accountId: String, state: StreamState) {
        states = states + (accountId to state)
        // An account whose first connection failed shows the error (and the way to try again) rather than a spinner for ever.
        if (snapshots[accountId] == null && (state == StreamState.WAITING || state == StreamState.UNSUPPORTED)) failed = failed + accountId
        if (state != StreamState.CONNECTING) markLoaded()
    }

    private suspend fun handle(account: RellmAccount, data: RellmDataSource, frame: rellm.InboxOuterClass.InboxFrame) {
        val id = account.id
        when {
            frame.hasSnapshot() -> {
                val mapped = withContext(Dispatchers.Default) { data.contents(frame.snapshot) }
                val replaced = contents[id] != null
                contents[id] = mapped
                // A replacement snapshot (a reset, or a resume that was too old to replay) may carry messages no event announced.
                if (replaced) messageChanges.tryEmit(MessageChange.everything(id))
            }
            frame.hasEvent() -> {
                // An event for an account with no snapshot yet is a stale frame: the stream always starts with one (or a replay on top of what is held).
                val before = contents[id] ?: return
                val event = frame.event
                val next = withContext(Dispatchers.Default) { data.apply(before, event) }
                contents[id] = next
                if (event.kind == rellm.InboxOuterClass.InboxEventKind.INBOX_EVENT_KIND_MESSAGE) {
                    val known = before.messages.firstOrNull { it.id == event.entityId }
                    val now = next.messages.firstOrNull { it.id == event.entityId }
                    val group = now?.groupId ?: known?.groupId
                    if (group != null) messageChanges.tryEmit(MessageChange(id, group, event.entityId, now?.read))
                }
            }
            else -> { if (frame.hasCursor()) cursors[id] = frame.cursor; return } // A bare frame is the heartbeat.
        }
        // The frame is in: only now does it move the resume point (the stream loop does the same), and make a slower `GetInbox` answer obsolete.
        if (frame.hasCursor()) cursors[id] = frame.cursor
        streamRevisions[id] = (streamRevisions[id] ?: 0) + 1
        failed = failed - id
        publish(id)
        markLoaded()
    }

    private suspend fun checkAdmin(account: RellmAccount, data: RellmDataSource) {
        val known = admins[account.id]
        val now = System.currentTimeMillis()
        if (known != null && now - (adminCheckedAt[account.id] ?: 0L) < ADMIN_RECHECK_MS) return
        val admin = data.isAdminOrNull() ?: return
        admins[account.id] = admin
        adminCheckedAt[account.id] = now
        publish(account.id)
    }

    /** Shows what [id]'s contents say now. */
    private fun publish(id: String) {
        val inbox = contents[id] ?: return
        val account = accounts.firstOrNull { it.id == id } ?: return
        snapshots = snapshots + (id to app.dataSource(account.host, id).snapshot(inbox, admins[id]))
        publishBadges()
    }

    private fun markLoaded() {
        val current = accounts
        if (current.all { it.id in snapshots || it.id in failed }) { hasLoaded = true; publishBadges() }
    }

    /**
     * Asks `GetInbox` for the accounts whose stream isn't live -- or all of them, for a pull-to-refresh ([force]). (A live stream already delivers
     * every change, so opening the panel or finishing something here doesn't read anything again.)
     */
    suspend fun refresh(force: Boolean = false) {
        val targets = accounts.filter { force || states[it.id] != StreamState.LIVE }
        if (targets.isEmpty()) { markLoaded(); return }
        if (force) loading = true
        try { refreshAccounts(targets, force) } finally { if (force) loading = false }
    }

    private suspend fun refreshAccounts(targets: List<RellmAccount>, force: Boolean) {
        generation += 1
        val mine = generation
        val changesAtStart = HashMap(localChanges)
        val streamAtStart = HashMap(streamRevisions)
        try {
            val results = coroutineScope {
                targets.map { a -> async { a to (try { app.dataSource(a.host, a.id).inboxContents() } catch (e: CancellationException) { throw e } catch (_: Exception) { null }) } }.awaitAll()
            }
            for ((account, fresh) in results) {
                val id = account.id
                // An account removed while this was in flight stays removed; an answer older than a local change (a read mark) is dropped.
                if (accounts.none { it.id == id }) continue
                if ((localChanges[id] ?: 0) != (changesAtStart[id] ?: 0)) continue
                // The stream took in something while this was on its way: what it holds is newer than this answer.
                if ((streamRevisions[id] ?: 0) != (streamAtStart[id] ?: 0)) continue
                if (fresh != null) {
                    contents[id] = fresh
                    failed = failed - id
                    publish(id)
                    if (force || admins[id] == null) checkAdminSoon(account)
                } else if (snapshots[id] == null) failed = failed + id
            }
        } finally {
            if (mine == generation) markLoaded()
            hasLoaded = true
            publishBadges()
        }
    }

    private suspend fun checkAdminSoon(account: RellmAccount) {
        if (admins[account.id] == null) checkAdmin(account, app.dataSource(account.host, account.id))
    }

    private fun publishBadges() {
        app.inboxLoadedFlow.value = hasLoaded
        app.badges.value = app.badges.value.copy(messages = unreadMessages, tags = pendingTags, notes = unreadSubscriptionNotes, adminNotes = unreadFulfillmentNotes)
    }

    private fun change(accountId: String, edit: (InboxContents) -> InboxContents) {
        val held = contents[accountId] ?: return
        localChanges[accountId] = (localChanges[accountId] ?: 0) + 1
        contents[accountId] = edit(held)
        publish(accountId)
    }

    /** Shows what the server answered for a subscription's chat at once, in both lists it may be in (an admin who is also the buyer sees it twice, each with its own read marker). */
    fun replace(thread: FulfillmentThread, accountId: String, admin: Boolean) = change(accountId) { held ->
        fun merged(old: FulfillmentThread, isAdminList: Boolean): FulfillmentThread {
            // What is held may already have notes newer than this answer (which was asked for before they were written): those stay, and only the answer's markers are taken.
            val heldIsNewer = thread.notes.size < old.notes.size
            var updated = if (heldIsNewer) old else thread
            if (isAdminList != admin) {
                // The marker of the list not being changed stays what that list had.
                updated = updated.copy(notesLastRead = old.notesLastRead, adminNotesLastRead = old.adminNotesLastRead)
            } else if (heldIsNewer) {
                updated = updated.copy(notesLastRead = thread.notesLastRead, adminNotesLastRead = thread.adminNotesLastRead)
            }
            return updated
        }
        held.copy(
            subscriptions = held.subscriptions.map { if (it.id == thread.id) merged(it, false) else it },
            fulfillment = held.fulfillment.map { if (it.id == thread.id) merged(it, true) else it },
        )
    }

    /** Shows messages as read (or unread) at once; the server is told by the caller. */
    fun mark(ids: Set<String>, unread: Boolean, accountId: String) = change(accountId) { held ->
        held.copy(messages = held.messages.map { m -> if (m.id in ids) m.copy(read = !unread) else m })
    }

    fun removeTag(tag: TagItem, accountId: String) = change(accountId) { held ->
        held.copy(tags = held.tags.filterNot { it.postId == tag.postId && it.taggedUser.id == tag.taggedUser.id })
    }

    companion object {
        const val POLL_MS = 30_000L
        /** How long the app may stay in the background before its streams are closed. */
        const val PAUSE_AFTER_MS = 60_000L
        const val ADMIN_RECHECK_MS = 600_000L
    }
}

/**
 * One conversation as it is read: the messages, the older ones on request, and which are marked read. A message counts as read once it has been
 * on screen for three seconds with the app in front of the reader (the web app waits 5 s after opening a thread); one the reader marks unread
 * stays unread while it stays on screen.
 */
class ThreadModel(private val app: AppModel, private val inbox: InboxModel, private val account: RellmAccount, thread: MessageThread, private val scope: CoroutineScope) {
    var messages by mutableStateOf<List<MessageItem>>(thread.messages)
        private set
    var loading by mutableStateOf(false)
        private set
    var loadingOlder by mutableStateOf(false)
        private set
    /** Where the conversation's older messages continue (null: what is shown reaches its start, or the history isn't loaded yet). */
    var older by mutableStateOf<RellmDataSource.HistoryCursor?>(null)
        private set
    /** Whether `messages` is the conversation's loaded history rather than only the inbox's preview of it. */
    var loadedHistory by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
    /** Why the last "Mark as read/unread" didn't go through (null: it did, or none was tried). */
    var markError by mutableStateOf<String?>(null)
        private set
    /** Counts the read-state writes that succeeded, and the count each message was last written at (and as what): a history read that *began* before a write mustn't put its older state over it. */
    private var writeRevision = 0
    private val writtenAt = HashMap<String, Pair<Int, Boolean>>()

    private val groupId = thread.id
    private var started = false
    private var loadGeneration = 0
    private var appliedGeneration = 0
    private var inFlight = 0
    private val data get() = app.dataSource(account.host, account.id)

    /** The messages on screen now, whether or not they are unread. */
    private val onScreen = HashSet<String>()
    /** A message the reader marked unread while it was on screen stays unread until it has left the screen and come back. */
    private val heldUnread = HashSet<String>()
    private val timers = HashMap<String, Job>()
    /** How many times marking a message read has failed while it stayed on screen (a brief outage is tried again, a few times). */
    private val failures = HashMap<String, Int>()
    /** Writes to the server run one after another, so a "mark unread" can never be overtaken by a read that was already on its way. */
    private val writes = Mutex()
    private var isActive = true

    val hasOlder: Boolean get() = older != null

    suspend fun load(force: Boolean = false) {
        if (started && !force) return
        started = true
        // Loads can overlap (the first one, and the refresh after a reply). A load applies its answer unless a *later-started* load has already applied
        // one (that one saw the conversation more recently): a slow, older answer can't put its stale view over a newer one, but isn't thrown away either
        // when the newer load failed.
        loadGeneration += 1
        val generation = loadGeneration
        inFlight += 1
        loading = true
        val revisionAtStart = writeRevision
        val result = try { data.messageHistory(groupId).let { it.copy(messages = overlayWrites(it.messages, revisionAtStart)) } } catch (e: CancellationException) { throw e } catch (e: Exception) { error = org.rellm.core.feed.FeedFailure.message(e); null } finally {
            inFlight -= 1
            loading = inFlight > 0
        }
        if (generation <= appliedGeneration) return
        if (result != null && result.messages.isNotEmpty()) {
            val fresh = result.messages.map { it.id }.toSet()
            val heldOlder = messages.filter { it.id !in fresh }
            if (loadedHistory && heldOlder.size < messages.size) {
                // A refresh (after a reply, say) brings the newest messages: keep the older ones already loaded above them, and where the history continues
                // from them, rather than starting over from the newest 2,000. (Only when the two overlap.)
                messages = heldOlder + result.messages
                if (heldOlder.isEmpty()) older = result.older
            } else {
                messages = result.messages
                older = result.older
            }
            loadedHistory = true
            appliedGeneration = generation
            error = null
            // (Messages that loaded under rows already on screen start their time now.)
            for (id in onScreen.toList()) startTimer(id)
        }
    }

    /** The next stretch of older messages, put above what is shown. */
    suspend fun loadOlder() {
        val cursor = older ?: return
        if (loadingOlder) return
        loadingOlder = true
        try {
            val revisionAtStart = writeRevision
            val loaded = try { data.messageHistory(groupId, cursor).let { it.copy(messages = overlayWrites(it.messages, revisionAtStart)) } } catch (e: CancellationException) { throw e } catch (e: Exception) { error = org.rellm.core.feed.FeedFailure.message(e); return }
            // Already in the server's order (oldest first): put what's new above what is shown.
            val known = messages.map { it.id }.toSet()
            messages = loaded.messages.filter { it.id !in known } + messages
            older = loaded.older
        } finally { loadingOlder = false }
    }

    /** What the reader did to a message's read state since a history read was asked for is newer than what it says. */
    private fun overlayWrites(loaded: List<MessageItem>, sinceRevision: Int): List<MessageItem> =
        loaded.map { m -> writtenAt[m.id]?.takeIf { it.first > sinceRevision }?.let { (_, read) -> m.copy(read = read) } ?: m }

    private fun noteWritten(ids: Set<String>, read: Boolean) {
        writeRevision += 1
        for (id in ids) writtenAt[id] = writeRevision to read
    }

    // Reading

    fun appeared(id: String) { onScreen.add(id); startTimer(id) }

    fun disappeared(id: String) {
        onScreen.remove(id); heldUnread.remove(id); failures.remove(id)
        timers.remove(id)?.cancel()
    }

    fun setActive(active: Boolean) {
        isActive = active
        if (active) for (id in onScreen.toList()) startTimer(id) else { timers.values.forEach { it.cancel() }; timers.clear() }
    }

    private fun isUnread(id: String): Boolean {
        // As the web app's `Messages.isUnread`: no read by the viewer. (The server leaves a sent message unread for its sender too, and counts it in the
        // badge, so it must be markable -- and show it -- like any other; in a conversation with oneself every message is one's own.)
        val message = messages.firstOrNull { it.id == id } ?: return false
        return !message.read
    }

    private fun startTimer(id: String) {
        if (!isActive || timers.containsKey(id) || id in heldUnread || !isUnread(id)) return
        timers[id] = scope.launch {
            delay(READ_DELAY_MS)
            timers.remove(id)
            // Still there, still unread (a refresh or the reader may have changed it meanwhile).
            if (id !in onScreen || !isUnread(id)) return@launch
            if (markRead(setOf(id))) failures.remove(id)
            else if ((failures[id] ?: 0) < 3) {
                // A dropped connection shouldn't leave the message unread for good while the reader is still looking at it.
                failures[id] = (failures[id] ?: 0) + 1
                startTimer(id)
            }
        }
    }

    /** Whether the messages were marked read (false: nothing to do, or the write failed). */
    private suspend fun markRead(requested: Set<String>): Boolean {
        if (requested.isEmpty()) return false
        return writes.withLock {
            // Dropped if the reader marked one unread while this waited its turn: only what is still on screen in a showing thread is read. (A skip, not a failure.)
            if (!isActive) return@withLock true
            val ids = requested.filter { it !in heldUnread && it in onScreen }
            if (ids.isEmpty()) return@withLock false
            try { data.markMessages(ids, unread = false) } catch (e: CancellationException) { throw e } catch (_: Exception) { return@withLock false }
            val apply = ids.filter { it !in heldUnread }.toSet()
            if (apply.isEmpty()) return@withLock true
            inbox.mark(apply, unread = false, accountId = account.id)
            noteWritten(apply, read = true)
            messages = messages.map { if (it.id in apply) it.copy(read = true) else it }
            true
        }
    }

    /** "Mark unread": the message shows its dot again and stays unread while it stays on screen. */
    suspend fun markUnread(id: String) {
        // Before the write, so a read timer about to fire (or one waiting its turn) stands down; it only holds while the message is on screen.
        if (id in onScreen) heldUnread.add(id)
        timers.remove(id)?.cancel()
        val done = writes.withLock {
            try { data.markMessages(listOf(id), unread = true) } catch (e: CancellationException) { throw e } catch (e: Exception) {
                markError = org.rellm.core.feed.FeedFailure.message(e)
                return@withLock false
            }
            markError = null
            inbox.mark(setOf(id), unread = true, accountId = account.id)
            noteWritten(setOf(id), read = false)
            messages = messages.map { if (it.id == id) it.copy(read = false) else it }
            true
        }
        if (!done) heldUnread.remove(id)
    }

    /** The reader's own "mark read" (a swipe), without waiting out the time on screen. */
    suspend fun markReadNow(id: String) {
        heldUnread.remove(id)
        timers.remove(id)?.cancel()
        writes.withLock {
            try { data.markMessages(listOf(id), unread = false) } catch (e: CancellationException) { throw e } catch (e: Exception) {
                markError = org.rellm.core.feed.FeedFailure.message(e)
                return@withLock
            }
            markError = null
            inbox.mark(setOf(id), unread = false, accountId = account.id)
            noteWritten(setOf(id), read = true)
            messages = messages.map { if (it.id == id) it.copy(read = true) else it }
        }
    }

    companion object { const val READ_DELAY_MS = 3000L }
}
