package org.rellm.core

import com.google.protobuf.Empty
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import org.rellm.core.accounts.AccountBook
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.feed.FeedAuthorFilter
import org.rellm.core.feed.FeedLoader
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.FederatedRellmAuthor
import org.rellm.core.feed.SourceKind
import java.net.URI
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.test.fail

/** The iOS app's `DestinationPolicyTests`, for the Android port. */
class DestinationPolicyTests {
    /** Answers every request with [answer] and records the URLs asked; [from] is where the answer claims to come from (as after a redirect). */
    private class Answer(val status: Int, val body: String = "", val headers: Map<String, String> = emptyMap())

    private class Fake(private val from: String? = null, private val answer: (HttpRequest) -> Answer) : HttpTransport {
        val urls = mutableListOf<String>()
        override suspend fun send(request: HttpRequest): HttpResponse {
            urls += request.url
            val a = answer(request)
            return HttpResponse(a.status, a.headers, a.body.toByteArray(), from?.let { "https://$it/backend_host" } ?: request.url)
        }
        val ports: List<Int> get() = urls.map { URI(it).port.let { p -> if (p == -1) 443 else p } }
    }

    private fun text(body: String) = Answer(200, body)
    private val notFound = Answer(404)

    @Test fun publicNamesArePublic() {
        for (host in listOf("rellm.org", "Backend.Rellm.org:27707", "a.example", "social.example.co.uk", "xn--bcher-kva.example", "rellm.org.")) {
            assertTrue(DestinationPolicy.isPublic(host), host)
        }
    }

    @Test fun localPrivateAndNonNamesAreNot() {
        val refused = listOf(
            "localhost", "localhost:8000", "api.localhost", "printer.local", "nas.lan", "router.home", "x.internal", "wiki.corp",
            "host.home.arpa", "intranet", "myserver",
            "127.0.0.1", "10.0.0.5", "192.168.1.1", "172.16.0.9", "169.254.169.254", "100.64.0.1", "0.0.0.0", "8.8.8.8:443",
            "2130706433", "0x7f.0x0.0x0.0x1", "0x7f000001.1", "017700000001.0",
            "[::1]", "::1", "[fd00::1]:443", "", " ", "a..b", ".rellm.org",
        )
        for (host in refused) assertFalse(DestinationPolicy.isPublic(host), host)
    }

    @Test fun aServerTheReaderTrustsIsAllowedAtThatPortOnly() {
        assertFalse(DestinationPolicy.allows("192.168.1.5:8000", listOf("rellm.org")))
        assertTrue(DestinationPolicy.allows("192.168.1.5:8000", listOf("rellm.org", "192.168.1.5:8000")))
        assertFalse(DestinationPolicy.allows("192.168.1.5:9000", listOf("192.168.1.5:8000")), "another port of the same machine is another service")
        assertFalse(DestinationPolicy.allows("192.168.1.5", listOf("192.168.1.5:8000")))
        assertTrue(DestinationPolicy.allows("192.168.1.5:443", listOf("192.168.1.5")), "no port means 443")
        assertTrue(DestinationPolicy.allows("LOCALHOST", listOf("localhost")), "names compare case-insensitively")
        assertTrue(DestinationPolicy.allows("rellm.org", emptyList()))
    }

    @Test fun anAddressIsJudgedAsTheEndpointItBecomes() {
        for (sneaky in listOf("192.168.1.5#.example.com", "192.168.1.5/.example.com", "192.168.1.5?x=.example.com", "https://192.168.1.5#.example.com")) {
            assertFalse(DestinationPolicy.allows(sneaky, emptyList()), sneaky)
        }
        assertFalse(DestinationPolicy.allows("user@rellm.org", emptyList()), "an address ServerEndpoint refuses is refused")
        assertTrue(DestinationPolicy.allows("https://rellm.org/about", emptyList()))
    }

    @Test fun aRedirectMayNotLeadToAPrivateAddressUnlessItStaysOnTheSameHostAndPort() {
        assertTrue(DestinationPolicy.allowsRedirect("rellm.org:443", "www.rellm.org:443"))
        assertFalse(DestinationPolicy.allowsRedirect("rellm.org:443", "169.254.169.254:443"))
        assertFalse(DestinationPolicy.allowsRedirect("rellm.org:443", "localhost:443"))
        assertTrue(DestinationPolicy.allowsRedirect("localhost:8000", "LOCALHOST:8000"), "a development server stays where it is")
        assertFalse(DestinationPolicy.allowsRedirect("localhost:8000", "localhost:22"), "not another port")
        assertFalse(DestinationPolicy.allowsRedirect("", "localhost:8000"), "an unknown origin fails closed")
        assertFalse(DestinationPolicy.allowsRedirect("public.example:443", "localhost:8000"))
    }

