package org.rellm.core.feed

/** What a Countabilibar counts. */
enum class CountKind(val singular: String, val plural: String) {
    // In the order a mixed count reads: "3 events, 5 posts".
    EVENT("event", "events"), POST("post", "posts"), PERSON("person", "people"), VIDEO("video", "videos"), TRACK("track", "tracks"), IMAGE("image", "images");

    fun noun(count: Int) = if (count == 1) singular else plural

    companion object {
        /**
         * A count of `total` items, `kinds` of each: just the number while there is one kind, else "3 events, 5 posts" (a kind with none is
         * left out). A count with no breakdown (a hand-made chip) is the number too.
         */
        fun label(total: Int, kinds: Map<CountKind, Int>): String {
            val present = entries.filter { (kinds[it] ?: 0) > 0 }
            if (present.size <= 1) return total.toString()
            return present.joinToString(", ") { "${kinds[it]} ${it.noun(kinds[it] ?: 0)}" }
        }

        /** The same, for TalkBack: "3 events, 5 posts", or "7 posts" (the page's `noun`) for one kind. */
        fun spoken(total: Int, kinds: Map<CountKind, Int>, noun: String): String =
            if (label(total, kinds) == total.toString()) "$total $noun" else label(total, kinds)
    }
}

/** Anything the Countabilibar counts: posts, events, people. */
interface Countable {
    val countSource: FeedSource
    val countAuthor: FeedAuthor
    val countBoostedBy: FeedAuthor? get() = null
    /** What is being counted, so a bar counting more than one kind (Home: events and posts) can say so. */
    val countKind: CountKind
}

fun FeedPost.countable() = object : Countable {
    override val countSource = source
    override val countAuthor = author
    override val countBoostedBy = boostedBy
    override val countKind = CountKind.POST
}

fun FeedEvent.countable() = object : Countable {
    override val countSource = source
    override val countAuthor = author
    override val countKind = CountKind.EVENT
}

