package org.rellm.app.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.core.RpcException
import org.rellm.core.accounts.AccountError
import org.rellm.core.accounts.AccountException
import org.rellm.core.accounts.AccountRow
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.accounts.ServerStarResult
import org.rellm.core.accounts.serverStarAccountId
import org.rellm.core.accounts.setServerStar
import org.rellm.core.federation.BlueskyException
import org.rellm.core.federation.MastodonException
import org.rellm.core.feed.FederatedPostLoader
import org.rellm.core.feed.FeedEvent
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.Mark
import org.rellm.core.feed.MarkPlace
import org.rellm.core.feed.Markable
import org.rellm.core.feed.MarkedItem
import org.rellm.core.feed.MediaAdapter
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.StarredBy
import org.rellm.core.feed.StarsState
import org.rellm.core.feed.bookmarks
import org.rellm.core.feed.markPlace
import org.rellm.core.feed.marked
import org.rellm.core.feed.markingAccounts
import org.rellm.core.feed.occasions
import org.rellm.core.feed.savedPosts
import org.rellm.core.feed.setMark
import org.rellm.core.feed.setServerSave
import org.rellm.core.feed.shownRellmServers
import org.rellm.core.feed.starredBy
import org.rellm.core.feed.stars
import java.util.UUID
import org.rellm.core.feed.MediaItem as RellmMedia

/**
 * The reader's stars and saves: which of their accounts have marked what, how many stars everything on screen has, and the lists the Starred panel
 * shows -- what is starred *on this device*, and every connected account's own stars and saves (a Rellm account's posts and media, a Mastodon
 * account's favourites and bookmarks, a Bluesky account's likes and saved posts). Lives on the app, so the star button's counts are right before
 * the panel is ever opened.
 *
 * Where a mark goes, and what the servers say, is decided in the core (`AccountBook.markPlace`, `StarsState`); this sends it. The iOS app's
 * `StarredModel.swift` is its twin.
 */