    @Test fun aPublicServerCannotPointTheAppAtAPrivateBackend() = runBlocking {
        for (named in listOf("169.254.169.254", "localhost:27707", "router.local", "10.0.0.2:443")) {
            val host = RellmServerClient(Fake { text(named) }, trust = DestinationTrust()).backendHost(ServerEndpoint("rellm.org")!!)
            assertEquals("rellm.org", host, "$named is not taken as the backend")
        }
        assertEquals("backend.rellm.org", RellmServerClient(Fake { text("backend.rellm.org") }, trust = DestinationTrust()).backendHost(ServerEndpoint("rellm.org")!!))
        // trusting the app's own (public) server is no licence to delegate inside the reader's network
        assertEquals("rellm.org", RellmServerClient(Fake { text("192.168.1.9:27707") }, trust = DestinationTrust(listOf("rellm.org"))).backendHost(ServerEndpoint("rellm.org")!!))
    }

    @Test fun aPrivateServerTheReaderApprovedMayNameASiblingBackendButAnUnapprovedOneMayNot() = runBlocking {
        val trust = DestinationTrust(listOf("192.168.1.5:8000", "localhost:8000"))
        val split = Fake { text("192.168.1.9:27707") }
        assertEquals("192.168.1.9:27707", RellmServerClient(split, trust = trust).backendHost(ServerEndpoint("192.168.1.5:8000")!!))
        assertEquals("localhost:27707", RellmServerClient(Fake { text("localhost:27707") }, trust = trust).backendHost(ServerEndpoint("localhost:8000")!!))
        assertEquals("192.168.1.5:8000", RellmServerClient(split, trust = DestinationTrust()).backendHost(ServerEndpoint("192.168.1.5:8000")!!))
    }

    @Test fun aPublicHopCannotHandAPrivateFrontendsLookupToAnotherPrivateBackend() = runBlocking {
        val trust = DestinationTrust(listOf("192.168.1.5:8000"))
        val frontend = ServerEndpoint("192.168.1.5:8000")!!
        assertEquals("192.168.1.5:8000", RellmServerClient(Fake("public.example") { text("192.168.1.99:27707") }, trust = trust).backendHost(frontend))
        assertEquals("192.168.1.9:27707", RellmServerClient(Fake("192.168.1.5:8000") { text("192.168.1.9:27707") }, trust = trust).backendHost(frontend))
        assertEquals("backend.public.example", RellmServerClient(Fake("public.example") { text("backend.public.example") }, trust = trust).backendHost(frontend))
    }

    private suspend fun login(rpc: RellmRpc, on: String, approving: Boolean = false) {
        try {
            rpc.call("Login", Empty.getDefaultInstance(), ServerEndpoint(on)!!, approving = approving) { it }
        } catch (e: Exception) {
            // every fake answer is a refusal of some kind
        }
    }

    @Test fun anUnapprovedPrivateAddressIsNeverSentAnything() = runBlocking {
        val none = Fake { notFound }
        login(RellmRpc(none, trust = DestinationTrust()), "192.168.1.5")
        assertTrue(none.urls.isEmpty(), "not even at 443 (a pinned private recommendation reads nothing until the reader adds it or signs in)")
        val approved = Fake { notFound }
        login(RellmRpc(approved, trust = DestinationTrust(listOf("192.168.1.5"))), "192.168.1.5")
        assertTrue(27707 in approved.ports, "a private deployment the reader approved is probed at every port")
        val open = Fake { notFound }
        login(RellmRpc(open, trust = DestinationTrust()), "public.example")
        assertTrue(27707 in open.ports, "a public server is probed as always")

        val explicit = Fake { notFound }
        try {
            RellmRpc(explicit, trust = DestinationTrust()).call("Login", Empty.getDefaultInstance(), ServerEndpoint("192.168.1.5:8000")!!) { it }
            fail("expected a refusal")
        } catch (e: ClientException) {
        }
        assertTrue(explicit.urls.isEmpty(), "no discovery and no call at an unapproved port")
        // ... unless the reader is signing in there themself, for that one call
        val signIn = Fake { notFound }
        login(RellmRpc(signIn, trust = DestinationTrust()), "192.168.1.5:8000", approving = true)
        assertTrue(signIn.urls.isNotEmpty())
        assertFalse(RellmServerClient.permits("192.168.1.5:443", "192.168.1.5", DestinationTrust()))
        assertTrue(RellmServerClient.permits("192.168.1.5:8000", "192.168.1.5:8000", DestinationTrust(listOf("192.168.1.5:8000"))))
    }

