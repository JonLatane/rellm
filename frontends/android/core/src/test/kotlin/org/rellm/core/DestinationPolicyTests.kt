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
        assertTrue(27707 in approved.ports, "a private deployment the reader approved still uses its gRPC port")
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
        assertTrue(27707 in said.ports, "approval gained: the gRPC port is tried, not the remembered fallback")
        val before = said.urls.size
        login(rpc, "192.168.1.5")
        assertEquals(before + 1, said.urls.size, "remembered under this approval: one request")
        trust.set(emptyList())
        val revoked = said.urls.size
        login(rpc, "192.168.1.5")
        assertEquals(revoked, said.urls.size, "approval revoked: nothing is sent, the remembered port isn't used")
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

    @Test fun aPublicLookingNameThatResolvesPrivatelyIsRefusedUnlessTheReaderApprovedIt() {
        val resolver = okhttp3.Dns { name ->
            when (name) {
                "rebind.example" -> listOf(java.net.InetAddress.getByName("192.168.1.1"))
                "mixed.example" -> listOf(java.net.InetAddress.getByName("10.0.0.1"), java.net.InetAddress.getByName("93.184.216.34"))
                else -> listOf(java.net.InetAddress.getByName("93.184.216.34"))
            }
        }
        val trust = DestinationTrust(listOf("approved.example:8443"), networkHosts = listOf("mastodon.home.example"))
        val guard = PrivateAddressGuard(trust, resolver)
        try { guard.lookup("rebind.example"); fail("expected a refusal") } catch (e: java.net.UnknownHostException) {}
        assertEquals(listOf("93.184.216.34"), guard.lookup("mixed.example").map { it.hostAddress }, "only the public address is used")
        assertEquals(listOf("93.184.216.34"), guard.lookup("public.example").map { it.hostAddress })
        val approvedResolver = okhttp3.Dns { listOf(java.net.InetAddress.getByName("192.168.1.9")) }
        assertEquals(1, PrivateAddressGuard(trust, approvedResolver).lookup("approved.example").size, "an approved server may be on the reader's network")
        assertEquals(1, PrivateAddressGuard(trust, approvedResolver).lookup("mastodon.home.example").size, "so may the reader's own Mastodon instance")
        assertTrue(trust.including("signin.example").allowsPrivateAddresses("signin.example"))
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
