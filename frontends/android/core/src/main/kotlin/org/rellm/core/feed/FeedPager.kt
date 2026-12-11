package org.rellm.core.feed

import org.rellm.core.FeedOrder

/** One source's loaded pages and the cursor for the next. */
data class SourceFeed(
    val source: FeedSource,
    val posts: List<FeedPost> = emptyList(),
    val next: String? = null,
    val started: Boolean = false,
    val loading: Boolean = false,
    val failure: String? = null,
) {
    val hasMore: Boolean get() = started && next != null && failure == null
}

/**
 * Merges several sources' feeds, showing only what is safe: nothing older than what an unfinished source has handed over so far
 * (the web app's `PostsPage.Paging` frontier).
 */
class FeedPager(sources: List<FeedSource>, var order: FeedOrder = FeedOrder.RECENCY) {
    var feeds: List<SourceFeed> = sources.map { SourceFeed(it) }
        private set
    var ignored: Set<FeedSource> = emptySet()
    /** Sources whose first page is in but whose standing isn't known yet (branding): they take no part in what is safe. */
    var held: Set<FeedSource> = emptySet()
    var deduplicate = true

    private val active: List<SourceFeed> get() = feeds.filter { it.source !in ignored && it.source !in held }

    private fun update(source: FeedSource, change: (SourceFeed) -> SourceFeed) {
        feeds = feeds.map { if (it.source == source) change(it) else it }
    }

    fun begin(source: FeedSource) = update(source) { it.copy(loading = true, failure = null) }

    fun land(source: FeedSource, posts: List<FeedPost>, next: String?, replacing: Boolean = false) = update(source) { feed ->
        val base = if (replacing) emptyList() else feed.posts
        val known = base.mapTo(HashSet()) { it.id }
        feed.copy(posts = base + posts.filter { known.add(it.id) }, next = next, started = true, loading = false, failure = null)
    }

    fun fail(source: FeedSource, message: String) = update(source) { it.copy(loading = false, started = true, failure = message) }

    fun reset(order: FeedOrder? = null) {
        if (order != null) this.order = order
        feeds = feeds.map { SourceFeed(it.source) }
    }

    private fun frontierMillis(feed: SourceFeed): Long? = feed.posts.minOfOrNull { it.sortDate.toEpochMilli() }

    private fun ranked(feed: SourceFeed) = feed.posts.mapIndexed { i, p -> p to i }

    private val recencyOrder = Comparator<Pair<FeedPost, Int>> { a, b ->
        if (a.first.sortDate != b.first.sortDate) b.first.sortDate.compareTo(a.first.sortDate) else a.first.id.compareTo(b.first.id)
    }

    fun sorted(): List<FeedPost> {
        val entries = active.flatMap(::ranked)
        val ordered = when (order) {
            FeedOrder.RECENCY -> entries.sortedWith(recencyOrder)
            FeedOrder.RANK -> entries.sortedWith(compareBy<Pair<FeedPost, Int>> { it.second }.then(recencyOrder))
        }
        val seen = HashSet<String>()
        return ordered.map { it.first }.filter { !deduplicate || seen.add(it.id) }
    }

    /** Every loaded post of every source (even ignored), for counting. */
    fun everything(): List<FeedPost> {
        val saved = ignored
        ignored = emptySet()
        try { return sorted() } finally { ignored = saved }
    }

    fun safe(): List<FeedPost> {
        val all = sorted()
        // A source not heard from yet (or with pages left but nothing delivered) could precede anything.
        if (active.any { !it.started || (it.hasMore && it.posts.isEmpty()) }) return emptyList()
        val open = active.filter { it.hasMore }
        return when (order) {
            FeedOrder.RECENCY -> {
                val bound = open.mapNotNull(::frontierMillis).maxOrNull() ?: return all
                all.filter { it.sortDate.toEpochMilli() >= bound }
            }
            FeedOrder.RANK -> {
                val bound = open.filter { it.posts.isNotEmpty() }.minOfOrNull { it.posts.size - 1 } ?: return all
                val ranks = HashMap<String, Int>()
                active.flatMap(::ranked).forEach { ranks[it.first.id] = it.second }
                all.filter { (ranks[it.id] ?: 0) <= bound }
            }
        }
    }

    fun sourceToLoadNext(): FeedSource? {
        active.firstOrNull { !it.started && !it.loading }?.let { return it.source }
        val open = active.filter { it.hasMore && !it.loading }
        if (open.isEmpty()) return null
        return when (order) {
            // The list is safe down to the newest frontier, so the source that stops it there is the one whose next page reveals more.
            FeedOrder.RECENCY -> open.maxByOrNull { frontierMillis(it) ?: 0 }?.source
            FeedOrder.RANK -> open.minByOrNull { it.posts.size }?.source
        }
    }

    val isFinished: Boolean get() = feeds.filter { it.source !in ignored }.all { it.started && !it.loading && !it.hasMore }
    val isLoading: Boolean get() = feeds.any { it.loading }
    val failures: List<Pair<FeedSource, String>> get() = feeds.mapNotNull { f -> f.failure?.let { f.source to it } }
    val loadedCount: Int get() = feeds.sumOf { it.posts.size }
}

/** How much of the safe list is rendered: grows as the reader scrolls. */
data class FeedWindow(val shown: Int = STEP) {
    fun revealMore() = copy(shown = shown + STEP)
    fun visible(posts: List<FeedPost>): List<FeedPost> = posts.take(shown)
    fun remaining(posts: List<FeedPost>) = maxOf(0, posts.size - shown)
    fun wantsMoreLoaded(posts: List<FeedPost>) = posts.size - shown < STEP

    companion object { const val STEP = 25 }
}