    @Test fun whatWasLearnedIsDroppedWhenTheApprovalChanges() = runBlocking {
        val trust = DestinationTrust()
        val said = Fake { request ->
            if (request.url.endsWith("/backend_host")) notFound
            else Answer(200, headers = mapOf("grpc-status" to "16", "grpc-message" to "invalid_auth_token")) // the server said no: trailers-only
        }
        val rpc = RellmRpc(said, trust = trust)
        login(rpc, "192.168.1.5")
        assertTrue(said.urls.isEmpty(), "unapproved: nothing at all")
        trust.set(listOf("192.168.1.5"))
        login(rpc, "192.168.1.5")
        assertTrue(said.urls.any { it.startsWith("https://192.168.1.5:443/rellm.Rellm/") }, "approval gained: it is asked")
        val before = said.urls.size
        login(rpc, "192.168.1.5")
        assertEquals(before + 1, said.urls.size, "remembered under this approval: one request")
        trust.set(emptyList())
        val revoked = said.urls.size
        login(rpc, "192.168.1.5")
        assertEquals(revoked, said.urls.size, "approval revoked: nothing is sent, the remembered port isn't used")
    }

    /** The port that answered is remembered, but not past the server moving: an upgrade while the app runs takes 27707 away. */
    @Test fun aRememberedPortIsForgottenWhenItStopsAnswering() = runBlocking {
        var upgraded = false
        val fake = Fake { request ->
            val on443 = ":443/" in request.url
            when {
                request.url.endsWith("/backend_host") -> notFound
                on443 == upgraded -> Answer(200, headers = mapOf("grpc-status" to "16", "grpc-message" to "not_authorized"))
                upgraded -> throw java.io.IOException("refused")
                else -> notFound
            }
        }
        val rpc = RellmRpc(fake, trust = DestinationTrust())
        suspend fun ports(): List<Int> {
            val before = fake.urls.size
            login(rpc, "public.example")
            return fake.urls.drop(before).filter { "/rellm.Rellm/" in it }.map { it.substringAfterLast(":").substringBefore("/").toInt() }
        }
        assertEquals(listOf(443, 27707), ports())
        assertEquals(listOf(27707), ports())
        upgraded = true
        assertEquals(listOf(27707), ports())
        assertEquals(listOf(443), ports())
    }

    @Test fun aProfileDoesNotMakeTheFeedsReadAPrivateServerItNames() {
        val filter = FeedAuthorFilter(
            rellmHost = "a.example", rellmUserId = "me",
            federated = listOf(
                FederatedRellmAuthor("192.168.1.5:8000", "u1", true), FederatedRellmAuthor("b.example", "u2", true), FederatedRellmAuthor("dev.local", "u3", true),
            ),
        )
        val book = AccountBook(extraServers = listOf("a.example", "dev.local"))
        assertEquals(listOf("rellm:a.example", "rellm:b.example", "rellm:dev.local"), FeedLoader.sources(book, "a.example", FeedMode.RECENT, filter).map { it.id })
        // the profile the reader opened is read wherever it is
        assertEquals(listOf("rellm:192.168.1.5:8000"), FeedLoader.sources(AccountBook(), "a.example", FeedMode.RECENT, FeedAuthorFilter("192.168.1.5:8000", "me")).map { it.id })
        // a server the reader switched off is no approval
        val paused = book.withPaused(true, FeedSource(SourceKind.RELLM, "dev.local"))
        assertEquals(listOf("rellm:a.example", "rellm:b.example"), FeedLoader.sources(paused, "a.example", FeedMode.RECENT, filter).map { it.id })
    }

    @Test fun aServerOnlyTheRecommendationsAddedIsNoApprovalToContactAPrivateAddress() {
        val defaults = FederationDefaults(servers = listOf(FederationDefaults.Entry("dev.local", configured = true, pinned = true), FederationDefaults.Entry("b.example", configured = true, pinned = true)))
        var book = AccountBook().applying(defaults, "a.example")
        assertEquals(listOf("a.example", "dev.local", "b.example"), book.rellmServers("a.example"))
        assertEquals(listOf("a.example"), book.approvedRellmServers("a.example"), "pinned or not, recommendations don't count")
        book = book.withServerAdded("nas.local")
        assertEquals(listOf("a.example", "nas.local"), book.approvedRellmServers("a.example"))
        // a sign-in only remembers the server; the account is what approves it
        book = book.withServerRemembered("dev.local").copy(rellm = listOf(RellmAccount(host = "dev.local", userId = "u", username = "me", refreshToken = "r")))
        assertEquals(listOf("a.example", "dev.local", "nas.local"), book.approvedRellmServers("a.example"))
        book = book.withPaused(true, FeedSource(SourceKind.RELLM, "nas.local"))
        assertEquals(listOf("a.example", "dev.local"), book.approvedRellmServers("a.example"), "a switched-off server is never approval")
        // the reader adding a recommended server themself approves it
        assertTrue("b.example" in book.withServerAdded("b.example").approvedRellmServers("a.example"))
        assertFalse("b.example" in book.withServerAdded("b.example").autoAdded)
    }

