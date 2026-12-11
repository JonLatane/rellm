package org.rellm.core.feed

/** Anything the Countabilibar counts: posts, events, people. */
interface Countable {
    val countSource: FeedSource
    val countAuthor: FeedAuthor
    val countBoostedBy: FeedAuthor? get() = null
}

fun FeedPost.countable() = object : Countable {
    override val countSource = source
    override val countAuthor = author
    override val countBoostedBy = boostedBy
}

fun FeedEvent.countable() = object : Countable {
    override val countSource = source
    override val countAuthor = author
}

fun FeedUser.countable() = object : Countable {
    override val countSource = source
    override val countAuthor = author
}

/**
 * The row of per-server (and per-person) chips above a list: counts what is shown and lets the reader uncheck servers and people
 * to hide them. Immutable: every change answers a new bar.
 */
data class Countabilibar(
    val hiddenSources: Set<FeedSource> = emptySet(),
    val hiddenAuthors: Map<FeedSource, Set<String>> = emptyMap(),
    private val knownAuthors: Map<FeedSource, Map<String, FeedAuthor>> = emptyMap(),
    private val knownSources: List<FeedSource> = emptyList(),
) {
    data class AuthorCount(val author: FeedAuthor, val count: Int, val isHidden: Boolean) {
        val id: String get() = "${author.source.id}/${author.id}"
    }

    data class SourceCount(val source: FeedSource, val count: Int, val isHidden: Boolean, val authors: List<AuthorCount>) {
        val id: String get() = source.id
        val title: String get() = if (source.kind == SourceKind.BLUESKY) "Bluesky" else source.host
        val hiddenAuthorCount: Int get() = authors.count { it.isHidden }
    }

    fun isHidden(source: FeedSource): Boolean = source in hiddenSources
    fun isHidden(author: FeedAuthor): Boolean = hiddenAuthors[author.source]?.contains(author.id) == true
    fun isHidden(item: Countable): Boolean = isHidden(item.countSource) || isHidden(item.countAuthor) || (item.countBoostedBy?.let(::isHidden) == true)
    fun isHidden(post: FeedPost): Boolean = isHidden(post.countable())
    val hasHidden: Boolean get() = hiddenSources.isNotEmpty() || hiddenAuthors.values.any { it.isNotEmpty() }

    fun toggle(source: FeedSource) = copy(hiddenSources = if (source in hiddenSources) hiddenSources - source else hiddenSources + source)

    fun toggle(author: FeedAuthor): Countabilibar {
        val set = hiddenAuthors[author.source].orEmpty().let { if (author.id in it) it - author.id else it + author.id }
        val known = knownAuthors[author.source].orEmpty() + (author.id to author)
        return copy(
            hiddenAuthors = if (set.isEmpty()) hiddenAuthors - author.source else hiddenAuthors + (author.source to set),
            knownAuthors = knownAuthors + (author.source to known),
        )
    }

    fun showAll() = copy(hiddenSources = emptySet(), hiddenAuthors = emptyMap())

    fun excludedAuthorIds(source: FeedSource): List<String> = hiddenAuthors[source].orEmpty().sorted()
    fun shouldFetch(source: FeedSource): Boolean = !isHidden(source)

    /** Remembers the people and servers seen, so hidden ones stay listed (they are what the reader needs to undo). */
    fun registered(items: List<Countable>, sources: List<FeedSource>): Countabilibar {
        val known = knownAuthors.toMutableMap()
        for (item in items) known[item.countSource] = known[item.countSource].orEmpty() + (item.countAuthor.id to item.countAuthor)
        return copy(knownAuthors = known, knownSources = sources)
    }

    fun counts(items: List<Countable>, sources: List<FeedSource>): List<SourceCount> {
        val perSource = LinkedHashMap<FeedSource, LinkedHashMap<String, Pair<FeedAuthor, Int>>>()
        for (item in items) {
            val authors = perSource.getOrPut(item.countSource) { LinkedHashMap() }
            val entry = authors[item.countAuthor.id] ?: (item.countAuthor to 0)
            authors[item.countAuthor.id] = entry.first to entry.second + 1
        }
        val all = (sources + knownSources + perSource.keys).distinct()
        val chips = all.map { source ->
            val authors = LinkedHashMap(perSource[source].orEmpty())
            // Hidden authors with no loaded posts stay listed.
            for (id in hiddenAuthors[source].orEmpty()) if (id !in authors) knownAuthors[source]?.get(id)?.let { authors[id] = it to 0 }
            val list = authors.values.map { AuthorCount(it.first, it.second, isHidden(it.first)) }
                .sortedWith(compareByDescending<AuthorCount> { it.count }.thenBy(String.CASE_INSENSITIVE_ORDER) { it.author.name })
            SourceCount(source, list.sumOf { it.count }, isHidden(source), list)
        }
        // A source with nothing to show has no chip, unless it is unchecked (or has an unchecked author): that is what the chip is there to undo.
        return chips.filter { it.count > 0 || it.isHidden || it.hiddenAuthorCount > 0 }
            .sortedWith(compareByDescending<SourceCount> { it.count }.thenBy(String.CASE_INSENSITIVE_ORDER) { it.title })
    }

    /** Per-server counts only (People: each row is one person). */
    fun sourceCounts(items: List<Countable>, sources: List<FeedSource>): List<SourceCount> {
        val perSource = HashMap<FeedSource, Int>()
        for (item in items) perSource[item.countSource] = (perSource[item.countSource] ?: 0) + 1
        return (sources + perSource.keys.sortedBy { it.id }).distinct()
            .map { SourceCount(it, perSource[it] ?: 0, isHidden(it), emptyList()) }
            .filter { it.count > 0 || it.isHidden }
            .sortedWith(compareByDescending<SourceCount> { it.count }.thenBy(String.CASE_INSENSITIVE_ORDER) { it.title })
    }

    fun filteredPosts(posts: List<FeedPost>) = posts.filter { !isHidden(it) }
    fun filteredEvents(events: List<FeedEvent>) = events.filter { !isHidden(it.countable()) }
    fun filteredUsers(users: List<FeedUser>) = users.filter { !isHidden(it.countable()) }
}
