package org.rellm.core

import okhttp3.Dns
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Interceptor
import okhttp3.Response
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.io.IOException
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

    /**
     * `host[:port]` as a lower-cased bare name: no port, no trailing dot, an IP literal in its one canonical spelling (an IPv6 literal in
     * brackets, so it never reads as a name with a port).
     */
    fun hostname(host: String): String = split(host).first

    /** [host] (`name`, `name:port`, `[v6]`, `[v6]:port` or a bare IPv6 literal) as its canonical name and its port, if it names one. */
    private fun split(host: String): Pair<String, Int?> {
        val text = host.trim().lowercase()
        val (name, port) = when {
            text.startsWith("[") -> {
                val close = text.indexOf(']')
                if (close < 0) return text to null
                text.substring(1, close) to text.substring(close + 1).removePrefix(":").toIntOrNull()
            }
            text.count { it == ':' } == 1 -> text.substringBefore(':') to text.substringAfter(':').toIntOrNull()
            else -> text to null // a bare name, or an IPv6 literal without brackets (it can't carry a port)
        }
        return canonicalName(name.trimEnd('.')) to port
    }

    private val dottedQuad = Regex("""\d{1,3}(\.\d{1,3}){3}""")

    /**
     * A name as it is; an IP literal spelled one way (an IPv4 one without leading zeros, an IPv6 one as OkHttp prints it, bracketed), so two
     * spellings of one address compare equal. Parses only -- `InetAddress.getByName` would look up anything that isn't a valid literal.
     */
    private fun canonicalName(name: String): String {
        if (name.contains(':')) {
            val host = "http://[$name]/".toHttpUrlOrNull()?.host ?: return "[$name]"
            return if (host.contains(':')) "[$host]" else host // an IPv4-mapped literal prints as IPv4
        }
        val parts = name.split('.')
        if (dottedQuad.matches(name) && parts.all { it.toInt() <= 255 }) return parts.joinToString(".") { it.toInt().toString() }
        return name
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
        val (name, port) = split(host)
        return "$name:${port ?: defaultPort}"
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
     * fc00::/7), carrier-grade NAT (100.64/10), unspecified, multicast, reserved (0/8, 240/4, benchmarking 198.18/15, IPv6 documentation) -- nor
     * an IPv4 address like those carried in IPv6 (mapped, compatible, 6to4, NAT64 64:ff9b::/96). Beyond those, an IPv6 address is public only in
     * global unicast (2000::/3), outside its special-purpose block 2001::/23. The iOS app's rule, byte for byte.
     */
    fun isPublicAddress(address: InetAddress): Boolean = isPublicAddress(address.address)

    fun isPublicAddress(bytes: ByteArray): Boolean {
        val b = bytes.map { it.toInt() and 0xff }
        if (b.size == 4) return isPublicV4(b)
        if (b.size != 16) return false
        fun zero(range: IntRange) = range.all { b[it] == 0 }
        if (zero(0..15) || (zero(0..14) && b[15] == 1)) return false // :: and ::1
        if (b[0] == 0xfe && (b[1] and 0xc0) == 0x80) return false // link-local
        if ((b[0] and 0xfe) == 0xfc) return false // unique local
        if (b[0] == 0xff) return false // multicast
        if (zero(0..9) && b[10] == 0xff && b[11] == 0xff) return isPublicV4(b.subList(12, 16)) // mapped
        if (zero(0..11)) return isPublicV4(b.subList(12, 16)) // compatible
        if (b[0] == 0x20 && b[1] == 0x02) return isPublicV4(b.subList(2, 6)) // 6to4
        if (b[0] == 0x00 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && zero(4..11)) return isPublicV4(b.subList(12, 16)) // NAT64
        if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8) return false // documentation
        // Only global unicast is somewhere a public server lives -- not 64:ff9b:1::/48 local-use translation, 100::/64 discard, the deprecated
        // site-local fec0::/10 or unassigned space -- and not its IETF special-purpose block 2001::/23 (Teredo, benchmarking, ORCHID...).
        if ((b[0] and 0xe0) != 0x20) return false
        if (b[0] == 0x20 && b[1] == 0x01 && b[2] < 0x02) return false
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
 * A connection the address rule refused: [PrivateAddressGuard] found it would reach the reader's own network at an authority they haven't approved.
 * Nothing was sent (the socket never connected). Says nothing about the host, so it can be logged.
 */
class PrivateAddressRefusedException : IOException("private address refused")

