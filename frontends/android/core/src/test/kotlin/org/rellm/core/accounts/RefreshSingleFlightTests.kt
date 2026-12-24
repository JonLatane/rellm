package org.rellm.core.accounts

import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.federation.BlueskyApi
import org.rellm.core.federation.BlueskyException
import org.rellm.core.federation.MastodonApi
import org.rellm.core.federation.MastodonException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class RefreshSingleFlightTests {
    private class MemoryStore : SecretStore {
        var text: String? = null
        override fun read() = text
        override fun write(value: String?) { text = value }
    }

    /** Answers the token endpoints slowly (so callers overlap) and counts how often each was asked. */
    private class Network : HttpTransport {
        val mastodonRefreshes = AtomicInteger()
        val blueskyRefreshes = AtomicInteger()
        var refusesMastodonRefresh = false
        override suspend fun send(request: HttpRequest): HttpResponse {
            delay(50)
            return when {
                request.url.endsWith("/oauth/token") -> {
                    val n = mastodonRefreshes.incrementAndGet()
                    if (refusesMastodonRefresh) return HttpResponse(400, emptyMap(), ByteArray(0))
                    json("""{"access_token":"new$n","refresh_token":"refresh$n"}""")
                }
                request.url.endsWith("com.atproto.server.refreshSession") -> {
                    val n = blueskyRefreshes.incrementAndGet()
                    json("""{"did":"did:plc:abc","handle":"a.example.com","accessJwt":"access$n","refreshJwt":"refresh$n"}""")
                }
                else -> HttpResponse(404, emptyMap(), ByteArray(0))
            }
        }
        private fun json(text: String) = HttpResponse(200, mapOf("content-type" to "application/json"), text.toByteArray())
    }

    @Test fun overlappingMastodonCallsSpendTheRefreshTokenOnce() = runBlocking {
        val network = Network()
        val service = AccountService(MemoryStore(), mastodonApi = MastodonApi(network), blueskyApi = BlueskyApi(network))
        val account = MastodonAccount(instanceHost = "social.example.com", username = "me", accessToken = "old", refreshToken = "refresh0", clientId = "client")
        service.update { it.copy(mastodon = listOf(account)) }
        val results = (1..4).map {
            async { service.performMastodon(account.id) { a -> if (a.accessToken == "old") throw MastodonException(MastodonException.Kind.UNAUTHORIZED) else a.accessToken } }
        }.awaitAll()
        assertEquals(1, network.mastodonRefreshes.get())
        assertEquals(listOf("new1", "new1", "new1", "new1"), results)
        assertFalse(service.book.mastodon.single().needsReauth)
        assertEquals("refresh1", service.book.mastodon.single().refreshToken)
    }

    @Test fun aMastodonRefreshThatFailsEndsOnlyTheCredentialItRejected() = runBlocking {
        val network = Network()
        val service = AccountService(MemoryStore(), mastodonApi = MastodonApi(network), blueskyApi = BlueskyApi(network))
        val account = MastodonAccount(instanceHost = "social.example.com", username = "me", accessToken = "old", refreshToken = null, clientId = "client")
        service.update { it.copy(mastodon = listOf(account)) }
        val failed = runCatching { service.performMastodon(account.id) { throw MastodonException(MastodonException.Kind.UNAUTHORIZED) } }
        assertTrue(failed.exceptionOrNull() is AccountException)
        assertTrue(service.book.mastodon.single().needsReauth)
    }

    @Test fun overlappingBlueskyCallsRotateTheRefreshTokenOnce() = runBlocking {
        val network = Network()
        val service = AccountService(MemoryStore(), mastodonApi = MastodonApi(network), blueskyApi = BlueskyApi(network))
        val account = BlueskyAccount(did = "did:plc:abc", handle = "a.example.com", pdsHost = "pds.example.com", accessJwt = "old", refreshJwt = "refresh0")
        service.update { it.copy(bluesky = listOf(account)) }
        val results = (1..4).map {
            async { service.performBluesky(account.id) { a -> if (a.accessJwt == "old") throw BlueskyException(BlueskyException.Kind.EXPIRED_TOKEN) else a.accessJwt } }
        }.awaitAll()
        assertEquals(1, network.blueskyRefreshes.get())
        assertEquals(listOf("access1", "access1", "access1", "access1"), results)
        assertEquals("refresh1", service.book.bluesky.single().refreshJwt)
    }

    @Test fun unusedSessionsAreKeptAliveSwitchedOffOnesTooAndOnlyOnceADay() = runBlocking {
        val network = Network()
        val service = AccountService(MemoryStore(), mastodonApi = MastodonApi(network), blueskyApi = BlueskyApi(network))
        service.update {
            it.copy(
                mastodon = listOf(
                    MastodonAccount(instanceHost = "social.example.com", username = "me", accessToken = "old", refreshToken = "refresh0", clientId = "client", enabled = false),
                    MastodonAccount(instanceHost = "other.example.com", username = "me", accessToken = "forever", clientId = "client"),
                ),
                bluesky = listOf(BlueskyAccount(did = "did:plc:abc", handle = "a.example.com", pdsHost = "pds.example.com", accessJwt = "old", refreshJwt = "refresh0", enabled = false)),
            )
        }
        service.keepSessionsAlive()
        service.keepSessionsAlive()
        assertEquals(1, network.mastodonRefreshes.get(), "only the account with a refresh token, once")
        assertEquals(1, network.blueskyRefreshes.get())
        assertEquals("refresh1", service.book.bluesky.single().refreshJwt)
        assertFalse(service.book.bluesky.single().enabled)
        assertFalse(service.book.mastodon.first().enabled)
    }

    @Test fun aRefusedKeepAliveRefreshLeavesAWorkingAccessTokenInUse() = runBlocking {
        val network = Network().apply { refusesMastodonRefresh = true }
        val service = AccountService(MemoryStore(), mastodonApi = MastodonApi(network), blueskyApi = BlueskyApi(network))
        val account = MastodonAccount(instanceHost = "social.example.com", username = "me", accessToken = "old", refreshToken = "refresh0", clientId = "client")
        service.update { it.copy(mastodon = listOf(account)) }
        service.keepSessionsAlive()
        assertFalse(service.book.mastodon.single().needsReauth)
        assertEquals("old", service.performMastodon(account.id) { it.accessToken })
        // Once the access token is refused too, the account does need signing in.
        val failed = runCatching { service.performMastodon(account.id) { throw MastodonException(MastodonException.Kind.UNAUTHORIZED) } }
        assertTrue(failed.exceptionOrNull() is AccountException)
        assertTrue(service.book.mastodon.single().needsReauth)
    }
}
