package org.rellm.core.feed

import org.rellm.core.ServerEndpoint
import rellm.MediaOuterClass
import rellm.VisibilityModeration
import java.time.Instant

enum class MediaKind(val contentTypeFilter: String?) {
    VIDEO("video/*"), AUDIO("audio/*"), IMAGE("image/*"), OTHER(null);

    val label: String get() = name.lowercase()

    companion object {
        fun of(contentType: String): MediaKind {
            val type = contentType.lowercase()
            return when {
                type.startsWith("video/") -> VIDEO
                type.startsWith("audio/") -> AUDIO
                type.startsWith("image/") -> IMAGE
                else -> OTHER
            }
        }
    }
}

/** One file in a media library, or an attachment of a post -- what the Media pages list and the players play. */
data class MediaItem(
    /** `<host>/<media id>` for a Rellm library file (so its saved position is shared); `attachment/<url>` otherwise. */
    val id: String,
    val mediaId: String,
    val source: FeedSource,
    val name: String? = null,
    val description: String? = null,
    val contentType: String,
    val kind: MediaKind,
    val authorId: String? = null,
    val authorName: String? = null,
    val createdAt: Instant? = null,
    val totalBytes: Long = 0,
    val originalBytes: Long = 0,
    val credits: List<Credit> = emptyList(),
    val thumbnailUrl: String? = null,
    val viewUrl: String? = null,
    val fileUrl: String? = null,
    val generated: Boolean = false,
    val visibility: VisibilityModeration.Visibility = VisibilityModeration.Visibility.GLOBAL_PUBLIC,
    val isExternal: Boolean = false,
    val isLoopingClip: Boolean = false,
    /** The account the item was listed with (one account's My Media): its files open with that account's token. Null: the server's active account. */
    val accountId: String? = null,
    /** Whose it is, with what a link to them needs ([authorName] is the same person as plain text). */
    val author: FeedAuthor? = null,
    /** The Mastodon or Bluesky post it came in, by its ID on [source] (null for a file of a library). */
    val postId: String? = null,
    /** That post, which is what starring or saving the file does it to. */
    val carrier: CarrierPost? = null,
    /** A picture's or video's width over its height, if its server says. */
    val aspectRatio: Double? = null,
    /** A video its server is still making the first copies of ([VideoProcessing]). */
    val isProcessing: Boolean = false,
) {
    data class Credit(val label: String, val value: String)

    val title: String
        get() = name?.trim()?.takeIf { it.isNotEmpty() } ?: "Untitled ${if (kind == MediaKind.OTHER) "file" else kind.label}"

    /** "Artist – Album" for music, else the uploader. */
    val byline: String?
        get() {
            val parts = listOfNotNull(credits.firstOrNull { it.label == "Artist" }?.value, credits.firstOrNull { it.label == "Album" }?.value)
            return if (parts.isEmpty()) authorName else parts.joinToString(" – ")
        }

    companion object {
        /** A post's attachment as a playable/viewable item. One of a Mastodon or Bluesky [post] is starred and saved by that post. */
        fun ofAttachment(media: FeedMedia, source: FeedSource, post: FeedPost? = null): MediaItem {
            val kind = when (media.kind) {
                FeedMediaKind.IMAGE -> MediaKind.IMAGE
                FeedMediaKind.VIDEO -> MediaKind.VIDEO
                FeedMediaKind.AUDIO -> MediaKind.AUDIO
                FeedMediaKind.OTHER -> MediaKind.OTHER
            }
            val contentType = if (kind == MediaKind.OTHER) "application/octet-stream" else "${kind.label}/*"
            // A file on the Rellm server the post is from is the same media the library lists, so it takes the library's identity
            // (and so its saved position); anything else is known by its address.
            var id = "attachment/${media.url}"
            var mediaId = media.url
            if (source.kind == SourceKind.RELLM) {
                val match = Regex("^https://([^/]+)/media/([A-Za-z0-9_-]+)").find(media.url)
                if (match != null && match.groupValues[1].equals(source.host, ignoreCase = true)) {
                    id = "${source.host}/${match.groupValues[2]}"
                    mediaId = match.groupValues[2]
                }
            }
            return MediaItem(
                id = id, mediaId = mediaId, source = source, name = media.alt.ifEmpty { null }, contentType = contentType, kind = kind, authorId = media.ownerId,
                thumbnailUrl = media.previewUrl, viewUrl = if (kind == MediaKind.IMAGE) media.url else null, fileUrl = media.url,
                isExternal = source.kind != SourceKind.RELLM, carrier = post?.takeIf { source.kind != SourceKind.RELLM }?.let(::CarrierPost), isLoopingClip = media.isLooping && kind == MediaKind.VIDEO, aspectRatio = media.aspectRatio,
                isProcessing = media.isProcessing,
            )
        }
    }
}

/** `Media` messages -> [MediaItem]s, for one server. */
class MediaAdapter(val endpoint: ServerEndpoint) {
    val source = FeedSource(SourceKind.RELLM, endpoint.host)

