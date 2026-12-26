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

/**
 * Every token the app opens media with: [shared] (each server's active account) and, by account ID, the accounts' own. An item listed with one
 * account (its My Media) is only ever opened with that account's token -- without one, with none, never with another account's.
 */
class MediaTokens(val shared: MediaAuthorizer = MediaAuthorizer(), private val byAccount: Map<String, MediaAuthorizer> = emptyMap()) {
    fun authorize(url: String, accountId: String?): String = if (accountId == null) shared.authorize(url) else byAccount[accountId]?.authorize(url) ?: url

    /** One signed-in account's token; [active]: it is on, so it may be its server's active account. */
    data class Token(val accountId: String, val host: String, val token: String, val active: Boolean)

    companion object {
        fun of(tokens: List<Token>): MediaTokens = MediaTokens(
            MediaAuthorizer(tokens.filter { it.active }.asReversed().associate { it.host to it.token }), // (The first account on a server wins.)
            tokens.associate { it.accountId to MediaAuthorizer(mapOf(it.host to it.token)) },
        )
    }
}
