package org.rellm.core.feed

import kotlinx.serialization.Serializable
import org.rellm.core.content.ProfileRef
import org.rellm.core.content.RichBlock
import java.time.Duration
import java.time.Instant

@Serializable
enum class SourceKind { RELLM, MASTODON, BLUESKY;

    val key: String get() = name.lowercase()
}

/** A network the app reads: a Rellm server, a Mastodon instance, or Bluesky. */
@Serializable
data class FeedSource(val kind: SourceKind, val host: String) {
    val id: String get() = "${kind.key}:$host"

    /** What the reader knows it as. */
    val title: String get() = if (kind == SourceKind.BLUESKY) "Bluesky" else host

    companion object {
        val BLUESKY = FeedSource(SourceKind.BLUESKY, "bsky.app")
    }
}

data class FeedAuthor(
    val id: String,
    val source: FeedSource,
    val name: String,
    /** `@user@host` / `@handle`. */
    val handle: String,
    val avatarUrl: String? = null,
    val profile: ProfileRef? = null,
    /** Mastodon custom emoji used in the name. */
    val emoji: Map<String, String> = emptyMap(),
)

enum class FeedMediaKind { IMAGE, VIDEO, AUDIO, OTHER }

data class FeedMedia(
    val kind: FeedMediaKind,
    val url: String,
    val previewUrl: String? = null,
    val alt: String = "",
    val aspectRatio: Double? = null,
    /** A Mastodon `gifv`: plays muted and looping, as the web app does. */
    val isLooping: Boolean = false,
    /** For audio: the preview is the track's waveform (a strip to stretch, not cover art to crop). */
    val previewIsWaveform: Boolean = false,
    /** The user who uploaded it, on its Rellm server (null elsewhere, or when the server doesn't say): they can edit it. */
    val ownerId: String? = null,
    /** A video its server is still making the first copies of ([VideoProcessing]). */
    val isProcessing: Boolean = false,
)

data class FeedLinkCard(val url: String, val title: String, val summary: String, val imageUrl: String? = null)

data class FeedTag(val user: FeedAuthor, val status: Status) {
    enum class Status { APPROVED, PENDING, REJECTED }
}

/**
 * What the account a post was read *as* says about its own star and save on it: Mastodon's `favourited` and `bookmarked`, Bluesky's `viewer`
 * (with the like record's address, which an unlike needs). [saved] is null if the network didn't say. Absent for a read made anonymously, which says nothing.
 */
data class ViewerStar(val accountId: String, val starred: Boolean, val recordUri: String? = null, val saved: Boolean? = null)

data class FeedPost(
    /** Unique across sources: `<source id>/<post id>`. */
    val id: String,
    /** The id on its own server. */
    val sourceId: String,
    val source: FeedSource,
    val author: FeedAuthor,
    val createdAt: Instant,
    val title: String? = null,
    val content: List<RichBlock> = emptyList(),
    val contentWarning: String? = null,
    val sensitive: Boolean = false,
    val media: List<FeedMedia> = emptyList(),
    val card: FeedLinkCard? = null,
    val replyCount: Int = 0,
    /** Likes / favourites / stars. */
    val likeCount: Int = 0,
    /** Rellm: whether the account the post was read as, on its own server, has starred and saved it. */
    val starredHere: Boolean = false,
    val savedHere: Boolean = false,
    /** When this copy was asked for, which tells whether its stars are from before or after one given here ([StarsState]). */
    val readAt: Instant = Instant.now(),
    /** Rellm: the post belongs to one date of an event (it has no title of its own unless that date does). */
    val isOccasion: Boolean = false,
    val shareCount: Int = 0,
    /** The post's own page on its network (for Share / Open in Browser). */
    val permalink: String? = null,
    /** The URL a post quotes or links to (`Post.link`). */
    val link: String? = null,
    val tags: List<FeedTag> = emptyList(),
    val boostedBy: FeedAuthor? = null,
    val quoted: List<FeedPost> = emptyList(),
    /** When a boost put it in the reader's feed. */
    val listedAt: Instant? = null,
    /** The reading account's own star on a Mastodon/Bluesky post, so a post it already liked shows a filled star before its list is read. */
    val viewerStar: ViewerStar? = null,
    /** When the post was last edited on its network (Mastodon's `edited_at`, Bluesky's `editedAt`); null if never. */
    val editedAt: Instant? = null,
) {
    val sortDate: Instant get() = listedAt ?: createdAt
    val popularity: Int get() = replyCount + likeCount + shareCount
}

data class FeedEvent(
    /** `<source id>/<event id>/<occasion id>`. */
    val id: String,
    val eventId: String,
    val occasionId: String,
    val source: FeedSource,
    val author: FeedAuthor,
    val title: String,
    val content: List<RichBlock>,
    val startsAt: Instant,
    val endsAt: Instant,
    val timeZoneId: String? = null,
    val location: String? = null,
    val media: List<FeedMedia> = emptyList(),
    val permalink: String? = null,
    val goingCount: Int = 0,
    val interestedCount: Int = 0,
    val occasionCount: Int = 1,
    /** This date's own post as something to star or save, as on the web; null for an event of another network. */
    val markable: Markable? = null,
) {
    val isLong: Boolean get() = Duration.between(startsAt, endsAt) > LONG_EVENT
    fun hasStarted(now: Instant) = !startsAt.isAfter(now)
    fun hasEnded(now: Instant) = !endsAt.isAfter(now)

    /** The Events filter ("▽"): the events already under way in the lists; the ones over 24 h in the calendar. */
    fun isHiddenByFilter(calendar: Boolean, now: Instant): Boolean = if (calendar) isLong else hasStarted(now) && !hasEnded(now)

    companion object {
        val LONG_EVENT: Duration = Duration.ofHours(24)
    }
}

data class FeedUser(
    val id: String,
    val source: FeedSource,
    val author: FeedAuthor,
    val bio: String,
    /** Whether the signed-in reader follows them; null when unknown. */
    val following: Boolean? = null,
) {
    val listId: String get() = "${source.id}/$id"
}

data class FeedReply(val post: FeedPost, val replies: List<FeedReply>) {
    val id: String get() = post.id
    val replyTotal: Int get() = replies.fold(replies.size) { acc, r -> acc + r.replyTotal }
}

data class FeedThread(
    val ancestors: List<FeedPost>,
    val post: FeedPost,
    val replies: List<FeedReply>,
    val repliesTruncated: Boolean = false,
) {
    val replyTotal: Int get() = replies.fold(replies.size) { acc, r -> acc + r.replyTotal }
}
