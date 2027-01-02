package org.rellm.core.feed

import com.google.protobuf.Timestamp
import org.rellm.core.ServerEndpoint
import org.rellm.core.content.LinkSafety
import org.rellm.core.content.MarkdownParser
import org.rellm.core.content.ProfileRef
import org.rellm.core.content.RichBlock
import org.rellm.core.content.RichInline
import rellm.Events
import rellm.MediaOuterClass
import rellm.Posts
import rellm.Users
import rellm.VisibilityModeration
import java.time.Instant

fun Timestamp.toInstant(): Instant = Instant.ofEpochSecond(seconds, nanos.toLong())

fun Instant.toTimestamp(): Timestamp = Timestamp.newBuilder().setSeconds(epochSecond).setNanos(nano).build()

/** Rellm's protobuf messages -> the app's own models, for one server. [readAt]: when what it adapts was asked for ([FeedPost.readAt]). */
class RellmAdapter(val endpoint: ServerEndpoint, private val readAt: Instant? = null) {
    val source = FeedSource(SourceKind.RELLM, endpoint.host)
    private val markdown = MarkdownParser(endpoint.origin)

    // Media

    fun mediaUrl(media: MediaOuterClass.MediaReference, size: String? = null): String? {
        // Federated media carries its own URL, used as is (no size, no Rellm token).
        if (media.hasUrl()) LinkSafety.safeUrl(media.url)?.let { return it }
        return endpoint.mediaUrl(media.id, size)
    }

    fun feedMedia(media: MediaOuterClass.MediaReference): FeedMedia? =
        attachment(media)?.copy(ownerId = if (media.hasAuthor()) media.author.userId.ifEmpty { null } else null)

    private fun attachment(media: MediaOuterClass.MediaReference): FeedMedia? {
        val original = media.sizesList.firstOrNull { it.conversion == MediaOuterClass.MediaConversion.MEDIA_CONVERSION_ORIGINAL }
        val contentType = original?.contentType ?: media.sizesList.firstOrNull()?.contentType ?: ""
        val aspect = original?.takeIf { it.hasAspectRatio() }?.aspectRatio?.toDouble()
        val kind = when (contentType.substringBefore('/')) {
            "image" -> FeedMediaKind.IMAGE
            "video" -> FeedMediaKind.VIDEO
            "audio" -> FeedMediaKind.AUDIO
            else -> if (media.hasUrl()) FeedMediaKind.IMAGE else FeedMediaKind.OTHER
        }
        val alt = if (media.hasDescription()) media.description else if (media.hasName()) media.name else ""
        return when (kind) {
            FeedMediaKind.IMAGE -> mediaUrl(media, "large")?.let { FeedMedia(kind, it, mediaUrl(media, "medium"), alt, aspect) }
            FeedMediaKind.VIDEO -> mediaUrl(media)?.let {
                val hasPoster = media.sizesList.any { s -> s.conversion == MediaOuterClass.MediaConversion.VIDEO_PREVIEW_THUMBNAIL_MEDIUM }
                FeedMedia(kind, it, if (hasPoster) mediaUrl(media, "video_preview_medium") else null, alt, aspect, isProcessing = VideoProcessing.isPending(media.sizesList, if (media.hasProcessed()) media.processed else null, media.hasUrl()))
            }
            FeedMediaKind.AUDIO -> mediaUrl(media)?.let {
                // A post shows the track's waveform (not its cover art), as the web app's post cards do.
                val conversions = media.sizesList.map { s -> s.conversion }.toSet()
                val waveform = listOf(
                    MediaOuterClass.MediaConversion.AUDIO_PREVIEW_THUMBNAIL_MEDIUM to "audio_preview_medium",
                    MediaOuterClass.MediaConversion.AUDIO_PREVIEW_THUMBNAIL_SMALL to "audio_preview_small",
                    MediaOuterClass.MediaConversion.AUDIO_PREVIEW_THUMBNAIL_LARGE to "audio_preview_large",
                ).firstOrNull { c -> c.first in conversions }
                FeedMedia(kind, it, waveform?.let { w -> mediaUrl(media, w.second) }, alt, null, previewIsWaveform = waveform != null)
            }
            FeedMediaKind.OTHER -> mediaUrl(media)?.let { FeedMedia(kind, it, null, alt.ifEmpty { media.name }) }
        }
    }

    // People

