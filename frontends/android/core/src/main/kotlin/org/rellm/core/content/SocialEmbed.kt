package org.rellm.core.content

import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.SourceKind
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder

enum class EmbedNetwork(val title: String) {
    FACEBOOK("Facebook"), INSTAGRAM("Instagram"), LINKEDIN("LinkedIn"), PINTEREST("Pinterest"), TIKTOK("TikTok"), X("X (Twitter)"), YOUTUBE("YouTube")
}

/** A post's link to an embeddable social post, as the web app's `SocialMediaEmbed` recognizes them (a sandboxed iframe's address and size). */
data class SocialEmbed(
    val network: EmbedNetwork,
    val src: String,
    val title: String,
    val maxWidth: Double,
    val height: Double,
    /** Width:height when the frame keeps a ratio (video), else a fixed height. */
    val ratio: Pair<Double, Double>? = null,
    val link: String,
    val linkText: String,
) {
    class ParsedLink private constructor(val raw: String, val host: String, val segments: List<String>, val query: List<Pair<String, String>>) {
        fun isOn(domain: String) = host == domain || host.endsWith(".$domain")
        fun param(key: String): String? = query.firstOrNull { it.first == key }?.second
        fun segmentsAfter(marker: String): List<String>? = segments.indexOf(marker).takeIf { it >= 0 }?.let { segments.drop(it + 1) }

        companion object {
            fun parse(rawLink: String): ParsedLink? {
                val trimmed = rawLink.trim()
                if (trimmed.isEmpty() || ' ' in trimmed || trimmed.startsWith("/")) return null
                val lower = trimmed.lowercase()
                val withScheme = if (lower.startsWith("http://") || lower.startsWith("https://")) trimmed else "https://$trimmed"
                val uri = runCatching { URI(withScheme) }.getOrNull() ?: return null
                var host = uri.host?.lowercase()?.takeIf { it.isNotEmpty() } ?: return null
                if (host.startsWith("www.")) host = host.drop(4)
                if ('.' !in host) return null
                val segments = (uri.rawPath ?: "").split("/").filter { it.isNotEmpty() }.map { runCatching { URLDecoder.decode(it.replace("+", "%2B"), "UTF-8") }.getOrDefault(it) }
                val query = (uri.rawQuery ?: "").split("&").filter { it.isNotEmpty() }.map {
                    val k = it.substringBefore("="); val v = it.substringAfter("=", "")
                    runCatching { URLDecoder.decode(k, "UTF-8") }.getOrDefault(k) to runCatching { URLDecoder.decode(v, "UTF-8") }.getOrDefault(v)
                }
                return ParsedLink(withScheme, host, segments, query)
            }
        }
    }

    companion object {
        fun from(link: String): SocialEmbed? {
            val parsed = ParsedLink.parse(link) ?: return null
            return youtube(parsed) ?: x(parsed) ?: instagram(parsed) ?: facebook(parsed) ?: tiktok(parsed) ?: pinterest(parsed) ?: linkedin(parsed)
        }

        fun first(links: List<String>, disabled: Set<EmbedNetwork>): SocialEmbed? =
            links.asSequence().mapNotNull(::from).firstOrNull { it.network !in disabled }

        fun fromMarkdown(markdown: String): List<SocialEmbed> =
            markdown.split("](").drop(1).mapNotNull { piece -> piece.substringBefore(")").let(::from) }

        private fun isDigits(s: String) = s.isNotEmpty() && s.all { it in '0'..'9' }
        private fun isSlug(s: String) = s.isNotEmpty() && s.all { (it.code < 128 && it.isLetterOrDigit()) || it == '_' || it == '-' }

        private fun youtube(link: ParsedLink): SocialEmbed? {
            if (link.isOn("youtu.be")) return link.segments.firstOrNull()?.let { youtubeEmbed(link, it) }
            if (!(link.isOn("youtube.com") || link.isOn("youtube-nocookie.com"))) return null
            link.param("v")?.let { return youtubeEmbed(link, it) }
            if (link.segments.size == 2 && link.segments[0] in listOf("shorts", "embed", "live", "v")) return youtubeEmbed(link, link.segments[1])
            return null
        }

        private fun youtubeEmbed(link: ParsedLink, id: String): SocialEmbed? {
            if (id.length != 11 || !isSlug(id)) return null
            val start = listOf("start", "t").firstNotNullOfOrNull { link.param(it)?.let(::parseSeconds) } ?: 0
            val src = "https://www.youtube.com/embed/$id" + if (start > 0) "?start=$start" else ""
            return SocialEmbed(EmbedNetwork.YOUTUBE, src, "YouTube video", 640.0, 360.0, 16.0 to 9.0, link.raw, "Watch on YouTube")
        }

        internal fun parseSeconds(raw: String): Int? {
            if (isDigits(raw)) return raw.toIntOrNull()
            var total = 0
            var pending: Int? = null
            for (c in raw.lowercase()) {
                if (c in '0'..'9') {
                    // (Capped so a long run of digits can't overflow.)
                    val next = (pending ?: 0) * 10 + (c - '0')
                    if (next >= 10_000_000) return null
                    pending = next
                } else {
                    val n = pending ?: return null
                    total += when (c) { 'h' -> n * 3600; 'm' -> n * 60; 's' -> n; else -> return null }
                    pending = null
                }
            }
            return if (pending == null && raw.isNotEmpty()) total else null
        }

        private fun x(link: ParsedLink): SocialEmbed? {
            if (!(link.isOn("x.com") || link.isOn("twitter.com"))) return null
            var rest = link.segments
            var id: String? = null
            while (rest.size >= 2) {
                if ((rest[0] == "status" || rest[0] == "statuses") && isDigits(rest[1])) { id = rest[1]; break }
                rest = rest.drop(1)
            }
            id ?: return null
            val src = "https://platform.twitter.com/embed/Tweet.html?dnt=true&frame=false&hideCard=false&hideThread=false&lang=en&theme=light&id=$id"
            return SocialEmbed(EmbedNetwork.X, src, "Post on X", 550.0, 350.0, null, link.raw, "View post on X")
        }

        private fun instagram(link: ParsedLink): SocialEmbed? {
            if (!link.isOn("instagram.com")) return null
            val (kind, shortcode) = when (link.segments.size) {
                2 -> link.segments[0] to link.segments[1]
                3 -> link.segments[1] to link.segments[2]
                else -> return null
            }
            if (!isSlug(shortcode)) return null
            val path = when (kind) { "p" -> "p"; "reel", "reels" -> "reel"; "tv" -> "tv"; else -> return null }
            return SocialEmbed(EmbedNetwork.INSTAGRAM, "https://www.instagram.com/$path/$shortcode/embed/captioned/", "Instagram post", 540.0, 600.0, null, link.raw, "View post on Instagram")
        }

        private fun facebook(link: ParsedLink): SocialEmbed? {
            if (!(link.isOn("facebook.com") || link.isOn("fb.com"))) return null
            val isVideo = facebookKind(link) ?: return null
            val afterScheme = link.raw.substringAfter("://")
            val afterHost = afterScheme.substringAfter("/", "")
            val href = "https://www.facebook.com/" + afterHost.substringBefore("#")
            val encoded = URLEncoder.encode(href, "UTF-8").replace("+", "%20").replace("*", "%2A")
            val src = "https://www.facebook.com/plugins/${if (isVideo) "video" else "post"}.php?href=$encoded&show_text=true&width=550"
            return SocialEmbed(EmbedNetwork.FACEBOOK, src, "Facebook post", 550.0, 500.0, null, href, "View post on Facebook")
        }

        private fun facebookKind(link: ParsedLink): Boolean? {
            val s = link.segments
            if ("videos" in s || "reel" in s || "reels" in s) return true
            if ("watch" in s) return if (link.param("v") != null) true else null
            if ("posts" in s || "photos" in s || "photo" in s || "permalink" in s || "activity" in s) return false
            if ("share" in s) {
                // facebook.com/share/p/…, /share/v/…, /share/r/…
                val after = link.segmentsAfter("share")
                if (after == null || after.size < 2) return null
                return after[0] == "v" || after[0] == "r"
            }
            if (s.firstOrNull() in listOf("story.php", "photo.php", "permalink.php")) {
                return if (link.param("story_fbid") != null || link.param("fbid") != null) false else null
            }
            return null
        }

        private fun tiktok(link: ParsedLink): SocialEmbed? {
            if (!link.isOn("tiktok.com")) return null
            val s = link.segments
            val id = when {
                s.size == 3 && s[0].startsWith("@") && s[1] == "video" && isDigits(s[2]) -> s[2]
                s.size == 3 && s[0] == "embed" && s[1] == "v2" && isDigits(s[2]) -> s[2]
                else -> return null
            }
            return SocialEmbed(EmbedNetwork.TIKTOK, "https://www.tiktok.com/embed/v2/$id", "TikTok video", 480.0, 739.0, null, link.raw, "View post on TikTok")
        }

        private fun pinterest(link: ParsedLink): SocialEmbed? {
            if (!isPinterestHost(link.host)) return null
            val id = link.segmentsAfter("pin")?.firstOrNull()?.takeIf(::isSlug) ?: return null
            return SocialEmbed(EmbedNetwork.PINTEREST, "https://assets.pinterest.com/ext/embed.html?id=$id", "Pinterest pin", 550.0, 500.0, null, link.raw, "View post on Pinterest")
        }

        /** `pinterest` directly before `com`, a two-letter country code, or `co`/`com` + one. */
        internal fun isPinterestHost(host: String): Boolean {
            val parts = host.lowercase().split(".").reversed()
            fun country(s: String) = s.length == 2 && s.all { it in 'a'..'z' }
            if (parts.size >= 2 && (parts[0] == "com" || country(parts[0])) && parts[1] == "pinterest") return true
            if (parts.size >= 3 && country(parts[0]) && (parts[1] == "co" || parts[1] == "com") && parts[2] == "pinterest") return true
            return false
        }

        private fun linkedin(link: ParsedLink): SocialEmbed? {
            if (!link.isOn("linkedin.com")) return null
            val s = link.segments
            val urn = when {
                s.size >= 4 && s[0] == "embed" && s[1] == "feed" && s[2] == "update" -> validUrn(s[3])
                s.size >= 3 && s[0] == "feed" && s[1] == "update" -> validUrn(s[2])
                s.size == 2 && s[0] == "posts" -> urnFromSlug(s[1])
                else -> null
            } ?: return null
            return SocialEmbed(EmbedNetwork.LINKEDIN, "https://www.linkedin.com/embed/feed/update/$urn", "LinkedIn post", 550.0, 500.0, null, link.raw, "View post on LinkedIn")
        }

        private fun validUrn(urn: String): String? {
            val parts = urn.split(":")
            return if (parts.size == 4 && parts[0] == "urn" && parts[1] == "li" && parts[2] in listOf("share", "ugcPost", "activity") && isDigits(parts[3])) urn else null
        }

        private fun urnFromSlug(slug: String): String? {
            val parts = slug.split("-")
            for (i in 0 until parts.lastIndex) if (parts[i] in listOf("activity", "share", "ugcPost") && isDigits(parts[i + 1])) return "urn:li:${parts[i]}:${parts[i + 1]}"
            return null
        }
    }
}

