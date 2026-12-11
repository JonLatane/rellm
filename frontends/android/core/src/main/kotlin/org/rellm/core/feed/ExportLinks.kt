package org.rellm.core.feed

import org.rellm.core.content.ProfileRef
import java.net.URLEncoder
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter

/** Where a feed's download/subscribe links point: a server, and optionally one person on it. */
data class FeedExportTarget(val host: String, val userId: String?) {
    companion object {
        /** `rellmHost`/`rellmUserId` describe a person's page (null for the server's whole feed). */
        fun of(onPerson: Boolean, rellmHost: String?, rellmUserId: String?, mainHost: String): FeedExportTarget? {
            if (!onPerson) return FeedExportTarget(mainHost, null)
            if (rellmHost.isNullOrEmpty()) return null
            return FeedExportTarget(rellmHost, rellmUserId)
        }
    }
}

object ExportLinks {
    enum class PostFeed(val path: String, val label: String) { RSS("/rss.xml", "RSS"), ATOM("/atom.xml", "Atom") }

    fun calendar(host: String, userId: String? = null) = url(host, "/calendar.ics", listOfNotNull(userId?.let { "user_id" to it }))

    fun posts(kind: PostFeed, host: String, userId: String? = null) = url(host, kind.path, listOfNotNull(userId?.let { "user_id" to it }))

    fun eventCalendar(host: String, postId: String, anonymousAuthToken: String? = null): String? {
        val query = mutableListOf("post_id" to postId)
        if (!anonymousAuthToken.isNullOrEmpty()) query += "anonymous_auth_token" to anonymousAuthToken
        return url(host, "/calendar.ics", query)
    }

    fun googleCalendar(title: String, content: String, eventUrl: String?, start: Instant, end: Instant, location: String?): String {
        var details = content.take(1500)
        if (eventUrl != null) details += "\n\nvia: $eventUrl"
        val query = mutableListOf(
            "action" to "TEMPLATE", "text" to title.ifEmpty { "Event" }, "details" to details, "dates" to utcStamp(start) + "/" + utcStamp(end),
        )
        if (!location.isNullOrEmpty()) query += "location" to location
        return "https://calendar.google.com/calendar/render" + queryString(query)
    }

    private val stamp: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyyMMdd'T'HHmmss'Z'").withZone(ZoneOffset.UTC)
    fun utcStamp(date: Instant): String = stamp.format(date)

    private fun url(host: String, path: String, query: List<Pair<String, String>>): String? {
        val trimmed = host.trim()
        return if (trimmed.isEmpty()) null else "https://$trimmed$path${queryString(query)}"
    }

    private fun queryString(items: List<Pair<String, String>>): String {
        if (items.isEmpty()) return ""
        // `URLEncoder` writes a space as `+`; the calendar sites want `%20`.
        fun encode(text: String) = URLEncoder.encode(text, "UTF-8").replace("+", "%20").replace("*", "%2A").replace("%7E", "~")
        return "?" + items.joinToString("&") { encode(it.first) + "=" + encode(it.second) }
    }
}

/** The address of a Mastodon/Bluesky post or profile on the app's own Rellm server (which links on to the network). */
object RellmWebLinks {
    fun postPath(source: FeedSource, id: String): String? = when (source.kind) {
        SourceKind.RELLM -> null
        SourceKind.BLUESKY -> {
            val parts = id.split("/")
            if (parts.size == 5 && parts[0] == "at:" && parts[1].isEmpty() && parts[3] == "app.bsky.feed.post" && routeSafe(parts[2], ":") && routeSafe(parts[4])) "/post/${parts[2]}~${parts[4]}@bluesky" else null
        }
        SourceKind.MASTODON ->
            if (id.isNotEmpty() && id.all { it in '0'..'9' } && instance(source.host)) "/post/$id@mastodon:${source.host.lowercase()}" else null
    }

    fun profilePath(ref: ProfileRef): String? = when (ref) {
        is ProfileRef.Rellm -> null
        is ProfileRef.Bluesky -> ref.handle.removePrefix("@").let { if (routeSafe(it, ".")) "/$it@bluesky" else null }
        is ProfileRef.Mastodon -> if (routeSafe(ref.username, ".") && instance(ref.instance)) "/${ref.username}@mastodon:${ref.instance.lowercase()}" else null
    }

    private fun instance(host: String) = host.isNotEmpty() && '.' in host && host.all { it.code < 128 && (it.isLetterOrDigit() || it == '.' || it == '-') }

    private fun routeSafe(text: String, extra: String = "") =
        text.isNotEmpty() && text.length <= 512 && text.all { it.code < 128 && (it.isLetterOrDigit() || it in "_-~" || it in extra) }
}