/**
 * Whether this failure is the address rule's refusal. OkHttp throws the first address's failure with the later ones `suppressed`: it is a refusal
 * when every one of them was refused (a name with a public address that was merely unreachable is an outage, not a refusal).
 */
fun Throwable.isPrivateAddressRefusal(): Boolean {
    fun refused(t: Throwable): Boolean = generateSequence(t) { it.cause?.takeIf { cause -> cause !== it } }.any { it is PrivateAddressRefusedException }
    return refused(this) && suppressed.all(::refused)
}

/**
 * Applies the address rule where the connection is made: an address on the reader's own network is connected to only at an authority (`host:port`)
 * they approved ([DestinationTrust.allowsPrivateAddresses]), or the one authority a request's own caller approved for it
 * ([HttpRequest.privateApproved]). So a public-looking name from someone else's data (a linked profile, a backend a server names, a redirect, a
 * Bluesky PDS) can't point the app at the reader's network -- nor an IP literal, which OkHttp never asks [Dns] about -- and approving one port of a
 * machine doesn't open its others. It judges the very address the socket is about to connect to (from the one lookup OkHttp made), so a name that
 * changes its answer (DNS rebinding) can't slip past; [ExchangeGuard] judges each request again on the connection it is about to use, so a pooled
 * or coalesced connection serves only what may reach its address. A connection that a standing approval allowed -- the reader's own, or the one a
 * caller's approval came from ([HttpRequest.approvedVia]) -- is closed when that approval is withdrawn.
 *
 * The iOS app's `PrivateAddressGuard` + `AddressCheckingRelay`; OkHttp lets the check sit in the socket itself ([GuardedSocketFactory]).
 */
class PrivateAddressGuard(val trust: DestinationTrust = DestinationTrust.shared) {
    /** Connections a standing approval allowed, each with that approval: closed when it is withdrawn. Weak, so a dropped connection isn't kept. */
    private val watched = java.util.WeakHashMap<java.net.Socket, String>()

    init {
        // Off the caller's thread (the app changes approvals on its main thread, where closing sockets isn't allowed).
        trust.onApprovalChange { revoker.execute(::revoke) }
    }

    /**
     * Whether a request for [authority] (`host:port`, as the URL named it) may use a connection to [address]. [approved] is the authority the
     * request's caller approved, and [via] the standing approval that approval came from (null: the reader's one explicit act, such as signing in).
     */
    fun allows(authority: String, address: InetAddress, approved: String? = null, via: String? = null): Boolean =
        DestinationPolicy.isPublicAddress(address) || approval(DestinationPolicy.authority(authority), approved, via) != null

    /**
     * What lets a private connection for [authority] be made: the standing approval to watch it under, "" for the caller's one-time approval,
     * null when nothing does.
     */
    private fun approval(authority: String, approved: String?, via: String?): String? {
        if (approved != null && DestinationPolicy.authority(approved) == authority && (via == null || trust.allowsPrivateAddresses(via))) return via ?: ""
        return authority.takeIf { trust.allowsPrivateAddresses(it) }
    }

    /** Called by a socket about to connect: throws [PrivateAddressRefusedException] if it may not. */
    internal fun admit(socket: GuardedSocket, endpoint: java.net.SocketAddress?, approved: String?, via: String?) {
        val target = endpoint as? java.net.InetSocketAddress ?: throw PrivateAddressRefusedException()
        // An address nobody resolved would be resolved by the socket itself, out of this rule's sight; OkHttp always hands over resolved ones.
        val address = target.address ?: throw PrivateAddressRefusedException()
        // `hostString` is the name the address was looked up for (no reverse lookup), or the literal itself.
        val authority = DestinationPolicy.authority("${bracketed(target.hostString)}:${target.port}")
        // The device's own proxy (from the system settings, never from anyone's data) may well be on the reader's network. ExchangeGuard makes sure
        // a connection to it is used only as a proxy.
        if (SystemProxies.isProxy(authority)) return
        if (DestinationPolicy.isPublicAddress(address)) return
        watch(socket, authority, approved, via)
    }

    /**
     * A request for [authority] -- plainly on the reader's network, a private IP literal or a name that isn't public -- is about to go through a
     * proxy over [connection]: allowed only by an approval, like a direct connection, and the connection (the tunnel or proxy socket) is closed
     * when the standing approval that allowed it is withdrawn. A proxied connection can be reused by later requests, so judging only when the
     * proxy was chosen would let a tunnel outlast its approval.
     */
    internal fun admitProxied(connection: java.net.Socket, authority: String, approved: String?, via: String?) =
        watch(connection, DestinationPolicy.authority(authority), approved, via)