    fun item(media: MediaOuterClass.Media): MediaItem {
        val original = media.sizesList.firstOrNull { it.conversion == MediaOuterClass.MediaConversion.MEDIA_CONVERSION_ORIGINAL } ?: media.sizesList.firstOrNull()
        val contentType = original?.contentType ?: ""
        val kind = MediaKind.of(contentType)
        val external = media.hasUrl() && externalUrl(media.url) != null
        return MediaItem(
            id = "${endpoint.host}/${media.id}", mediaId = media.id, source = source,
            name = if (media.hasName()) media.name else null, description = if (media.hasDescription()) media.description else null,
            contentType = contentType, kind = kind, authorId = if (media.hasAuthor()) media.author.userId else null,
            authorName = if (media.hasAuthor()) authorName(media.author) else null,
            createdAt = if (media.hasCreatedAt()) media.createdAt.toInstant() else null,
            totalBytes = media.sizesList.sumOf { it.sizeBytes.coerceAtLeast(0) }, originalBytes = original?.sizeBytes ?: 0,
            credits = credits(media.metadata, media.hasMetadata()), thumbnailUrl = thumbnail(media, kind), viewUrl = viewUrl(media, kind),
            fileUrl = fileUrl(media), generated = media.generated, visibility = media.visibility, isExternal = external,
            author = if (media.hasAuthor()) RellmAdapter(endpoint).author(media.author) else null,
            aspectRatio = original?.takeIf { it.hasAspectRatio() && kind != MediaKind.AUDIO }?.aspectRatio?.toDouble(),
            isProcessing = VideoProcessing.isPending(media.sizesList, media.processed, external),
        )
    }

    private fun fileUrl(media: MediaOuterClass.Media): String? {
        if (media.hasUrl()) externalUrl(media.url)?.let { return it }
        return endpoint.mediaUrl(media.id)
    }

    private fun viewUrl(media: MediaOuterClass.Media, kind: MediaKind): String? {
        if (kind != MediaKind.IMAGE) return null
        if (media.hasUrl()) externalUrl(media.url)?.let { return it }
        val conversions = media.sizesList.map { it.conversion }.toSet()
        val size = when {
            MediaOuterClass.MediaConversion.MEDIA_CONVERSION_LARGE in conversions -> "large"
            MediaOuterClass.MediaConversion.MEDIA_CONVERSION_MEDIUM in conversions -> "medium"
            else -> null
        }
        return endpoint.mediaUrl(media.id, size)
    }

    private fun thumbnail(media: MediaOuterClass.Media, kind: MediaKind): String? {
        val conversions = media.sizesList.map { it.conversion }.toSet()
        return when (kind) {
            MediaKind.IMAGE -> {
                if (media.hasUrl()) externalUrl(media.url)?.let { return it }
                endpoint.mediaUrl(media.id, if (MediaOuterClass.MediaConversion.MEDIA_CONVERSION_MEDIUM in conversions) "medium" else null)
            }
            MediaKind.VIDEO -> listOf(
                MediaOuterClass.MediaConversion.VIDEO_PREVIEW_THUMBNAIL_MEDIUM to "video_preview_medium",
                MediaOuterClass.MediaConversion.VIDEO_PREVIEW_THUMBNAIL_SMALL to "video_preview_small",
                MediaOuterClass.MediaConversion.VIDEO_PREVIEW_THUMBNAIL_LARGE to "video_preview_large",
            ).firstOrNull { it.first in conversions }?.let { endpoint.mediaUrl(media.id, it.second) }
            MediaKind.AUDIO -> {
                if (media.hasMetadata() && media.metadata.hasCoverArtMediaId()) endpoint.mediaUrl(media.metadata.coverArtMediaId, "medium")?.let { return it }
                listOf(
                    MediaOuterClass.MediaConversion.AUDIO_COVER_ART_MEDIUM to "audio_cover_art_medium",
                    MediaOuterClass.MediaConversion.AUDIO_PREVIEW_THUMBNAIL_MEDIUM to "audio_preview_medium",
                    MediaOuterClass.MediaConversion.AUDIO_PREVIEW_THUMBNAIL_SMALL to "audio_preview_small",
                    MediaOuterClass.MediaConversion.AUDIO_PREVIEW_THUMBNAIL_LARGE to "audio_preview_large",
                ).firstOrNull { it.first in conversions }?.let { endpoint.mediaUrl(media.id, it.second) }
            }
            MediaKind.OTHER -> null
        }
    }

    private fun authorName(author: MediaOuterClass.Author): String? =
        listOf(if (author.hasRealName()) author.realName else null, if (author.hasUsername()) author.username else null)
            .firstNotNullOfOrNull { it?.trim()?.takeIf(String::isNotEmpty) }