    @Test fun aBookSavedBeforeProvenanceWasRecordedTreatsRecommendedServersAsUnapproved() {
        val old = """{"version":1,"extraServers":["dev.local","mine.example"],"importedDefaults":["server:dev.local"],"rellm":[],"mastodon":[],"bluesky":[]}"""
        val book = Json { ignoreUnknownKeys = true }.decodeFromString(AccountBook.serializer(), old)
        assertEquals(listOf("dev.local"), book.autoAdded)
        assertEquals(listOf("a.example", "mine.example"), book.approvedRellmServers("a.example"))
    }

    @Test fun anAddressIsPublicOnlyOutsidePrivateLoopbackAndReservedRanges() {
        fun ip(text: String) = java.net.InetAddress.getByName(text)
        for (private in listOf(
            "127.0.0.1", "10.1.2.3", "172.16.0.1", "172.31.255.255", "192.168.0.10", "169.254.169.254", "100.64.0.1", "0.0.0.0", "224.0.0.1", "255.255.255.255",
            "198.18.0.1", "::1", "::", "fe80::1", "fd00::1", "fc00::1", "::ffff:10.0.0.1", "::10.0.0.1", "2002:0a00:0001::", "64:ff9b::a00:1", "2001:db8::1",
        )) assertFalse(DestinationPolicy.isPublicAddress(ip(private)), private)
        for (public in listOf("8.8.8.8", "1.1.1.1", "172.32.0.1", "100.128.0.1", "2606:4700::1111", "2002:0808:0808::", "64:ff9b::808:808")) {
            assertTrue(DestinationPolicy.isPublicAddress(ip(public)), public)
        }
    }

    @Test fun aPrivateAddressIsAllowedOnlyAtAnApprovedAuthority() {
        fun ip(text: String) = java.net.InetAddress.getByName(text)
        val trust = DestinationTrust(listOf("approved.example:8443"), networkHosts = listOf("mastodon.home.example"))
        val guard = PrivateAddressGuard(trust)
        assertFalse(guard.allows("rebind.example:443", ip("192.168.1.1")), "a public-looking name that resolves privately")
        assertTrue(guard.allows("public.example:443", ip("93.184.216.34")))
        assertTrue(guard.allows("approved.example:8443", ip("192.168.1.9")), "an approved server may be on the reader's network")
        assertFalse(guard.allows("approved.example:22", ip("192.168.1.9")), "... at the port that was approved, not its others")
        assertFalse(guard.allows("approved.example:443", ip("192.168.1.9")))
        assertTrue(guard.allows("mastodon.home.example:443", ip("192.168.1.9")), "so may the reader's own Mastodon instance")
        assertFalse(guard.allows("192.168.1.9:443", ip("192.168.1.9")), "an IP literal is judged like any name")
        assertTrue(guard.allows("signin.example:8000", ip("10.0.0.2"), approved = "signin.example:8000"), "the request's own approval")
        assertFalse(guard.allows("signin.example:8001", ip("10.0.0.2"), approved = "signin.example:8000"), "... for that authority only")
        assertTrue(trust.including("signin.example").allowsPrivateAddresses("signin.example"))
        assertTrue(trust.allowsPrivateAddresses("APPROVED.example.:8443"))
        assertFalse(trust.allowsPrivateAddresses("approved.example"))
    }

    @Test fun ipLiteralsCompareInOneSpelling() {
        assertEquals("[fe80::1]:8000", DestinationPolicy.authority("[FE80:0:0::1]:8000"))
        assertEquals("[fe80::1]:443", DestinationPolicy.authority("fe80::1"))
        assertEquals("192.168.1.5:443", DestinationPolicy.authority("192.168.001.005"))
        assertEquals("example.com:8443", DestinationPolicy.authority("Example.COM.:8443"))
        assertFalse(DestinationPolicy.isPublic("[2606:4700::1111]"))
        assertTrue(DestinationTrust(listOf("[fe80::1]:8000")).allowsPrivateAddresses("[fe80:0::1]:8000"))
    }

    @Test fun ipv6IsPublicOnlyInGlobalUnicast() {
        fun ip(text: String) = java.net.InetAddress.getByName(text)
        for (private in listOf("64:ff9b:1::1", "100::1", "fec0::1", "2001::1", "2001:1::1", "4000::1", "::ffff:192.168.1.1")) {
            assertFalse(DestinationPolicy.isPublicAddress(ip(private)), private)
        }
        assertTrue(DestinationPolicy.isPublicAddress(ip("2001:4860:4860::8888")))
    }

