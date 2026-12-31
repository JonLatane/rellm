package org.rellm.core.accounts

import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.RellmRpc
import org.rellm.core.federation.Pkce
import rellm.Authentication
import rellm.Users
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Signing in through the server's own web page (`/auth/to`, the web app's "Sign in from <server>"), of a server that answers with a one-time code. */
class BrowserSignInCodeTests {
    private class MemoryStore : SecretStore {
        var text: String? = null
        override fun read() = text
        override fun write(value: String?) { text = value }
    }

    /** Redeems code `good` for the sign-in whose link had [challenge], as the real server judges it. */
    private class Server : HttpTransport {
        var challenge = ""
        val requests = mutableListOf<Authentication.RedeemSignInCodeRequest>()
        private fun frame(flag: Int, payload: ByteArray) = byteArrayOf(flag.toByte()) + java.nio.ByteBuffer.allocate(4).putInt(payload.size).array() + payload
        override suspend fun send(request: HttpRequest): HttpResponse {
            if (!request.url.endsWith("/rellm.Rellm/RedeemSignInCode")) return HttpResponse(404, emptyMap(), ByteArray(0))
            val asked = Authentication.RedeemSignInCodeRequest.parseFrom(request.body!!.drop(5).toByteArray())
            requests += asked
            val headers = mapOf("content-type" to "application/grpc-web+proto")
            if (asked.code != "good" || Pkce.challenge(asked.codeVerifier) != challenge) {
                return HttpResponse(200, headers, frame(0x80, "grpc-status: 3\r\ngrpc-message: sign_in_code_invalid\r\n".toByteArray()))
            }
            val response = Authentication.RefreshTokenResponse.newBuilder()
                .setUser(Users.User.newBuilder().setId("u1").setUsername("jon"))
                .setRefreshToken(Authentication.ExpirableToken.newBuilder().setToken("refresh-1"))
                .setAccessToken(Authentication.ExpirableToken.newBuilder().setToken("access-1")).build()
            return HttpResponse(200, headers, frame(0, response.toByteArray()) + frame(0x80, "grpc-status: 0\r\n".toByteArray()))
        }
    }

    private fun service(pending: MemoryStore, net: Server) =
        AccountService(MemoryStore(), rpc = RellmRpc(net), deviceName = "Test Phone", browserPendingStore = pending)

    private fun payload(code: String, server: String = "bullcity.social") =
        code + "." + java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(server.toByteArray())

    /** Starts a sign-in, and has [net] expect it. */
    private fun begin(service: AccountService, net: Server): String {
        val url = service.beginBrowserSignIn("bullcity.social", "rellm.org").url
        net.challenge = url.substringAfter("&code_challenge=")
        return url
    }

    private suspend fun assertRefused(service: AccountService, payload: String) =
        assertEquals(AccountError.SIGN_IN_REFUSED, assertFailsWith<AccountException> { service.finishBrowserSignIn(payload) }.error)

    @Test fun theCodeIsTradedForASessionWithTheSecretTheLinkOnlyHashed() = runBlocking {
        val pending = MemoryStore()
        val net = Server()
        val url = begin(service(pending, net), net)
        assertEquals(43, net.challenge.length)
        // A new service: the app was killed while the browser was open.
        val account = service(pending, net).finishBrowserSignIn(payload("good"))
        assertEquals("jon", account.username)
        assertEquals("bullcity.social", account.host)
        assertEquals("refresh-1", account.refreshToken)
        assertEquals("Test Phone", net.requests.single().deviceName)
        assertTrue(net.requests.single().codeVerifier !in url)
        assertNull(pending.text, "the secret is spent")
        val again = assertFailsWith<AccountException> { service(pending, net).finishBrowserSignIn(payload("good")) }
        assertEquals(AccountError.NO_PENDING_SIGN_IN, again.error)
    }

    @Test fun anotherServersCodeIsRefusedWithoutSendingItTheSecret() = runBlocking {
        val net = Server()
        val s = service(MemoryStore(), net)
        begin(s, net)
        assertRefused(s, payload("good", server = "evil.example"))
        assertTrue(net.requests.isEmpty())
    }

    @Test fun aRefusedCodeLeavesTheSignInWaiting() = runBlocking {
        val net = Server()
        val s = service(MemoryStore(), net)
        begin(s, net)
        assertRefused(s, payload("forged"))
        assertEquals("jon", s.finishBrowserSignIn(payload("good")).username)
    }
}

/** The same with a server from before one-time codes, which answers with encrypted tokens. */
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
        assertTrue("@rellm.org?app=1&code_challenge=" in request.url, request.url)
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
    @Test fun tellsACodeFromEncryptedTokens() {
        // What the web app makes (`FederatedAuthTests.elm`).
        assertEquals(BrowserSignInLink.Payload.Code("a-b_c", "bullcity.social:8443"), BrowserSignInLink.Payload.of("a-b_c.YnVsbGNpdHkuc29jaWFsOjg0NDM"))
        assertEquals(BrowserSignInLink.Payload.Encrypted("a.b.c"), BrowserSignInLink.Payload.of("a.b.c"))
        for (malformed in listOf("", "a", ".", "a.", ".YQ", "a.*", "a.b.c.d")) assertNull(BrowserSignInLink.Payload.of(malformed), malformed)
    }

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
