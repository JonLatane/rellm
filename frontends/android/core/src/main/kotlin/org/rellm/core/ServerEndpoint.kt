package org.rellm.core

/**
 * A Rellm server the app talks to, identified by the host its web app is served from (`rellm.org`,
 * `jon.bullcity.social`, `localhost:8080`). The Kotlin twin of the iOS app's `ServerEndpoint`.
 */
class ServerEndpoint private constructor(val host: String) {
    /** `https://host` -- the web app's origin. */
    val origin: String get() = "https://$host"

    fun url(path: String): String = "https://$host${if (path.startsWith("/")) path else "/$path"}"

    /** Where a media item (`/media/<id>`) is served from; [size] is `small`/`medium`/`large`/`original`. */
    fun mediaUrl(id: String, size: String? = null): String? {
        if (id.isEmpty() || !id.all { it.isLetterOrDigit() || it == '-' || it == '_' }) return null
        return "$origin/media/$id" + if (size != null) "?size=$size" else ""
    }

    override fun equals(other: Any?) = other is ServerEndpoint && other.host == host
    override fun hashCode() = host.hashCode()
    override fun toString() = host

    companion object {
        /**
         * Cleans up what a person or a config file might hand us -- `https://Rellm.org/about`, ` rellm.org `,
         * `rellm.org:8443` -- into a bare lower-cased `host[:port]`, or null if it isn't a plausible hostname.
         * Credentials, paths, queries and fragments are never kept.
         */
        operator fun invoke(input: String): ServerEndpoint? {
            var text = input.trim().lowercase()
            val schemeEnd = text.indexOf("://")
            if (schemeEnd >= 0) text = text.substring(schemeEnd + 3)
            val pathStart = text.indexOfFirst { it == '/' || it == '?' || it == '#' }
            if (pathStart >= 0) text = text.substring(0, pathStart)
            if (text.contains('@')) return null
            if (text.isEmpty() || !isPlausibleHost(text)) return null
            return ServerEndpoint(text)
        }

        private fun isPlausibleHost(text: String): Boolean {
            val parts = text.split(":")
            if (parts.size > 2 || parts[0].isEmpty()) return false
            if (parts.size == 2) {
                val port = parts[1].toIntOrNull() ?: return false
                if (port !in 1..65535 || parts[1].length > 5) return false
            }
            val name = parts[0]
            if (!name.all { it in 'a'..'z' || it in '0'..'9' || it == '-' || it == '.' }) return false
            return !name.startsWith(".") && !name.endsWith(".") && !name.contains("..")
        }
    }
}
