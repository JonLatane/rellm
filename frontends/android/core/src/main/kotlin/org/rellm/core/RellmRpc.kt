package org.rellm.core

import com.google.protobuf.MessageLite
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** A gRPC status the server answered a call with. */
class RpcException(val code: Int, val serverMessage: String?) : Exception("gRPC $code ${serverMessage ?: ""}".trim()) {
    /** The access token is missing, wrong or expired: ask `AccessToken` for a new one and retry. */
    val isInvalidAuthToken: Boolean get() = code == UNAUTHENTICATED && serverMessage == "invalid_auth_token"

    /** `AccessToken` only: the refresh token is gone or expired -- the session is over, ask for the password again. */
    val isSessionEnded: Boolean get() = code == UNAUTHENTICATED && serverMessage == "not_authorized"

    /**
     * The server refused for want of a permission: `PermissionDenied`, or -- how the backend's `validate_permission` says it -- `InvalidArgument`
     * with `permission_<NAME>_required` (or `group_permission_<NAME>_required`).
     */
    val isPermissionDenial: Boolean get() {
        if (code == PERMISSION_DENIED) return true
        val message = serverMessage ?: return false
        return code == INVALID_ARGUMENT && (message.startsWith("permission_") || message.startsWith("group_permission_")) && message.endsWith("_required")
    }

    companion object {
        const val INVALID_ARGUMENT = 3
        const val RESOURCE_EXHAUSTED = 8
        const val NOT_FOUND = 5
        const val PERMISSION_DENIED = 7
        const val UNIMPLEMENTED = 12
        const val UNAUTHENTICATED = 16
    }
}

open class ClientException(message: String) : Exception(message)