    private fun credits(m: MediaOuterClass.MediaMetadata, has: Boolean): List<MediaItem.Credit> {
        if (!has) return emptyList()
        val fields = listOf(
            "Artist" to (m.hasArtist() to m.artist), "Album" to (m.hasAlbum() to m.album), "Composer" to (m.hasComposer() to m.composer),
            "Director" to (m.hasDirector() to m.director), "Producer" to (m.hasProducer() to m.producer), "Starring" to (m.hasStarring() to m.starring),
            "Cast" to (m.hasCast() to m.cast), "Crew" to (m.hasCrew() to m.crew), "Narrator" to (m.hasNarrator() to m.narrator),
            "Publisher" to (m.hasPublisher() to m.publisher),
        )
        return fields.mapNotNull { (label, v) -> v.second.trim().takeIf { v.first && it.isNotEmpty() }?.let { MediaItem.Credit(label, it) } }
    }

    companion object {
        fun externalUrl(text: String): String? = if (text.startsWith("https://") && text.length > 8) text else null
    }
}

/**
 * The paging and merging rules of a media list that reads several servers at once (the iOS `MediaFeedState`): each server has its own next page,
 * a server that fails is left out of later pages (and reported), and what is loaded is merged newest first -- or, for a search, in each server's
 * best-first order with the servers taking turns.
 */
class MediaFeedState {
    /** [cursor]: where a Mastodon or Bluesky source goes on (they have no page numbers). */
    data class SourceState(val nextPage: Int = 0, val hasMore: Boolean = true, val failed: Boolean = false, val cursor: String? = null)

    private var states: Map<FeedSource, SourceState> = emptyMap()
    private val loaded = LinkedHashMap<FeedSource, List<MediaItem>>()

    /** Whether the listing is a search: each server answers best match first, and that order is kept. */
    var ranked: Boolean = false
        private set

    /** Starts over with these servers. */
    fun reset(sources: List<FeedSource>, ranked: Boolean = false) {
        states = sources.associateWith { SourceState() }
        loaded.clear()
        this.ranked = ranked
    }

    /** Changes the servers without starting the others over: those in [resetting] (and new ones) start at their first page, those no longer listed are dropped. */
    fun resync(sources: List<FeedSource>, resetting: Set<FeedSource>) {
        val old = states
        states = sources.associateWith { source -> old[source]?.takeIf { source !in resetting } ?: SourceState() }
        loaded.keys.removeAll { it !in states || it in resetting }
    }

    /** The servers still worth asking for another page. */
    val pending: List<FeedSource> get() = states.filter { it.value.hasMore && !it.value.failed }.keys.sortedBy { it.id }

    val hasMore: Boolean get() = pending.isNotEmpty()

    fun page(source: FeedSource): Int = states[source]?.nextPage ?: 0
    fun cursor(source: FeedSource): String? = states[source]?.cursor

    fun record(items: List<MediaItem>, hasMore: Boolean, source: FeedSource) {
        val state = states[source] ?: return // the list was reset while this was in flight
        val known = loaded[source].orEmpty().mapTo(HashSet()) { it.id }
        loaded[source] = loaded[source].orEmpty() + items.filter { known.add(it.id) }
        states = states + (source to state.copy(nextPage = state.nextPage + 1, hasMore = hasMore, failed = false))
    }

    /** The same for a source that goes on from a cursor: no [next] is its end. */
    fun record(items: List<MediaItem>, next: String?, source: FeedSource) {
        record(items, next != null, source)
        states[source]?.let { states = states + (source to it.copy(cursor = next)) }
    }

    fun fail(source: FeedSource) {
        val state = states[source] ?: return
        states = states + (source to state.copy(failed = true))
    }

    /** Forgets a deleted item. */
    fun remove(id: String) {
        for (source in loaded.keys.toList()) loaded[source] = loaded[source].orEmpty().filter { it.id != id }
    }

    /** Shows an edited item as it is now, where it was. */
    fun update(item: MediaItem) {
        for (source in loaded.keys.toList()) loaded[source] = loaded[source].orEmpty().map { if (it.id == item.id) item else it }
    }

    val failedSources: List<FeedSource> get() = states.filter { it.value.failed }.keys.sortedBy { it.id }

    /** Everything loaded: newest first (undated last), a server's own order breaking ties -- or, for a search, the servers taking turns. (A file two sources list -- one post seen from two Mastodon instances -- is there once.) */
    val items: List<MediaItem> get() = merged.distinctBy { it.id }

    private val merged: List<MediaItem>
        get() {
            if (ranked) {
                val lists = loaded.keys.sortedBy { it.id }.map { loaded[it].orEmpty() }
                val longest = lists.maxOfOrNull { it.size } ?: 0
                return (0 until longest).flatMap { position -> lists.mapNotNull { it.getOrNull(position) } }
            }
            return loaded.values.flatten().sortedWith { a, b ->
                val x = a.createdAt
                val y = b.createdAt
                when {
                    x != null && y != null && x != y -> y.compareTo(x)
                    x != null && y == null -> -1
                    x == null && y != null -> 1
                    else -> a.id.compareTo(b.id)
                }
            }
        }
}
