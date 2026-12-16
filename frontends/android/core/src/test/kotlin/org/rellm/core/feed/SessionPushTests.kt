package org.rellm.core.feed

import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.RellmRpc
import org.rellm.core.ServerEndpoint
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.accounts.SecretStore
import rellm.Authentication
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** What the Sessions page says about the push notifications each session registered (the web and iOS pages say the same words). */
class SessionPushTests {
    private fun push(kind: SessionPush.Kind, target: String, sandbox: Boolean = false) = SessionPush(kind, target, sandbox, null)

    @Test fun eachChannelNamesWhereItDeliversWithoutAnySecret() {
        assertEquals("Browser (fcm.googleapis.com)", push(SessionPush.Kind.WEB, "fcm.googleapis.com").label)
        assertEquals("iOS app (org.rellm.app, sandbox)", push(SessionPush.Kind.APNS, "org.rellm.app", sandbox = true).label)
        assertEquals("Android app (org.rellm.android)", push(SessionPush.Kind.FCM, "org.rellm.android").label)
        assertEquals("Browser", push(SessionPush.Kind.WEB, " ").label)
    }

    @Test fun aSessionWithNoRegistrationsShowsNothingAndSeveralShareOneLine() {
        assertNull(SessionPush.summary(emptyList()))
        assertEquals(
            "Push notifications: iOS app (org.rellm.app); Android app (org.rellm.android)",
            SessionPush.summary(listOf(push(SessionPush.Kind.APNS, "org.rellm.app"), push(SessionPush.Kind.FCM, "org.rellm.android"))),
        )
    }

    private class MemoryStore : SecretStore {
        var text: String? = null
        override fun read() = text
        override fun write(value: String?) { text = value }
    }

    @Test fun theSessionsListCarriesEachSessionsRegistrations() = runBlocking {
        val response = Authentication.UserRefreshTokensResponse.newBuilder()
            .addRefreshTokens(
                Authentication.RefreshTokenMetadata.newBuilder().setId(7).setIsThisDevice(true)
                    .addPushRegistrations(Authentication.SessionPushRegistration.newBuilder().setChannel(Authentication.SessionPushRegistration.Channel.FCM).setTarget("org.rellm.android"))
                    .addPushRegistrations(Authentication.SessionPushRegistration.newBuilder().setChannel(Authentication.SessionPushRegistration.Channel.APNS).setTarget("org.rellm.app").setSandbox(true)),
            )
            .addRefreshTokens(Authentication.RefreshTokenMetadata.newBuilder().setId(8))
            .build()
        fun frame(flag: Int, payload: ByteArray) = byteArrayOf(flag.toByte()) + java.nio.ByteBuffer.allocate(4).putInt(payload.size).array() + payload
        val transport = object : HttpTransport {
            override suspend fun send(request: HttpRequest): HttpResponse {
                val body = if (request.url.endsWith("GetCurrentUserRefreshTokens")) response.toByteArray() else ByteArray(0)
                return HttpResponse(200, mapOf("content-type" to "application/grpc-web+proto"), frame(0, body) + frame(0x80, "grpc-status: 0\r\n".toByteArray()))
            }
        }
        val service = AccountService(MemoryStore(), rpc = RellmRpc(transport))
        val me = RellmAccount(host = "rellm.org", userId = "u1", username = "me", refreshToken = "r", accessToken = "t", accessTokenExpiresAt = System.currentTimeMillis() + 3_600_000)
        service.update { it.copy(rellm = listOf(me)) }
        val items = RellmDataSource(ServerEndpoint("rellm.org")!!, RellmRpc(transport), service, me.id).sessions()
        val (thisDevice, other) = items.partition { it.isThisDevice }
        assertEquals(listOf(SessionPush.Kind.FCM, SessionPush.Kind.APNS), thisDevice.single().push.map { it.kind })
        assertEquals(true, thisDevice.single().push[1].sandbox)
        assertTrue(other.single().push.isEmpty())
    }
}
