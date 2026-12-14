package org.rellm.core.feed

import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.RellmRpc
import org.rellm.core.ServerEndpoint
import org.rellm.core.accounts.AccountError
import org.rellm.core.accounts.AccountException
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.accounts.SecretStore
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull

/** Managing a switched-off account's own devices (the Sessions page lists them): that account may act for this, and only this. */
class SwitchedOffSessionsTests {
    private class MemoryStore : SecretStore {
        var text: String? = null
        override fun read() = text
        override fun write(value: String?) { text = value }
    }

    private class Server : HttpTransport {
        val methods = mutableListOf<String>()
        private fun frame(flag: Int, payload: ByteArray) = byteArrayOf(flag.toByte()) + java.nio.ByteBuffer.allocate(4).putInt(payload.size).array() + payload
        override suspend fun send(request: HttpRequest): HttpResponse {
            methods += request.url.substringAfterLast("/")
            return HttpResponse(200, mapOf("content-type" to "application/grpc-web+proto"), frame(0, ByteArray(0)) + frame(0x80, "grpc-status: 0\r\n".toByteArray()))
        }
    }

    private fun harness(enabled: Boolean, needsPassword: Boolean = false): Triple<Server, AccountService, RellmAccount> {
        val server = Server()
        val service = AccountService(MemoryStore(), rpc = RellmRpc(server))
        val me = RellmAccount(
            host = "rellm.org", userId = "u1", username = "me", refreshToken = "r", accessToken = "t",
            accessTokenExpiresAt = System.currentTimeMillis() + 3_600_000, enabled = enabled, needsPassword = needsPassword,
        )
        service.update { it.copy(rellm = listOf(me)) }
        return Triple(server, service, me)
    }

    private fun data(service: AccountService, accountId: String?, includesSwitchedOff: Boolean) =
        RellmDataSource(ServerEndpoint("rellm.org")!!, RellmRpc(Server()), service, accountId, includesSwitchedOff = includesSwitchedOff)

    @Test fun aSwitchedOffAccountIsNotUsedUnlessTheCallerAsksForIt() = runBlocking {
        val (_, service, me) = harness(enabled = false)
        val browsing = data(service, me.id, includesSwitchedOff = false)
        assertNull(browsing.activeAccount(), "browsing never acts as a switched-off account")
        val error = assertFailsWith<AccountException> { browsing.sessions() }
        assertEquals(AccountError.SESSION_ENDED, error.error)
    }

    @Test fun deviceManagementActsAsTheSwitchedOffAccount() = runBlocking {
        val (server, service, me) = harness(enabled = false)
        val managing = RellmDataSource(ServerEndpoint("rellm.org")!!, RellmRpc(server), service, me.id, includesSwitchedOff = true)
        assertEquals(me.id, managing.activeAccount()?.id)
        managing.sessions()
        assertEquals(listOf("GetCurrentUserRefreshTokens"), server.methods.filter { it != "backend_host" })
    }

    @Test fun theOptInNeverLetsAnotherAccountOrAnEndedSessionStandIn() {
        val (_, service, _) = harness(enabled = false)
        assertNull(data(service, "someone-else", includesSwitchedOff = true).activeAccount())
        assertNull(data(service, null, includesSwitchedOff = true).activeAccount(), "no account named: the host's first *enabled* one, and there is none")

        val (_, endedService, ended) = harness(enabled = false, needsPassword = true)
        assertNull(data(endedService, ended.id, includesSwitchedOff = true).activeAccount())
    }
}
