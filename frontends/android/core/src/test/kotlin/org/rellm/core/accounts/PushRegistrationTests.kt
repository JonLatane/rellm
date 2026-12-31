package org.rellm.core.accounts

import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.RellmRpc
import rellm.Authentication
import rellm.Messages
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/** FCM registration: the plan (the iOS `PushRegistrations` rules) and the calls it makes. */
class PushRegistrationTests {
    private val device = PushDevice("tok-1", "org.rellm.app")

    private fun account(id: String, enabled: Boolean = true, needsPassword: Boolean = false) =
        RellmAccount(host = "rellm.example", userId = id, username = "u$id", refreshToken = "r$id", enabled = enabled, needsPassword = needsPassword)

    private class MemoryStore : SecretStore {
        var text: String? = null
        override fun read() = text
        override fun write(value: String?) { text = value }
    }

    @Test fun aSessionThatReplacesTheOneRegisteredRegistersAgainWithTheSameToken() {
        // The server drops a registration with the session that made it (a password reset, an expired session); signing in again is a new
        // session, and the same device token has to be registered under it.
        val a = account("1")
        val registered = PushRegistrations().didRegister(a.id, device, a.refreshToken)
        val signedInAgain = a.copy(refreshToken = "fresh")
        assertEquals(listOf(PushAction.Register(a.id)), registered.plan(listOf(signedInAgain), device, true))
        assertEquals(emptyList(), registered.didRegister(a.id, device, "fresh").plan(listOf(signedInAgain), device, true), "registered under the new session")
    }

    @Test fun nothingIsPlannedWithoutADevice() {
        assertEquals(emptyList(), PushRegistrations().plan(listOf(account("1")), null, true))
    }

    @Test fun switchedOnAccountsRegisterAndOthersUnregisterOnce() {
        val on = account("1")
        val off = account("2", enabled = false)
        val ended = account("3", needsPassword = true)
        var registrations = PushRegistrations()
        assertEquals(listOf(PushAction.Register(on.id), PushAction.Unregister(off.id)), registrations.plan(listOf(on, off, ended), device, true))

        registrations = registrations.didRegister(on.id, device, on.refreshToken).didUnregister(off.id)
        assertEquals(emptyList(), registrations.plan(listOf(on, off, ended), device, true), "nothing changed, nothing sent")

        // Switching the account on registers it (and clears its "off" mark); the setting off unregisters everything.
        val nowOn = off.copy(enabled = true)
        assertEquals(listOf(PushAction.Register(nowOn.id)), registrations.plan(listOf(on, nowOn), device, true))
        assertEquals(listOf(PushAction.Unregister(on.id)), registrations.plan(listOf(on, nowOn), device, false), "the account already told it is off isn't told again")
    }

    @Test fun aChangedTokenReplacesTheOldOne() {
        val a = account("1")
        val registrations = PushRegistrations().didRegister(a.id, device, a.refreshToken)
        val fresh = device.copy(token = "tok-2")
        assertEquals(listOf(PushAction.Replace(a.id, "tok-1"), PushAction.Register(a.id)), registrations.plan(listOf(a), fresh, true))
        // A changed package alone just registers again (same token: the server updates the row in place).
        assertEquals(listOf(PushAction.Register(a.id)), registrations.plan(listOf(a), device.copy(packageName = "org.rellm.other"), true))
    }

    @Test fun forgettingAnAccountClearsItsState() {
        val a = account("1")
        val registrations = PushRegistrations().didRegister(a.id, device, a.refreshToken).forget(a.id)
        assertEquals(listOf(PushAction.Register(a.id)), registrations.plan(listOf(a), device, true))
        assertEquals(listOf(PushAction.Unregister(a.id)), PushRegistrations().didUnregister(a.id).forget(a.id).plan(listOf(a.copy(enabled = false)), device, true))
    }

