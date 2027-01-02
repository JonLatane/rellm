package org.rellm.core.federation

import org.rellm.core.content.HtmlContentParser
import org.rellm.core.content.LinkSafety
import org.rellm.core.content.ProfileRef
import org.rellm.core.feed.FeedAuthor
import org.rellm.core.feed.FeedLinkCard
import org.rellm.core.feed.FeedMedia
import org.rellm.core.feed.FeedMediaKind
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedReply
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.FeedThread
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.ViewerStar
import java.time.Instant

/** Mastodon statuses -> the app's own post model. */
/** [readAt]: when what it adapts was asked for ([FeedPost.readAt]), so a star made while the read was on its way isn't undone by it. */
class MastodonAdapter(val instance: String, private val viewerAccountId: String? = null, private val readAt: Instant? = null) {
    val source = FeedSource(SourceKind.MASTODON, instance)

    fun author(account: JSON?): FeedAuthor {
        val username = account["username"].text ?: "unknown"
        val acct = account["acct"].text ?: username
        val host = if (acct.contains('@')) acct.substringAfterLast('@') else instance
        return FeedAuthor(
            id = account["id"].text ?: acct, source = source, name = account["display_name"].text ?: username, handle = "@$username@$host",
            avatarUrl = imageUrl(account["avatar"].text), profile = ProfileRef.Mastodon(username, host.lowercase()), emoji = emoji(account["emojis"]),
        )
    }

    fun post(status: JSON?): FeedPost? {
        if (status == null) return null
        // A boost wraps the original: show the original, say who boosted it.
        status["reblog"]?.let { original ->
            val boosted = post(original) ?: return null
            return boosted.copy(boostedBy = author(status["account"]), listedAt = status["created_at"].date)
        }
        val id = status["id"].text ?: return null
        val account = status["account"] ?: return null
        val emoji = emoji(status["emojis"])
        val parser = HtmlContentParser(emoji, "https://$instance")
        val link = status["url"].text ?: status["uri"].text
        return FeedPost(
            id = "${source.id}/$id", sourceId = id, source = source, author = author(account),
            createdAt = status["created_at"].date ?: Instant.EPOCH, content = parser.parse(status["content"].string ?: ""),
            contentWarning = status["spoiler_text"].text, sensitive = status["sensitive"].bool ?: false,
            media = status["media_attachments"].array.mapNotNull(::media), card = card(status["card"]),
            replyCount = status["replies_count"].int ?: 0, likeCount = status["favourites_count"].int ?: 0, shareCount = status["reblogs_count"].int ?: 0,
            permalink = link?.let { LinkSafety.safeUrl(it) },
            editedAt = status["edited_at"].date,
            readAt = readAt ?: Instant.now(),
            viewerStar = viewerAccountId?.let { who -> status["favourited"].bool?.let { ViewerStar(who, it, saved = status["bookmarked"].bool) } },
        )
    }

    fun thread(status: JSON, ancestors: List<JSON>, descendants: List<JSON>): FeedThread? {
        val main = post(status) ?: return null
        val mainId = status["id"].text ?: return null
        val children = HashMap<String, MutableList<JSON>>()
        for (item in descendants) item["in_reply_to_id"].text?.let { children.getOrPut(it) { mutableListOf() } += item }
        // A remote server's context can be arbitrarily deep and wide: keep at most MAX_REPLY_DEPTH levels and MAX_REPLY_NODES replies,
        // chosen level by level, each status once.
        val seen = hashSetOf(mainId)
        var budget = MAX_REPLY_NODES
        val kept = HashMap<String, MutableList<Pair<String, FeedPost>>>()
        var frontier = listOf(mainId)
        var depth = 0
        var truncated = false
        while (frontier.isNotEmpty()) {
            if (depth >= MAX_REPLY_DEPTH) {
                truncated = truncated || frontier.any { children[it]?.isNotEmpty() == true }
                break
            }
            val next = mutableListOf<String>()
            for (parent in frontier) for (item in children[parent].orEmpty()) {
                val childId = item["id"].text ?: continue
                if (childId in seen) continue
                val child = post(item) ?: continue
                if (budget <= 0) { truncated = true; continue }
                seen += childId
                budget--
                kept.getOrPut(parent) { mutableListOf() } += childId to child
                next += childId
            }
            frontier = next
            depth++
        }
        fun build(id: String): List<FeedReply> = kept[id].orEmpty().map { FeedReply(it.second, build(it.first)) }
        return FeedThread(ancestors.mapNotNull(::post), main, build(mainId), truncated)
    }

    companion object {
        const val MAX_REPLY_DEPTH = 30
        const val MAX_REPLY_NODES = 400

        fun emoji(json: JSON?): Map<String, String> = buildMap {
            for (item in json.array) {
                val shortcode = item["shortcode"].text ?: continue
                val url = imageUrl(item["url"].text) ?: continue
                put(shortcode, url)
            }
        }

        fun imageUrl(raw: String?): String? = raw?.let { LinkSafety.safeUrl(it) }?.takeIf { it.startsWith("http") }

        /** A file's width over its height. A picture's is given as such; a video's is only its size, or its preview's. */
        private fun aspect(meta: JSON?): Double? {
            for (size in listOf(meta["original"], meta["small"])) {
                size["aspect"].double?.takeIf { it > 0 }?.let { return it }
                val width = size["width"].double ?: continue
                val height = size["height"].double ?: continue
                if (width > 0 && height > 0) return width / height
            }
            return null
        }

        fun media(attachment: JSON): FeedMedia? {
            val url = imageUrl(attachment["url"].text) ?: return null
            val kind = when (attachment["type"].text) {
                "image" -> FeedMediaKind.IMAGE
                "video", "gifv" -> FeedMediaKind.VIDEO
                "audio" -> FeedMediaKind.AUDIO
                else -> FeedMediaKind.OTHER
            }
            return FeedMedia(
                kind, url, imageUrl(attachment["preview_url"].text), attachment["description"].text ?: "",
                aspect(attachment["meta"]), attachment["type"].text == "gifv",
            )
        }

        fun card(json: JSON?): FeedLinkCard? {
            val raw = json["url"].text ?: return null
            val safe = LinkSafety.safeUrl(raw) ?: return null
            val title = json["title"].text ?: ""
            if (title.isEmpty() && json["description"].text == null) return null
            return FeedLinkCard(safe, title, json["description"].text ?: "", imageUrl(json["image"].text))
        }
    }
}
