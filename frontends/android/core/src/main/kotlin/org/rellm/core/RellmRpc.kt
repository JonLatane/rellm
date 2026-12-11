package org.rellm.core

import com.google.protobuf.MessageLite
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** A gRPC status the server answered a call with. */
class RpcException(val code: Int, val serverMessage: String?) : Exception("gRPC $code ${serverMessage ?: ""}".trim()) {
    /** The access token is missing, wrong or expired: ask `AccessToken` for a new one and retry. */
    val isInvalidAuthToken: Boolean get() = code == UNAUTHENTICATED && serverMessage == "invalid_auth_token"

    /** `AccessToken` only: the refresh token is gone or expired -- the session is over, ask for the password again. */
    val isSessionEnded: Boolean get() = code == UNAUTHENTICATED && serverMessage == "not_authorized"

    companion object {
        const val RESOURCE_EXHAUSTED = 8
        const val NOT_FOUND = 5
        const val PERMISSION_DENIED = 7
        const val UNIMPLEMENTED = 12
        const val UNAUTHENTICATED = 16
    }
}

class ClientException(message: String) : Exception(message)

/**
 * Calls a Rellm server's unary RPCs over gRPC-Web, with protobuf messages -- what every Rellm client does
 * (`GET /backend_host` to find where the backend lives, then `POST https://<backend>:<port>/rellm.Rellm/<Method>`).
 * Remembers which gRPC port answered for each backend, so only the first call to a server probes.
 */
class RellmRpc(val transport: HttpTransport = OkHttpTransport(), val timeoutMs: Long = 20_000) {
    private val lock = Mutex()
    private val backends = HashMap<String, String>()
    private val authorities = HashMap<String, String>()

    suspend fun <R> call(
        method: String, request: MessageLite, on: ServerEndpoint, accessToken: String? = null, parse: (ByteArray) -> R,
    ): R {
        val body = GrpcWeb.requestBody(request.toByteArray())
        val backend = backendFor(on)
        val known = lock.withLock { authorities[backend] }
        val candidates = known?.let { listOf(it) } ?: if (backend.contains(":")) listOf(backend) else GRPC_PORTS.map { "$backend:$it" }
        var last: Exception = ClientException("empty response")
        for ((index, authority) in candidates.withIndex()) {
            val isLast = index == candidates.lastIndex
            try {
                val result = send(method, body, authority, accessToken, if (isLast) timeoutMs else minOf(timeoutMs, PROBE_TIMEOUT_MS), parse)
                lock.withLock { authorities[backend] = authority }
                return result
            } catch (e: RpcException) {
                // The server *is* a gRPC server and said no: another port won't change its answer.
                lock.withLock { authorities[backend] = authority }
                throw e
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                last = e
            }
        }
        throw last
    }

    /** A call with no answer worth reading (`Empty`). */
    suspend fun callUnit(method: String, request: MessageLite, on: ServerEndpoint, accessToken: String? = null) {
        call(method, request, on, accessToken) { }
    }

    private suspend fun backendFor(endpoint: ServerEndpoint): String {
        lock.withLock { backends[endpoint.host] }?.let { return it }
        val resolved = RellmServerClient(transport).backendHost(endpoint)
        lock.withLock { backends[endpoint.host] = resolved }
        return resolved
    }

    private suspend fun <R> send(
        method: String, body: ByteArray, authority: String, accessToken: String?, timeoutMs: Long, parse: (ByteArray) -> R,
    ): R {
        val headers = mutableMapOf("Content-Type" to GrpcWeb.CONTENT_TYPE, "Accept" to GrpcWeb.CONTENT_TYPE, "X-Grpc-Web" to "1")
        if (!accessToken.isNullOrEmpty()) headers["Authorization"] = accessToken
        val response = transport.send(HttpRequest("https://$authority/rellm.Rellm/$method", "POST", headers, body, timeoutMs))
        if (response.status != 200) throw ClientException("http ${response.status}")
        // A refusal can arrive "trailers-only": the status in the headers and no body at all.
        response.header("grpc-status")?.toIntOrNull()?.let { if (it != 0) throw RpcException(it, response.header("grpc-message")) }
        val parsed = GrpcWeb.parseResponseBody(response.body)
        parsed.status?.let { if (it != 0) throw RpcException(it, parsed.statusMessage) }
        val message = parsed.messages.firstOrNull() ?: throw ClientException("empty response")
        return parse(message)
    }

    companion object {
        /** Where a Rellm backend serves gRPC-Web over TLS, in the order the web clients try them. */
        val GRPC_PORTS = listOf(27707, 443)
        const val PROBE_TIMEOUT_MS = 4_000L
    }
}

/** Talks to a Rellm server the way every Rellm client does: ask the frontend host where the backend lives. */
class RellmServerClient(private val transport: HttpTransport, private val timeoutMs: Long = 10_000) {
    /**
     * The host gRPC should be sent to for [endpoint]. Any trouble resolving it -- a server too old to have the
     * endpoint, an empty or nonsensical answer -- means "the server itself", as for the web clients.
     */
    suspend fun backendHost(endpoint: ServerEndpoint): String {
        val response = try {
            transport.send(HttpRequest(endpoint.url("/backend_host"), "GET", mapOf("Accept" to "text/plain"), null, timeoutMs))
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            return endpoint.host
        }
        if (response.status != 200) return endpoint.host
        return ServerEndpoint(response.text())?.host ?: endpoint.host
    }

    /** Raw bytes of an image (logo, tab icon); null on any failure -- images are never worth an error. */
    suspend fun fetchImage(url: String): ByteArray? = try {
        transport.send(HttpRequest(url, "GET", emptyMap(), null, timeoutMs)).takeIf { it.status == 200 && it.body.isNotEmpty() }?.body
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e
    } catch (e: Exception) {
        null
    }
}