    /** A tiny HTTP/1.1 server on the loopback address: answers every request `200 ok` and counts them. */
    private class LoopbackServer : java.io.Closeable {
        val socket = java.net.ServerSocket(0, 50, java.net.InetAddress.getByName("127.0.0.1"))
        val port get() = socket.localPort
        val requests = java.util.concurrent.atomic.AtomicInteger()
        private val thread = Thread {
            while (!socket.isClosed) {
                val client = try { socket.accept() } catch (e: java.io.IOException) { break }
                Thread {
                    client.use { c ->
                        val reader = c.getInputStream().bufferedReader()
                        while (true) {
                            val line = reader.readLine() ?: break
                            if (line.isNotEmpty()) continue
                            requests.incrementAndGet()
                            c.getOutputStream().write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok".toByteArray()); c.getOutputStream().flush()
                        }
                    }
                }.apply { isDaemon = true }.start()
            }
        }.apply { isDaemon = true; start() }
        override fun close() = socket.close()
    }

    /** The production transport, with its guard on [trust] and names resolved by [names] (everything else: loopback). */
    private fun transport(trust: DestinationTrust, names: Map<String, String> = emptyMap()) = OkHttpTransport(
        OkHttpTransport.defaultClient.newBuilder()
            .dns(NameKeepingDns { name -> listOf(java.net.InetAddress.getByName(names[name] ?: "127.0.0.1")) })
            .socketFactory(GuardedSocketFactory.of(PrivateAddressGuard(trust)))
            .proxySelector(java.net.ProxySelector.of(null))
            .build(),
    )

    private fun refused(block: suspend () -> Unit) = runBlocking {
        try { block(); fail("expected a refusal") } catch (e: java.io.IOException) { assertTrue(e.isPrivateAddressRefusal(), "refused, not failed: $e") }
    }

    @Test fun theTransportRefusesAPrivateAddressBeforeSendingAnything() = LoopbackServer().use { server ->
        val p = server.port
        // A public-looking name that resolves to the reader's own machine (DNS rebinding): nothing reaches it.
        refused { transport(DestinationTrust()).send(HttpRequest("http://rebind.example:$p/")) }
        // Nor does an IP literal, which OkHttp never resolves.
        refused { transport(DestinationTrust()).send(HttpRequest("http://127.0.0.1:$p/")) }
        // Approving another port of that name doesn't open this one.
        refused { transport(DestinationTrust(listOf("rebind.example:${p + 1}"))).send(HttpRequest("http://rebind.example:$p/")) }
        assertEquals(0, server.requests.get(), "no request was sent")
        runBlocking {
            assertEquals(200, transport(DestinationTrust(listOf("rebind.example:$p"))).send(HttpRequest("http://rebind.example:$p/")).status, "approved at this port")
            assertEquals(200, transport(DestinationTrust(networkHosts = listOf("127.0.0.1:$p"))).send(HttpRequest("http://127.0.0.1:$p/")).status)
            // The request's own caller approved it (a sign-in, an approved server's gRPC port).
            assertEquals(200, transport(DestinationTrust()).send(HttpRequest("http://signin.example:$p/", privateApproved = true)).status)
        }
        assertEquals(3, server.requests.get())
    }

    @Test fun aNameThatDoesNotResolveIsNotARefusal() = runBlocking {
        val t = OkHttpTransport(OkHttpTransport.defaultClient.newBuilder().dns(NameKeepingDns { throw java.net.UnknownHostException("nope") }).build())
        try { t.send(HttpRequest("https://nowhere.example/")); fail("expected a failure") } catch (e: java.io.IOException) {
            assertFalse(e.isPrivateAddressRefusal())
        }
    }

    @Test fun aRefusalAtALaterAddressDoesNotHideAnEarlierAttemptThatMayHaveBeenSent() = runBlocking {
        // The first gRPC port is tried and its answer is lost; the next is refused by the address rule. The call must not read as "nothing was
        // sent" -- a caller that repeats a refused call (a sign-out, with the one-call approval) would repeat what may have worked.
        var rpcCalls = 0
        val transport = object : HttpTransport {
            override suspend fun send(request: HttpRequest): HttpResponse {
                if (request.url.endsWith("/backend_host")) return HttpResponse(404, emptyMap(), ByteArray(0), request.url)
                rpcCalls++
                throw if (rpcCalls == 1) java.io.IOException("connection reset") else PrivateAddressRefusedException()
            }
        }
        val rpc = RellmRpc(transport, trust = DestinationTrust(listOf("192.168.1.5")))
        try {
            rpc.call("DeleteRefreshTokens", Empty.getDefaultInstance(), ServerEndpoint("192.168.1.5")!!) { it }
            fail("expected a failure")
        } catch (e: DestinationRefusedException) {
            fail("a request may have been sent")
        } catch (e: java.io.IOException) {
        }
        assertTrue(rpcCalls >= 2, "the second address was tried")
    }

