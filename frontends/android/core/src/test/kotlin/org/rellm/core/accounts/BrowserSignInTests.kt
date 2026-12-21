package org.rellm.core.accounts

import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.RellmRpc
import rellm.Users
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Signing in through the server's own web page (`/auth/to`, the web app's "Sign in from <server>"): the link the app opens and the link the page returns. */
class BrowserSignInTests {
    private class MemoryStore : SecretStore {
        var text: String? = null
        override fun read() = text
        override fun write(value: String?) { text = value }
    }

    /** Answers `GetCurrentUser`, recording the token it was asked with. */
    private class Server : HttpTransport {
        val tokens = mutableListOf<String?>()
        private fun frame(flag: Int, payload: ByteArray) = byteArrayOf(flag.toByte()) + java.nio.ByteBuffer.allocate(4).putInt(payload.size).array() + payload
        override suspend fun send(request: HttpRequest): HttpResponse {
            if (!request.url.endsWith("/rellm.Rellm/GetCurrentUser")) return HttpResponse(404, emptyMap(), ByteArray(0))
            tokens += request.headers["Authorization"] ?: request.headers["authorization"]
            val user = Users.User.newBuilder().setId("u1").setUsername("jon").setRealName("Jon").build().toByteArray()
            return HttpResponse(200, mapOf("content-type" to "application/grpc-web+proto"), frame(0, user) + frame(0x80, "grpc-status: 0\r\n".toByteArray()))
        }
    }

    private fun service(pending: MemoryStore, net: Server = Server(), now: () -> Long = { 1_000L }) =
        AccountService(MemoryStore(), rpc = RellmRpc(net), now = now, browserPendingStore = pending)

    private fun publicKeyOf(url: String) = url.substringAfter("/auth/to/").substringBefore("@")

    private fun payload(url: String, server: String = "bullcity.social", refreshToken: String = "refresh-1", accessToken: String = "access-1") =
        FederatedCrypto.encrypt(
            publicKeyOf(url),
            """{"server":"$server","refreshToken":{"token":"$refreshToken","expiresAt":null},"accessToken":{"token":"$accessToken","expiresAt":1790000000000}}""",
        )

    @Test fun theLinkNamesTheServersOwnSignInPageAndThisAppsHost() {
        val request = service(MemoryStore()).beginBrowserSignIn(" https://BullCity.Social/about ", "rellm.org")
        assertEquals("bullcity.social", request.server)
        assertTrue(request.url.startsWith("https://bullcity.social/auth/to/"), request.url)
        assertTrue(request.url.endsWith("@rellm.org?app=1"), request.url)
        assertEquals(87, publicKeyOf(request.url).length, "a raw P-256 point, base64url")
    }

    @Test fun aKeyThatCannotBeSavedStopsTheSignInBeforeTheBrowserIsOpened() {
        val broken = object : SecretStore {
            override fun read(): String? = null
            override fun write(value: String?) { throw java.io.IOException("keystore unavailable") }
        }
        val s = AccountService(MemoryStore(), rpc = RellmRpc(Server()), now = { 1_000L }, browserPendingStore = broken)
        assertEquals(AccountError.STORAGE_FAILED, assertFailsWith<AccountException> { s.beginBrowserSignIn("bullcity.social", "rellm.org") }.error)
    }

    @Test fun anInvalidServerOrReturnHostIsRefused() {
        val s = service(MemoryStore())
        assertEquals(AccountError.UNKNOWN_ACCOUNT, assertFailsWith<AccountException> { s.beginBrowserSignIn("not a host", "rellm.org") }.error)
        assertEquals(AccountError.UNKNOWN_ACCOUNT, assertFailsWith<AccountException> { s.beginBrowserSignIn("bullcity.social", "") }.error)
    }

    @Test fun theReturnedLinkSignsInAsWhoeverTheServerSaysAndSurvivesTheProcessBeingEnded() = runBlocking {
        val pending = MemoryStore()
        val request = service(pending).beginBrowserSignIn("bullcity.social", "rellm.org")
        assertEquals("bullcity.social", service(pending).pendingBrowserSignInServer())
        // A new service (the app was killed while the browser was open) finishes it from what was stored.
        val net = Server()
        val reborn = service(pending, net)
        val account = reborn.finishBrowserSignIn(payload(request.url))
        assertEquals("jon", account.username)
        assertEquals("bullcity.social", account.host)
        assertEquals("refresh-1", account.refreshToken)
        assertEquals("access-1", account.accessToken)
        assertEquals(1790000000000L, account.accessTokenExpiresAt)
        assertEquals(listOf<String?>("access-1"), net.tokens, "who signed in is read from the server itself")
        assertEquals(listOf(account.id), reborn.book.rellm.map { it.id })
        assertNull(pending.text, "the one-time key is spent")
    }

