package org.rellm.core.feed

import com.google.protobuf.MessageLite
import org.rellm.core.GrpcWeb
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.RellmRpc
import org.rellm.core.ServerEndpoint
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.accounts.SecretStore

/** A Rellm server in memory: each method answers with what the test says, and every request is kept. */
class FakeRellm(val host: String = "rellm.org") : HttpTransport {
    class Refusal(val code: Int, val reason: String) : Exception()
    data class Call(val method: String, val body: ByteArray, val token: String?, val timeoutMs: Long)

    val calls = mutableListOf<Call>()
    private val handlers = HashMap<String, (ByteArray) -> MessageLite?>()

    fun on(method: String, answer: (ByteArray) -> MessageLite?) { handlers[method] = answer }
    fun answer(method: String, message: MessageLite) = on(method) { message }
    fun refuse(method: String, code: Int, message: String = "no") = on(method) { throw Refusal(code, message) }

    val methods: List<String> get() = calls.map { it.method }
    fun bodies(method: String) = calls.filter { it.method == method }.map { it.body }
    fun body(method: String) = bodies(method).single()

    override suspend fun send(request: HttpRequest): HttpResponse {
        // No `/backend_host`: the server itself is its backend.
        if (request.url.endsWith("/backend_host")) return HttpResponse(404, emptyMap(), ByteArray(0))
        val method = request.url.substringAfterLast('/')
        val body = request.body?.let { it.copyOfRange(5, it.size) } ?: ByteArray(0)
        calls += Call(method, body, request.headers["Authorization"], request.timeoutMs)
        val (status, message) = try {
            0 to handlers[method]?.invoke(body)
        } catch (e: Refusal) {
            return HttpResponse(200, mapOf("content-type" to GrpcWeb.CONTENT_TYPE, "grpc-status" to "${e.code}", "grpc-message" to e.reason), ByteArray(0))
        }
        val reply = GrpcWeb.requestBody(message?.toByteArray() ?: ByteArray(0))
        val end = GrpcWeb.requestBody("grpc-status: $status\r\n".toByteArray()).also { it[0] = 0x80.toByte() }
        return HttpResponse(200, mapOf("content-type" to GrpcWeb.CONTENT_TYPE), reply + end)
    }

    private class Store : SecretStore {
        private var text: String? = null
        override fun read() = text
        override fun write(value: String?) { text = value }
    }

    val endpoint = ServerEndpoint(host)!!
    val rpc = RellmRpc(this)
    val accounts = AccountService(Store(), rpc = rpc)

    /** Signs in (locally) and returns the account. */
    fun signIn(userId: String = "me"): RellmAccount {
        val account = RellmAccount(host = host, userId = userId, username = userId, refreshToken = "refresh", accessToken = "access", accessTokenExpiresAt = System.currentTimeMillis() + 3_600_000)
        accounts.update { it.copy(rellm = it.rellm + account) }
        return account
    }

    fun source(accountId: String? = null, anonymous: Boolean = false) = RellmDataSource(endpoint, rpc, accounts, accountId, anonymous)
}
