package org.rellm.core.feed

import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.RellmRpc
import org.rellm.core.RpcException
import org.rellm.core.ServerEndpoint
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.accounts.SecretStore
import rellm.Users
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

class DeleteAccountTests {
    private class MemoryStore : SecretStore {
        var text: String? = null
        override fun read() = text
        override fun write(value: String?) { text = value }
    }

    /** A server from before only the ID was read refuses a user with a blank username, so the whole user is sent. */
    @Test fun theWholeUserIsSentAndOnlyForTheAccountAskedAbout() = runBlocking {
        val me = Users.User.newBuilder().setId("u1").setUsername("me").build()
        val deleted = mutableListOf<Users.User>()
        fun frame(flag: Int, payload: ByteArray) = byteArrayOf(flag.toByte()) + java.nio.ByteBuffer.allocate(4).putInt(payload.size).array() + payload
        val transport = object : HttpTransport {
            override suspend fun send(request: HttpRequest): HttpResponse {
                if (request.url.endsWith("/DeleteUser")) deleted += Users.User.parseFrom(request.body!!.copyOfRange(5, request.body!!.size))
                val body = if (request.url.endsWith("/GetCurrentUser")) me.toByteArray() else ByteArray(0)
                return HttpResponse(200, mapOf("content-type" to "application/grpc-web+proto"), frame(0, body) + frame(0x80, "grpc-status: 0\r\n".toByteArray()))
            }
        }
        val service = AccountService(MemoryStore(), rpc = RellmRpc(transport))
        val account = RellmAccount(host = "rellm.org", userId = "u1", username = "me", refreshToken = "r", accessToken = "t", accessTokenExpiresAt = System.currentTimeMillis() + 3_600_000)
        service.update { it.copy(rellm = listOf(account)) }
        val data = RellmDataSource(ServerEndpoint("rellm.org")!!, RellmRpc(transport), service, account.id)
        data.deleteAccount("u1")
        assertEquals(listOf(me), deleted)
        assertEquals(RpcException.PERMISSION_DENIED, assertFailsWith<RpcException> { data.deleteAccount("someone else") }.code)
        assertEquals(1, deleted.size)
    }
}
