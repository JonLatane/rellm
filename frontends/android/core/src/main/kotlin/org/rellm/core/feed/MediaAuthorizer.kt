package org.rellm.core.feed

import java.net.URI
import java.net.URLEncoder

/**
 * Adds the reader's access token to a Rellm server's own `/media/...` address (`?authorization=`), which is how the server lets a
 * player or image view -- neither can send a header -- fetch media the reader may see but the public may not. A token belongs to
 * one origin (host and port) and is never added to anything else.
 */
class MediaAuthorizer(tokens: Map<String, String> = emptyMap()) {
    private val tokens: Map<String, String> = tokens.mapKeys { it.key.lowercase() }

    fun authorize(url: String): String {
        if (tokens.isEmpty()) return url
        val uri = runCatching { URI(url) }.getOrNull() ?: return url
        if (uri.scheme?.lowercase() != "https") return url
        val host = uri.host?.lowercase() ?: return url
        val token = tokens[if (uri.port > 0) "$host:${uri.port}" else host]?.takeIf { it.isNotEmpty() } ?: return url
        if (uri.rawPath?.startsWith("/media/") != true) return url
        val query = uri.rawQuery
        if (query != null && query.split("&").any { it.startsWith("authorization=") }) return url
        val encoded = URLEncoder.encode(token, "UTF-8").replace("+", "%20")
        val withoutFragment = url.substringBefore('#')
        val fragment = url.substringAfter('#', "").let { if (it.isEmpty() && '#' !in url) "" else "#$it" }
        return withoutFragment + (if (query == null) "?" else "&") + "authorization=" + encoded + fragment
    }
}
