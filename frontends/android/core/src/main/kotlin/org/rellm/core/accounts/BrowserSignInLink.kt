package org.rellm.core.accounts

import java.net.URI

/** The link a server's `/auth/to?app=1` page ends a browser sign-in with: `https://<this app's host>/auth/app/<payload>` (see [AccountService.finishBrowserSignIn]). */
object BrowserSignInLink {
    private const val PREFIX = "/auth/app/"

    /** The payload of such a link on [host] (or `www.` of it), or null for any other address -- another host, another path, a different scheme, an empty payload. */
    fun payload(raw: String, host: String): String? {
        val uri = runCatching { URI(raw.trim()) }.getOrNull() ?: return null
        val linkHost = uri.host?.lowercase()?.removePrefix("www.") ?: return null
        val authority = if (uri.port > 0) "$linkHost:${uri.port}" else linkHost
        if (uri.scheme != "https" || authority != host.lowercase().removePrefix("www.")) return null
        val path = uri.rawPath ?: return null
        if (!path.startsWith(PREFIX)) return null
        val payload = path.removePrefix(PREFIX)
        // The payload is three base64url parts joined by dots; anything else in it isn't ours.
        return payload.takeIf { it.isNotEmpty() && it.all { c -> c.isLetterOrDigit() || c == '-' || c == '_' || c == '.' } }
    }
}
