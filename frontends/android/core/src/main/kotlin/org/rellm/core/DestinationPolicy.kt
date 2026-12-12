package org.rellm.core

import okhttp3.Dns
import okhttp3.Interceptor
import okhttp3.Response
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.UnknownHostException

/**
 * Where the app may reach out to *on its own*: a host that arrives in someone else's data -- a profile's linked profiles, the backend a server
 * names for itself, a redirect -- is only contacted when it is a public internet name, never because a profile asked for a service on the reader's
 * own network (a router, a printer, a development machine, a cloud metadata address). A server the reader configured themselves (their own
 * server, one they added or signed in to) is always allowed: that is the explicit local configuration which lets a development server on a
 * private address work.
 *
 * This is a check on the *name*: it refuses IP literals, single-label and reserved names (`localhost`, `*.local`, `*.internal`, ...). A public
 * name that *resolves* to a private address is caught when it is looked up, by [PrivateAddressGuard] (the iOS app's `DestinationPolicy` has
 * only the name check). Keep the two apps' name rules in step.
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

    /**
     * Whether an address the app connected to is on the public internet: not loopback, link-local, private (10/8, 172.16/12, 192.168/16,
     * fc00::/7), carrier-grade NAT (100.64/10), unspecified, multicast, reserved (0/8, 240/4, benchmarking 198.18/15) -- nor an IPv4 address
     * like those carried in IPv6 (IPv4-compatible, 6to4, NAT64 64:ff9b::/96).
     */
    fun isPublicAddress(address: InetAddress): Boolean {
        if (address.isAnyLocalAddress || address.isLoopbackAddress || address.isLinkLocalAddress || address.isSiteLocalAddress || address.isMulticastAddress) return false
        val b = address.address.map { it.toInt() and 0xff }
        if (address is Inet4Address) return isPublicV4(b)
        if (address is Inet6Address && b.size == 16) {
            if ((b[0] and 0xfe) == 0xfc) return false // unique local
            if (b.subList(0, 12).all { it == 0 }) return isPublicV4(b.subList(12, 16)) // IPv4-compatible
            if (b[0] == 0x20 && b[1] == 0x02) return isPublicV4(b.subList(2, 6)) // 6to4
            if (b[0] == 0x00 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && b.subList(4, 12).all { it == 0 }) return isPublicV4(b.subList(12, 16)) // NAT64
            if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8) return false // documentation
        }
        return true
    }

    private fun isPublicV4(b: List<Int>): Boolean = when {
        b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224 -> false
        b[0] == 100 && (b[1] and 0xc0) == 64 -> false
        b[0] == 169 && b[1] == 254 -> false
        b[0] == 172 && (b[1] and 0xf0) == 16 -> false
        b[0] == 192 && b[1] == 168 -> false
        b[0] == 192 && b[1] == 0 && b[2] == 0 -> false
        b[0] == 198 && (b[1] == 18 || b[1] == 19) -> false
        else -> true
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
 * Applies the address rule to what a name resolves to: a host the reader hasn't approved ([DestinationTrust.allowsPrivateAddresses]) is
 * connected to only at its public addresses, so a public-looking name from someone else's data (a linked profile, a backend a server names, a
 * redirect, a Bluesky PDS) can't point the app at the reader's own network. OkHttp connects to exactly the addresses returned here, so there is
 * no second lookup to race. (Behind an HTTP proxy the proxy resolves names and this isn't asked.)
 */
class PrivateAddressGuard(private val trust: DestinationTrust = DestinationTrust.shared, private val resolver: Dns = Dns.SYSTEM) : Dns {
    override fun lookup(hostname: String): List<InetAddress> {
        val addresses = resolver.lookup(hostname)
        if (trust.allowsPrivateAddresses(hostname)) return addresses
        return addresses.filter(DestinationPolicy::isPublicAddress).ifEmpty { throw UnknownHostException("only private addresses") }
    }
}

/**
 * The private servers the reader has approved (`AccountBook.approvedRellmServers`), as the network layer needs to know them: a private frontend
 * may name a sibling backend, and the usual gRPC ports are probed on a private address, only for these. The app keeps it current as the accounts
 * change; a public server never needs it.
 */
class DestinationTrust(servers: List<String> = emptyList(), networkHosts: List<String> = emptyList()) {
    private var servers: List<String> = servers
    private var networkHosts: Set<String> = networkHosts.map { DestinationPolicy.hostname(it) }.toSet()
    private var changes = 0

    /**
     * Other hosts the reader configured themselves -- the instances of their Mastodon accounts, their Bluesky accounts' PDS -- which may resolve
     * to private addresses (a self-hosted instance on the reader's network) like the approved servers.
     */
    @Synchronized
    fun setNetworkHosts(hosts: List<String>) { networkHosts = hosts.map { DestinationPolicy.hostname(it) }.toSet() }

    /** Whether [hostname] (a bare name, as a DNS lookup sees it) is one the reader approved, so its private addresses may be used. */
    @Synchronized
    fun allowsPrivateAddresses(hostname: String): Boolean {
        val name = DestinationPolicy.hostname(hostname)
        return name in networkHosts || servers.any { DestinationPolicy.hostname(it) == name }
    }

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
    fun including(host: String): DestinationTrust = DestinationTrust(servers + host, networkHosts.toList())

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