    @Test fun anRpcRefusedByTheAddressRuleSaysSo() = LoopbackServer().use { server ->
        runBlocking {
            // A public name the policy lets through by name, whose address turns out to be private: the call fails as a refusal the reader can act on.
            val rpc = RellmRpc(transport(DestinationTrust()), trust = DestinationTrust())
            try {
                rpc.call("Login", Empty.getDefaultInstance(), ServerEndpoint("rebind.example:${server.port}")!!) { it }
                fail("expected a refusal")
            } catch (e: DestinationRefusedException) {}
            assertEquals(0, server.requests.get())
        }
    }

    @Test fun aConnectionAllowedByAnApprovalClosesWhenItIsWithdrawn() = LoopbackServer().use { server ->
        val trust = DestinationTrust(listOf("127.0.0.1:${server.port}"))
        val socket = GuardedSocketFactory.of(PrivateAddressGuard(trust)).createSocket("127.0.0.1", server.port)
        assertTrue(socket.isConnected)
        trust.set(listOf("other.example"))
        val deadline = System.currentTimeMillis() + 5_000
        while (!socket.isClosed && System.currentTimeMillis() < deadline) Thread.sleep(20)
        assertTrue(socket.isClosed, "the approval that allowed it is gone")
    }

    @Test fun approvalReachesTheSocketOnlyForApprovedRellmRoutes() {
        val trust = DestinationTrust(listOf("dev.local:8000", "rellm.org"))
        assertTrue(RellmServerClient.mayUsePrivateAddresses("dev.local", "dev.local:8000", trust, delegated = false), "an approved frontend's own host, at its gRPC ports")
        assertTrue(RellmServerClient.mayUsePrivateAddresses("nas.local", "dev.local:8000", trust, delegated = true), "a sibling an approved private frontend names")
        assertFalse(RellmServerClient.mayUsePrivateAddresses("nas.local", "rellm.org", trust, delegated = true), "a public server never names a private one")
        assertFalse(RellmServerClient.mayUsePrivateAddresses("dev.local", "unapproved.example", trust, delegated = true))
        assertTrue(RellmServerClient.mayUsePrivateAddresses("rellm.org", "rellm.org", trust, delegated = false))
        assertEquals("dev.local:8000", RellmServerClient.privateApprovalVia("nas.local", "dev.local:8000", trust, delegated = true), "the frontend's approval is what it rests on")
    }

    @Test fun onlyTheFrontendItselfDelegatesItsNetworkToABackend() = runBlocking {
        val trust = DestinationTrust(listOf("192.168.1.5:8000"))
        val frontend = ServerEndpoint("192.168.1.5:8000")!!
        // The frontend answered: its sibling inherits its approval.
        val own = RellmServerClient(Fake("192.168.1.5:8000") { text("backend.example") }, trust = trust).discover(frontend)
        assertEquals(RellmServerClient.Discovery("backend.example", delegated = true), own)
        assertTrue(RellmServerClient.mayUsePrivateAddresses(own.backend, frontend.host, trust, own.delegated))
        // A public server the lookup was redirected to may name a public backend, but that backend gets none of the frontend's approval (a
        // public-looking name of its choosing that resolves inside the reader's network stays subject to the socket check).
        val redirected = RellmServerClient(Fake("public.example") { text("backend.example") }, trust = trust).discover(frontend)
        assertEquals(RellmServerClient.Discovery("backend.example", delegated = false), redirected)
        assertFalse(RellmServerClient.mayUsePrivateAddresses(redirected.backend, frontend.host, trust, redirected.delegated))
    }

    @Test fun aConnectionAnApprovalMadeIsNotReusedWithoutIt() = LoopbackServer().use { server ->
        val p = server.port
        val t = transport(DestinationTrust())
        runBlocking {
            assertEquals(200, t.send(HttpRequest("http://127.0.0.1:$p/", privateApproved = true)).status, "approved for this call")
        }
        // The approved call's connection is still pooled; a request without the approval must neither reuse it nor open its own.
        refused { t.send(HttpRequest("http://127.0.0.1:$p/")) }
        assertEquals(1, server.requests.get())
    }

