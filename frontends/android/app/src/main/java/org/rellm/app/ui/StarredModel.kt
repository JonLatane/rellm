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
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.FeedLoader
import org.rellm.core.feed.FeedPost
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

    /** Fetches the starred posts not shown yet; [refreshAll] (pull to refresh) asks for every one again, so an edited post updates and a deleted one says so. */
    fun load(refreshAll: Boolean = false) {
        scope.launch {
            val entries = app.stars.items.filter { it.kind == SourceKind.RELLM && (refreshAll || posts[it.key] == null) }
            if (entries.isEmpty()) return@launch
            loading = true
            try {
                coroutineScope {
                    entries.map { entry ->
                        async {
                            try {
                                val post = app.dataSource(entry.host).post(entry.sourceId)
                                Triple(entry.key, post, post == null)
                            } catch (e: CancellationException) { throw e } catch (e: Exception) {
                                // A server that didn't answer isn't a post that is gone: it is left to try again.
                                Triple(entry.key, null, false)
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
                    val known = g.posts.map { it.id }.toSet()
                    val new = if (replacing) page.posts else page.posts.filter { it.id !in known }
                    added = new.size
                    g.copy(posts = if (replacing) new else g.posts + new, next = page.next, loaded = true, failed = false, failedFromStart = false)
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