/** Every link address in a block (for finding an embeddable one). */
val RichBlock.linkUrls: List<String>
    get() = when (this) {
        is RichBlock.Paragraph -> linkUrls(inlines)
        is RichBlock.Heading -> linkUrls(inlines)
        is RichBlock.Quote -> blocks.flatMap { it.linkUrls }
        is RichBlock.ListBlock -> items.flatMap { item -> item.flatMap { it.linkUrls } }
        is RichBlock.Table -> rows.flatMap { row -> row.flatMap { linkUrls(it.content) } }
        else -> emptyList()
    }

private fun linkUrls(inlines: List<RichInline>): List<String> =
    inlines.flatMap { if (it is RichInline.Link) listOf(it.url) + linkUrls(it.children) else emptyList() }

/** The embed a post shows, if any: a Rellm post's `link`, or the first supported link in a Bluesky post's text/card; none on Mastodon, quotes or sensitive posts. */
fun FeedPost.socialEmbed(disabled: Set<EmbedNetwork>): SocialEmbed? {
    if (quoted.isNotEmpty() || sensitive) return null
    val candidates = when (source.kind) {
        SourceKind.RELLM -> listOfNotNull(link)
        SourceKind.BLUESKY -> content.flatMap { it.linkUrls } + listOfNotNull(card?.url)
        SourceKind.MASTODON -> emptyList()
    }
    return SocialEmbed.first(candidates, disabled)
}