    /**
     * Judges and registers in one step, under the lock revoke() takes after an approval changes: a withdrawal either comes first (refused here)
     * or finds the connection registered (and closes it, before or after it connects).
     */
    private fun watch(connection: java.net.Socket, authority: String, approved: String?, via: String?) {
        synchronized(watched) {
            val standing = approval(authority, approved, via) ?: throw PrivateAddressRefusedException()
            if (standing.isNotEmpty()) watched[connection] = standing
        }
    }

    private fun revoke() {
        val gone = synchronized(watched) {
            watched.filterValues { !trust.allowsPrivateAddresses(it) }.keys.toList().also { it.forEach(watched::remove) }
        }
        gone.forEach { runCatching { it.close() } }
    }

    companion object {
        val shared by lazy { PrivateAddressGuard() }

        private val revoker = java.util.concurrent.Executors.newSingleThreadExecutor { Thread(it, "private-address-revoker").apply { isDaemon = true } }

        internal fun bracketed(host: String) = if (host.contains(':') && !host.startsWith("[")) "[$host]" else host
    }
}

/** A request's caller approved [authority] for the reader's network, for as long as the standing approval of [via] lasts (null: this request only). */
class PrivateApproval(val authority: String, val via: String?)

/**
 * Judges every request again on the connection OkHttp is about to send it over -- a fresh one, a pooled one, or an HTTP/2 connection coalesced from
 * another name with the same address and a certificate that covers both -- so a connection made under one authority's approval never carries a
 * request for another authority that may not reach that address. Through a proxy, a public-looking origin is the proxy's to resolve
 * ([SystemProxies]), while one plainly on the reader's network needs its approval on every request and is closed with it; a direct
 * connection to the proxy's own address gets no exemption here. A network interceptor, so it sees every hop of a redirect.
 */
class ExchangeGuard : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val route = chain.connection()?.route() ?: return chain.proceed(request)
        val guard = (route.address.socketFactory as? GuardedSocketFactory)?.guard ?: return chain.proceed(request)
        val approval = request.tag(PrivateApproval::class.java)
        val authority = DestinationPolicy.address(request.url)
        if (route.proxy.type() == java.net.Proxy.Type.DIRECT) {
            val address = route.socketAddress.address ?: throw PrivateAddressRefusedException()
            if (!guard.allows(authority, address, approval?.authority, approval?.via)) throw PrivateAddressRefusedException()
        } else if (!DestinationPolicy.isPublic(request.url.host)) {
            // Through a proxy the proxy connects, out of the socket check's sight: an origin plainly on the reader's network still needs its approval
            // now, on this connection (which may be a tunnel opened under an approval since withdrawn), and the connection is closed if it goes.
            val connection = chain.connection()?.socket() ?: throw PrivateAddressRefusedException()
            guard.admitProxied(connection, authority, approval?.authority, approval?.via)
        }
        return chain.proceed(request)
    }
}

/**
 * Makes the sockets OkHttp connects through, each checked by [guard] as it connects. [approved]: the one authority this factory's requests approve,
 * [via]: the standing approval that one comes from.
 */
class GuardedSocketFactory private constructor(internal val guard: PrivateAddressGuard, private val approved: String?, private val via: String?) : javax.net.SocketFactory() {
    override fun createSocket(): java.net.Socket = GuardedSocket(guard, approved, via)
    override fun createSocket(host: String, port: Int): java.net.Socket = createSocket().apply { connect(java.net.InetSocketAddress(host, port)) }
    override fun createSocket(host: String, port: Int, localHost: InetAddress?, localPort: Int): java.net.Socket =
        createSocket().apply { bind(java.net.InetSocketAddress(localHost, localPort)); connect(java.net.InetSocketAddress(host, port)) }
    override fun createSocket(host: InetAddress, port: Int): java.net.Socket = createSocket().apply { connect(java.net.InetSocketAddress(host, port)) }
    override fun createSocket(address: InetAddress, port: Int, localAddress: InetAddress?, localPort: Int): java.net.Socket =
        createSocket().apply { bind(java.net.InetSocketAddress(localAddress, localPort)); connect(java.net.InetSocketAddress(address, port)) }

    private val approvingFactories = java.util.concurrent.ConcurrentHashMap<String, GuardedSocketFactory>()

