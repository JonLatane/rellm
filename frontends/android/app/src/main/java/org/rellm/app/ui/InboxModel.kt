package org.rellm.app.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.rellm.app.AppModel
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.feed.FulfillmentThread
import org.rellm.core.feed.RellmDataSource
import org.rellm.core.feed.RellmDataSource.InboxSnapshot
import org.rellm.core.feed.RellmDataSource.MessageItem
import org.rellm.core.feed.RellmDataSource.MessageThread
import org.rellm.core.feed.RellmDataSource.TagItem

/**
 * The reader's messages, tag approvals and subscription chats, for every account they have signed in. Asked for again every half minute while the
 * app is in use, when the panel opens, and after anything the reader does here (the web app holds a stream open instead; the same `GetInbox`
 * snapshot is what that stream starts with -- and what iOS polls for as well).
 */
class InboxModel(private val app: AppModel) {
    var snapshots by mutableStateOf<Map<String, InboxSnapshot>>(emptyMap())
        private set
    var failed by mutableStateOf<Set<String>>(emptySet())
        private set
    var loading by mutableStateOf(false)
        private set
    var hasLoaded by mutableStateOf(false)
        private set

    /** The app is in front of the reader: only then is the inbox asked for on a timer. */
    @Volatile var isActive = true

    /**
     * Which refresh is the latest, and how many local changes (read marks, resolved tags) each account has had: an answer that was asked for before
     * either moved on is out of date and is dropped, so a slow poll can't bring back what the reader just read or resolved.
     */
    private var generation = 0
    private val localChanges = HashMap<String, Int>()
    private val adminCheckedAt = HashMap<String, Long>()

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

    suspend fun run() {
        while (true) {
            if (isActive) refresh()
            delay(POLL_MS)
        }
    }

    suspend fun refresh() {
        val accounts = accounts
        snapshots = snapshots.filterKeys { id -> accounts.any { it.id == id } }
        failed = failed.filter { id -> accounts.any { it.id == id } }.toSet()
        if (accounts.isEmpty()) { hasLoaded = true; publishBadges(); return }
        generation += 1
        val mine = generation
        val changesAtStart = HashMap(localChanges)
        loading = true
        // Whether an account is an admin is asked again only now and then (it costs a request on every poll otherwise).
        val now = System.currentTimeMillis()
        val checking = accounts.filter { a -> snapshots[a.id]?.isAdmin == null || now - (adminCheckedAt[a.id] ?: 0L) > ADMIN_RECHECK_MS }.map { it.id }.toSet()
        try {
            val results = coroutineScope {
                accounts.map { a -> async { a to (try { app.dataSource(a.host, a.id).inbox(checkAdmin = a.id in checking) } catch (e: CancellationException) { throw e } catch (_: Exception) { null }) } }.awaitAll()
            }
            for ((account, snapshot) in results) {
                val id = account.id
                // An account removed while this was in flight stays removed.
                if (accounts().none { it.id == id }) continue
                if (mine != generation || (localChanges[id] ?: 0) != (changesAtStart[id] ?: 0)) continue
                if (snapshot != null) {
                    var kept = snapshot
                    if (snapshot.isAdmin == null) kept = snapshot.copy(isAdmin = snapshots[id]?.isAdmin) // not asked, or the lookup failed: keep what was learned
                    else if (id in checking) adminCheckedAt[id] = now
                    snapshots = snapshots + (id to kept)
                    failed = failed - id
                } else failed = failed + id
            }
        } finally {
            if (mine == generation) loading = false
            hasLoaded = true
            publishBadges()
        }
    }

    private fun accounts() = accounts

    private fun publishBadges() {
        app.inboxLoadedFlow.value = hasLoaded
        app.badges.value = app.badges.value.copy(messages = unreadMessages, tags = pendingTags, notes = unreadSubscriptionNotes, adminNotes = unreadFulfillmentNotes)
    }

    /** Shows what the server answered for a subscription's chat at once, in both lists it may be in (an admin who is also the buyer sees it twice, each with its own read marker). */
    fun replace(thread: FulfillmentThread, accountId: String, admin: Boolean) {
        val snapshot = snapshots[accountId] ?: return
        localChanges[accountId] = (localChanges[accountId] ?: 0) + 1
        fun merged(old: FulfillmentThread, isAdminList: Boolean): FulfillmentThread {
            // A poll may already hold notes newer than this answer (which was asked for before they were written): those stay, and only the answer's markers are taken.
            val pollIsNewer = thread.notes.size < old.notes.size
            var updated = if (pollIsNewer) old else thread
            if (isAdminList != admin) {
                // The marker of the list not being changed stays what that list had.
                updated = updated.copy(notesLastRead = old.notesLastRead, adminNotesLastRead = old.adminNotesLastRead)
            } else if (pollIsNewer) {
                updated = updated.copy(notesLastRead = thread.notesLastRead, adminNotesLastRead = thread.adminNotesLastRead)
            }
            return updated
        }
        snapshots = snapshots + (accountId to snapshot.copy(
            subscriptions = snapshot.subscriptions.map { if (it.id == thread.id) merged(it, false) else it },
            fulfillment = snapshot.fulfillment.map { if (it.id == thread.id) merged(it, true) else it },
        ))
        publishBadges()
    }

    /** Shows messages as read (or unread) at once; the server is told by the caller. */
    fun mark(ids: Set<String>, unread: Boolean, accountId: String) {
        val snapshot = snapshots[accountId] ?: return
        localChanges[accountId] = (localChanges[accountId] ?: 0) + 1
        snapshots = snapshots + (accountId to snapshot.copy(threads = snapshot.threads.map { t ->
            t.copy(messages = t.messages.map { m -> if (m.id in ids) m.copy(read = !unread) else m })
        }))
        publishBadges()
    }

    fun removeTag(tag: TagItem, accountId: String) {
        val snapshot = snapshots[accountId] ?: return
        localChanges[accountId] = (localChanges[accountId] ?: 0) + 1
        snapshots = snapshots + (accountId to snapshot.copy(tags = snapshot.tags.filterNot { it.postId == tag.postId && it.taggedUser.id == tag.taggedUser.id }))
        publishBadges()
    }

    companion object {
        const val POLL_MS = 30_000L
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
        val result = try { data.messageHistory(groupId) } catch (e: CancellationException) { throw e } catch (e: Exception) { error = org.rellm.core.feed.FeedFailure.message(e); null } finally {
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
            val loaded = try { data.messageHistory(groupId, cursor) } catch (e: CancellationException) { throw e } catch (e: Exception) { error = org.rellm.core.feed.FeedFailure.message(e); return }
            // Already in the server's order (oldest first): put what's new above what is shown.
            val known = messages.map { it.id }.toSet()
            messages = loaded.messages.filter { it.id !in known } + messages
            older = loaded.older
        } finally { loadingOlder = false }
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
            try { data.markMessages(listOf(id), unread = true) } catch (e: CancellationException) { throw e } catch (_: Exception) { return@withLock false }
            inbox.mark(setOf(id), unread = true, accountId = account.id)
            messages = messages.map { if (it.id == id) it.copy(read = false) else it }
            true
        }
        if (!done) heldUnread.remove(id)
    }

    suspend fun markLastUnread() {
        // The newest message from someone else, else (a conversation with oneself) simply the newest.
        val last = messages.lastOrNull { it.sender?.id != account.userId } ?: messages.lastOrNull() ?: return
        markUnread(last.id)
    }

    companion object { const val READ_DELAY_MS = 3000L }
}