    fun author(author: MediaOuterClass.Author): FeedAuthor {
        val username = if (author.hasUsername()) author.username else ""
        val real = if (author.hasRealName()) author.realName else ""
        return FeedAuthor(
            author.userId, source, real.ifEmpty { username.ifEmpty { "Unknown" } }, if (username.isEmpty()) "" else "@$username@${endpoint.host}",
            if (author.hasAvatar()) mediaUrl(author.avatar, "small") else null, if (username.isEmpty()) null else ProfileRef.Rellm(username, endpoint.host),
        )
    }

    fun author(user: Users.User) = FeedAuthor(
        user.id, source, user.realName.ifEmpty { user.username }, "@${user.username}@${endpoint.host}",
        if (user.hasAvatar()) mediaUrl(user.avatar, "small") else null, ProfileRef.Rellm(user.username, endpoint.host),
    )

    fun user(user: Users.User) = FeedUser(
        user.id, source, author(user), user.bio,
        if (user.hasCurrentUserFollow()) user.currentUserFollow.targetUserModeration.let { it == VisibilityModeration.Moderation.APPROVED || it == VisibilityModeration.Moderation.UNMODERATED } else null,
    )

    // Posts

    fun post(post: Posts.Post): FeedPost {
        val title = if (post.hasTitle() && post.title.isNotEmpty()) post.title else null
        var content: List<RichBlock> = if (post.hasContent()) markdown.parse(post.content).map { it.resolvingLocalHost(endpoint.host) } else emptyList()
        // A bare link post (no text): show the link.
        if (content.isEmpty() && post.hasLink()) {
            LinkSafety.safeUrl(post.link)?.let { content = listOf(RichBlock.Paragraph(listOf(RichInline.Link(listOf(RichInline.Text(post.link)), it)))) }
        }
        return FeedPost(
            id = "${source.id}/${post.id}", sourceId = post.id, source = source,
            author = if (post.hasAuthor()) author(post.author) else FeedAuthor("", source, "Unknown", "", null, null),
            createdAt = (if (post.hasPublishedAt()) post.publishedAt else post.createdAt).toInstant(), title = title, content = content,
            media = post.mediaList.mapNotNull(::feedMedia), replyCount = post.replyCount, likeCount = (post.unauthenticatedStarCount + post.authenticatedStarCount).toInt(),
            starredHere = post.hasCurrentUserStarredAt(), savedHere = post.hasCurrentUserSavedAt(), isOccasion = post.context == Posts.PostContext.OCCASION,
            permalink = endpoint.url("/post/${post.id}"), link = if (post.hasLink() && post.link.isNotEmpty()) post.link else null,
            tags = post.tagsList.map(::tag), quoted = if (post.hasQuotedPost()) listOf(post(post.quotedPost)) else emptyList(), readAt = readAt ?: Instant.now(),
        )
    }

    fun tag(tag: Posts.Tag) = FeedTag(
        author(tag.taggedUser),
        when (tag.moderation) {
            VisibilityModeration.Moderation.PENDING -> FeedTag.Status.PENDING
            VisibilityModeration.Moderation.REJECTED -> FeedTag.Status.REJECTED
            else -> FeedTag.Status.APPROVED
        },
    )

    // Events

    fun events(event: Events.Event): List<FeedEvent> {
        val eventPost = post(event.post)
        return event.occasionsList.map { occasion ->
            val occasionPost = if (occasion.hasPost()) post(occasion.post) else eventPost
            val rsvp = if (occasion.hasInfo() && occasion.info.hasRsvpInfo()) occasion.info.rsvpInfo else null
            val starts = occasion.startsAt.toInstant()
            FeedEvent(
                id = "${source.id}/${event.post.id}/${occasion.post.id}", eventId = event.post.id, occasionId = occasion.post.id, source = source,
                author = eventPost.author, title = occasionPost.title ?: eventPost.title ?: "Event",
                content = occasionPost.content.ifEmpty { eventPost.content }, startsAt = starts, endsAt = maxOf(occasion.endsAt.toInstant(), starts),
                timeZoneId = if (occasion.hasTimezone()) occasion.timezone else null,
                location = if (occasion.hasLocation()) occasion.location.uniformlyFormattedAddress else null,
                media = eventPost.media, permalink = endpoint.url("/event/${event.post.id}"),
                goingCount = rsvp?.goingAttendees ?: 0, interestedCount = rsvp?.interestedAttendees ?: 0,
                occasionCount = maxOf(event.occasionCount.toInt(), event.occasionsCount), markable = occasionPost.markable,
            )
        }
    }
}