    /** Answers the push RPCs over gRPC-Web and records them (and `DeleteRefreshTokens`), in order. */
    private class Server : HttpTransport {
        val calls = mutableListOf<String>()
        var failRegister = false
        var failUnregisterOf: String? = null
        /** Runs while a RegisterFcmDevice / AccessToken request is being answered: what happens in the app meanwhile (a sign-in that replaces the session). */
        var whileAnswering: (() -> Unit)? = null
        private fun frame(flag: Int, payload: ByteArray) = byteArrayOf(flag.toByte()) + java.nio.ByteBuffer.allocate(4).putInt(payload.size).array() + payload
        private fun ok() = HttpResponse(200, mapOf("content-type" to "application/grpc-web+proto"), frame(0, ByteArray(0)) + frame(0x80, "grpc-status: 0\r\n".toByteArray()))
        override suspend fun send(request: HttpRequest): HttpResponse {
            val body = request.body ?: ByteArray(0)
            val message = if (body.size >= 5) body.copyOfRange(5, body.size) else ByteArray(0)
            val method = request.url.substringAfterLast("/")
            return when (method) {
                "RegisterFcmDevice" -> {
                    val r = Messages.RegisterFcmDeviceRequest.parseFrom(message)
                    calls += "register:${r.registrationToken}:${r.packageName}"
                    whileAnswering?.invoke()
                    if (failRegister) HttpResponse(503, emptyMap(), ByteArray(0)) else ok()
                }
                "UnregisterFcmDevice" -> {
                    val token = Messages.UnregisterFcmDeviceRequest.parseFrom(message).registrationToken
                    calls += "unregister:$token"
                    if (token == failUnregisterOf) HttpResponse(503, emptyMap(), ByteArray(0)) else ok()
                }
                "AccessToken" -> {
                    calls += "access-token"
                    whileAnswering?.invoke()
                    val answer = Authentication.AccessTokenResponse.newBuilder()
                        .setAccessToken(Authentication.ExpirableToken.newBuilder().setToken("access-of-the-old-session")).build()
                    HttpResponse(200, mapOf("content-type" to "application/grpc-web+proto"), frame(0, answer.toByteArray()) + frame(0x80, "grpc-status: 0\r\n".toByteArray()))
                }
                "DeleteRefreshTokens" -> { calls += "delete-session"; ok() }
                else -> HttpResponse(404, emptyMap(), ByteArray(0))
            }
        }
    }

    private fun signedIn(server: Server, vararg accounts: RellmAccount): AccountService {
        val service = AccountService(MemoryStore(), rpc = RellmRpc(server))
        val far = System.currentTimeMillis() + 3_600_000
        service.update { it.copy(rellm = accounts.map { a -> a.copy(accessToken = "access", accessTokenExpiresAt = far) }) }
        return service
    }

    @Test fun syncRegistersOnTheSwitchedOnAccountsAndOnlyOnce() = runBlocking {
        val server = Server()
        val on = account("1")
        val off = account("2", enabled = false)
        val service = signedIn(server, on, off)

        service.syncPush(device, enabled = true)
        assertEquals(listOf("register:tok-1:org.rellm.app", "unregister:tok-1"), server.calls)

        server.calls.clear()
        service.syncPush(device, enabled = true)
        assertTrue(server.calls.isEmpty(), "a second sync with nothing changed sends nothing: ${server.calls}")
    }

    @Test fun aFailedRegistrationIsTriedAgainAtTheNextSync() = runBlocking {
        val server = Server().apply { failRegister = true }
        val service = signedIn(server, account("1"))
        service.syncPush(device, enabled = true)
        server.failRegister = false
        server.calls.clear()
        service.syncPush(device, enabled = true)
        assertEquals(listOf("register:tok-1:org.rellm.app"), server.calls)
    }

    @Test fun aTokenRetiredByANewOneComesOffEveryAccount() = runBlocking {
        val server = Server()
        val service = signedIn(server, account("1"))
        service.syncPush(device, enabled = true)
        server.calls.clear()
        service.syncPush(device.copy(token = "tok-2"), enabled = true, retiring = listOf(device))
        assertEquals(listOf("unregister:tok-1", "register:tok-2:org.rellm.app"), server.calls)
    }

    @Test fun signingOutUnregistersBeforeTheSessionEnds() = runBlocking {
        val server = Server()
        val a = account("1")
        val service = signedIn(server, a)
        service.syncPush(device, enabled = true)
        server.calls.clear()
        service.signOut(a.id)
        assertEquals(listOf("unregister:tok-1", "delete-session"), server.calls)
        assertTrue(service.book.rellm.isEmpty())

        // Signing the same account back in registers it afresh: the sign-out forgot it.
        service.update { it.copy(rellm = listOf(a.copy(accessToken = "access", accessTokenExpiresAt = System.currentTimeMillis() + 3_600_000))) }
        server.calls.clear()
        service.syncPush(device, enabled = true)
        assertEquals(listOf("register:tok-1:org.rellm.app"), server.calls)
    }

    @Test fun signingOutAlsoTakesOffATokenFirebaseReplacedButNoSyncRetiredYet() = runBlocking {
        val server = Server()
        val a = account("1")
        val service = signedIn(server, a)
        service.syncPush(device, enabled = true)
        // Firebase hands out a new token and the app learns of it (the device is set), but the sync that retires the old one hasn't run.
        service.push.setDevice(device.copy(token = "tok-2"))
        server.calls.clear()
        service.signOut(a.id)
        assertEquals(listOf("unregister:tok-2", "unregister:tok-1", "delete-session"), server.calls)
    }

