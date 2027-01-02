package org.rellm.core.federation

import kotlinx.serialization.json.JsonObject
import org.rellm.core.content.LinkSafety
import org.rellm.core.content.ProfileRef
import org.rellm.core.content.RichBlock
import org.rellm.core.content.RichInline
import org.rellm.core.feed.FeedAuthor
import org.rellm.core.feed.FeedLinkCard
import org.rellm.core.feed.FeedMedia
import org.rellm.core.feed.FeedMediaKind
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedReply
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.FeedThread
import org.rellm.core.feed.ViewerStar
import java.time.Instant

/** Bluesky feed items and records -> the app's own post model. */
class BlueskyAdapter(private val viewerAccountId: String? = null, /** As [MastodonAdapter]'s. */ private val readAt: Instant? = null) {
    val source = FeedSource.BLUESKY

    fun author(profile: JSON?): FeedAuthor {
        val handle = profile["handle"].text ?: "unknown"
        return FeedAuthor(profile["did"].text ?: handle, source, profile["displayName"].text ?: handle, "@$handle", MastodonAdapter.imageUrl(profile["avatar"].text), ProfileRef.Bluesky(handle))
    }

    fun post(item: JSON?): FeedPost? {
        val view = item["post"] ?: item ?: return null
        val uri = view["uri"].text ?: return null
        val authorJson = view["author"] ?: return null
        val record = view["record"]
        val handle = authorJson["handle"].text ?: ""
        val rkey = uri.substringAfterLast('/')
        val embed = view["embed"]
        var post = FeedPost(
            id = "${source.id}/$uri", sourceId = uri, source = source, author = author(authorJson),
            createdAt = record["createdAt"].date ?: view["indexedAt"].date ?: Instant.EPOCH,
            content = content(record["text"].string ?: "", record["facets"].array), media = media(embed), card = card(embed),
            replyCount = view["replyCount"].int ?: 0, likeCount = view["likeCount"].int ?: 0, shareCount = view["repostCount"].int ?: 0,
            permalink = "https://bsky.app/profile/$handle/post/$rkey",
            editedAt = view["editedAt"].date,
            readAt = readAt ?: Instant.now(),
            // (Only a read made as an account has a `viewer`; the like's record address is what an unlike deletes.)
            viewerStar = viewerAccountId?.let { who -> view["viewer"]?.let { v -> v["like"].text.let { ViewerStar(who, it != null, it, v["bookmarked"].bool) } } },
        )
        post = post.copy(sensitive = view["labels"].array.any { it["val"].text in setOf("porn", "sexual", "nudity", "graphic-media", "gore") })
        quotedRecord(embed)?.let { q -> post(q)?.let { post = post.copy(quoted = listOf(it)) } }
        if (item["reason"]["\$type"].text == "app.bsky.feed.defs#reasonRepost") {
            item["reason"]["by"]?.let { post = post.copy(boostedBy = author(it), listedAt = item["reason"]["indexedAt"].date) }
        }
        return post
    }

    fun thread(response: JSON): FeedThread? {
        val node = response["thread"] ?: return null
        if (node["post"] == null) return null
        val main = post(node) ?: return null
        val ancestors = ArrayDeque<FeedPost>()
        var parent = node["parent"]
        // The chain is as long as the server made it; this is only a guard against a malformed, looping one.
        while (parent != null && parent["post"] != null && ancestors.size < 100) {
            post(parent)?.let { ancestors.addFirst(it) }
            parent = parent["parent"]
        }
        fun replies(n: JSON, depth: Int): List<FeedReply> {
            if (depth >= 50) return emptyList()
            return n["replies"].array.mapNotNull { item ->
                if (item["post"] == null) return@mapNotNull null
                post(item)?.let { FeedReply(it, replies(item, depth + 1)) }
            }
        }
        return FeedThread(ancestors.toList(), main, replies(node, 0))
    }

