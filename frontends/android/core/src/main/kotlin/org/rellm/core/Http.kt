package org.rellm.core

import kotlinx.coroutines.suspendCancellableCoroutine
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

/** One HTTP request, in the least that every client in the app needs. Header names are case-insensitive. */
class HttpRequest(
    val url: String,
    val method: String = "GET",
    val headers: Map<String, String> = emptyMap(),
    val body: ByteArray? = null,
    val timeoutMs: Long = 20_000,
)

class HttpResponse(val status: Int, headers: Map<String, String>, val body: ByteArray) {
    private val lower = headers.mapKeys { it.key.lowercase() }
    fun header(name: String): String? = lower[name.lowercase()]
    fun text(): String = body.toString(Charsets.UTF_8)
}

/** The one thing the clients need from the network, so tests can stand in for it. */
interface HttpTransport {
    suspend fun send(request: HttpRequest): HttpResponse
}

class NetworkException(message: String, cause: Throwable? = null) : IOException(message, cause)

class OkHttpTransport(private val client: OkHttpClient = defaultClient) : HttpTransport {
    override suspend fun send(request: HttpRequest): HttpResponse = suspendCancellableCoroutine { cont ->
        val builder = try {
            Request.Builder().url(request.url)
        } catch (e: IllegalArgumentException) {
            cont.resumeWithException(NetworkException("bad url", e)); return@suspendCancellableCoroutine
        }
        request.headers.forEach { (k, v) -> builder.header(k, v) }
        val body = request.body?.toRequestBody(request.headers.entries.firstOrNull { it.key.equals("content-type", true) }?.value?.toMediaTypeOrNull())
        builder.method(request.method, body ?: if (request.method == "POST" || request.method == "PUT" || request.method == "PATCH") ByteArray(0).toRequestBody(null) else null)
        val call = client.newBuilder()
            .callTimeout(request.timeoutMs, TimeUnit.MILLISECONDS)
            .build().newCall(builder.build())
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
                        if (cont.isActive) cont.resume(HttpResponse(it.code, headers, bytes))
                    } catch (e: IOException) {
                        if (cont.isActive) cont.resumeWithException(e)
                    }
                }
            }
        })
    }

    companion object {
        val defaultClient: OkHttpClient by lazy {
            OkHttpClient.Builder()
                .connectTimeout(10, TimeUnit.SECONDS)
                .readTimeout(30, TimeUnit.SECONDS)
                .followRedirects(true)
                .build()
        }
    }
}
