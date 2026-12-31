package org.rellm.core.accounts

import java.net.URI
import java.util.Base64

/** The link a server's `/auth/to?app=1` page ends a browser sign-in with: `https://<this app's host>/auth/app/<payload>` (see [AccountService.finishBrowserSignIn]). */
object BrowserSignInLink {
    private const val PREFIX = "/auth/app/"

    /** What such a link holds, told apart by its number of parts. */
    sealed interface Payload {
        /** `<code>.<base64url(server)>`: a one-time code (`RedeemSignInCode`) and the server it is from. */
        data class Code(val code: String, val server: String) : Payload

        /** `ephemeralPublicKey.iv.ciphertext`, from a server that predates the codes: the session's tokens ([FederatedCrypto]). */
        data class Encrypted(val text: String) : Payload

        companion object {
            /** The payload in [text], or null if it is neither. */
            fun of(text: String): Payload? {
                val parts = text.split(".")
                return when (parts.size) {
                    2 -> {
                        val server = runCatching { String(Base64.getUrlDecoder().decode(parts[1]), Charsets.UTF_8) }.getOrNull()
                        if (parts[0].isEmpty() || server.isNullOrEmpty()) null else Code(parts[0], server)
                    }
                    3 -> Encrypted(text)
                    else -> null
                }
            }
        }
    }

    /** The payload of such a link on [host] (or `www.` of it), or null for any other address -- another host, another path, a different scheme, an empty payload. */
    fun payload(raw: String, host: String): String? {
        val uri = runCatching { URI(raw.trim()) }.getOrNull() ?: return null
        val linkHost = uri.host?.lowercase()?.removePrefix("www.") ?: return null
        val authority = if (uri.port > 0) "$linkHost:${uri.port}" else linkHost
        if (uri.scheme != "https" || authority != host.lowercase().removePrefix("www.")) return null
        val path = uri.rawPath ?: return null
        if (!path.startsWith(PREFIX)) return null
        val payload = path.removePrefix(PREFIX)
        // The payload is base64url parts joined by dots; anything else in it isn't ours.
        return payload.takeIf { it.isNotEmpty() && it.all { c -> c.isLetterOrDigit() || c == '-' || c == '_' || c == '.' } }
    }
}