    companion object {
        private class Span(val start: Int, val end: Int, val make: (List<RichInline>) -> RichInline)

        /** Text with facets: byte ranges in UTF-8. A facet that doesn't fall on character boundaries is dropped. */
        fun content(text: String, facets: List<JSON>): List<RichBlock> {
            if (text.isEmpty()) return emptyList()
            val bytes = text.toByteArray(Charsets.UTF_8)
            val spans = mutableListOf<Span>()
            for (facet in facets) {
                val start = facet["index"]["byteStart"].int ?: continue
                val end = facet["index"]["byteEnd"].int ?: continue
                if (start < 0 || end <= start || end > bytes.size || !isBoundary(bytes, start) || !isBoundary(bytes, end)) continue
                for (feature in facet["features"].array) {
                    var understood = true
                    when (feature["\$type"].text) {
                        "app.bsky.richtext.facet#link" -> {
                            val safe = feature["uri"].text?.let { LinkSafety.safeUrl(it) }
                            if (safe != null) spans += Span(start, end) { RichInline.Link(it, safe) } else understood = false
                        }
                        "app.bsky.richtext.facet#mention" -> {
                            val label = String(bytes, start, end - start, Charsets.UTF_8)
                            // The facet's DID is what the mention points at: the visible text can be abbreviated, and a handle can change.
                            val did = feature["did"].text?.takeIf { it.startsWith("did:") }
                            val handle = label.removePrefix("@")
                            spans += Span(start, end) { RichInline.Mention(label, ProfileRef.Bluesky(did ?: handle.lowercase())) }
                        }
                        "app.bsky.richtext.facet#tag" -> {
                            val tag = feature["tag"].text
                            if (tag != null) spans += Span(start, end) { RichInline.Hashtag(tag) } else understood = false
                        }
                        else -> understood = false
                    }
                    if (understood) break // the first understood feature wins
                }
            }
            spans.sortBy { it.start }
            val inlines = mutableListOf<RichInline>()
            var cursor = 0
            fun plain(from: Int, to: Int) {
                val lines = String(bytes, from, to - from, Charsets.UTF_8).split("\n")
                lines.forEachIndexed { i, line ->
                    if (i > 0) inlines += RichInline.LineBreak
                    if (line.isNotEmpty()) inlines += RichInline.Text(line)
                }
            }
            for (span in spans) {
                if (span.start < cursor) continue
                if (span.start > cursor) plain(cursor, span.start)
                inlines += span.make(listOf(RichInline.Text(String(bytes, span.start, span.end - span.start, Charsets.UTF_8))))
                cursor = span.end
            }
            if (cursor < bytes.size) plain(cursor, bytes.size)
            return listOf(RichBlock.Paragraph(inlines))
        }

        private fun isBoundary(bytes: ByteArray, index: Int) = index == 0 || index == bytes.size || (bytes[index].toInt() and 0xC0) != 0x80

        fun media(embed: JSON?): List<FeedMedia> {
            if (embed == null) return emptyList()
            return when (embed["\$type"].text) {
                "app.bsky.embed.images#view" -> embed["images"].array.mapNotNull { image ->
                    val url = MastodonAdapter.imageUrl(image["fullsize"].text ?: image["thumb"].text) ?: return@mapNotNull null
                    FeedMedia(FeedMediaKind.IMAGE, url, MastodonAdapter.imageUrl(image["thumb"].text), image["alt"].text ?: "", ratio(image["aspectRatio"]))
                }
                "app.bsky.embed.video#view" -> {
                    val url = MastodonAdapter.imageUrl(embed["playlist"].text) ?: return emptyList()
                    listOf(FeedMedia(FeedMediaKind.VIDEO, url, MastodonAdapter.imageUrl(embed["thumbnail"].text), embed["alt"].text ?: "", ratio(embed["aspectRatio"])))
                }
                "app.bsky.embed.recordWithMedia#view" -> media(embed["media"])
                else -> emptyList()
            }
        }

        private fun ratio(json: JSON?): Double? {
            val w = json["width"].double ?: return null
            val h = json["height"].double ?: return null
            return if (h > 0) w / h else null
        }

        fun card(embed: JSON?): FeedLinkCard? {
            var e = embed
            if (e["\$type"].text == "app.bsky.embed.recordWithMedia#view") e = e["media"]
            if (e["\$type"].text != "app.bsky.embed.external#view") return null
            val external = e["external"] ?: return null
            val safe = external["uri"].text?.let { LinkSafety.safeUrl(it) } ?: return null
            return FeedLinkCard(safe, external["title"].text ?: safe, external["description"].text ?: "", MastodonAdapter.imageUrl(external["thumb"].text))
        }

        fun quotedRecord(embed: JSON?): JSON? {
            var e = embed
            if (e["\$type"].text == "app.bsky.embed.recordWithMedia#view") e = e["record"]
            val record = e["record"] ?: return null
            if (record["\$type"].text != "app.bsky.embed.record#viewRecord") return null
            val uri = record["uri"] ?: return null
            val author = record["author"] ?: return null
            val value = record["value"] ?: return null
            val fields = mutableMapOf("uri" to uri, "author" to author, "record" to value)
            record["indexedAt"]?.let { fields["indexedAt"] = it }
            record["embeds"][0]?.let { fields["embed"] = it }
            return JsonObject(fields)
        }
    }
}