    @Test fun aLinkCanBeUsedOnlyOnce() = runBlocking {
        val pending = MemoryStore()
        val s = service(pending)
        val request = s.beginBrowserSignIn("bullcity.social", "rellm.org")
        val link = payload(request.url)
        s.finishBrowserSignIn(link)
        assertEquals(AccountError.NO_PENDING_SIGN_IN, assertFailsWith<AccountException> { s.finishBrowserSignIn(link) }.error)
    }

    @Test fun twoCallbacksAtOnceCannotBothUseTheKey() {
        repeat(20) {
            val s = service(MemoryStore())
            val link = payload(s.beginBrowserSignIn("bullcity.social", "rellm.org").url)
            val start = java.util.concurrent.CountDownLatch(1)
            val pool = java.util.concurrent.Executors.newFixedThreadPool(2)
            val results = (1..2).map {
                pool.submit<Boolean> { start.await(); runCatching { runBlocking { s.finishBrowserSignIn(link) } }.isSuccess }
            }
            start.countDown()
            val signedIn = results.count { it.get() }
            pool.shutdown()
            assertEquals(1, signedIn, "exactly one of two simultaneous callbacks signs in")
        }
    }

    @Test fun aLinkForAnotherKeyIsRefusedAndLeavesTheSignInWaiting() = runBlocking {
        val pending = MemoryStore()
        val s = service(pending)
        val request = s.beginBrowserSignIn("bullcity.social", "rellm.org")
        val foreign = FederatedCrypto.encrypt(FederatedCrypto.generateKeys().publicKey, """{"server":"bullcity.social"}""")
        assertEquals(AccountError.SIGN_IN_REFUSED, assertFailsWith<AccountException> { s.finishBrowserSignIn(foreign) }.error)
        assertEquals(AccountError.SIGN_IN_REFUSED, assertFailsWith<AccountException> { s.finishBrowserSignIn("garbage") }.error)
        assertNotNull(pending.text)
        assertEquals("jon", s.finishBrowserSignIn(payload(request.url)).username)
    }

    @Test fun aLinkFromAnotherServerThanTheOneAskedForIsRefused() = runBlocking {
        val pending = MemoryStore()
        val s = service(pending)
        val request = s.beginBrowserSignIn("bullcity.social", "rellm.org")
        assertEquals(AccountError.SIGN_IN_REFUSED, assertFailsWith<AccountException> { s.finishBrowserSignIn(payload(request.url, server = "evil.example")) }.error)
        assertTrue(s.book.rellm.isEmpty())
    }

    @Test fun aSignInThatWasNotStartedHereOrHasExpiredIsRefused() = runBlocking {
        val pending = MemoryStore()
        var now = 1_000L
        val s = service(pending) { now }
        assertEquals(AccountError.NO_PENDING_SIGN_IN, assertFailsWith<AccountException> { s.finishBrowserSignIn("a.b.c") }.error)
        val request = s.beginBrowserSignIn("bullcity.social", "rellm.org")
        now += AccountService.PENDING_SIGN_IN_MS + 1
        assertNull(s.pendingBrowserSignInServer())
        assertEquals(AccountError.NO_PENDING_SIGN_IN, assertFailsWith<AccountException> { s.finishBrowserSignIn(payload(request.url)) }.error)
    }

    @Test fun cancellingForgetsTheKey() {
        val pending = MemoryStore()
        val s = service(pending)
        s.beginBrowserSignIn("bullcity.social", "rellm.org")
        s.cancelBrowserSignIn()
        assertNull(pending.text)
        assertNull(s.pendingBrowserSignInServer())
    }
}

class BrowserSignInLinkTests {
    @Test fun readsThePayloadOfALinkToThisAppsHost() {
        assertEquals("a-b_c.d.e", BrowserSignInLink.payload("https://bullcity.social/auth/app/a-b_c.d.e", "bullcity.social"))
        assertEquals("x.y.z", BrowserSignInLink.payload("https://www.BullCity.social/auth/app/x.y.z?x=1", "bullcity.social"))
        assertEquals("x.y.z", BrowserSignInLink.payload("https://localhost:8443/auth/app/x.y.z", "localhost:8443"))
    }

    @Test fun ignoresEverythingElse() {
        assertNull(BrowserSignInLink.payload("https://other.example/auth/app/x.y.z", "bullcity.social"))
        assertNull(BrowserSignInLink.payload("http://bullcity.social/auth/app/x.y.z", "bullcity.social"))
        assertNull(BrowserSignInLink.payload("https://bullcity.social/auth/from/x.y.z", "bullcity.social"))
        assertNull(BrowserSignInLink.payload("https://bullcity.social/auth/app/", "bullcity.social"))
        assertNull(BrowserSignInLink.payload("https://bullcity.social/auth/app/x%20y", "bullcity.social"))
        assertNull(BrowserSignInLink.payload("https://bullcity.social:8443/auth/app/x.y.z", "bullcity.social"))
        assertNull(BrowserSignInLink.payload("not a url", "bullcity.social"))
    }
}
