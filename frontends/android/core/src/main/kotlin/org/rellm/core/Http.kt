package org.rellm.core

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.isActive
import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * One HTTP request, in the least that every client in the app needs. Header names are case-insensitive. [privateApproved]: the caller's own policy
 * already approved this URL's authority (`host:port`) for the reader's network -- an approved server's gRPC port, the backend an approved private
 * frontend names, the server or instance the reader is signing in to -- so it may be connected to at a private address ([PrivateAddressGuard]).
 * It covers that one authority only: a redirect elsewhere is judged on its own. [approvedVia]: the standing approval the caller's comes from (an
 * approved frontend, for its sibling backend or another port): what it connects lasts only as long as that approval does. Null with
 * [privateApproved] is the reader's own one-time act (signing in), which outlasts nothing.
 */
class HttpRequest(
    val url: String,
    val method: String = "GET",
    val headers: Map<String, String> = emptyMap(),
    val body: ByteArray? = null,
    val timeoutMs: Long = 20_000,
    val privateApproved: Boolean = false,
    val approvedVia: String? = null,
)

/** [url] is where the answer actually came from (after any redirects), when the transport knows it. */
class HttpResponse(val status: Int, headers: Map<String, String>, val body: ByteArray, val url: String? = null) {
    private val lower = headers.mapKeys { it.key.lowercase() }
    fun header(name: String): String? = lower[name.lowercase()]
    fun text(): String = body.toString(Charsets.UTF_8)
}

/** The one thing the clients need from the network, so tests can stand in for it. */
interface HttpTransport {
    suspend fun send(request: HttpRequest): HttpResponse

    /**
     * Sends the request and returns as soon as the response's headers are in; the body is read piece by piece as it arrives (a server stream).
     * [HttpRequest.timeoutMs] bounds connecting; the stream fails if [idleTimeoutMs] passes with no bytes at all.
     */
    suspend fun open(request: HttpRequest, idleTimeoutMs: Long): HttpStream = throw NetworkException("streaming isn't supported")
}

/** A response whose body is still arriving. Close it when done (or when the reading coroutine is cancelled). */
interface HttpStream : java.io.Closeable {
    val status: Int
    fun header(name: String): String?

    /** The next bytes of the body, or null at its end. Throws [IOException] when the connection fails or goes quiet for too long. */
    suspend fun read(): ByteArray?
}

class NetworkException(message: String, cause: Throwable? = null) : IOException(message, cause)

class OkHttpTransport(private val client: OkHttpClient = defaultClient) : HttpTransport {
    override suspend fun send(request: HttpRequest): HttpResponse = suspendCancellableCoroutine { cont ->
        val built = try {
            buildRequest(request)
        } catch (e: IllegalArgumentException) {
            cont.resumeWithException(NetworkException("bad url", e)); return@suspendCancellableCoroutine
        }
        val call = client.newBuilder()
            .callTimeout(request.timeoutMs, TimeUnit.MILLISECONDS)
            // A call the server takes long over is silent until it answers: the read timeout mustn't end it first.
            .readTimeout(maxOf(client.readTimeoutMillis.toLong(), request.timeoutMs), TimeUnit.MILLISECONDS)
            .approving(request, built)
            .build().newCall(built)
        cont.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (cont.isActive) cont.resumeWithException(e)
            }