    @Test fun aConnectionAllowedThroughAFrontendsApprovalClosesWhenThatApprovalGoes() = LoopbackServer().use { server ->
        val trust = DestinationTrust(listOf("dev.example:8000"))
        val guard = PrivateAddressGuard(trust)
        val socket = GuardedSocketFactory.of(guard).approving("127.0.0.1:${server.port}", via = "dev.example:8000").createSocket("127.0.0.1", server.port)
        assertTrue(socket.isConnected)
        trust.set(emptyList())
        val deadline = System.currentTimeMillis() + 5_000
        while (!socket.isClosed && System.currentTimeMillis() < deadline) Thread.sleep(20)
        assertTrue(socket.isClosed, "the frontend's approval, which this backend's rested on, is gone")
        // And a new one isn't made under it.
        try {
            GuardedSocketFactory.of(guard).approving("127.0.0.1:${server.port}", via = "dev.example:8000").createSocket("127.0.0.1", server.port)
            fail("expected a refusal")
        } catch (e: PrivateAddressRefusedException) {}
    }

    /** A chain whose connection is to [socket] through [proxy], made by [factory]: what [ExchangeGuard] sees for [request]. */
    private fun exchange(
        request: okhttp3.Request, socket: java.net.InetSocketAddress, factory: GuardedSocketFactory, proxy: java.net.Proxy = java.net.Proxy.NO_PROXY,
        connectionSocket: java.net.Socket = java.net.Socket(),
    ): Boolean {
        val address = okhttp3.Address(
            request.url.host, request.url.port, okhttp3.Dns.SYSTEM, factory, null, null, null, okhttp3.Authenticator.NONE, proxy,
            listOf(okhttp3.Protocol.HTTP_1_1), listOf(okhttp3.ConnectionSpec.CLEARTEXT), java.net.ProxySelector.of(null),
        )
        val route = okhttp3.Route(address, proxy, socket)
        val connection = object : okhttp3.Connection {
            override fun route() = route
            override fun socket(): java.net.Socket = connectionSocket
            override fun handshake(): okhttp3.Handshake? = null
            override fun protocol() = okhttp3.Protocol.HTTP_1_1
        }
        var proceeded = false
        val chain = object : okhttp3.Interceptor.Chain {
            override fun request() = request
            override fun proceed(request: okhttp3.Request): okhttp3.Response {
                proceeded = true
                return okhttp3.Response.Builder().request(request).protocol(okhttp3.Protocol.HTTP_1_1).code(200).message("OK").build()
            }
            override fun connection() = connection
            override fun call(): okhttp3.Call = throw UnsupportedOperationException()
            override fun connectTimeoutMillis() = 0
            override fun withConnectTimeout(timeout: Int, unit: java.util.concurrent.TimeUnit) = this
            override fun readTimeoutMillis() = 0
            override fun withReadTimeout(timeout: Int, unit: java.util.concurrent.TimeUnit) = this
            override fun writeTimeoutMillis() = 0
            override fun withWriteTimeout(timeout: Int, unit: java.util.concurrent.TimeUnit) = this
        }
        return try { ExchangeGuard().intercept(chain); proceeded } catch (e: PrivateAddressRefusedException) { false }
    }

    @Test fun aRequestIsJudgedAgainOnTheConnectionItIsGiven() {
        val trust = DestinationTrust(listOf("approved.example"))
        val factory = GuardedSocketFactory.of(PrivateAddressGuard(trust))
        val lan = java.net.InetSocketAddress(java.net.InetAddress.getByAddress("approved.example", byteArrayOf(192.toByte(), 168.toByte(), 1, 5)), 443)
        fun request(host: String) = okhttp3.Request.Builder().url("https://$host/").build()
        assertTrue(exchange(request("approved.example"), lan, factory), "the approved name, on its own connection")
        // An HTTP/2 connection coalesced from the approved name (same address, a certificate covering both) never carries another name's request.
        assertFalse(exchange(request("other.example"), lan, factory))
        val tagged = request("other.example").newBuilder().tag(PrivateApproval::class.java, PrivateApproval("other.example:443", null)).build()
        assertTrue(exchange(tagged, lan, factory), "unless its caller approved that name")
        val public = java.net.InetSocketAddress(java.net.InetAddress.getByAddress("other.example", byteArrayOf(93, 184.toByte(), 216.toByte(), 34)), 443)
        assertTrue(exchange(request("other.example"), public, factory), "a public address needs nothing")
        val proxy = java.net.Proxy(java.net.Proxy.Type.HTTP, java.net.InetSocketAddress.createUnresolved("10.0.0.1", 3128))
        assertTrue(exchange(request("other.example"), java.net.InetSocketAddress(java.net.InetAddress.getByAddress(byteArrayOf(10, 0, 0, 1)), 3128), factory, proxy), "a public-looking name is the proxy's to resolve")
    }

