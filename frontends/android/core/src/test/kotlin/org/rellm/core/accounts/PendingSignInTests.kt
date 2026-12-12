package org.rellm.core.accounts

import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.federation.BlueskyApi
import org.rellm.core.federation.MastodonApi
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertNull

class PendingSignInTests {
    private class MemoryStore : SecretStore {
        var text: String? = null
        override fun read() = text
        override fun write(value: String?) { text = value }
    }

    private class Instance : HttpTransport {
        override suspend fun send(request: HttpRequest): HttpResponse {
            val body = when {
                request.url.endsWith("/api/v1/apps") -> """{"client_id":"client","client_secret":"secret"}"""
                request.url.endsWith("/oauth/token") -> """{"access_token":"token","refresh_token":"refresh"}"""
                request.url.endsWith("/api/v1/accounts/verify_credentials") -> """{"id":"1","username":"me","display_name":"Me","avatar":""}"""
                else -> return HttpResponse(404, emptyMap(), ByteArray(0))
            }
            return HttpResponse(200, mapOf("content-type" to "application/json"), body.toByteArray())
        }
    }

    private fun service(pending: MemoryStore, now: () -> Long) = Instance().let { net ->
        AccountService(MemoryStore(), mastodonApi = MastodonApi(net), blueskyApi = BlueskyApi(net), now = now, pendingStore = pending)
    }

    @Test fun aSignInSurvivesTheProcessBeingEndedWhileTheBrowserWasOpen() = runBlocking {
        val pending = MemoryStore()
        val request = service(pending) { 1_000L }.beginMastodon("social.example.com", "org.rellm.app:/oauth/mastodon", "Rellm", null)
        // A new service (a new process) finishes it from what was stored.
        val reborn = service(pending) { 2_000L }
        val account = reborn.finishPendingMastodon(mapOf("code" to "abc", "state" to request.state))
        assertEquals("me", account.username)
        assertEquals(listOf("me"), reborn.book.mastodon.map { it.username })
        assertNull(pending.text)
    }

    @Test fun aSignInCanBeFinishedOnlyOnce() = runBlocking {
        val pending = MemoryStore()
        val s = service(pending) { 1_000L }
        val request = s.beginMastodon("social.example.com", "org.rellm.app:/oauth/mastodon", "Rellm", null)
        s.finishPendingMastodon(mapOf("code" to "abc", "state" to request.state))
        val again = assertFailsWith<AccountException> { s.finishPendingMastodon(mapOf("code" to "abc", "state" to request.state)) }
        assertEquals(AccountError.NO_PENDING_SIGN_IN, again.error)
    }

    @Test fun aWrongStateIsRefusedButLeavesTheSignInWaitingAndAnOldRequestIsForgotten() = runBlocking {
        val pending = MemoryStore()
        val s = service(pending) { 1_000L }
        s.beginMastodon("social.example.com", "org.rellm.app:/oauth/mastodon", "Rellm", null)
        // A stale tab's or a forged callback doesn't use up the sign-in its own callback is still on the way to finish.
        assertFailsWith<Exception> { s.finishPendingMastodon(mapOf("code" to "abc", "state" to "someone else's")) }
        assertNotNull(pending.text)

        val old = MemoryStore()
        val request = service(old) { 1_000L }.beginMastodon("social.example.com", "org.rellm.app:/oauth/mastodon", "Rellm", null)
        val late = service(old) { 1_000L + AccountService.PENDING_SIGN_IN_MS + 1 }
        val expired = assertFailsWith<AccountException> { late.finishPendingMastodon(mapOf("code" to "abc", "state" to request.state)) }
        assertEquals(AccountError.NO_PENDING_SIGN_IN, expired.error)
        assertNull(old.text, "an expired request is cleared")
    }
}