    /**
     * The connections made for this factory's approval. OkHttp's pool doesn't tell connections apart by socket factory, so requests with an approval
     * of their own get a pool of their own: a connection one approval allowed is never reused by a request without it.
     */
    val pool: okhttp3.ConnectionPool by lazy { okhttp3.ConnectionPool() }

    /**
     * For requests whose caller approved [authority] for the reader's network -- for as long as [via]'s standing approval lasts, or (null) for this
     * one act of the reader's: the same guard, plus that one authority. One per approval, so those requests pool connections among themselves only.
     */
    fun approving(authority: String, via: String? = null): GuardedSocketFactory {
        val key = DestinationPolicy.authority(authority)
        val standing = via?.let { DestinationPolicy.authority(it) }
        return approvingFactories.getOrPut("$key|${standing.orEmpty()}") { GuardedSocketFactory(guard, key, standing) }
    }

    companion object {
        /** For every request without an approval of its own. One instance, so OkHttp pools connections across requests. */
        val shared by lazy { GuardedSocketFactory(PrivateAddressGuard.shared, null, null) }

        /** One for its own [guard] (tests). */
        fun of(guard: PrivateAddressGuard) = GuardedSocketFactory(guard, null, null)
    }
}

/** A plain socket whose connect is judged by the guard first (OkHttp layers TLS over it afterwards). */
internal class GuardedSocket(private val guard: PrivateAddressGuard, private val approved: String?, private val via: String?) : java.net.Socket() {
    override fun connect(endpoint: java.net.SocketAddress?, timeout: Int) {
        guard.admit(this, endpoint, approved, via)
        super.connect(endpoint, timeout)
    }
}

/**
 * Resolves names for OkHttp and keeps each name on the addresses it returns, so [GuardedSocket] knows which authority an address was looked
 * up for. A name that doesn't resolve fails as [UnknownHostException] -- an outage or a typo, not a refusal.
 */
class NameKeepingDns(private val resolver: Dns = Dns.SYSTEM) : Dns {
    override fun lookup(hostname: String): List<InetAddress> = resolver.lookup(hostname).map { address ->
        when (address) {
            is Inet6Address -> Inet6Address.getByAddress(hostname, address.address, address.scopeId)
            else -> InetAddress.getByAddress(hostname, address.address)
        }
    }
}

/**
 * The device's proxy settings, passed through to OkHttp, noting which proxies they named: the one private address the guard lets any request
 * reach is the proxy the reader's own device is configured to use -- one it named within the last [PROXY_MEMORY_MS], so a proxy the device no longer
 * uses (another network, settings changed) stops being one.
 *
 * Behind a proxy it is the proxy that resolves the name and connects, out of the guard's sight (an HTTP proxy's socket is the proxy's, a SOCKS one
 * isn't made by the app's socket factory at all). So an origin that is plainly on the reader's network -- an IP literal there, or a name that isn't
 * public (`localhost`, `printer.local`, a bare machine name) -- and that the reader hasn't approved is sent direct instead, where the guard refuses it
 * (or admits it, for a caller's one-time approval). A public-looking name is judged by the proxy alone: like the iOS app behind a proxy, a public name
 * that the proxy resolves to a private address is not caught.
 */
object SystemProxies : java.net.ProxySelector() {
    private val seen = java.util.concurrent.ConcurrentHashMap<String, Long>()
    private const val PROXY_MEMORY_MS = 120_000L

    /** Whose approvals decide which origins may go through a proxy (the shared ones; tests swap theirs in). */
    @Volatile internal var trust: DestinationTrust = DestinationTrust.shared

    override fun select(uri: java.net.URI?): List<java.net.Proxy> {
        val proxies = getDefault()?.takeIf { it !== this }?.select(uri) ?: listOf(java.net.Proxy.NO_PROXY)
        if (proxies.all { it.type() == java.net.Proxy.Type.DIRECT }) return proxies
        if (uri != null && !mayProxy(uri)) return listOf(java.net.Proxy.NO_PROXY)
        val now = System.currentTimeMillis()
        for (proxy in proxies) {
            val address = proxy.address() as? java.net.InetSocketAddress ?: continue
            seen[DestinationPolicy.authority("${PrivateAddressGuard.bracketed(address.hostString)}:${address.port}")] = now
            address.address?.hostAddress?.let { seen[DestinationPolicy.authority("${PrivateAddressGuard.bracketed(it.substringBefore('%'))}:${address.port}")] = now }
        }
        return proxies
    }

