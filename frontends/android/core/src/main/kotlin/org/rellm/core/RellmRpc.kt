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

open class ClientException(message: String) : Exception(message)

/** The server answered a call with an HTTP error that never reached gRPC (404/405/501: a server that predates the method, or isn't a Rellm server). */
class HttpStatusException(val status: Int) : ClientException("http $status")

/**
 * A server-streaming call's answer, read one message at a time as the server sends them. [next] returns null when the server ended the stream
 * cleanly (gRPC status 0), throws [RpcException] for any other status it ends with and [ClientException] when the connection ends without one.
 */
class RpcStream internal constructor(private val http: HttpStream, initialStatus: Int? = null, private val initialMessage: String? = null) : java.io.Closeable {
    private val reader = GrpcWeb.FrameReader()
    private val ready = ArrayDeque<ByteArray>()
    private var endStatus: Int? = initialStatus
    private var endMessage: String? = initialMessage

    suspend fun next(): ByteArray? {
        while (true) {
            ready.removeFirstOrNull()?.let { return it }
            endStatus?.let { status -> if (status != 0) throw RpcException(status, endMessage) else return null }
            val chunk = http.read() ?: throw ClientException("closed")
            for (frame in reader.feed(chunk)) {
                if (endStatus != null) break
                if (frame.isTrailers) {
                    val trailers = GrpcWeb.parseTrailers(frame.payload)
                    endStatus = trailers["grpc-status"]?.toIntOrNull() ?: throw ClientException("no status")
                    endMessage = trailers["grpc-message"]
                } else {
                    // Bit 0 is "compressed"; we never send `grpc-accept-encoding`, so a server must not use it.
                    if (frame.isCompressed) throw GrpcWeb.WireException("compressed frame")
                    ready += frame.payload
                }
            }
        }
    }

    override fun close() = http.close()
}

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

    /**
     * Opens a server-streaming call. Returns once the server has accepted it (so a refusal -- `Unauthenticated`, `Unimplemented` -- is thrown here);
     * the messages then come from [RpcStream.next]. [idleTimeoutMs] is how long the stream may stay silent before it is declared dead.
     */
    suspend fun openStream(
        method: String, request: MessageLite, on: ServerEndpoint, accessToken: String? = null, idleTimeoutMs: Long = STREAM_IDLE_MS,
    ): RpcStream {
        val body = GrpcWeb.requestBody(request.toByteArray())
        val backend = backendFor(on)
        val known = lock.withLock { authorities[backend] }
        val candidates = known?.let { listOf(it) } ?: if (backend.contains(":")) listOf(backend) else GRPC_PORTS.map { "$backend:$it" }
        var last: Exception = ClientException("no connection")
        for ((index, authority) in candidates.withIndex()) {
            val isLast = index == candidates.lastIndex
            val headers = mutableMapOf("Content-Type" to GrpcWeb.CONTENT_TYPE, "Accept" to GrpcWeb.CONTENT_TYPE, "X-Grpc-Web" to "1")
            if (!accessToken.isNullOrEmpty()) headers["Authorization"] = accessToken
            var http: HttpStream? = null
            try {
                http = transport.open(HttpRequest("https://$authority/rellm.Rellm/$method", "POST", headers, body, if (isLast) timeoutMs else minOf(timeoutMs, PROBE_TIMEOUT_MS)), idleTimeoutMs)
                if (http.status != 200) throw HttpStatusException(http.status)
                // A refusal can arrive "trailers-only": the status in the headers and no body at all.
                val headerStatus = http.header("grpc-status")?.toIntOrNull()
                if (headerStatus != null && headerStatus != 0) throw RpcException(headerStatus, http.header("grpc-message"))
                lock.withLock { authorities[backend] = authority }
                return RpcStream(http, if (headerStatus == 0) 0 else null)
            } catch (e: RpcException) {
                http?.close()
                lock.withLock { authorities[backend] = authority }
                throw e
            } catch (e: kotlinx.coroutines.CancellationException) {
                http?.close()
                throw e
            } catch (e: Exception) {
                http?.close()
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

        /** The server sends a frame at least every 25 s; a stream silent for three times that is dead (a proxy or NAT dropped it) and is reopened. */
        const val STREAM_IDLE_MS = 75_000L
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
