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
    /**
     * When one response merges several accounts that are paged separately (a profile and the profiles it links, all on one server), the ids of
     * the accounts that still have pages to give; null for a source that is one stream. The source's frontier is then how far the
     * *newest-reaching* of those has got, not its oldest post overall: a finished or far-back account's old post must not let another account's
     * next page land above what is already shown.
     */
    val unfinishedAuthors: List<String>? = null,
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
    /** Sources checked again before anything of theirs was asked for: loaded next, and not blanking the others until they land. */
    var joining: Set<FeedSource> = emptySet()
    var deduplicate = true

    /**
     * How far down the list reached (in the sources that were kept) when a source started over: until its new pages get that far, it
     * holds nothing back, so the posts already shown stay.
     */
    private data class CatchUp(val millis: Long, val rank: Int, val pages: Int = 0)
    private val catchUps = HashMap<FeedSource, CatchUp>()

    private val active: List<SourceFeed> get() = feeds.filter { it.source !in ignored && it.source !in held }

    private fun update(source: FeedSource, change: (SourceFeed) -> SourceFeed) {
        feeds = feeds.map { if (it.source == source) change(it) else it }
    }

    fun hasStarted(source: FeedSource): Boolean = feeds.firstOrNull { it.source == source }?.started == true

    fun begin(source: FeedSource) = update(source) { it.copy(loading = true, failure = null) }

    fun land(source: FeedSource, posts: List<FeedPost>, next: String?, replacing: Boolean = false, unfinishedAuthors: List<String>? = null) = update(source) { feed ->
        catchUps[source]?.let { catchUps[source] = it.copy(pages = it.pages + 1) }
        val base = if (replacing) emptyList() else feed.posts
        val known = base.mapTo(HashSet()) { it.id }
        feed.copy(
            posts = base + posts.filter { known.add(it.id) }, next = next, started = true, loading = false, failure = null, unfinishedAuthors = unfinishedAuthors,
        )
    }

    fun fail(source: FeedSource, message: String) = update(source) { it.copy(loading = false, started = true, failure = message) }

    /**
     * Changes the sources without starting the others over: those in [resetting] (and any new ones) start empty, those no longer listed
     * are dropped, and the rest keep their posts and cursors. The fresh ones are [joining], so what the others have shown stays up while
     * they load.
     */
    fun resync(sources: List<FeedSource>, resetting: Set<FeedSource>) {
        val kept = safe().filter { it.source !in resetting && it.source in sources }
        val ranks = HashMap<String, Int>()
        active.flatMap(::ranked).forEach { ranks[it.first.id] = it.second }
        val mark = kept.minOfOrNull { it.sortDate.toEpochMilli() }?.let { oldest -> CatchUp(oldest, kept.maxOf { ranks[it.id] ?: 0 }) }
        catchUps.keys.retainAll(sources.toSet())
        val old = feeds.associateBy { it.source }
        feeds = sources.map { source ->
            old[source]?.takeIf { source !in resetting } ?: SourceFeed(source).also {
                joining = joining + source
                if (mark != null) catchUps[source] = mark else catchUps.remove(source)
            }
        }
    }

    fun reset(order: FeedOrder? = null) {
        if (order != null) this.order = order
        catchUps.clear()
        feeds = feeds.map { SourceFeed(it.source) }
    }

    private fun frontierMillis(feed: SourceFeed): Long? {
        if (feed.posts.isEmpty()) return null
        val authors = feed.unfinishedAuthors
        if (!authors.isNullOrEmpty()) {
            // Each unfinished account owes posts older than its own oldest, so the list is only safe down to the *newest* of those. One with
            // nothing loaded yet (its first page hasn't landed, or failed and is being asked again) could owe anything up to now, so it
            // holds the whole source back until it answers: showing the others first would let its posts land above ones already read.
            val oldest = HashMap<String, Long>()
            for (post in feed.posts) {
                val at = post.sortDate.toEpochMilli()
                oldest[post.author.id] = minOf(oldest[post.author.id] ?: Long.MAX_VALUE, at)
            }
            if (authors.any { it !in oldest }) return Long.MAX_VALUE
            authors.maxOf { oldest.getValue(it) }.let { return it }
        }
        return feed.posts.minOf { it.sortDate.toEpochMilli() }
    }

    /** Whether a source that started over should be loaded now, however full the window is, to get back to where the list was. */
    fun isCatchingUp(source: FeedSource): Boolean = feeds.firstOrNull { it.source == source }?.let(::isLoadedAhead) == true

    private fun isLoadedAhead(feed: SourceFeed): Boolean = isCatchingUp(feed) && (catchUps[feed.source]?.pages ?: 0) < CATCH_UP_PAGES

    private fun isCatchingUp(feed: SourceFeed): Boolean {
        val mark = catchUps[feed.source] ?: return false
        if (!feed.started) return true
        if (!feed.hasMore) return false
        if (feed.posts.isEmpty()) return true
        return when (order) {
            // (At the mark isn't past it: `safe` shows only posts strictly newer than a frontier.)
            FeedOrder.RECENCY -> (frontierMillis(feed) ?: return true) >= mark.millis
            FeedOrder.RANK -> feed.posts.size - 1 < mark.rank
        }
    }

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
        if (active.any { (!it.started && it.source !in joining) || (it.hasMore && it.posts.isEmpty() && !isCatchingUp(it)) }) return emptyList()
        val open = active.filter { it.hasMore && !isCatchingUp(it) }
        return when (order) {
            FeedOrder.RECENCY -> {
                val bound = open.mapNotNull(::frontierMillis).maxOrNull() ?: return all
                // Strictly newer: a post *at* the bound can tie (same instant) with one still to come, and the id breaks the tie.
                all.filter { it.sortDate.toEpochMilli() > bound }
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
        open.firstOrNull(::isLoadedAhead)?.let { return it.source }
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

    companion object {
        /** A source still short of its mark after this many pages is no longer loaded ahead of the reader: only as they scroll. */
        const val CATCH_UP_PAGES = 10
    }
}

/** How much of the safe list is rendered: grows as the reader scrolls. */
data class FeedWindow(val shown: Int = STEP) {
    fun revealMore() = copy(shown = shown + STEP)
    fun visible(posts: List<FeedPost>): List<FeedPost> = posts.take(shown)
    fun remaining(posts: List<FeedPost>) = maxOf(0, posts.size - shown)
    fun wantsMoreLoaded(posts: List<FeedPost>) = posts.size - shown < STEP

    companion object { const val STEP = 25 }
}
