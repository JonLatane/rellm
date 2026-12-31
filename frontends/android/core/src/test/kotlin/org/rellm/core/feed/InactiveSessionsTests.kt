package org.rellm.core.feed

import com.google.protobuf.Timestamp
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
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals

/** "Sign Out Sessions Inactive For A Month" on the Sessions page. */
class InactiveSessionsTests {
    private val now = Instant.ofEpochSecond(100 * DAY)

    private class MemoryStore : SecretStore {
        var text: String? = null
        override fun read() = text
        override fun write(value: String?) { text = value }
    }

    private class Server(private val sessions: ByteArray, var allGone: Boolean = false) : HttpTransport {
        val deleted = mutableListOf<Authentication.DeleteRefreshTokensRequest>()
        private fun frame(flag: Int, payload: ByteArray) = byteArrayOf(flag.toByte()) + java.nio.ByteBuffer.allocate(4).putInt(payload.size).array() + payload
        private fun answer(payload: ByteArray, status: Int = 0) =
            HttpResponse(200, mapOf("content-type" to "application/grpc-web+proto"), (if (status == 0) frame(0, payload) else ByteArray(0)) + frame(0x80, "grpc-status: $status\r\n".toByteArray()))

        override suspend fun send(request: HttpRequest): HttpResponse = when (request.url.substringAfterLast("/")) {
            "GetCurrentUserRefreshTokens" -> answer(sessions)
            "DeleteRefreshTokens" -> {
                val body = Authentication.DeleteRefreshTokensRequest.parseFrom(request.body!!.drop(5).toByteArray())
                deleted += body
                answer(ByteArray(0), if (allGone) 5 else 0)
            }
            else -> answer(ByteArray(0))
        }
    }

    private fun session(id: Long, days: Long?, thisDevice: Boolean = false): Authentication.RefreshTokenMetadata =
        Authentication.RefreshTokenMetadata.newBuilder().setId(id).setIsThisDevice(thisDevice).setCreatedAt(Timestamp.newBuilder().setSeconds(0)).apply {
            if (days != null) setLastActiveAt(Timestamp.newBuilder().setSeconds(now.epochSecond - days * DAY))
        }.build()

    @Test fun onlyDevicesNotActiveForAMonthAreSignedOut() = runBlocking {
        val sessions = Authentication.UserRefreshTokensResponse.newBuilder().addAllRefreshTokens(
            // (6: a server that doesn't say when a session was last active.)
            listOf(session(1, 90, thisDevice = true), session(2, 1), session(3, 30), session(4, 31), session(5, 60), session(6, null)),
        ).build()
        val server = Server(sessions.toByteArray())
        val service = AccountService(MemoryStore(), rpc = RellmRpc(server))
        val me = RellmAccount(
            host = "rellm.org", userId = "u1", username = "me", refreshToken = "r", accessToken = "t",
            accessTokenExpiresAt = System.currentTimeMillis() + 3_600_000,
        )
        service.update { it.copy(rellm = listOf(me)) }
        val data = RellmDataSource(ServerEndpoint("rellm.org")!!, RellmRpc(server), service, me.id)
        data.signOutInactiveSessions(now)
        assertEquals(listOf(listOf(4L, 5L)), server.deleted.map { it.idsList.toList() }, "in one call")
        assertEquals(emptyList(), server.deleted.filter { it.others })

        // All gone already counts as signed out.
        server.allGone = true
        data.signOutInactiveSessions(now)
        assertEquals(2, server.deleted.size)

        // With none inactive nothing is sent: a request without IDs would sign *this* device out.
        data.signOutInactiveSessions(Instant.EPOCH)
        assertEquals(2, server.deleted.size)
    }

    private companion object { const val DAY = 86_400L }
}