    @Test fun aTokenWhoseRetirementFailedStaysPendingThroughLaterRotations() = runBlocking {
        val server = Server()
        val a = account("1")
        val service = signedIn(server, a)
        service.syncPush(device, enabled = true)
        // Firebase rotates tok-1 -> tok-2 but tok-1 can't be taken off the server.
        server.failUnregisterOf = "tok-1"
        val second = device.copy(token = "tok-2")
        val doneFirst = service.syncPush(second, enabled = true, retiring = listOf(device))
        assertTrue("tok-1" !in doneFirst, "a failed retirement is not done: $doneFirst")
        // Another rotation retires tok-2 (successfully) -- that must not make the service forget tok-1.
        val third = device.copy(token = "tok-3")
        val doneSecond = service.syncPush(third, enabled = true, retiring = listOf(second))
        assertTrue("tok-2" in doneSecond && "tok-1" !in doneSecond, "only what was taken off is done: $doneSecond")
        // Signing out still takes tok-1 (and the current token) off the server.
        server.failUnregisterOf = null
        server.calls.clear()
        service.signOut(a.id)
        assertEquals(listOf("unregister:tok-3", "unregister:tok-1", "delete-session"), server.calls)
    }

    @Test fun aTokenIsNotDoneWhileAnAccountWithAnEndedSessionCouldStillHoldIt() = runBlocking {
        val server = Server()
        val service = signedIn(server, account("1"), account("2", needsPassword = true))
        service.syncPush(device, enabled = true)
        val done = service.syncPush(device.copy(token = "tok-2"), enabled = true, retiring = listOf(device))
        assertTrue("tok-1" !in done, "the ended account couldn't be asked, so tok-1 is still pending: $done")
    }

    @Test fun aRegistrationAnsweredAfterASignInReplacedTheSessionIsNotRememberedAsRegistered() = runBlocking {
        val server = Server()
        val service = signedIn(server, account("1"))
        // The reader signs in again (a new refresh token) while the registration is being answered: it was made under the old session.
        server.whileAnswering = { service.update { book -> book.copy(rellm = book.rellm.map { it.copy(refreshToken = "fresh") }) } }
        service.syncPush(device, enabled = true)
        server.whileAnswering = null
        server.calls.clear()
        service.syncPush(device, enabled = true)
        assertEquals(listOf("register:tok-1:org.rellm.app"), server.calls, "registered again, now under the new session")
        server.calls.clear()
        service.syncPush(device, enabled = true)
        assertTrue(server.calls.isEmpty())
    }

    @Test fun anOlderSessionsRefreshAnswerDoesNotOverwriteTheTokensOfASignInThatReplacedIt() = runBlocking {
        val server = Server()
        val service = signedIn(server, account("1").copy(accessToken = "expired"))
        service.update { book -> book.copy(rellm = book.rellm.map { it.copy(accessToken = null, accessTokenExpiresAt = null) }) }
        // While the old session's refresh is being answered the reader signs in again: a new refresh token and its own access token.
        server.whileAnswering = {
            service.update { book -> book.copy(rellm = book.rellm.map { it.copy(refreshToken = "fresh", accessToken = "access-of-the-new-session", accessTokenExpiresAt = System.currentTimeMillis() + 3_600_000) }) }
        }
        service.accessToken(service.book.rellm.first().id)
        val after = service.book.rellm.first()
        assertEquals("fresh", after.refreshToken)
        assertEquals("access-of-the-new-session", after.accessToken)
    }

    @Test fun aSignOutNeverEndsOrForgetsASessionThatReplacedTheOneItStartedWith() = runBlocking {
        val server = Server()
        val a = account("1")
        val service = signedIn(server, a)
        service.update { book -> book.copy(rellm = book.rellm.map { it.copy(accessToken = null, accessTokenExpiresAt = null) }) }
        // The sign-out needs a fresh access token; while the old session's refresh is answered, the reader signs in again.
        server.whileAnswering = {
            service.update { book -> book.copy(rellm = book.rellm.map { it.copy(refreshToken = "fresh", accessToken = "access-of-the-new-session", accessTokenExpiresAt = System.currentTimeMillis() + 3_600_000) }) }
        }
        service.signOut(a.id)
        server.whileAnswering = null
        assertTrue("delete-session" !in server.calls, "the newer session is not revoked: ${server.calls}")
        assertEquals("fresh", service.book.rellm.single().refreshToken, "and its entry is kept")
    }
}