    @Test fun aProxiedConnectionToThePrivateNetworkNeedsItsApprovalOnEveryRequestAndClosesWithIt() {
        val trust = DestinationTrust(listOf("dev.local:8000"))
        val factory = GuardedSocketFactory.of(PrivateAddressGuard(trust))
        val proxyAddress = java.net.InetSocketAddress(java.net.InetAddress.getByAddress(byteArrayOf(10, 0, 0, 1)), 3128)
        val proxy = java.net.Proxy(java.net.Proxy.Type.HTTP, java.net.InetSocketAddress.createUnresolved("10.0.0.1", 3128))
        val tunnel = java.net.Socket()
        assertTrue(exchange(okhttp3.Request.Builder().url("https://dev.local:8000/").build(), proxyAddress, factory, proxy, tunnel), "approved")
        assertFalse(exchange(okhttp3.Request.Builder().url("https://printer.local/").build(), proxyAddress, factory, proxy), "not approved")
        assertFalse(exchange(okhttp3.Request.Builder().url("http://192.168.1.9/").build(), proxyAddress, factory, proxy), "a private literal")
        // The tunnel the approval allowed is closed when it is withdrawn, and a pooled one opened under it is refused from then on.
        trust.set(emptyList())
        val deadline = System.currentTimeMillis() + 5_000
        while (!tunnel.isClosed && System.currentTimeMillis() < deadline) Thread.sleep(20)
        assertTrue(tunnel.isClosed)
        assertFalse(exchange(okhttp3.Request.Builder().url("https://dev.local:8000/").build(), proxyAddress, factory, proxy))
    }

    @Test fun onlyASignInsOwnTrustHasOneTimeApprovals() {
        val shared = DestinationTrust(listOf("dev.local:8000"))
        assertFalse(shared.oneTime("dev.local:8000"), "standing")
        assertFalse(shared.oneTime("nas.local"), "not approved at all: never one-time on the shared trust, whatever a race reads")
        val signingIn = shared.including("nas.local")
        assertTrue(signingIn.oneTime("nas.local"))
        assertFalse(signingIn.oneTime("dev.local:8000"))
    }

    @Test fun onlyAPublicLookingOrApprovedOriginIsLeftToAProxy() {
        val previous = SystemProxies.trust
        try {
            SystemProxies.trust = DestinationTrust(listOf("dev.local:8000"))
            assertTrue(SystemProxies.mayProxy(URI("https://rellm.org/")))
            assertTrue(SystemProxies.mayProxy(URI("https://dev.local:8000/")), "approved")
            assertFalse(SystemProxies.mayProxy(URI("https://dev.local:8001/")), "another port of it")
            assertFalse(SystemProxies.mayProxy(URI("http://192.168.1.1/")))
            assertFalse(SystemProxies.mayProxy(URI("https://[fd00::1]/")))
            assertFalse(SystemProxies.mayProxy(URI("https://printer.local/")))
        } finally {
            SystemProxies.trust = previous
        }
    }

    @Test fun recommendedInstancesAreNoApprovalUntilTheReaderAddsThem() {
        val defaults = FederationDefaults(mastodon = listOf(FederationDefaults.Entry("masto.home.example", configured = true, pinned = true)))
        var book = AccountBook().applying(defaults, "a.example")
        assertEquals(listOf("masto.home.example"), book.browsedMastodon)
        assertTrue(book.approvedNetworkHosts.isEmpty(), "a recommendation is no approval")
        assertTrue("recommended:mastodon:masto.home.example" in book.feedContext)
        book = book.withMastodonBrowsed("masto.home.example")
        assertEquals(listOf("masto.home.example"), book.approvedNetworkHosts, "the reader adding it is")
        book = book.withMastodonBrowsingStopped("masto.home.example")
        assertTrue(book.approvedNetworkHosts.isEmpty())
        // A book saved before this was recorded counts every instance a recommendation ever added as recommended.
        val old = """{"version":1,"browsedMastodon":["masto.home.example","mine.example"],"importedDefaults":["mastodon:masto.home.example"]}"""
        val decoded = Json { ignoreUnknownKeys = true }.decodeFromString(AccountBook.serializer(), old)
        assertEquals(listOf("mine.example"), decoded.approvedNetworkHosts)
    }

    @Test fun trustGenerationMovesOnlyWhenTheSetChanges() {
        val trust = DestinationTrust()
        trust.set(listOf("a.example"))
        val g = trust.generation
        trust.set(listOf("A.example:443"))
        assertEquals(g, trust.generation)
        trust.set(listOf("a.example", "dev.local"))
        assertEquals(g + 1, trust.generation)
        assertTrue(trust.including("x.local:8000").contains("x.local:8000"))
        assertFalse(trust.contains("x.local:8000"))
    }
}