            override fun onResponse(call: Call, response: Response) {
                response.use {
                    try {
                        val bytes = it.body?.bytes() ?: ByteArray(0)
                        val headers = buildMap { it.headers.forEach { (k, v) -> put(k, v) } }
                        if (cont.isActive) cont.resume(HttpResponse(it.code, headers, bytes, it.request.url.toString()))
                    } catch (e: IOException) {
                        if (cont.isActive) cont.resumeWithException(e)
                    }
                }
            }
        })
    }

    override suspend fun open(request: HttpRequest, idleTimeoutMs: Long): HttpStream {
        val built = try { buildRequest(request) } catch (e: IllegalArgumentException) { throw NetworkException("bad url", e) }
        val call = client.newBuilder()
            .connectTimeout(request.timeoutMs, TimeUnit.MILLISECONDS)
            .readTimeout(idleTimeoutMs, TimeUnit.MILLISECONDS)
            .callTimeout(0, TimeUnit.MILLISECONDS)
            .approving(request, built)
            .build().newCall(built)
        val response = suspendCancellableCoroutine { cont ->
            cont.invokeOnCancellation { call.cancel() }
            call.enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) { if (cont.isActive) cont.resumeWithException(e) }
                override fun onResponse(call: Call, response: Response) {
                    if (cont.isActive) cont.resume(response) else response.close()
                }
            })
        }
        return OkHttpStream(call, response)
    }

    /**
     * Connects [request] through the sockets that allow its own authority at a private address, when its caller approved it (the client's own
     * otherwise) -- in that approval's own connection pool, so nothing without it reuses what it connected.
     */
    private fun OkHttpClient.Builder.approving(request: HttpRequest, built: Request): OkHttpClient.Builder {
        val factory = (client.socketFactory as? GuardedSocketFactory)?.takeIf { request.privateApproved } ?: return this
        val approving = factory.approving(DestinationPolicy.address(built.url), request.approvedVia)
        return socketFactory(approving).connectionPool(approving.pool)
    }

    private fun buildRequest(request: HttpRequest): Request {
        val builder = Request.Builder().url(request.url)
        request.headers.forEach { (k, v) -> builder.header(k, v) }
        // What ExchangeGuard reads to judge the request on the connection it gets (a redirect elsewhere keeps the tag, which names only this authority).
        if (request.privateApproved) request.url.toHttpUrlOrNull()?.let { builder.tag(PrivateApproval::class.java, PrivateApproval(DestinationPolicy.address(it), request.approvedVia)) }
        val body = request.body?.toRequestBody(request.headers.entries.firstOrNull { it.key.equals("content-type", true) }?.value?.toMediaTypeOrNull())
        builder.method(request.method, body ?: if (request.method == "POST" || request.method == "PUT" || request.method == "PATCH") ByteArray(0).toRequestBody(null) else null)
        return builder.build()
    }

    private class OkHttpStream(private val call: Call, private val response: Response) : HttpStream {
        private val source = response.body.source()
        override val status: Int get() = response.code
        override fun header(name: String): String? = response.header(name)

        override suspend fun read(): ByteArray? = coroutineScope {
            val reading = async(Dispatchers.IO) {
                val buffer = ByteArray(8192)
                try {
                    val count = source.read(buffer)
                    if (count < 0) null else buffer.copyOf(count)
                } catch (e: IOException) {
                    // The read ended because the caller was cancelled (and the call with it): that is a cancellation, not a failure to report.
                    if (!coroutineContext.isActive) throw CancellationException("stream closed") else throw e
                }
            }
            try {
                reading.await()
            } catch (e: CancellationException) {
                // The blocking read can't be interrupted by cancelling the coroutine: cancel the call, so it ends (and the server's slot is let go) now
                // rather than when the next bytes or the idle timeout arrive. (close() is safe to run again afterwards.)
                call.cancel()
                throw e
            }
        }

        override fun close() {
            call.cancel()
            response.close()
        }
    }

    companion object {
        val defaultClient: OkHttpClient by lazy {
            OkHttpClient.Builder()
                .connectTimeout(10, TimeUnit.SECONDS)
                .readTimeout(30, TimeUnit.SECONDS)
                .followRedirects(true)
                // A public server can't redirect the app to an address on the reader's own network (DestinationPolicy).
                .addNetworkInterceptor(PublicRedirectsInterceptor())
                // Every request judged again on the connection it is about to use (pooled, coalesced): see ExchangeGuard.
                .addNetworkInterceptor(ExchangeGuard())
                // ... nor an address there at all -- a public-looking name that resolves to one, or an IP literal -- unless the reader approved
                // that authority (PrivateAddressGuard, checked as each socket connects).
                .dns(NameKeepingDns())
                .socketFactory(GuardedSocketFactory.shared)
                .proxySelector(SystemProxies)
                .build()
        }
    }
}
