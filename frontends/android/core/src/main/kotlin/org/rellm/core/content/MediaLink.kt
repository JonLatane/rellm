package org.rellm.core.content

import org.rellm.core.ServerEndpoint
import org.rellm.core.feed.MediaItem
import org.rellm.core.feed.MediaKind
import org.rellm.core.feed.SourceKind
import java.net.URI

/**
 * A link to one media item of a Rellm server: `https://<host>/#video-<id>`, `#track-<id>`, `#image-<id>`, or `#media-<id>` for any other file.
 * The web app makes and opens the same ones (`AudioPlayerPanel.mediaFragment`), and may name another server's item from its own address:
 * `https://rellm.org/#video-<id>@bullcity.social`. The iOS app's twin is `MediaLink` in `RellmCore`.
 */
data class MediaLink(
    /** The server the item is on. */
    val host: String,
    val id: String,
) {
    companion object {
        private val kinds = setOf("video", "track", "image", "media")

        /**
         * The item [raw] names, when both the site it is on and the item's own server are among [knownHosts]. (The kind in the link is only a hint:
         * the item itself says what it is.)
         */
        fun parse(raw: String, knownHosts: Set<String>): MediaLink? {
            val uri = runCatching { URI(raw.trim()) }.getOrNull() ?: return null
            if (uri.scheme?.lowercase() !in setOf("https", "http") || !uri.rawQuery.isNullOrEmpty()) return null
            if (!uri.path.isNullOrEmpty() && uri.path != "/") return null
            val fragment = uri.rawFragment ?: return null
            if (fragment.substringBefore('-', "") !in kinds) return null
            val named = fragment.substringAfter('-').split("@", limit = 2)
            if (!isId(named[0])) return null
            val host = uri.host?.lowercase()?.removePrefix("www.") ?: return null
            val site = if (uri.port >= 0) "$host:${uri.port}" else host
            val server = named.getOrNull(1)?.lowercase() ?: site
            if (site !in knownHosts || server !in knownHosts) return null
            return MediaLink(server, named[0])
        }

        /**
         * The link to [item] on its own server; null for a file that isn't in a Rellm server's library (another network's, or one known only by its
         * address).
         */
        fun url(item: MediaItem): String? {
            if (item.source.kind != SourceKind.RELLM || !isId(item.mediaId)) return null
            val kind = when (item.kind) {
                MediaKind.VIDEO -> "video"
                MediaKind.AUDIO -> "track"
                MediaKind.IMAGE -> "image"
                MediaKind.OTHER -> "media"
            }
            return ServerEndpoint(item.source.host)?.url("/#$kind-${item.mediaId}")
        }

        private fun isId(text: String) = text.isNotEmpty() && text.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '-' || it == '_' }
    }
}
