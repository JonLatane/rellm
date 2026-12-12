package org.rellm.core

import okhttp3.Interceptor
import okhttp3.Response

/**
 * Where the app may reach out to *on its own*: a host that arrives in someone else's data -- a profile's linked profiles, the backend a server
 * names for itself, a redirect -- is only contacted when it is a public internet name, never because a profile asked for a service on the reader's
 * own network (a router, a printer, a development machine, a cloud metadata address). A server the reader configured themselves (their own
 * server, one they added or signed in to) is always allowed: that is the explicit local configuration which lets a development server on a
 * private address work.
 *
 * This is a check on the *name*: it refuses IP literals, single-label and reserved names (`localhost`, `*.local`, `*.internal`, ...), and does
 * not resolve DNS, so a public name that resolves to a private address is not caught here. (The iOS app's `DestinationPolicy`; keep them in step.)
 */
object DestinationPolicy {
    /** Name suffixes that never mean a public host. */
    private val reservedSuffixes = setOf("localhost", "local", "internal", "lan", "home", "corp", "intranet", "private", "localdomain", "home.arpa", "arpa")

    /** `host[:port]` as a lower-cased bare name (no port, no brackets, no trailing dot). */
    fun hostname(host: String): String {
        var text = host.trim().lowercase()
        if (text.startsWith("[")) return text // an IPv6 literal: kept whole, refused by isPublic
        if (text.count { it == ':' } == 1) text = text.substringBefore(':')
        return text.trimEnd('.')
    }

    /** Whether [host] looks like a public internet name. */
    fun isPublic(host: String): Boolean {
        val name = hostname(host)
        if (name.isEmpty() || name.contains(':') || name.startsWith("[")) return false // IPv6 literals
        val labels = name.split(".")
        if (labels.size < 2 || labels.any { it.isEmpty() }) return false // `localhost`, a bare machine name
        // An IPv4 literal -- decimal, or the hex/octal spellings URL parsers also accept -- ends in a number, which no real TLD does.
        val tld = labels.last()
        if (!tld.any { it.isLetter() } || tld.startsWith("0x")) return false
        if (labels.all { label -> label.all { it.isDigit() } }) return false
        for (count in 1..minOf(2, labels.size)) if (labels.takeLast(count).joinToString(".") in reservedSuffixes) return false
        return true
    }

    /** `name:port` -- what a server is reached at, so approving one port of a machine doesn't approve its other ports. No port is HTTPS's 443. */
    fun authority(host: String, defaultPort: Int = 443): String {
        val name = hostname(host)
        val parts = host.trim().lowercase().split(":")
        val port = if (parts.size == 2) parts[1].toIntOrNull() ?: defaultPort else defaultPort
        return "$name:$port"
    }

    /** The port [host] is reached at: its own, else 443. */
    fun port(host: String): Int = authority(host).substringAfterLast(':').toIntOrNull() ?: 443

    /**
     * Whether the app may contact [host] by itself: a public name, or one of the servers the reader trusts (their own and the ones they have
     * switched on -- a recommendation they never enabled doesn't count), at that port. Judged as the address that would actually be contacted:
     * what [ServerEndpoint] makes of it (it drops a path, query or fragment, so `192.168.1.5#.example.com` is the private host).
     */
    fun allows(host: String, trusted: Iterable<String>): Boolean {
        val endpoint = ServerEndpoint(host) ?: return false
        if (isPublic(endpoint.host)) return true
        val wanted = authority(endpoint.host)
        return trusted.any { authority(it) == wanted }
    }

    /**
     * Whether a request to [from] may be redirected to [to] (both `host:port`): to a public name, or to the very same host and port again (a
     * development server that sends `/x` to `/y` stays where it is). [from] is the address that issued *this* redirect, so a public hop in between
     * can't hand the app back to a private host.
     */
    fun allowsRedirect(from: String, to: String): Boolean = isPublic(to) || (from.isNotEmpty() && authority(from) == authority(to))

    /**
     * Whether a server at [frontend] may name [backend] as where its gRPC lives (`/backend_host`): a public name, the same address, or -- only
     * when the reader approved the frontend and it is itself private (a development or LAN server whose backend is another port or machine on the
     * same network) -- another private one. [answeredFrom] is the address that actually sent the answer: a private frontend whose lookup was
     * redirected to someone else gets no say over private backends.
     */
    fun allowsBackend(frontend: String, backend: String, answeredFrom: String? = null, frontendTrusted: Boolean): Boolean {
        if (isPublic(backend) || authority(frontend) == authority(backend)) return true
        if (answeredFrom != null && authority(answeredFrom) != authority(frontend)) return false
        // A public server, even one the reader trusts (the app's own), never points the app inside their network.
        return frontendTrusted && !isPublic(frontend)
    }

    /** `host:port` as OkHttp sees an address (IPv6 literals in brackets, so they never read as a name with a port). */
    internal fun address(url: okhttp3.HttpUrl): String = (if (url.host.contains(':')) "[${url.host}]" else url.host) + ":" + url.port
}

/**
 * Applies [DestinationPolicy.allowsRedirect] to every redirect OkHttp would follow: one a public server sends towards an address on the reader's own
 * network is not followed (the `Location` is dropped, so the redirect response itself is the answer). A network interceptor, so it sees each hop.
 */
class PublicRedirectsInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val response = chain.proceed(chain.request())
        if (!response.isRedirect) return response
        val location = response.header("Location") ?: return response
        val target = response.request.url.resolve(location)
        val allowed = target != null && DestinationPolicy.allowsRedirect(DestinationPolicy.address(response.request.url), DestinationPolicy.address(target))
        return if (allowed) response else response.newBuilder().removeHeader("Location").build()
    }
}

/**
 * The private servers the reader has approved (`AccountBook.approvedRellmServers`), as the network layer needs to know them: a private frontend
 * may name a sibling backend, and the usual gRPC ports are probed on a private address, only for these. The app keeps it current as the accounts
 * change; a public server never needs it.
 */
class DestinationTrust(servers: List<String> = emptyList()) {
    private var servers: List<String> = servers
    private var changes = 0

    /** Replaces the approved servers. [generation] goes up only when the set really changed, so what was learned under the old approval can be dropped. */
    @Synchronized
    fun set(servers: List<String>) {
        val old = this.servers.map { DestinationPolicy.authority(it) }.toSet()
        this.servers = servers
        if (servers.map { DestinationPolicy.authority(it) }.toSet() != old) changes++
    }

    /** How many times the approved set has changed. */
    val generation: Int @Synchronized get() = changes

    /** The same approvals plus [host]: what one explicit action by the reader (signing in to a server) is allowed to reach. */
    @Synchronized
    fun including(host: String): DestinationTrust = DestinationTrust(servers + host)

    /** Whether [host] (at its port, 443 when none) is one of them. */
    @Synchronized
    fun contains(host: String): Boolean {
        val wanted = DestinationPolicy.authority(host)
        return servers.any { DestinationPolicy.authority(it) == wanted }
    }

    companion object {
        val shared = DestinationTrust()
    }
}
