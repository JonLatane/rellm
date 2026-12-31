package org.rellm.core.feed

import kotlinx.coroutines.CancellationException
import org.rellm.core.accounts.AccountBook
import org.rellm.core.FeedMode
import org.rellm.core.federation.MastodonAdapter
import org.rellm.core.federation.MastodonApi

/**
 * The videos and tracks of Mastodon and Bluesky *posts*, for the Video and Audio pages (the web app's `Shared.Federation.Media`; the iOS
 * `FederatedMedia`). Neither network has a media library to list, nor a way to ask for just the posts with a video in them, so these read
 * posts and keep the ones that have what the page lists, a few pages at a time until enough turned up ([collect]).
 */
object FederatedMedia {
    /** How many items one load tries to find before it stops reading on. */
    const val WANTED = 12

    /** The most pages of posts one load reads: a source with next to no video mustn't be searched forever. */
    const val MAX_PAGES = 5

    /** Nor for longer than this: the page's next load waits for this one. */
    const val PATIENCE_MS = 10_000L

    /** [next]: where the next load goes on; null once the source has run out. */
    data class Page(val items: List<MediaItem>, val next: String?)

    /** The hashtag a search asks Mastodon for (its posts can't be searched without signing in): the first word, as a tag is spelled. Null when that leaves nothing. */
    fun hashtag(search: String): String? {
        val word = search.trim().split(Regex("\\s+")).first()
        val tag = StringBuilder()
        word.codePoints().filter { Character.isLetterOrDigit(it) || it == '_'.code || Character.getType(it) in MARKS }.forEach(tag::appendCodePoint)
        return tag.toString().ifEmpty { null }
    }

    /** The vowel signs and accents that are part of a word in many scripts. */
    private val MARKS = setOf(Character.NON_SPACING_MARK.toInt(), Character.COMBINING_SPACING_MARK.toInt())

    /** Every [kind] attachment of [posts], in their order. Media its author marked sensitive is left out: the page has nowhere to warn. */
    fun items(posts: List<FeedPost>, kind: MediaKind): List<MediaItem> =
        posts.filter { !it.sensitive }.flatMap { post -> post.media.map { item(it, post) }.filter { it.kind == kind } }

    /**
     * A file attached to [post], on a page that lists the file rather than the post: it is called after the post, says whose it is and when,
     * and leads back to it. (A Mastodon `gifv` is a video like any other here, as on the web.)
     */
    fun item(media: FeedMedia, post: FeedPost): MediaItem {
        val item = MediaItem.ofAttachment(media, post.source)
        return item.copy(
            name = item.name?.takeIf { it.isNotBlank() } ?: title(post), isLoopingClip = false, author = post.author, authorName = plainName(post.author),
            createdAt = post.createdAt, postId = post.sourceId, carrier = CarrierPost(post),
        )
    }

    /**
     * Reads a source ([page]: a page of posts, and the cursor after it) from [cursor] until there are [WANTED] items, it runs out, or it has
     * been asked enough. A page that fails after something was found ends the load there, and the next one asks for that page again.
     */
    suspend fun collect(kind: MediaKind, cursor: String?, now: () -> Long = { System.nanoTime() / 1_000_000 }, page: suspend (String?) -> FeedLoader.Page): Page {
        val started = now()
        val found = mutableListOf<MediaItem>()
        var next = cursor
        for (read in 0 until MAX_PAGES) {
            val result = try {
                page(next)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (found.isEmpty()) throw e
                return Page(found, next)
            }
            found += items(result.posts, kind)
            next = result.next
            if (next == null || found.size >= WANTED || now() - started >= PATIENCE_MS) break
        }
        return Page(found, next)
    }

    /** What to call an attachment with no description of its own: the start of its post's text (or of its content warning). */
    fun title(post: FeedPost, limit: Int = 90): String? {
        val line = (post.contentWarning ?: post.content.joinToString(" ") { it.plainText }).trim().replace(Regex("\\s+"), " ")
        if (line.isEmpty()) return null
        return if (line.codePointCount(0, line.length) > limit) line.substring(0, line.offsetByCodePoints(0, limit)) + "…" else line
    }

    /** An author's name without the custom emoji a line of plain text can't draw. */
    fun plainName(author: FeedAuthor): String =
        author.emoji.keys.fold(author.name) { name, code -> name.replace(":$code:", "") }.trim().ifEmpty { author.handle }
}

/**
 * The networks beside Rellm that the page for [kind] reads: every Mastodon instance and Bluesky the reader has on. Bluesky's posts carry no
 * audio, and neither network's pictures are listed (every other post has one).
 */
fun FeedLoader.Companion.mediaSources(book: AccountBook, mainHost: String, kind: MediaKind?): List<FeedSource> {
    if (kind != MediaKind.VIDEO && kind != MediaKind.AUDIO) return emptyList()
    return sources(book, mainHost, FeedMode.RECENT).filter { it.kind == SourceKind.MASTODON || (it.kind == SourceKind.BLUESKY && kind == MediaKind.VIDEO) }
}

/**
 * The next [kind] items of a Mastodon instance or Bluesky. A search is a hashtag on Mastodon, a search of posts on Bluesky; without one these
 * are the instance's own latest posts with media, and Bluesky's "What's Hot".
 */
suspend fun FeedLoader.mediaPage(source: FeedSource, kind: MediaKind, cursor: String?, search: String): FederatedMedia.Page {
    val text = search.trim()
    return when (source.kind) {
        SourceKind.RELLM -> FederatedMedia.Page(emptyList(), null)
        SourceKind.MASTODON -> {
            val tag = FederatedMedia.hashtag(text)
            // (Words with nothing a hashtag can be made of find nothing, rather than everything.)
            if (tag == null && text.isNotEmpty()) FederatedMedia.Page(emptyList(), null)
            else FederatedMedia.collect(kind, cursor) { mastodonMedia(source, tag, it) }
        }
        SourceKind.BLUESKY -> FederatedMedia.collect(kind, cursor) { page(source, FeedMode.POPULAR, it, search = text) }
    }
}

private suspend fun FeedLoader.mastodonMedia(source: FeedSource, tag: String?, cursor: String?): FeedLoader.Page {
    val account = accounts.book.enabledMastodon.firstOrNull { it.instanceHost == source.host }
    val timeline = MastodonApi.Timeline.Media(tag)
    val result = if (account != null) {
        accounts.performMastodon(account.id) { a -> accounts.mastodonApi.timeline(timeline, source.host, a.accessToken, cursor, 40) }
    } else {
        accounts.mastodonApi.timeline(timeline, source.host, null, cursor, 40)
    }
    val adapter = MastodonAdapter(source.host)
    return FeedLoader.Page(result.statuses.mapNotNull { adapter.post(it) }, result.next)
}

/** The item in the Countabilibar's terms. One whose author the server didn't name can't be counted (null), only hidden with its server. */
fun MediaItem.countable(): Countable? {
    val person = author ?: return null
    return object : Countable {
        override val countSource = source
        override val countAuthor = person
        override val countKind = when (kind) { MediaKind.VIDEO -> CountKind.VIDEO; MediaKind.AUDIO -> CountKind.TRACK; else -> CountKind.IMAGE }
    }
}

fun Countabilibar.isHidden(item: MediaItem): Boolean = item.countable()?.let { isHidden(it) } ?: isHidden(item.source)