class StarredModel(private val app: AppModel) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val main get() = app.endpoint.host

    // Marks and counts

    /** Read through [stars], which makes what reads it follow [change]. (Noting what is on screen isn't a change: it alters nothing that shows.) */
    private val starsState = StarsState()
    private var starsVersion by mutableIntStateOf(0)
    private val stars: StarsState get() { starsVersion; return starsState }
    private fun change(body: (StarsState) -> Unit) { body(starsState); starsVersion++ }

    private var asking: Job? = null
    /** The marks being sent, as `mark|item`: another tap on one waits for its answer. */
    private val inFlight = HashSet<String>()

    class MarkFailure(val itemId: String, val message: String, val retry: () -> Unit)

    /** Why the last mark couldn't be made; the item's own button shows it. */
    var failure by mutableStateOf<MarkFailure?>(null)

    private val markingAccounts: List<RellmAccount> get() = app.accounts.book.markingAccounts(main, stars.unsupported)

    fun isMarked(mark: Mark, item: Markable, post: FeedPost?): Boolean = places(mark, item, post).isNotEmpty()

    /** Whether the reader can put this mark on the item: a star on a post always, anything else with an account that keeps it. */
    fun canMark(mark: Mark, item: Markable): Boolean = target(mark, item) != null

    private fun target(mark: Mark, item: Markable): MarkPlace? = app.accounts.book.markPlace(mark, item, main, stars.unsupported)

    /** The item's own stars, and those on every other server that is switched on. */
    fun starCount(item: Markable, post: FeedPost?): Int =
        if (post != null && item.source.kind != SourceKind.RELLM) networkStarCount(post, app.accounts.book.serverStarAccountId(item.source)) + stars.countElsewhere(item)
        else stars.count(item)

    /** How many people starred it with an account on some Rellm server, as far as is known. */
    fun starsByAccounts(item: Markable): Int = if (item.source.kind == SourceKind.RELLM) stars.count(item) else stars.countElsewhere(item)

    /** Everywhere the reader's mark is. */
    private fun places(mark: Mark, item: Markable, post: FeedPost?): List<MarkPlace> {
        val places = mutableListOf<MarkPlace>()
        if (mark == Mark.STAR && !item.isMedia && app.stars.isStarred(item.source, item.sourceId, post?.permalink)) places += MarkPlace.Device
        val network = app.accounts.book.serverStarAccountId(item.source)
        if (post != null && network != null && isOnNetwork(mark, post, network)) places += MarkPlace.Network(network)
        val accounts = markingAccounts
        places += stars.places(mark, item, accounts)
        for (account in accounts) {
            if (places.any { it.accountId == account.id }) continue
            if (lists.none { it.mark == mark && it.accountId == account.id && it.names(item.id) }) continue
            val isOwn = !item.isMedia && item.source.kind == SourceKind.RELLM && item.source.host.equals(account.host, ignoreCase = true)
            places += if (isOwn) MarkPlace.OwnServer(account.id) else MarkPlace.OtherServer(account.id, account.host)
        }
        return places
    }

    /** Puts the mark on, or takes it off everywhere it is. */
    fun toggle(mark: Mark, item: Markable, post: FeedPost?) {
        val key = "$mark|${item.id}"
        if (app.demo || !inFlight.add(key)) return
        failure = null
        scope.launch {
            try {
                val places = places(mark, item, post)
                if (places.isEmpty()) put(mark, item, post)
                // (The device first: the account's answer then has the last word on the count.)
                else for (place in places) {
                    try { set(mark, false, item, post, place) } catch (e: CancellationException) { throw e } catch (e: Exception) { fail(mark, false, item, post, place, e) }
                }
            } finally { inFlight -= key }
        }
    }

    private suspend fun put(mark: Mark, item: Markable, post: FeedPost?) {
        while (true) {
            val place = target(mark, item) ?: break
            try {
                set(mark, true, item, post, place)
                return
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e is RpcException && e.code == RpcException.UNIMPLEMENTED) {
                    // A server from before accounts could star or save: the next best place takes it.
                    val host = hostOf(place) ?: return
                    change { it.markUnsupported(host) }
                } else return fail(mark, true, item, post, place, e)
            }
        }
        failure = MarkFailure(item.id, "Your server is too old to keep stars and saves.") { toggle(mark, item, post) }
    }

    private fun hostOf(place: MarkPlace): String? = place.accountId?.let { id -> app.accounts.book.rellm.firstOrNull { it.id == id }?.host }

    private fun fail(mark: Mark, on: Boolean, item: Markable, post: FeedPost?, place: MarkPlace, error: Exception) {
        val verb = when (mark) { Mark.STAR -> if (on) "star" else "unstar"; Mark.SAVE -> if (on) "save" else "unsave" }
        failure = MarkFailure(item.id, "Couldn't $verb this. ${reason(error, mark, place)}") { toggle(mark, item, post) }
    }

    private fun reason(e: Exception, mark: Mark, place: MarkPlace): String = when {
        e is AccountException && (e.error == AccountError.SESSION_ENDED || e.error == AccountError.NOT_SIGNED_IN) ||
            e is MastodonException && e.kind == MastodonException.Kind.UNAUTHORIZED || e is BlueskyException && e.kind == BlueskyException.Kind.EXPIRED_TOKEN -> "Sign in to that account again."
        e is MastodonException && e.status == 403 && mark == Mark.SAVE -> {
            val name = app.accounts.book.mastodon.firstOrNull { it.id == place.accountId }?.let { "@${it.username}@${it.instanceHost}" } ?: "the account"
            "Mastodon needs your permission for bookmarks: reconnect $name in the Accounts panel."
        }
        e is MastodonException && e.status == 404 || e is RpcException && e.code == RpcException.NOT_FOUND -> "That server couldn't find it."
        else -> "Check your connection and try again."
    }

    /** Sends one change, showing it at once and taking it back if it is refused. */
    private suspend fun set(mark: Mark, on: Boolean, item: Markable, post: FeedPost?, place: MarkPlace) {
        when (place) {
            MarkPlace.Device -> {
                setDeviceStar(on, item, post)
                if (item.source.kind != SourceKind.RELLM) return
                change { it.apply(Mark.STAR, on, item, place) }
                // (Best effort: a server that can't count it doesn't undo the reader's own star.)
                val say = try {
                    app.dataSource(item.source.host, anonymous = true).setMark(Mark.STAR, on, item, federated = false)
                } catch (e: CancellationException) { throw e } catch (_: Exception) { return }
                change { it.answer(say, item, place) }
            }
            is MarkPlace.Network -> if (post != null) setOnNetwork(mark, on, post, place.accountId)
            is MarkPlace.OwnServer -> setOnServer(mark, on, item, post, place, place.accountId)
            is MarkPlace.OtherServer -> setOnServer(mark, on, item, post, place, place.accountId)
        }
    }

    private suspend fun setOnServer(mark: Mark, on: Boolean, item: Markable, post: FeedPost?, place: MarkPlace, accountId: String) {
        val host = hostOf(place) ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
        val isOwn = place is MarkPlace.OwnServer
        // (Known in full only when it came as a post; its row reads the rest.)
        val listed = MarkedItem(item.id, item.source, item.sourceId, java.time.Instant.now(), post = post)
        change { it.apply(mark, on, item, place) }
        noteInList(mark, on, listed, accountId)
        try {
            val say = app.dataSource(host, accountId).setMark(mark, on, item, federated = !isOwn)
            if (isOwn && mark == Mark.STAR && on && !say.starred) {
                // A server from before accounts could star: it counted an unauthenticated one, which only this device can remember.
                noteInList(mark, false, listed, accountId)
                setDeviceStar(true, item, post)
                change {
                    it.markUnsupported(host)
                    it.answer(say, item, place)
                    it.answer(say, item, MarkPlace.Device)
                }
            } else change { it.answer(say, item, place) }
        } catch (e: Exception) {
            change { it.apply(mark, !on, item, place) }
            noteInList(mark, !on, listed, accountId)
            throw e
        }
    }

    private fun setDeviceStar(on: Boolean, item: Markable, post: FeedPost?) {
        app.stars.set(on, item.source, item.sourceId, post)
        app.refreshStarBadges()
    }

    // What the switched-on servers say

    /** An item is on screen: every switched-on server is asked about it (once, together with the others shown about now). */
    fun shown(item: Markable) {
        if (!app.demo && starsState.show(item)) ask()
    }

    private fun ask() {
        if (asking != null) return
        asking = scope.launch {
            delay(150)
            asking = null
            for (request in starsState.takeRequests()) launch { send(request) }
        }
    }

    private suspend fun send(request: StarsState.Request) {
        try {
            val says = app.dataSource(request.host, request.account, anonymous = request.account == null).stars(request.ids)
            change { it.record(says, request.host, request.account) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            change { it.fail(request.ids, request.host, request.account, unsupported = e is RpcException && e.code == RpcException.UNIMPLEMENTED) }
        }
    }

    /** Accounts were signed in, out or switched, or servers switched on or off: their stars come and go with them. */
    fun accountsChanged() {
        if (app.demo) return
        if (starsState.sync(app.accounts.book, main)) starsVersion++
        ask()
        rereadStarredBy()
        forgetStaleDetails()
        loadLists()
    }

    // Who starred it

    data class StarredByServer(
        val host: String,
        /** As whom the server was asked (`AccountBook.context`): it names only people that reader may see. */
        val context: List<String>,
        /** The account of [context] that asks; null: nobody. */
        val account: String?,
        val people: List<StarredBy> = emptyList(), val page: Int = 0, val hasMore: Boolean = false, val loading: Boolean = true, val failed: Boolean = false,
    )

    /** The people who starred an item, by server, for the items whose list was opened. */
    var starredBy by mutableStateOf<Map<String, List<StarredByServer>>>(emptyMap())
        private set

    fun toggleStarredBy(item: Markable) {
        if (item.id in starredBy) { starredBy = starredBy - item.id; return }
        val servers = unreadStarredBy()
        starredBy = starredBy + (item.id to servers)
        for (server in servers) loadStarredBy(item.id, server)
    }

    private fun unreadStarredBy(): List<StarredByServer> =
        (app.accounts.book.shownRellmServers(main) - stars.unsupported).map { StarredByServer(it, starredByContext(it), app.accounts.book.activeRellmAccount(it)?.id) }

    private fun starredByContext(host: String): List<String> = app.accounts.book.context(FeedSource(SourceKind.RELLM, host))

    /** The open lists follow the accounts: a server that is now asked as someone else is read again, one that was switched off goes. */
    private fun rereadStarredBy() {
        if (starredBy.isEmpty()) return
        val current = unreadStarredBy()
        for ((id, known) in starredBy) {
            fun kept(server: StarredByServer) = known.firstOrNull { it.host == server.host && it.context == server.context }
            val servers = current.map { kept(it) ?: it }
            if (servers == known) continue
            starredBy = starredBy + (id to servers)
            for (server in current) if (kept(server) == null) loadStarredBy(id, server)
        }
    }

    fun moreStarredBy(item: Markable, host: String) {
        val known = starredBy[item.id]?.firstOrNull { it.host == host } ?: return
        if (known.loading) return
        updateStarredBy(item.id, known) { it.copy(loading = true, failed = false) }
        loadStarredBy(item.id, known)
    }

    /** Changes a server's list, if it is still as far along as [known], and read by the same reader. */
    private fun updateStarredBy(id: String, known: StarredByServer, change: (StarredByServer) -> StarredByServer) {
        val servers = starredBy[id] ?: return
        starredBy = starredBy + (id to servers.map { if (it.host == known.host && it.context == known.context && it.page == known.page) change(it) else it })
    }

    /** Reads the page after what [known] has, as its reader and nobody else. An answer that comes once that reader has changed isn't shown. */
    private fun loadStarredBy(id: String, known: StarredByServer) {
        scope.launch {
            try {
                val found = app.dataSource(known.host, known.account, anonymous = known.account == null).starredBy(id, known.page)
                check(starredByContext(known.host) == known.context) { "Read for someone else" }
                updateStarredBy(id, known) { list ->
                    // (Someone who starred it meanwhile moves the pages along: nobody is listed twice.)
                    list.copy(people = (list.people + found.people).distinctBy { it.id }, page = list.page + 1, hasMore = found.hasMore, loading = false)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                updateStarredBy(id, known) { it.copy(loading = false, failed = true) }
            }
        }
    }

    // What the lists only name

    /** An item of a list as it is drawn: one of another server, or one starred on this device, is read when its row is shown. */
    sealed interface Detail {
        data class Post(val post: FeedPost) : Detail
        data class Event(val event: FeedEvent) : Detail
        data class Media(val media: RellmMedia) : Detail
        data object Gone : Detail
        data object Failed : Detail
    }

    private var details by mutableStateOf<Map<String, Detail>>(emptyMap())
    private val detailsRead = HashMap<String, Int>()
    /** As whom each was read (`AccountBook.context`): an account that is gone leaves nothing behind that only it could see. */
    private val detailContexts = HashMap<String, Pair<FeedSource, List<String>>>()
    /** Moves on with every pull to refresh, and when an account that something was read as changes: what is shown is read again. */
    var revision by mutableIntStateOf(0)
        private set
    private val federatedPosts by lazy { FederatedPostLoader(app.accounts) }

    /** What its list sent of it. (A date of an event is a post without a title: its event is read.) */
    private fun sent(item: MarkedItem): Detail? = item.post?.takeIf { !it.isOccasion }?.let(Detail::Post) ?: item.media?.let(Detail::Media)

    /** What to draw for it; null while it is being read. */
    fun detail(item: MarkedItem): Detail? = sent(item) ?: details[item.id]

    fun read(item: MarkedItem, again: Boolean = false) {
        if (sent(item) != null || app.demo || (!again && detailsRead[item.id] == revision)) return
        detailsRead[item.id] = revision
        val readAs = item.source to app.accounts.book.context(item.source)
        detailContexts[item.id] = readAs
        if (again) details = details - item.id
        scope.launch {
            try {
                val detail = fetch(item)
                if (detailContexts[item.id] == readAs) details = details + (item.id to detail)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (detailContexts[item.id] != readAs) return@launch
                // Gone, or not theirs to see: that is an answer. Anything else (a server that didn't) is left to try again.
                val isGone = e is MastodonException && (e.status == 404 || e.status == 410) ||
                    e is RpcException && (e.code == RpcException.NOT_FOUND || e.code == RpcException.PERMISSION_DENIED)
                if (isGone) details = details + (item.id to Detail.Gone) else if (item.id !in details) details = details + (item.id to Detail.Failed)
            }
        }
    }

    private fun forgetStaleDetails() {
        val stale = detailContexts.filterValues { (source, context) -> app.accounts.book.context(source) != context }.keys.toSet()
        if (stale.isEmpty()) return
        details = details - stale
        detailsRead -= stale
        detailContexts -= stale
        revision++
    }

    private suspend fun fetch(item: MarkedItem): Detail {
        // (The post alone: a listed post shows no conversation, and a failing one mustn't hide it.)
        if (item.source.kind != SourceKind.RELLM) return federatedPosts.post(item.source, item.sourceId)?.let(Detail::Post) ?: Detail.Gone
        // (A host somebody else's data named is only asked if it may be.)
        val data = app.strictDataSource(item.source.host) ?: return Detail.Gone
        if (item.isMedia) return data.mediaToEdit(item.sourceId)?.let { Detail.Media(MediaAdapter(data.endpoint).item(it)) } ?: Detail.Gone
        val post = item.post ?: data.post(item.sourceId) ?: return Detail.Gone
        if (!post.isOccasion) return Detail.Post(post)
        return data.occasions(listOf(item.sourceId)).firstOrNull { it.occasionId == item.sourceId }?.let(Detail::Event) ?: Detail.Gone
    }

    // The accounts' lists

    /** One account's stars or saves. */
    data class AccountList(
        val mark: Mark,
        val accountId: String,
        val kind: SourceKind,
        /** Its name, with the account's server / handle under it. */
        val title: String,
        val badge: String,
        val avatarUrl: String?,
        val items: List<MarkedItem> = emptyList(),
        /**
         * The media that isn't in [items] as there are unread posts to come before it ([MarkedItem.merge]). Only My Media, which lists media alone,
         * shows these.
         */
        val olderMedia: List<MarkedItem> = emptyList(),
        /**
         * Where the next (older) page continues; null when the list has been read to its end (and always for a Rellm account, whose list is read up to
         * [MAX_LISTED] at once).
         */
        val next: String? = null,
        /** There is more than was read. */
        val hasMore: Boolean = false,
        val loading: Boolean = false,
        val failed: Boolean = false,
        /** Whether what failed was a read from the start (the first read, or a refresh) rather than a later page, which is what "Retry" repeats. */
        val failedFromStart: Boolean = false,
        val loaded: Boolean = false,
        /** Which incarnation of the account's list this is: a read begun for an earlier one must not write into this one. */
        val epoch: String = UUID.randomUUID().toString(),
    ) {
        val id: String get() = "$mark|$accountId"

        fun names(itemId: String) = items.any { it.id == itemId } || olderMedia.any { it.id == itemId }
    }

    var lists by mutableStateOf<List<AccountList>>(emptyList())
        private set

    fun accountLists(mark: Mark): List<AccountList> = lists.filter { it.mark == mark }

    /** Every account that can star and save, in the Accounts panel's order, with an empty list of each. */
    private fun currentLists(): List<AccountList> {
        val book = app.accounts.book
        val marking = markingAccounts.associateBy { it.id }
        val mastodon = book.enabledMastodon.associateBy { it.id }
        val bluesky = book.enabledBluesky.associateBy { it.id }
        return Mark.entries.flatMap { mark ->
            book.accountRows.mapNotNull { row ->
                when (row) {
                    is AccountRow.Rellm -> marking[row.key]?.let { AccountList(mark, it.id, SourceKind.RELLM, it.shownName, it.host, it.avatarUrl) }
                    is AccountRow.Mastodon -> mastodon[row.key]?.let { AccountList(mark, it.id, SourceKind.MASTODON, "@${it.username}", it.instanceHost, it.avatarUrl) }
                    is AccountRow.Bluesky -> bluesky[row.key]?.let {
                        AccountList(mark, it.id, SourceKind.BLUESKY, it.displayName?.takeIf(String::isNotEmpty) ?: "@${it.handle}", "@${it.handle}", it.avatarUrl)
                    }
                }
            }
        }
    }

    /**
     * Reads the start of every account's lists (all of them again with [refreshAll]). Accounts that were switched off or signed out drop out; the
     * others keep what they show while it is read again.
     */
    fun loadLists(refreshAll: Boolean = false) {
        if (app.demo) return
        if (refreshAll) {
            overrides = emptyMap(); countDeltas = emptyMap(); networkCounts = emptyMap()
            change { it.forget() }
            ask()
        }
        val old = lists.associateBy { it.id }
        // (The account's name and picture may have changed.)
        lists = currentLists().map { list -> old[list.id]?.copy(title = list.title, badge = list.badge, avatarUrl = list.avatarUrl) ?: list }
        publishBadges()
        for (list in lists) if (refreshAll || !list.loaded) scope.launch { loadPage(list.id, fromStart = true) }
    }

    /** Whether a [refresh] is under way. */
    var refreshing by mutableStateOf(false)
        private set

    /** Everything the Starred panel shows is read again. */
    fun refresh() {
        if (refreshing) return
        refreshing = true
        revision++
        loadLists(refreshAll = true)
        scope.launch {
            // (Long enough to be seen when there is no list to wait for.)
            do delay(400) while (lists.any { it.loading })
            refreshing = false
        }
    }

    /** The next page of a list (its end scrolled into view). */
    fun loadMore(id: String) { scope.launch { loadPage(id, fromStart = false) } }

    /** Tries again what failed: the first read of the list, else its next page. */
    fun retry(id: String) {
        val list = lists.firstOrNull { it.id == id } ?: return
        scope.launch { loadPage(id, fromStart = !list.loaded || list.failedFromStart) }
    }

    private class Page(val items: List<MarkedItem>, val next: String?, val hasMore: Boolean, val olderMedia: List<MarkedItem> = emptyList())

    private suspend fun page(list: AccountList, cursor: String?): Page {
        val book = app.accounts.book
        val posts = when (list.kind) {
            SourceKind.RELLM -> {
                val account = book.rellm.firstOrNull { it.id == list.accountId } ?: throw CancellationException()
                return try {
                    app.dataSource(account.host, account.id).marked(list.mark, MAX_LISTED).let { Page(it.items, null, it.hasMore, it.olderMedia) }
                } catch (e: RpcException) {
                    if (e.code != RpcException.UNIMPLEMENTED) throw e
                    // A server from before accounts could star or save has no list to fail to read.
                    change { it.markUnsupported(account.host) }
                    Page(emptyList(), null, false)
                }
            }
            SourceKind.MASTODON -> {
                val account = book.mastodon.firstOrNull { it.id == list.accountId } ?: throw CancellationException()
                if (list.mark == Mark.STAR) app.loader.favourites(account, cursor) else app.loader.bookmarks(account, cursor)
            }
            SourceKind.BLUESKY -> {
                val account = book.bluesky.firstOrNull { it.id == list.accountId } ?: throw CancellationException()
                if (list.mark == Mark.STAR) app.loader.likes(account, cursor) else app.loader.savedPosts(account, cursor)
            }
        }
        return Page(posts.posts.map { MarkedItem(it) }, posts.next, posts.next != null)
    }

    private fun update(id: String, epoch: String, change: (AccountList) -> AccountList) {
        lists = lists.map { if (it.id == id && it.epoch == epoch) change(it) else it }
        publishBadges()
    }

    private suspend fun loadPage(id: String, fromStart: Boolean) {
        val list = lists.firstOrNull { it.id == id } ?: return
        if (list.loading) return
        val epoch = list.epoch
        fun current() = lists.firstOrNull { it.id == id && it.epoch == epoch }
        var cursor = if (fromStart) null else list.next
        if (!fromStart && (cursor == null || !list.loaded)) return
        update(id, epoch) { it.copy(loading = true, failed = false) }
        var pagesRead = 0
        try {
            var replacing = fromStart
            // A read from the start follows the pages until a good number are in hand, so the count on the star button and the tab means something
            // before anything is scrolled. A later page (scrolling) reads on a few pages only until something is added.
            for (step in 0 until (if (fromStart) MAX_PAGES else 6)) {
                val page = page(list, cursor)
                var added = 0
                update(id, epoch) { old ->
                    // Without what the reader has taken back here since the read began.
                    val incoming = page.items.filter { overrides[key(old, it)] != false }
                    val items = if (replacing) {
                        // A mark made here while this read was under way may not be in the page yet (the instance or AppView lags, or the read began first):
                        // it stays, at the top, until the server's own list shows it.
                        (old.items.filter { item -> overrides[key(old, item)] == true && incoming.none { isSame(it, item) } } + incoming).also { added = it.size }
                    } else {
                        // (A status can arrive under the account's own instance's id while a copy seen through another instance is already listed -- the one a
                        // like made here added: the server's copy takes its place.)
                        val new = incoming.filter { item -> old.items.none { isSame(it, item) } }
                        added = new.size
                        old.items.map { listed -> incoming.firstOrNull { isSame(it, listed) } ?: listed } + new
                    }
                    val olderMedia = if (replacing) page.olderMedia.filter { overrides[key(old, it)] == null } else old.olderMedia
                    old.copy(items = items, olderMedia = olderMedia, next = page.next, hasMore = page.hasMore, loaded = true, failed = false, failedFromStart = false)
                }
                if (current() == null) return
                replacing = false
                pagesRead++
                val next = page.next
                if (next == null || next == cursor) break
                if (fromStart) { if ((current()?.items?.size ?: 0) >= MAX_LISTED) break } else if (added > 0) break
                cursor = next
            }
            update(id, epoch) { it.copy(loading = false) }
        } catch (e: CancellationException) {
            update(id, epoch) { it.copy(loading = false) }
        } catch (e: Exception) {
            // A later page failing keeps what is already loaded (and says there is more) rather than failing the whole list; only the first page's
            // failure is a failure -- except an account that needs signing in again, which is said.
            val keeps = fromStart && pagesRead > 0 && current()?.items?.isNotEmpty() == true && FeedFailure.message(e) != "Sign in again"
            update(id, epoch) {
                // A Mastodon account connected before the app asked for bookmarks can't list them: saving says so when it is tried.
                if (e is MastodonException && e.status == 403 && it.mark == Mark.SAVE) it.copy(loading = false, loaded = true)
                else it.copy(loading = false, failed = true, failedFromStart = fromStart && !keeps)
            }
        }
    }

    private fun isSame(a: MarkedItem, b: MarkedItem): Boolean {
        if (a.id == b.id) return true
        val x = a.post ?: return false
        val y = b.post ?: return false
        return isSame(x, y)
    }

    private fun isSame(a: FeedPost, b: FeedPost): Boolean {
        if (a.source == b.source && a.sourceId == b.sourceId) return true
        // (A status seen through another instance has another ID there, but the same address.)
        return a.source.kind == SourceKind.MASTODON && a.permalink != null && a.permalink == b.permalink
    }

    /** An account's list follows a mark made here. */
    private fun noteInList(mark: Mark, on: Boolean, item: MarkedItem, accountId: String) {
        val list = lists.firstOrNull { it.mark == mark && it.accountId == accountId } ?: return
        overrides = overrides + (key(list, item) to on)
        update(list.id, list.epoch) { old ->
            old.copy(items = (if (on) listOf(item) else emptyList()) + old.items.filterNot { isSame(it, item) }, olderMedia = old.olderMedia.filterNot { isSame(it, item) })
        }
    }

    // Marks on Mastodon and Bluesky

    /**
     * What the reader has just marked or unmarked through an account (`mark|account|item`), which the account's list (read earlier, and lagging behind
     * a write on Bluesky) doesn't know yet. Dropped when the lists are read again from the start.
     */
    private var overrides by mutableStateOf<Map<String, Boolean>>(emptyMap())
    /** The last mark the network accepted from here; unlike the overrides, a refresh keeps it (a post read earlier says the old thing). */
    private var lastWrites by mutableStateOf<Map<String, Boolean>>(emptyMap())
    /** The net change to a post's like count from what the reader did here, for a post whose server didn't say a new count. */
    private var countDeltas by mutableStateOf<Map<String, Int>>(emptyMap())
    /** The like count an account's instance reported after a favourite (Mastodon). */
    private var networkCounts by mutableStateOf<Map<String, Int>>(emptyMap())
    /** Bluesky like records made here, kept so an unlike straight after still finds its record. */
    private val knownLikes = HashMap<String, String>()

    /**
     * One post, however it was reached: a Mastodon status is named by its address (its ID means something only to the instance that served it, so two
     * copies of one post have two IDs), a Bluesky post by its `at://` URI.
     */
    private fun key(mark: Mark, post: FeedPost, accountId: String): String {
        val identity = if (post.source.kind == SourceKind.MASTODON) (post.permalink ?: "${post.source.host}/${post.sourceId}") else post.sourceId
        return "$mark|$accountId|$identity"
    }

    private fun key(list: AccountList, item: MarkedItem): String =
        item.post?.takeIf { list.kind != SourceKind.RELLM }?.let { key(list.mark, it, list.accountId) } ?: "${list.id}|${item.id}"

    private fun isOnNetwork(mark: Mark, post: FeedPost, accountId: String): Boolean {
        // What was done here wins; then the account's list; then what the account itself said when the post was read (so an older like shows filled
        // before the list is read), unless the reader has written since.
        val key = key(mark, post, accountId)
        overrides[key]?.let { return it }
        if (lists.any { list -> list.mark == mark && list.accountId == accountId && list.items.any { item -> item.post?.let { isSame(it, post) } == true } }) return true
        lastWrites[key]?.let { return it }
        return post.viewerStar?.takeIf { it.accountId == accountId }?.let { if (mark == Mark.STAR) it.starred else it.saved } == true
    }

    /** The network's own count: what the instance last said, else the post's own count moved by what was done here. */
    private fun networkStarCount(post: FeedPost, accountId: String?): Int {
        if (accountId == null) return post.likeCount
        val key = key(Mark.STAR, post, accountId)
        return networkCounts[key] ?: maxOf(0, post.likeCount + (countDeltas[key] ?: 0))
    }

    /** Favourites / likes or bookmarks / saves the post through the account, or takes it back. */
    private suspend fun setOnNetwork(mark: Mark, on: Boolean, post: FeedPost, accountId: String) {
        val key = key(mark, post, accountId)
        val override = overrides[key]
        val delta = countDeltas[key]
        val count = networkCounts[key]
        overrides = overrides + (key to on)
        if (mark == Mark.STAR) {
            countDeltas = countDeltas + (key to (delta ?: 0) + if (on) 1 else -1)
            networkCounts = networkCounts - key
        }
        try {
            when (mark) {
                Mark.STAR -> when (val result = app.accounts.setServerStar(on, post, accountId, knownLikes[key])) {
                    is ServerStarResult.Mastodon -> result.count?.let { networkCounts = networkCounts + (key to it) }
                    is ServerStarResult.BlueskyLiked -> knownLikes[key] = result.likeUri
                    ServerStarResult.BlueskyUnliked -> knownLikes.remove(key)
                    // Already as asked (a like the list hadn't shown, one already gone): the count didn't move.
                    ServerStarResult.Unchanged -> countDeltas = countDeltas.with(key, delta)
                }
                Mark.SAVE -> app.accounts.setServerSave(on, post.source, post.sourceId, post.permalink, accountId)
            }
            lastWrites = lastWrites + (key to on)
            noteInList(mark, on, MarkedItem(post), accountId)
        } catch (e: Exception) {
            overrides = overrides.with(key, override)
            countDeltas = countDeltas.with(key, delta)
            networkCounts = networkCounts.with(key, count)
            throw e
        }
    }

    private fun <V : Any> Map<String, V>.with(key: String, value: V?): Map<String, V> = if (value == null) this - key else this + (key to value)

    // Counts for the star button and the tabs

    fun count(mark: Mark): Int = accountLists(mark).sumOf { it.items.size }
    fun hasMore(mark: Mark): Boolean = accountLists(mark).any { it.hasMore }
    fun isLoading(mark: Mark): Boolean = accountLists(mark).any { it.loading }
    /** Whether the mark's tab has anything to show: items, or an account that couldn't be read (which says so, with a Retry). */
    fun hasRows(mark: Mark): Boolean = accountLists(mark).any { it.items.isNotEmpty() || it.failed }

    private fun publishBadges() {
        app.badges.value = app.badges.value.copy(starsServer = count(Mark.STAR), starsServerMore = hasMore(Mark.STAR), starsLoading = isLoading(Mark.STAR))
    }

    companion object {
        /** The most read per list up front, and the most pages followed to get them -- the web app's `maxServerStars` / `maxServerStarPages`. */
        const val MAX_LISTED = 300
        const val MAX_PAGES = 10
    }
}