fun FeedUser.countable() = object : Countable {
    override val countSource = source
    override val countAuthor = author
    override val countKind = CountKind.PERSON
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
    data class AuthorCount(val author: FeedAuthor, val count: Int, val isHidden: Boolean, val kinds: Map<CountKind, Int> = emptyMap()) {
        val id: String get() = "${author.source.id}/${author.id}"
        /** "3 events, 5 posts" when the count mixes kinds, else the number. */
        val label: String get() = CountKind.label(count, kinds)
    }

    data class SourceCount(val source: FeedSource, val count: Int, val isHidden: Boolean, val authors: List<AuthorCount>, val kinds: Map<CountKind, Int> = emptyMap()) {
        val id: String get() = source.id
        val title: String get() = source.title
        val hiddenAuthorCount: Int get() = authors.count { it.isHidden }
        /** "3 events, 5 posts" when the count mixes kinds, else the number. */
        val label: String get() = CountKind.label(count, kinds)
        fun spoken(noun: String): String = CountKind.spoken(count, kinds, noun)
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

    /** Sets (not flips) whether a source is hidden: Home drives several bars from one chip, which must end up in step. */
    fun setHidden(hidden: Boolean, source: FeedSource) = if (isHidden(source) == hidden) this else toggle(source)
    fun setHidden(hidden: Boolean, author: FeedAuthor) = if (isHidden(author) == hidden) this else toggle(author)

    fun showAll() = copy(hiddenSources = emptySet(), hiddenAuthors = emptyMap())

    /** A hidden source isn't asked for anything while hidden. Hiding an *author* never changes what is asked, only what is shown. */
    fun shouldFetch(source: FeedSource): Boolean = !isHidden(source)

    /** Remembers the people and servers seen, so hidden ones stay listed (they are what the reader needs to undo). */
    fun registered(items: List<Countable>, sources: List<FeedSource>): Countabilibar {
        val known = knownAuthors.toMutableMap()
        for (item in items) known[item.countSource] = known[item.countSource].orEmpty() + (item.countAuthor.id to item.countAuthor)
        return copy(knownAuthors = known, knownSources = sources)
    }

    fun counts(items: List<Countable>, sources: List<FeedSource>): List<SourceCount> {
        class Tally(val author: FeedAuthor, var count: Int = 0, val kinds: MutableMap<CountKind, Int> = HashMap())
        val perSource = LinkedHashMap<FeedSource, LinkedHashMap<String, Tally>>()
        for (item in items) {
            val authors = perSource.getOrPut(item.countSource) { LinkedHashMap() }
            val entry = authors.getOrPut(item.countAuthor.id) { Tally(item.countAuthor) }
            entry.count += 1
            entry.kinds[item.countKind] = (entry.kinds[item.countKind] ?: 0) + 1
        }
        val all = (sources + knownSources + perSource.keys).distinct()
        val chips = all.map { source ->
            val authors = LinkedHashMap(perSource[source].orEmpty())
            // Hidden authors with no loaded posts stay listed.
            for (id in hiddenAuthors[source].orEmpty()) if (id !in authors) knownAuthors[source]?.get(id)?.let { authors[id] = Tally(it) }
            val list = authors.values.map { AuthorCount(it.author, it.count, isHidden(it.author), it.kinds.toMap()) }
                .sortedWith(compareByDescending<AuthorCount> { it.count }.thenBy(String.CASE_INSENSITIVE_ORDER) { it.author.name })
            val kinds = HashMap<CountKind, Int>()
            for (a in list) for ((k, n) in a.kinds) kinds[k] = (kinds[k] ?: 0) + n
            SourceCount(source, list.sumOf { it.count }, isHidden(source), list, kinds)
        }
        // A source with nothing to show has no chip, unless it is unchecked (or has an unchecked author): that is what the chip is there to undo.
        return chips.filter { it.count > 0 || it.isHidden || it.hiddenAuthorCount > 0 }
            .sortedWith(compareByDescending<SourceCount> { it.count }.thenBy(String.CASE_INSENSITIVE_ORDER) { it.title })
    }

    /** Per-server counts only (People: each row is one person). */
    fun sourceCounts(items: List<Countable>, sources: List<FeedSource>): List<SourceCount> {
        val perSource = HashMap<FeedSource, Int>()
        val perKind = HashMap<FeedSource, MutableMap<CountKind, Int>>()
        for (item in items) {
            perSource[item.countSource] = (perSource[item.countSource] ?: 0) + 1
            val kinds = perKind.getOrPut(item.countSource) { HashMap() }
            kinds[item.countKind] = (kinds[item.countKind] ?: 0) + 1
        }
        return (sources + perSource.keys.sortedBy { it.id }).distinct()
            .map { SourceCount(it, perSource[it] ?: 0, isHidden(it), emptyList(), perKind[it]?.toMap() ?: emptyMap()) }
            .filter { it.count > 0 || it.isHidden }
            .sortedWith(compareByDescending<SourceCount> { it.count }.thenBy(String.CASE_INSENSITIVE_ORDER) { it.title })
    }

    fun filteredPosts(posts: List<FeedPost>) = posts.filter { !isHidden(it) }
    fun filteredEvents(events: List<FeedEvent>) = events.filter { !isHidden(it.countable()) }
    fun filteredUsers(users: List<FeedUser>) = users.filter { !isHidden(it.countable()) }
}

/**
 * One chip per source from several pages' chips (Home's posts feed and events strip share one Countabilibar, as the web app's Home does): counts
 * add up, a source or author counts as hidden if any page has it hidden, and the order is the bar's own -- most first, ties by name.
 */
fun mergeSourceCounts(lists: List<List<Countabilibar.SourceCount>>): List<Countabilibar.SourceCount> {
    val bySource = LinkedHashMap<FeedSource, Countabilibar.SourceCount>()
    for (list in lists) for (chip in list) {
        val known = bySource[chip.source]
        if (known == null) { bySource[chip.source] = chip; continue }
        val kinds = HashMap(known.kinds)
        for ((k, n) in chip.kinds) kinds[k] = (kinds[k] ?: 0) + n
        val authors = known.authors.toMutableList()
        for (author in chip.authors) {
            val index = authors.indexOfFirst { it.id == author.id }
            if (index >= 0) {
                val have = authors[index]
                val authorKinds = HashMap(have.kinds)
                for ((k, n) in author.kinds) authorKinds[k] = (authorKinds[k] ?: 0) + n
                authors[index] = have.copy(count = have.count + author.count, isHidden = have.isHidden || author.isHidden, kinds = authorKinds)
            } else authors += author
        }
        authors.sortWith(compareByDescending<Countabilibar.AuthorCount> { it.count }.thenBy(String.CASE_INSENSITIVE_ORDER) { it.author.name })
        bySource[chip.source] = known.copy(count = known.count + chip.count, isHidden = known.isHidden || chip.isHidden, authors = authors, kinds = kinds)
    }
    return bySource.values.sortedWith(compareByDescending<Countabilibar.SourceCount> { it.count }.thenBy(String.CASE_INSENSITIVE_ORDER) { it.title })
}