/** The call would have gone to a private address the reader hasn't added or signed in to (`DestinationPolicy`): nothing was sent. */
class DestinationRefusedException : ClientException("destination refused")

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
class RellmRpc(
    val transport: HttpTransport = OkHttpTransport(), val timeoutMs: Long = 20_000, val trust: DestinationTrust = DestinationTrust.shared,
) {
    private val lock = Mutex()
    // What was learned about where each server's gRPC lives -- under one state of the reader's approvals (DestinationTrust.generation): when
    // they change, everything learned under the old state is dropped, and a lookup that began under an older state never writes into the newer.
    private var generation = 0
    private val backends = HashMap<String, RellmServerClient.Discovery>()
    private val authorities = HashMap<String, String>()

    /**
     * Where to send a call to [on]: the authorities to try in order, and the cache key / generation to remember the one that answers under (none
     * when [approving]). [privateApproved]/[approvedVia]: the approval these requests carry for the reader's network ([HttpRequest.privateApproved]).
     */
    private class Route(val candidates: List<String>, val cacheKey: String, val generation: Int?, val privateApproved: Boolean, val approvedVia: String?)

    /** Moves to [generation] (clearing what was learned) if it is newer; false for a stale one. Call with [lock] held. */
    private fun current(generation: Int): Boolean {
        if (generation > this.generation) {
            this.generation = generation
            backends.clear()
            authorities.clear()
        }
        return generation == this.generation
    }

    private suspend fun route(on: ServerEndpoint, approving: Boolean): Route {
        // `approving`: the reader themself is signing in to (or creating an account on) this server, which approves it for this call -- before
        // there is an account to approve it. That call uses and teaches the caches nothing.
        val trust = if (approving) trust.including(on.host) else trust
        val generation = if (approving) null else trust.generation
        val discovery = if (generation != null) {
            lock.withLock { if (current(generation)) backends[on.host] else null } ?: RellmServerClient(transport, trust = trust).discover(on).also { resolved ->
                // A lookup cut short by cancellation answers "the server itself" (`discover` treats any trouble that way): never remember that.
                currentCoroutineContext().ensureActive()
                lock.withLock { if (current(generation)) backends[on.host] = resolved }
            }
        } else {
            RellmServerClient(transport, trust = trust).discover(on)
        }
        // ... nor use it for a call nobody waits for any more.
        currentCoroutineContext().ensureActive()
        val backend = discovery.backend
        if (!RellmServerClient.permits(backend, on.host, trust)) throw DestinationRefusedException()
        // What this frontend may be asked at: a port the backend names, else the ports its approval allows. What was learned about the backend --
        // possibly through another frontend with more approval -- is used only if it is among them.
        val allowed = if (backend.contains(":")) listOf(backend) else RellmServerClient.ports(backend, on.host, trust).map { "$backend:$it" }
        // Learned per frontend as well as per backend, so what one frontend's approval taught never decides for another's.
        val cacheKey = "${on.host}|$backend"
        val known = generation?.let { g -> lock.withLock { if (current(g)) authorities[cacheKey] else null } }
        // The standing approval that lets these requests reach the reader's network, if one does: what they connect is closed if it is withdrawn.
        // During a sign-in (`approving`) the server being signed in to approves them for that call only.
        val via = RellmServerClient.privateApprovalVia(backend, on.host, trust, discovery.delegated)
        // Standing or one-time, never "approved" by itself: a withdrawal between reading `via` and asking whether it stands leaves neither, and the
        // requests are judged by the guard as unapproved.
        val standingVia = via?.takeIf { trust.standing(it) }
        val oneTime = via != null && trust.oneTime(via)
        return Route(known?.takeIf { it in allowed }?.let { listOf(it) } ?: allowed, cacheKey, generation, standingVia != null || oneTime, standingVia)
    }

    private suspend fun remember(route: Route, authority: String) {
        val generation = route.generation ?: return
        lock.withLock { if (current(generation)) authorities[route.cacheKey] = authority }
    }

    /**
     * [authority] didn't answer as a gRPC server: the next call tries every port again. (A server that was upgraded while the app was running has
     * moved from 27707 to 443.)
     */
    private suspend fun forget(route: Route, authority: String) {
        val generation = route.generation ?: return
        lock.withLock { if (current(generation)) authorities.remove(route.cacheKey, authority) }
    }

    /**
     * A unary call. [patienceMs] is for a call the server itself takes long over (it asks Apple something): it is waited for that long, and sent to
     * one address only, since one that is merely slow would otherwise be given up on and the work started again at another port.
     */
    suspend fun <R> call(
        method: String, request: MessageLite, on: ServerEndpoint, accessToken: String? = null, approving: Boolean = false, patienceMs: Long? = null, parse: (ByteArray) -> R,
    ): R {
        val body = GrpcWeb.requestBody(request.toByteArray())
        var route = route(on, approving)
        if (patienceMs != null && route.candidates.size > 1) {
            // A small call finds the port first (a refusal teaches it too: it came from the gRPC server).
            try { call("GetServiceVersion", com.google.protobuf.Empty.getDefaultInstance(), on, approving = approving) { } } catch (_: RpcException) { }
            route = route(on, approving)
        }
        val timeoutMs = patienceMs ?: this.timeoutMs
        val candidates = if (patienceMs == null) route.candidates else route.candidates.take(1)
        var last: Exception = ClientException("empty response")
        // Set once any address has been tried and failed for another reason than the address rule: that request may have reached its server (and
        // done its work) with only the answer lost, so a later address's refusal must not make the whole call read as "nothing was sent".
        var mayHaveBeenSent = false
        for ((index, authority) in candidates.withIndex()) {
            val isLast = index == candidates.lastIndex
            try {
                val result = send(method, body, authority, accessToken, if (isLast) timeoutMs else minOf(timeoutMs, PROBE_TIMEOUT_MS), route, parse)
                remember(route, authority)
                return result
            } catch (e: RpcException) {
                // The server *is* a gRPC server and said no: another port won't change its answer.
                remember(route, authority)
                throw e
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                // A cancelled call stops here -- whatever it became on the way (an `IOException("Canceled")`, a timeout racing it): another port would
                // only be tried on behalf of a call nobody wants.
                currentCoroutineContext().ensureActive()
                forget(route, authority)
                // The address rule refused it: nothing was sent, and the reason is one the reader can act on (add the server).
                if (e.isPrivateAddressRefusal()) { if (!mayHaveBeenSent) last = DestinationRefusedException() } else { mayHaveBeenSent = true; last = e }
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
        val route = route(on, approving = false)
        val candidates = route.candidates
        var last: Exception = ClientException("no connection")
        for ((index, authority) in candidates.withIndex()) {
            val isLast = index == candidates.lastIndex
            val headers = mutableMapOf("Content-Type" to GrpcWeb.CONTENT_TYPE, "Accept" to GrpcWeb.CONTENT_TYPE, "X-Grpc-Web" to "1")
            if (!accessToken.isNullOrEmpty()) headers["Authorization"] = accessToken
            var http: HttpStream? = null
            try {
                http = transport.open(HttpRequest("https://$authority/rellm.Rellm/$method", "POST", headers, body, if (isLast) timeoutMs else minOf(timeoutMs, PROBE_TIMEOUT_MS), route.privateApproved, route.approvedVia), idleTimeoutMs)
                if (http.status != 200) throw HttpStatusException(http.status)
                // A refusal can arrive "trailers-only": the status in the headers and no body at all.
                val headerStatus = http.header("grpc-status")?.toIntOrNull()
                if (headerStatus != null && headerStatus != 0) throw RpcException(headerStatus, http.header("grpc-message"))
                remember(route, authority)
                return RpcStream(http, if (headerStatus == 0) 0 else null)
            } catch (e: RpcException) {
                http?.close()
                remember(route, authority)
                throw e
            } catch (e: kotlinx.coroutines.CancellationException) {
                http?.close()
                throw e
            } catch (e: Exception) {
                http?.close()
                currentCoroutineContext().ensureActive()
                forget(route, authority)
                last = if (e.isPrivateAddressRefusal()) DestinationRefusedException() else e
            }
        }
        throw last
    }

    /** A call with no answer worth reading (`Empty`). */
    suspend fun callUnit(method: String, request: MessageLite, on: ServerEndpoint, accessToken: String? = null, approving: Boolean = false) {
        call(method, request, on, accessToken, approving) { }
    }

    private suspend fun <R> send(
        method: String, body: ByteArray, authority: String, accessToken: String?, timeoutMs: Long, route: Route, parse: (ByteArray) -> R,
    ): R {
        val headers = mutableMapOf("Content-Type" to GrpcWeb.CONTENT_TYPE, "Accept" to GrpcWeb.CONTENT_TYPE, "X-Grpc-Web" to "1")
        if (!accessToken.isNullOrEmpty()) headers["Authorization"] = accessToken
        val response = transport.send(HttpRequest("https://$authority/rellm.Rellm/$method", "POST", headers, body, timeoutMs, route.privateApproved, route.approvedVia))
        if (response.status != 200) throw ClientException("http ${response.status}")
        // A refusal can arrive "trailers-only": the status in the headers and no body at all.
        response.header("grpc-status")?.toIntOrNull()?.let { if (it != 0) throw RpcException(it, response.header("grpc-message")) }
        val parsed = GrpcWeb.parseResponseBody(response.body)
        parsed.status?.let { if (it != 0) throw RpcException(it, parsed.statusMessage) }
        val message = parsed.messages.firstOrNull() ?: throw ClientException("empty response")
        return parse(message)
    }

    companion object {
        /**
         * Where a Rellm backend serves gRPC-Web over TLS, in the order the web clients try them: beside the website, else on the port where a
         * server from before the two shared one still has it (its 443 answers a gRPC call with a 404, so asking there first costs little).
         */
        val GRPC_PORTS = listOf(443, 27707)
        const val PROBE_TIMEOUT_MS = 4_000L

        /** The server sends a frame at least every 25 s; a stream silent for three times that is dead (a proxy or NAT dropped it) and is reopened. */
        const val STREAM_IDLE_MS = 75_000L
    }
}

/** Talks to a Rellm server the way every Rellm client does: ask the frontend host where the backend lives. */
class RellmServerClient(
    private val transport: HttpTransport, private val timeoutMs: Long = 10_000, private val trust: DestinationTrust = DestinationTrust.shared,
) {
    /**
     * The host gRPC should be sent to for [endpoint]. Any trouble resolving it -- a server too old to have the
     * endpoint, an empty or nonsensical answer -- means "the server itself", as for the web clients.
     */
    suspend fun backendHost(endpoint: ServerEndpoint): String = discover(endpoint).backend

    /**
     * Where [frontend]'s gRPC lives: [backend], and whether the frontend *itself* gave that answer ([delegated]) -- not a server its lookup was
     * redirected to, which may name a public backend but whose answer carries none of the frontend's approval for the reader's network.
     */
    data class Discovery(val backend: String, val delegated: Boolean)

    /** [backendHost], saying who answered. */
    suspend fun discover(endpoint: ServerEndpoint): Discovery {
        val itself = Discovery(endpoint.host, delegated = false)
        if (!permits(endpoint.host, endpoint.host, trust)) return itself
        val response = try {
            // The frontend's own address is approved for the reader's network when the reader approved it. A standing approval needs no flag (the
            // guard knows it, and closes what it allowed if it goes); a sign-in's one-time approval does.
            val oneTime = trust.oneTime(endpoint.host)
            transport.send(HttpRequest(endpoint.url("/backend_host"), "GET", mapOf("Accept" to "text/plain"), null, timeoutMs, privateApproved = oneTime))
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            return itself
        }
        if (response.status != 200) return itself
        val resolved = ServerEndpoint(response.text())?.host ?: return itself
        // The server names its own backend, but a public server can't point the app at a private address (a private one is the reader's own,
        // configured server: it may name a sibling) -- and only if the answer came from the frontend itself, not a server it redirected to.
        val answeredFrom = response.url?.toHttpUrlOrNull()?.let { DestinationPolicy.address(it) }
        if (!DestinationPolicy.allowsBackend(endpoint.host, resolved, answeredFrom, trust.contains(endpoint.host))) return itself
        // No final URL known (a transport that doesn't say) is not the frontend vouching for it.
        val delegated = answeredFrom != null && DestinationPolicy.authority(answeredFrom) == DestinationPolicy.authority(endpoint.host)
        return Discovery(resolved, delegated)
    }

    companion object {
        /** The ports to try for [backend] (reached through [frontend]): both for a public server or an approved one; an unapproved private address is only asked at 443. */
        fun ports(backend: String, frontend: String, trust: DestinationTrust): List<Int> =
            if (DestinationPolicy.isPublic(backend) || trust.contains(frontend) || trust.contains(backend)) RellmRpc.GRPC_PORTS else listOf(443)

        /**
         * Whether the app may ask [backend] (reached through [frontend]) at all, by itself: a public name or an approved one. An unapproved private
         * address -- one only the server's recommendations added, say -- is never sent anything, at any port (stricter than the iOS app, which
         * still allows such an address at 443); the reader's own sign-in there approves it for that call (`approving`).
         */
        fun permits(backend: String, frontend: String, trust: DestinationTrust): Boolean =
            DestinationPolicy.isPublic(backend) || trust.contains(frontend) || trust.contains(backend)

        /**
         * Whether gRPC requests to [backend] (reached through [frontend]) may connect to a private address -- at any of the ports tried there --
         * so the transport needn't refuse them ([HttpRequest.privateApproved]): an approved backend; an approved frontend's own host; or the
         * backend an approved *private* frontend itself names (a sibling on the reader's network, `DestinationPolicy.allowsBackend`). A public name
         * that merely resolves privately gets nothing here, and neither does what a public server names or what a redirect target names.
         */
        fun mayUsePrivateAddresses(backend: String, frontend: String, trust: DestinationTrust, delegated: Boolean): Boolean =
            privateApprovalVia(backend, frontend, trust, delegated) != null

        /**
         * The approval [mayUsePrivateAddresses] rests on: the backend's own, else the frontend's -- for its own host at another port, or for the
         * sibling it named, only when it named it itself ([delegated]: a server the lookup was redirected to inherits nothing). Null: none.
         */
        fun privateApprovalVia(backend: String, frontend: String, trust: DestinationTrust, delegated: Boolean): String? {
            if (trust.contains(backend)) return backend
            if (!trust.contains(frontend)) return null
            if (DestinationPolicy.hostname(backend) == DestinationPolicy.hostname(frontend)) return frontend
            return frontend.takeIf { delegated && !DestinationPolicy.isPublic(frontend) }
        }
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
