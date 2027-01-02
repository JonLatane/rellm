package org.rellm.core.federation

import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport

/** Mastodon, Bluesky and PLC in memory: the first matching rule answers (a part of the address), and every request is kept. No network. */
class FakeWeb : HttpTransport {
    class Reply(val status: Int, val body: String, val headers: Map<String, String> = emptyMap())

    private val rules = mutableListOf<Pair<String, (HttpRequest) -> Reply>>()
    val requests = mutableListOf<HttpRequest>()
    val urls get() = requests.map { it.url }

    fun on(part: String, answer: (HttpRequest) -> Reply) { rules.add(0, part to answer) }
    fun answer(part: String, body: String, status: Int = 200, headers: Map<String, String> = emptyMap()) = on(part) { Reply(status, body, headers) }

    override suspend fun send(request: HttpRequest): HttpResponse {
        requests += request
        val reply = rules.firstOrNull { request.url.contains(it.first) }?.second?.invoke(request) ?: Reply(404, """{"error":"NotFound"}""")
        return HttpResponse(reply.status, reply.headers, reply.body.toByteArray())
    }
}

fun HttpRequest.bodyText() = body?.toString(Charsets.UTF_8).orEmpty()