    /** Whether [uri]'s origin may be left to a proxy: a public-looking name, or an approved authority. */
    internal fun mayProxy(uri: java.net.URI): Boolean {
        val host = uri.host ?: return false
        if (DestinationPolicy.isPublic(host)) return true
        val port = if (uri.port > 0) uri.port else if (uri.scheme.equals("http", true)) 80 else 443
        return trust.allowsPrivateAddresses("${PrivateAddressGuard.bracketed(host.removeSurrounding("[", "]"))}:$port")
    }

    override fun connectFailed(uri: java.net.URI?, sa: java.net.SocketAddress?, ioe: IOException?) {
        getDefault()?.takeIf { it !== this }?.connectFailed(uri, sa, ioe)
    }

    internal fun isProxy(authority: String): Boolean = seen[authority]?.let { System.currentTimeMillis() - it < PROXY_MEMORY_MS } ?: false
}

/**
 * The private servers the reader has approved (`AccountBook.approvedRellmServers`), as the network layer needs to know them: a private frontend
 * may name a sibling backend, and the usual gRPC ports are probed on a private address, only for these. The app keeps it current as the accounts
 * change; a public server never needs it.
 */
class DestinationTrust(servers: List<String> = emptyList(), networkHosts: List<String> = emptyList(), private val standingServers: List<String>? = null) {
    private var servers: List<String> = servers
    private var networkHosts: Set<String> = networkHosts.map { DestinationPolicy.authority(it) }.toSet()
    private var changes = 0
    private var approvalChanges = 0
    private val listeners = java.util.concurrent.CopyOnWriteArrayList<() -> Unit>()

    /**
     * Other hosts the reader configured themselves -- the instances of their Mastodon accounts and the ones they added to read, their Bluesky
     * accounts' PDS -- which may resolve to private addresses (a self-hosted instance on the reader's network) like the approved servers. By
     * authority (443 when none is named).
     */
    fun setNetworkHosts(hosts: List<String>) {
        val changed = synchronized(this) {
            val new = hosts.map { DestinationPolicy.authority(it) }.toSet()
            (new != networkHosts).also { if (it) approvalChanges++; networkHosts = new }
        }
        if (changed) listeners.forEach { it() }
    }

    /** Whether [authority] (`host:port`, 443 when no port) is one the reader approved, so its private addresses may be used: by the exact authority. */
    @Synchronized
    fun allowsPrivateAddresses(authority: String): Boolean {
        val wanted = DestinationPolicy.authority(authority)
        return wanted in networkHosts || servers.any { DestinationPolicy.authority(it) == wanted }
    }

    /** Replaces the approved servers. [generation] goes up only when the set really changed, so what was learned under the old approval can be dropped. */
    fun set(servers: List<String>) {
        val changed = synchronized(this) {
            val old = this.servers.map { DestinationPolicy.authority(it) }.toSet()
            this.servers = servers
            (servers.map { DestinationPolicy.authority(it) }.toSet() != old).also { if (it) { changes++; approvalChanges++ } }
        }
        if (changed) listeners.forEach { it() }
    }

    /** How many times the approved set has changed. */
    val generation: Int @Synchronized get() = changes

    /** How many times anything that lets a private address be used -- the servers or the network hosts -- has changed. */
    val approvalGeneration: Int @Synchronized get() = approvalChanges

    /** Runs [listener] (on the thread that made the change) whenever the servers or network hosts change: connections they allowed are re-judged. */
    fun onApprovalChange(listener: () -> Unit) { listeners += listener }

    /** The same approvals plus [host]: what one explicit action by the reader (signing in to a server) is allowed to reach. */
    @Synchronized
    fun including(host: String): DestinationTrust = DestinationTrust(servers + host, networkHosts.toList(), standingServers = servers)

    /** Whether [host] is approved for good -- not only by the one act [including] added it for. */
    @Synchronized
    fun standing(host: String): Boolean {
        val wanted = DestinationPolicy.authority(host)
        return (standingServers ?: servers).any { DestinationPolicy.authority(it) == wanted }
    }

    /**
     * Whether [host] is approved only by the one act [including] added it for. Never true of the shared trust, so a withdrawal racing a request
     * can't turn a standing approval into this unwatched kind: it is either still standing (and watched) or gone.
     */
    @Synchronized
    fun oneTime(host: String): Boolean = standingServers != null && contains(host) && !standing(host)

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
