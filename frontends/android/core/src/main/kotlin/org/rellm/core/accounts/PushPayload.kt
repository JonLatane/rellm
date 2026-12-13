package org.rellm.core.accounts

import java.net.URI

/**
 * What a push from a Rellm server says: the data message `web_push::fcm` sends (`title`, `body`, `url` -- the deep link -- and `host`, the
 * frontend that announced it). It comes over the network, so it is read defensively: a shown notification is trimmed text, and the link is
 * kept only if it is a plain `https` address (the app decides what to do with it; anything else just opens the app).
 */
data class PushPayload(val title: String, val body: String, val url: String?) {
    companion object {
        private const val MAX_TITLE = 120
        private const val MAX_BODY = 600

        fun parse(data: Map<String, String>): PushPayload? {
            val title = clean(data["title"], MAX_TITLE)
            val body = clean(data["body"], MAX_BODY)
            if (title.isEmpty() && body.isEmpty()) return null
            return PushPayload(title, body, data["url"]?.trim()?.takeIf(::isHttpsLink))
        }

        private fun clean(text: String?, limit: Int): String =
            (text ?: "").filter { !it.isISOControl() || it == '\n' }.trim().let { if (it.length > limit) it.take(limit - 1).trimEnd() + "…" else it }

        private fun isHttpsLink(url: String): Boolean {
            if (url.length > 2000 || url.any { it.isISOControl() || it.isWhitespace() }) return false
            val uri = runCatching { URI(url) }.getOrNull() ?: return false
            return uri.scheme == "https" && !uri.host.isNullOrEmpty() && uri.userInfo == null
        }
    }
}
