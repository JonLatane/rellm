package org.rellm.app.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.app.StarredPost
import org.rellm.core.accounts.AccountError
import org.rellm.core.accounts.AccountException
import org.rellm.core.accounts.ServerStarResult
import org.rellm.core.accounts.serverStarAccountId
import org.rellm.core.accounts.setServerStar
import org.rellm.core.federation.BlueskyException
import org.rellm.core.federation.MastodonException
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.FeedLoader
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.FederatedPostLoader
import org.rellm.core.feed.SourceKind
import java.util.UUID

/**
 * What the Starred panel shows, as the web app's Starred panel does: the posts starred *on this device* (Rellm keeps no star per person on the
 * server; they are looked up on the posts' servers as they are shown) and the ones *kept on a server* -- a connected Mastodon account's
 * favourites and a Bluesky account's likes -- grouped under the account they belong to. Lives on the app, so the star button's counts are right
 * before the panel is ever opened.
 */
class StarredModel(private val app: AppModel) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    var posts by mutableStateOf<Map<String, FeedPost>>(emptyMap())
        private set
    /** Starred posts a server says are gone (or not visible any more). */
    var missing by mutableStateOf<Set<String>>(emptySet())
        private set
    /** Starred posts whose server didn't answer: not gone, left to try again. */
    var failed by mutableStateOf<Set<String>>(emptySet())
        private set
    var loading by mutableStateOf(false)
        private set
    /** Each connected Mastodon / Bluesky account's stars on its own server. */
    var groups by mutableStateOf<List<ServerGroup>>(emptyList())
        private set

    data class ServerGroup(
        /** The account's own ID (`mastodon:host:name`, `bluesky:did`). */
        val id: String,
        val isMastodon: Boolean,
        /** "@name" or the Bluesky display name, with the account's server / handle under it. */
        val title: String,
        val badge: String,
        val avatarUrl: String?,
        val posts: List<FeedPost> = emptyList(),
        /** Where the next (older) page continues; null when the account's list has been read to its end. */
        val next: String? = null,
        val loading: Boolean = false,
        val failed: Boolean = false,
        /** Whether what failed was a read from the start (the first read, or a refresh) rather than a later page, which is what "Retry" repeats. */
        val failedFromStart: Boolean = false,
        val loaded: Boolean = false,
        /** Which incarnation of the account's group this is: a read begun for an earlier one must not write into this one. */
        val epoch: String = UUID.randomUUID().toString(),
    )

    // Stars on this device

    private val federatedPosts by lazy { FederatedPostLoader(app.accounts) }

    /**
     * Fetches the starred posts not shown yet; [refreshAll] (pull to refresh) asks for every one again, so an edited post updates and a deleted one
     * says so. A Rellm post is read from its own server; a Mastodon or Bluesky one from its own network (the post alone, no conversation).
     */
    fun load(refreshAll: Boolean = false) {
        scope.launch {
            val entries = app.stars.items.filter { refreshAll || posts[it.key] == null }
            if (entries.isEmpty()) return@launch
            loading = true
            try {
                coroutineScope {
                    entries.map { entry ->
                        async {
                            try {
                                val post = if (entry.kind == SourceKind.RELLM) app.dataSource(entry.host).post(entry.sourceId)
                                else federatedPosts.post(FeedSource(entry.kind, entry.host), entry.sourceId)
                                Triple(entry.key, post, post == null)
                            } catch (e: CancellationException) { throw e } catch (e: Exception) {
                                // A server that didn't answer isn't a post that is gone: it is left to try again. A Mastodon status the instance says
                                // it doesn't have (404) or has removed (410) is gone.
                                Triple(entry.key, null, e is MastodonException && (e.status == 404 || e.status == 410))
                            }
                        }
                    }.awaitAll()
                }.forEach { (key, post, gone) ->
                    when {
                        post != null -> { posts = posts + (key to post); missing = missing - key; failed = failed - key }
                        gone -> { posts = posts - key; missing = missing + key; failed = failed - key }
                        posts[key] == null -> failed = failed + key
                    }
                }
            } finally { loading = false }
        }
    }

    // Stars kept on a server

    private fun currentAccounts(): List<ServerGroup> {
        val book = app.accounts.book
        return book.enabledMastodon.map { ServerGroup(it.id, true, "@${it.username}", it.instanceHost, it.avatarUrl) } +
            book.enabledBluesky.map { ServerGroup(it.id, false, it.displayName?.takeIf(String::isNotEmpty) ?: "@${it.handle}", "@${it.handle}", it.avatarUrl) }
    }

    /** Reads the first page of every connected account's server-side stars (all of them again with [refreshAll]). Accounts switched off or signed out drop out. */
    fun loadServer(refreshAll: Boolean = false) {
        if (refreshAll) { serverStarOverrides = emptyMap(); serverStarDeltas = emptyMap(); serverStarCounts = emptyMap() }
        val old = groups.associateBy { it.id }
        groups = currentAccounts().map { account -> (old[account.id] ?: account).copy(title = account.title, badge = account.badge, avatarUrl = account.avatarUrl) }
        publishBadges()
        for (group in groups) if (refreshAll || !group.loaded) scope.launch { loadPage(group.id, fromStart = true) }
    }

    fun loadMore(id: String) { scope.launch { loadPage(id, fromStart = false) } }

    /** Tries again what failed: the first read of the account's list, else its next page. */
    fun retry(id: String) {
        val group = groups.firstOrNull { it.id == id } ?: return
        scope.launch { loadPage(id, fromStart = !group.loaded || group.failedFromStart) }
    }

    private fun update(id: String, epoch: String, change: (ServerGroup) -> ServerGroup) {
        groups = groups.map { if (it.id == id && it.epoch == epoch) change(it) else it }
        publishBadges()
    }

    private suspend fun loadPage(id: String, fromStart: Boolean) {
        val group = groups.firstOrNull { it.id == id } ?: return
        if (group.loading) return
        val epoch = group.epoch
        fun current() = groups.firstOrNull { it.id == id && it.epoch == epoch }
        var cursor = if (fromStart) null else group.next
        if (!fromStart && (cursor == null || !group.loaded)) return
        update(id, epoch) { it.copy(loading = true, failed = false) }
        val book = app.accounts.book
        var pagesRead = 0
        try {
            var replacing = fromStart
            // A read from the start follows the pages until a good number of stars are in hand, so the count on the star button and the tab
            // means something before anything is scrolled. A later page (scrolling) reads on a few pages only until something is added.
            for (step in 0 until (if (fromStart) MAX_PAGES else 6)) {
                val page: FeedLoader.Page = if (group.isMastodon) {
                    val account = book.mastodon.firstOrNull { it.id == id } ?: throw CancellationException()
                    app.loader.favourites(account, cursor)
                } else {
                    val account = book.bluesky.firstOrNull { it.id == id } ?: throw CancellationException()
                    app.loader.likes(account, cursor)
                }
                var added = 0
                update(id, epoch) { g ->
                    val incoming = page.posts.filter { serverStarOverrides[starKey(id, it)] != false }
                    if (replacing) {
                        // A like made here while this read was under way may not be in the page yet (the instance or AppView lags, or the read began first): it
                        // stays, at the top, until the server's own list shows it.
                        val listed = incoming.map { it.id }.toSet()
                        val fresh = g.posts.filter { post -> serverStarOverrides[starKey(id, post)] == true && post.id !in listed && incoming.none { sameStatus(it, post) } }
                        added = fresh.size + incoming.size
                        g.copy(posts = fresh + incoming, next = page.next, loaded = true, failed = false, failedFromStart = false)
                    } else {
                        // (A status can arrive under the account's own instance's id while a copy seen through another instance is already listed -- the one a
                        // like made here added: the server's copy takes its place.)
                        val known = g.posts.map { it.id }.toSet()
                        val canonical = incoming.filter { it.id !in known }
                        val swapped = g.posts.map { old -> canonical.firstOrNull { sameStatus(old, it) } ?: old }
                        val new = canonical.filter { post -> swapped.none { it.id == post.id } }
                        added = new.size
                        g.copy(posts = swapped + new, next = page.next, loaded = true, failed = false, failedFromStart = false)
                    }
                }
                if (current() == null) return
                replacing = false
                pagesRead++
                val next = page.next
                if (next == null || next == cursor) break
                if (fromStart) { if ((current()?.posts?.size ?: 0) >= MAX_STARS) break } else if (added > 0) break
                cursor = next
            }
            update(id, epoch) { it.copy(loading = false) }
        } catch (e: CancellationException) {
            update(id, epoch) { it.copy(loading = false) }
        } catch (e: Exception) {
            // A later page failing keeps what is already loaded (and says there is more) rather than failing the whole list; only the first page's
            // failure is a failure -- except an account that needs signing in again, which is said.
            val keepsWhatLoaded = fromStart && pagesRead > 0 && current()?.posts?.isNotEmpty() == true && FeedFailure.message(e) != "Sign in again"
            update(id, epoch) { it.copy(loading = false, failed = true, failedFromStart = if (keepsWhatLoaded) false else fromStart) }
        }
    }

    // Starring a Mastodon / Bluesky post from a card

    /** What the reader has just starred or unstarred through an account (`accountId|post`), which the account's list (read earlier, and lagging behind a write on Bluesky) doesn't know yet. Dropped when the lists are read again from the start. */
    private var serverStarOverrides by mutableStateOf<Map<String, Boolean>>(emptyMap())
    /** The last star set or removed here per post and account; unlike the overrides, a refresh keeps it (a post read earlier says the old thing). */
    private var starWrites by mutableStateOf<Map<String, Boolean>>(emptyMap())
    /** The net change to a post's like count from what the reader did here, for a post whose server didn't say a new count. */
    private var serverStarDeltas by mutableStateOf<Map<String, Int>>(emptyMap())
    /** The like count an account's instance reported after a favourite (Mastodon). */
    private var serverStarCounts by mutableStateOf<Map<String, Int>>(emptyMap())
    /** Bluesky like records made here, kept so an unlike straight after still finds its record. */
    private val knownLikes = HashMap<String, String>()
    private var starsInFlight by mutableStateOf<Set<String>>(emptySet())
    /** Why the last star couldn't be saved, and for which post; that post's button shows it and clears it (so only one message is up however many cards are on screen). */
    var serverStarError by mutableStateOf<Pair<String, String>?>(null)
    /** The state a network write was refused for, per post: an ordinary tap forgets it, "Try Again" sends it. */
    private var failedStarWrites by mutableStateOf<Map<String, FailedStar>>(emptyMap())

    /** A refused write: the state asked for and the account that was asked (a retry goes to *that* account, even if the reader has switched since). */
    private data class FailedStar(val accountId: String, val starring: Boolean)

    fun hasFailedStar(post: FeedPost): Boolean = post.id in failedStarWrites

    /**
     * What a Mastodon/Bluesky post's heart shows: bookmarked on this device *or* starred on the network. (The star of a post of a network the
     * reader has no account on is the bookmark alone.)
     */
    fun isFederatedStarred(post: FeedPost): Boolean {
        if (app.stars.isStarred(post)) return true
        val account = serverStarAccount(post) ?: return false
        return isServerStarred(post, account)
    }

    /**
     * The heart on a Mastodon/Bluesky post. A tap goes by what the heart shows: filled takes both the bookmark and the network's star off, empty
     * puts both on (so a bookmark made while signed out is taken off, not liked, after signing in). The device is set at once; the network is
     * asked only if it disagrees, and a refusal leaves the bookmark and says why (the error's "Try Again" repeats the refused state).
     */
    fun toggleFederatedStar(post: FeedPost) {
        val account = serverStarAccount(post)
        // (A tap while the last one is still being answered is ignored.)
        if (account != null && starKey(account, post) in starsInFlight) return
        val starring = !isFederatedStarred(post)
        failedStarWrites = failedStarWrites - post.id
        if (serverStarError?.first == post.id) serverStarError = null
        applyFederatedStar(post, account, starring)
    }

    /** Sends again the star state that was refused. */
    fun retryFailedStar(post: FeedPost) {
        val failed = failedStarWrites[post.id] ?: return
        serverStarError = null
        // (An account that has been signed out or switched off meanwhile can't be asked: the bookmark is set, the network write is dropped.)
        val account = failed.accountId.takeIf { id -> app.accounts.book.let { b -> b.enabledMastodon.any { it.id == id } || b.enabledBluesky.any { it.id == id } } }
        failedStarWrites = failedStarWrites - post.id
        applyFederatedStar(post, account, failed.starring)
    }

    private fun applyFederatedStar(post: FeedPost, account: String?, starring: Boolean) {
        if (app.stars.set(post, starring)) app.refreshStarBadges()
        if (account != null) toggleServerStar(post, account, starring)
    }

    /** One post, however it was reached: a Mastodon status is named by its address (its ID means something only to the instance that served it, so two copies of one post have two IDs), a Bluesky post by its `at://` URI. */
    private fun starKey(accountId: String, post: FeedPost): String {
        val identity = if (post.source.kind == SourceKind.MASTODON) (post.permalink ?: "${post.source.host}/${post.sourceId}") else post.sourceId
        return "$accountId|$identity"
    }

    private fun sameStatus(a: FeedPost, b: FeedPost): Boolean {
        if (a.source == b.source && a.sourceId == b.sourceId) return true
        // (A status seen through another instance has another ID there, but the same address.)
        return a.source.kind == SourceKind.MASTODON && a.permalink != null && a.permalink == b.permalink
    }

    /** The connected account a Mastodon/Bluesky post's star would go through; null when there is none (or for a Rellm post), in which case the card shows the plain count. */
    fun serverStarAccount(post: FeedPost): String? = app.accounts.book.serverStarAccountId(post.source)

    fun isServerStarred(post: FeedPost, accountId: String): Boolean {
        // What was done here wins; then what the account itself said when the post was read (so an older like shows filled before the
        // account's list is read); then that list.
        val key = starKey(accountId, post)
        serverStarOverrides[key]?.let { return it }
        if (groups.firstOrNull { it.id == accountId }?.posts?.any { sameStatus(it, post) } == true) return true
        // (A like or unlike made here outlives a refresh of the list, so a card read earlier can't bring back a like that was taken away.)
        starWrites[key]?.let { return it }
        return post.viewerStar?.takeIf { it.accountId == accountId }?.starred == true
    }

    /** The count to show: what the instance last said, else the post's own count moved by what was done here. */
    fun serverStarCount(post: FeedPost, accountId: String?): Int {
        // (No account of that network: the network's own count is left alone.)
        if (accountId == null) return post.likeCount
        val key = starKey(accountId, post)
        return serverStarCounts[key] ?: maxOf(0, post.likeCount + (serverStarDeltas[key] ?: 0))
    }

    /** Favourites / likes the post through the account chosen for it, or takes it back. The card shows the change at once and goes back to what it was ([serverStarError] set) if the network refuses it. */
    fun toggleServerStar(post: FeedPost, account: String? = null, starring: Boolean? = null) {
        // (The account the button showed, so the change is made by the account whose state it displayed.)
        val accountId = account ?: serverStarAccount(post) ?: return
        val key = starKey(accountId, post)
        if (key in starsInFlight) return
        val starring = starring ?: !isServerStarred(post, accountId)
        // (Asking the network for what it already says would be a no-op write, and would move the count.)
        if (starring == isServerStarred(post, accountId)) return
        val before = Triple(serverStarOverrides[key], serverStarDeltas[key], serverStarCounts[key])
        starsInFlight = starsInFlight + key
        serverStarOverrides = serverStarOverrides + (key to starring)
        serverStarDeltas = serverStarDeltas + (key to ((before.second ?: 0) + if (starring) 1 else -1))
        serverStarCounts = serverStarCounts - key
        scope.launch {
            try {
                when (val result = app.accounts.setServerStar(starring, post, accountId, knownLikes[key])) {
                    is ServerStarResult.Mastodon -> result.count?.let { serverStarCounts = serverStarCounts + (key to it) }
                    is ServerStarResult.BlueskyLiked -> knownLikes[key] = result.likeUri
                    ServerStarResult.BlueskyUnliked -> knownLikes.remove(key)
                    // Already as asked (a like the list hadn't shown, one already gone): the count didn't move.
                    ServerStarResult.Unchanged -> serverStarDeltas = if (before.second == null) serverStarDeltas - key else serverStarDeltas + (key to before.second!!)
                }
                starWrites = starWrites + (key to starring)
                failedStarWrites = failedStarWrites - post.id
                // The account's list shows it too, so the Server tab and its count follow.
                groups = groups.map { g ->
                    if (g.id != accountId) g else g.copy(posts = g.posts.filterNot { sameStatus(it, post) }.let { if (starring) listOf(post) + it else it })
                }
                publishBadges()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                serverStarOverrides = before.first?.let { serverStarOverrides + (key to it) } ?: (serverStarOverrides - key)
                serverStarDeltas = before.second?.let { serverStarDeltas + (key to it) } ?: (serverStarDeltas - key)
                serverStarCounts = before.third?.let { serverStarCounts + (key to it) } ?: (serverStarCounts - key)
                failedStarWrites = failedStarWrites + (post.id to FailedStar(accountId, starring))
                serverStarError = post.id to starFailure(e)
            } finally {
                starsInFlight = starsInFlight - key
            }
        }
    }

    private fun starFailure(e: Throwable): String = when {
        e is AccountException && (e.error == AccountError.SESSION_ENDED || e.error == AccountError.NOT_SIGNED_IN) -> "Sign in to that account again to star posts."
        e is MastodonException && (e.kind == MastodonException.Kind.UNAUTHORIZED) -> "Sign in to that account again to star posts."
        e is MastodonException && e.status == 404 -> "That server couldn't find this post."
        e is BlueskyException && e.kind == BlueskyException.Kind.EXPIRED_TOKEN -> "Sign in to that account again to star posts."
        else -> "Couldn't save the star. Check your connection and try again."
    }

    val serverCount: Int get() = groups.sumOf { it.posts.size }
    val serverHasMore: Boolean get() = groups.any { it.next != null }
    val serverLoading: Boolean get() = groups.any { it.loading }
    /** Whether the Server tab has anything to show: stars, or an account that couldn't be read (which says so, with a Retry). */
    val hasServerRows: Boolean get() = groups.any { it.posts.isNotEmpty() || it.failed }

    private fun publishBadges() {
        app.badges.value = app.badges.value.copy(starsServer = serverCount, starsServerMore = serverHasMore, starsLoading = serverLoading)
    }

    companion object {
        /** The most server stars read per account up front, and the most pages followed to get them -- the web app's `maxServerStars` / `maxServerStarPages`. */
        const val MAX_STARS = 300
        const val MAX_PAGES = 10
    }
}
