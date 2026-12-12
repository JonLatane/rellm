package org.rellm.app.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.core.FeedMode
import org.rellm.core.feed.Countabilibar
import org.rellm.core.feed.FeedAuthor
import org.rellm.core.feed.FeedAuthorFilter
import org.rellm.core.feed.FederatedRellmAuthor
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.FeedLoader
import org.rellm.core.feed.FeedPager
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedPostFilter
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.FeedWindow
import org.rellm.core.feed.countable
import java.time.Instant

/** What a posts list shows right now. */
data class PostsState(
    val posts: List<FeedPost> = emptyList(),
    val chips: List<Countabilibar.SourceCount> = emptyList(),
    val loading: Boolean = true,
    val finished: Boolean = false,
    val failures: List<Pair<FeedSource, String>> = emptyList(),
    val hasMoreToReveal: Boolean = false,
)

/**
 * The Posts feed (and Home's, and a profile's): every source's pages merged by the frontier rule (see `FeedPager`), a window that grows
 * as the reader scrolls, search, a "before" cutoff, and the Countabilibar's hiding. The list stays right while some source still has
 * pages: nothing older than what an unfinished source has handed over so far is shown.
 */
class PostsModel(
    private val app: AppModel,
    filter: FeedAuthorFilter? = null,
    private val followsDefaultFeed: Boolean = false,
    initialSearch: String = "",
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var generation = 0
    private var jobs = mutableListOf<Job>()

    /** Whose posts a profile shows: the person, and the linked Rellm profiles while the reader has them on ([setFederated]). */
    var filter by mutableStateOf(filter)
        private set

    var chosenMode by mutableStateOf<FeedMode?>(null)
        private set
    var search by mutableStateOf(initialSearch)
        private set
    var before by mutableStateOf<Instant?>(null)
        private set
    var bar by mutableStateOf(Countabilibar())
        private set
    var state by mutableStateOf(PostsState())
        private set

    private var pager = FeedPager(emptyList())
    private var window = FeedWindow()
    private var loadedOnce = false
    private var committedSearch = initialSearch
    private var lastAccountsKey = ""

    /** The sort the feed starts in: the reader's own default, else the server's. */
    val mode: FeedMode
        get() = chosenMode ?: if (followsDefaultFeed) (app.prefs.defaultFeed ?: app.branding.value.defaultFeedMode) else FeedMode.RECENT

    val effectiveMode: FeedMode get() = mode.effective(search, before)

    fun start() {
        val key = accountsKey()
        if (loadedOnce && key == lastAccountsKey) return
        lastAccountsKey = key
        reload()
    }

    /** Anything that changes which sources are read (accounts, switches). */
    private fun accountsKey(): String {
        val b = app.accounts.book
        // (Approval too: a recommended private server or instance the reader then adds becomes readable.)
        return listOf(b.rellm.map { it.id + it.enabled + it.needsPassword }, b.enabledMastodon.map { it.id }, b.enabledBluesky.map { it.id }, b.pausedSources.toList().sorted(), b.extraServers, b.browsedMastodon, b.browsedBluesky, b.autoAdded, b.autoAddedInstances).joinToString("|")
    }

    fun chooseMode(newMode: FeedMode) { if (newMode != chosenMode) { chosenMode = newMode; reload() } }
    fun updateSearch(text: String) { if (text != search) search = text }
    /** Reloads when the text differs from what the list was last loaded for (the first, unchanged one is a no-op). */
    fun commitSearch() { if (search != committedSearch) reload() }
    fun updateBefore(date: Instant?) { before = date; reload() }

    fun toggle(source: FeedSource) {
        bar = bar.toggle(source)
        pager.ignored = bar.hiddenSources
        publish()
        pump()
    }

    fun toggle(author: FeedAuthor) {
        bar = bar.toggle(author)
        // The server leaves the person out of the next pages too, so what was loaded stays and what follows is without them.
        reload()
    }

    fun setHidden(hidden: Boolean, source: FeedSource) { if (bar.isHidden(source) != hidden) toggle(source) }
    fun setHidden(hidden: Boolean, author: FeedAuthor) { if (bar.isHidden(author) != hidden) toggle(author) }

    /** The linked Rellm profiles whose posts are read along with the person's (as the profile loads them and the switch is flipped). */
    fun setFederated(authors: List<FederatedRellmAuthor>) {
        val current = filter ?: return
        if (current.federated == authors) return
        filter = current.copy(federated = authors)
        if (loadedOnce) reload()
    }

    fun showAll() { bar = bar.showAll(); reload() }

    /** Takes the sort the server now says its feed starts in, unless the reader picked one. */
    fun applyServerDefault() { if (chosenMode == null && followsDefaultFeed && app.prefs.defaultFeed == null) reload() }

    /** Drops the "Posts Before" cutoff (the combined Home feed has no such row). */
    fun clearBefore() { if (before != null) updateBefore(null) }

    fun reload() {
        generation++
        jobs.forEach { it.cancel() }
        jobs.clear()
        loadedOnce = true
        committedSearch = search
        val mode = effectiveMode
        val book = app.accounts.book
        val sources = FeedLoader.sources(book, app.endpoint.host, mode, filter)
        pager = FeedPager(sources, mode.order(search, before)).also { it.ignored = bar.hiddenSources }
        window = FeedWindow()
        state = state.copy(loading = true, finished = false, failures = emptyList(), posts = if (sources.isEmpty()) emptyList() else state.posts)
        if (sources.isEmpty()) { publish(); return }
        pump()
    }

    fun revealMore() {
        if (window.remaining(visibleCandidates()) > 0 || !state.finished) {
            window = window.revealMore()
            publish()
            pump()
        }
    }

    private fun postFilter(): FeedPostFilter {
        if (app.prefs.showFeaturedPosts && app.prefs.showSensitiveMedia) return FeedPostFilter.SHOW_ALL
        val hidden = HashMap<String, Set<String>>()
        if (!app.prefs.showFeaturedPosts) {
            hidden[app.endpoint.host] = app.branding.value.customNavPostIds
            for ((host, branding) in app.otherBrandings.value) hidden[host] = branding.customNavPostIds
        }
        return FeedPostFilter(hidden, !app.prefs.showSensitiveMedia)
    }

    private fun visibleCandidates(): List<FeedPost> = bar.filteredPosts(postFilter().apply(pager.safe()))

    private fun publish() {
        val filter = postFilter()
        val safe = bar.filteredPosts(filter.apply(pager.safe()))
        val everything = filter.apply(pager.everything())
        bar = bar.registered(everything.map { it.countable() }, pager.feeds.map { it.source })
        // Counted as shown: the hidden are still listed (as unchecked chips), the rest by what is loaded.
        val chips = bar.counts(everything.map { it.countable() }, pager.feeds.map { it.source })
        state = PostsState(
            posts = window.visible(safe), chips = chips, loading = pager.isLoading || (pager.feeds.isNotEmpty() && pager.feeds.any { !it.started }),
            finished = pager.isFinished, failures = pager.failures, hasMoreToReveal = window.remaining(safe) > 0 || !pager.isFinished,
        )
    }

    /** Loads what is needed: every source's first page, then more while the window has too little ahead of it. */
    private fun pump() {
        val g = generation
        while (true) {
            val next = pager.sourceToLoadNext() ?: break
            val fresh = pager.feeds.first { it.source == next }.let { !it.started }
            if (!fresh && !window.wantsMoreLoaded(visibleCandidates())) break
            pager.begin(next)
            val cursor = pager.feeds.first { it.source == next }.next
            val mode = effectiveMode
            val excluded = bar.excludedAuthorIds(next)
            val job = scope.launch {
                try {
                    val page = app.loader.page(next, mode, cursor, excluded, filter, search.takeIf { it.isNotBlank() }, before)
                    if (g != generation) return@launch
                    pager.land(next, page.posts, page.next, unfinishedAuthors = page.unfinishedAuthors)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    if (g != generation) return@launch
                    pager.fail(next, FeedFailure.message(e))
                }
                publish()
                pump()
            }
            jobs += job
        }
        publish()
    }

    fun close() { scope.cancel() }
}
