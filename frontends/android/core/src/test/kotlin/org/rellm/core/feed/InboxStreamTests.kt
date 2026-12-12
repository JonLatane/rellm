package org.rellm.core.feed

import com.google.protobuf.Timestamp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.DelicateCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import org.rellm.core.ClientException
import org.rellm.core.GrpcWeb
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpStatusException
import org.rellm.core.HttpStream
import org.rellm.core.HttpTransport
import org.rellm.core.NetworkException
import org.rellm.core.RellmRpc
import org.rellm.core.RpcException
import org.rellm.core.ServerEndpoint
import org.rellm.core.feed.RellmDataSource.MessageItem
import rellm.InboxOuterClass
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun frame(flag: Int, payload: ByteArray): ByteArray = GrpcWeb.requestBody(payload).also { it[0] = flag.toByte() }
private fun trailers(text: String) = frame(0x80, text.toByteArray())
private fun ts(seconds: Long) = Timestamp.newBuilder().setSeconds(seconds).build()
private fun inboxFrame(cursor: Long) = InboxOuterClass.InboxFrame.newBuilder().setCursor(ts(cursor)).build()

class GrpcWebStreamingTests {
    @Test fun framesSplitAcrossChunksAreReassembled() {
        val a = frame(0, "hello".toByteArray())
        val b = trailers("grpc-status: 0\r\n")
        val bytes = a + b
        val reader = GrpcWeb.FrameReader()
        val seen = mutableListOf<GrpcWeb.Frame>()
        for (byte in bytes) seen += reader.feed(byteArrayOf(byte))
        assertEquals(2, seen.size)
        assertEquals("hello", seen[0].payload.toString(Charsets.UTF_8))
        assertTrue(seen[1].isTrailers)
        assertEquals(0, reader.pending)
        // Both in one piece, and a half of a third waiting.
        val c = frame(0, "x".toByteArray())
        val joined = GrpcWeb.FrameReader().feed(a + c.copyOf(3))
        assertEquals(1, joined.size)
    }

    @Test fun aBigFrameInSmallPiecesIsReassembledWithoutRecopyingItEveryTime() {
        val payload = ByteArray(3 * 1024 * 1024) { (it % 251).toByte() }
        val bytes = frame(0, payload) + trailers("grpc-status: 0\r\n")
        val reader = GrpcWeb.FrameReader()
        val seen = mutableListOf<GrpcWeb.Frame>()
        val began = System.nanoTime()
        var at = 0
        while (at < bytes.size) { val n = minOf(48, bytes.size - at); seen += reader.feed(bytes.copyOfRange(at, at + n)); at += n }
        val seconds = (System.nanoTime() - began) / 1e9
        assertEquals(2, seen.size)
        assertTrue(payload.contentEquals(seen[0].payload))
        assertEquals(0, reader.pending)
        // Copying everything received so far on each of 65,000 reads would be tens of gigabytes of copying.
        assertTrue(seconds < 10, "took $seconds s")
    }

    @Test fun aHeaderThatOnlyDeclaresABigFrameReservesNothing() {
        val reader = GrpcWeb.FrameReader()
        // 64 MiB declared, nothing delivered: no frame, five bytes pending, and the next bytes still complete a small frame later.
        assertEquals(0, reader.feed(byteArrayOf(0, 0x04, 0, 0, 0)).size)
        assertEquals(5, reader.pending)
    }

    @Test fun anAbsurdLengthIsABrokenStream() {
        assertFailsWith<GrpcWeb.WireException> { GrpcWeb.FrameReader().feed(byteArrayOf(0, 0x7f, 0, 0, 0)) }
    }
}

/** A stand-in network: `/backend_host` isn't there (so the server itself is the backend), and every stream is scripted. */
private class FakeStreams(private val script: () -> FakeStream) : HttpTransport {
    var opened = 0
    val urls = mutableListOf<String>()
    override suspend fun send(request: HttpRequest): HttpResponse = HttpResponse(404, emptyMap(), ByteArray(0))
    override suspend fun open(request: HttpRequest, idleTimeoutMs: Long): HttpStream { opened += 1; urls += request.url; return script() }
}

private class FakeStream(override val status: Int = 200, private val headers: Map<String, String> = emptyMap(), chunks: List<ByteArray>, private val failAtEnd: Boolean = false) : HttpStream {
    private val queue = ArrayDeque(chunks)
    var closed = false
    override fun header(name: String): String? = headers[name.lowercase()]
    override suspend fun read(): ByteArray? {
        if (queue.isEmpty() && failAtEnd) throw NetworkException("idle")
        return queue.removeFirstOrNull()
    }
    override fun close() { closed = true }
}

class RpcStreamTests {
    private val endpoint = ServerEndpoint("example.com")!!

    @Test fun readsMessagesThenACleanEnd() = runTest {
        val stream = FakeStream(chunks = listOf(frame(0, byteArrayOf(1)), frame(0, byteArrayOf(2)) + trailers("grpc-status: 0\r\n")))
        val rpc = RellmRpc(FakeStreams { stream })
        val open = rpc.openStream("StreamInbox", InboxOuterClass.StreamInboxRequest.getDefaultInstance(), endpoint, "token")
        assertEquals(listOf<Byte>(1), open.next()!!.toList())
        assertEquals(listOf<Byte>(2), open.next()!!.toList())
        assertNull(open.next())
    }

    @Test fun aStatusOtherThanZeroEndsTheStreamWithAnError() = runTest {
        val stream = FakeStream(chunks = listOf(frame(0, byteArrayOf(1)) + trailers("grpc-status: 16\r\ngrpc-message: invalid_auth_token\r\n")))
        val open = RellmRpc(FakeStreams { stream }).openStream("StreamInbox", InboxOuterClass.StreamInboxRequest.getDefaultInstance(), endpoint)
        assertEquals(1, open.next()!!.size) // what arrived before the status is still delivered
        val error = assertFailsWith<RpcException> { open.next() }
        assertTrue(error.isInvalidAuthToken)
    }

    @Test fun aTrailersOnlyRefusalIsThrownWhenOpening() = runTest {
        val refused = FakeStream(headers = mapOf("grpc-status" to "12"), chunks = emptyList())
        val error = assertFailsWith<RpcException> {
            RellmRpc(FakeStreams { refused }).openStream("StreamInbox", InboxOuterClass.StreamInboxRequest.getDefaultInstance(), endpoint)
        }
        assertEquals(RpcException.UNIMPLEMENTED, error.code)
        assertTrue(refused.closed)
    }

    @Test fun anHttpErrorIsSaidAsSuchAfterTryingEveryPort() = runTest {
        val transport = FakeStreams { FakeStream(status = 404, chunks = emptyList()) }
        val error = assertFailsWith<HttpStatusException> {
            RellmRpc(transport).openStream("StreamInbox", InboxOuterClass.StreamInboxRequest.getDefaultInstance(), endpoint)
        }
        assertEquals(404, error.status)
        assertEquals(RellmRpc.GRPC_PORTS.size, transport.opened)
        assertTrue(transport.urls.all { it.endsWith("/rellm.Rellm/StreamInbox") })
    }

    @Test fun aConnectionThatEndsWithoutAStatusIsAnError() = runTest {
        val stream = FakeStream(chunks = listOf(frame(0, byteArrayOf(1))))
        val open = RellmRpc(FakeStreams { stream }).openStream("StreamInbox", InboxOuterClass.StreamInboxRequest.getDefaultInstance(), endpoint)
        open.next()
        assertFailsWith<ClientException> { open.next() }
    }

    @Test fun aSilentConnectionFailsWithTheTransportsError() = runTest {
        val stream = FakeStream(chunks = emptyList(), failAtEnd = true)
        val open = RellmRpc(FakeStreams { stream }).openStream("StreamInbox", InboxOuterClass.StreamInboxRequest.getDefaultInstance(), endpoint)
        assertFailsWith<NetworkException> { open.next() }
    }
}

class InboxContentsTests {
    private fun message(id: String, seconds: Long) = MessageItem(id, null, "g", emptyList(), null, emptyList(), id, Instant.ofEpochSecond(seconds), false)
    private val kind = InboxOuterClass.InboxEventKind.INBOX_EVENT_KIND_MESSAGE

    @Test fun aNewMessageGoesInItsNewestFirstPlace() {
        val start = InboxContents(messages = listOf(message("c", 30), message("a", 10)))
        val after = start.applying(kind, "b", message = message("b", 20))
        assertEquals(listOf("c", "b", "a"), after.messages.map { it.id })
        assertEquals(listOf("d", "c", "b", "a"), after.applying(kind, "d", message = message("d", 40)).messages.map { it.id })
    }

    @Test fun aKnownMessageIsReplacedInPlaceAndAnAbsentOneIsRemoved() {
        val start = InboxContents(messages = listOf(message("c", 30), message("a", 10)))
        val read = start.applying(kind, "a", message = message("a", 10).copy(read = true))
        assertEquals(listOf(false, true), read.messages.map { it.read })
        assertEquals(listOf("c"), read.applying(kind, "a").messages.map { it.id })
    }

    @Test fun anUnknownKindChangesNothingAndMessagesAreCapped() {
        val start = InboxContents(messages = listOf(message("a", 10)))
        assertEquals(start, start.applying(InboxOuterClass.InboxEventKind.INBOX_EVENT_KIND_UNSPECIFIED, "x"))
        val many = InboxContents(messages = (1..InboxContents.MAX_MESSAGES).map { message("m$it", 10_000L - it) })
        val capped = many.applying(kind, "new", message = message("new", 20_000))
        assertEquals(InboxContents.MAX_MESSAGES, capped.messages.size)
        assertEquals("new", capped.messages.first().id)
    }
}

class InboxStreamLoopTests {
    /** A connection delivering [frames], then ending cleanly or with [failure]. */
    private class Scripted(private val frames: List<InboxOuterClass.InboxFrame>, private val failure: Exception? = null) : InboxConnection {
        private val queue = ArrayDeque(frames)
        var closed = false
        override suspend fun next(): InboxOuterClass.InboxFrame? = queue.removeFirstOrNull() ?: failure?.let { throw it }
        override fun close() { closed = true }
    }

    private class Harness(private val steps: MutableList<() -> InboxConnection>) {
        val resumes = mutableListOf<Long?>()
        val verifies = mutableListOf<Boolean>()
        val states = mutableListOf<StreamState>()
        val frames = mutableListOf<InboxOuterClass.InboxFrame>()
        val sleeps = mutableListOf<Long>()
        val loop = InboxStreamLoop(
            connect = { resume, verify ->
                resumes += resume?.seconds; verifies += verify
                // Past the end of the script the test is over.
                (steps.removeFirstOrNull() ?: throw CancellationException("done"))()
            },
            onState = { states += it }, onFrame = { frames += it }, sleep = { sleeps += it },
        )

        suspend fun runToEnd() { try { loop.run() } catch (_: CancellationException) { } }
    }

    @Test fun aStreamThatDeliveredIsReopenedAtOnceResumingFromTheLastCursor() = runTest {
        val h = Harness(mutableListOf({ Scripted(listOf(inboxFrame(5), inboxFrame(9))) }, { Scripted(listOf(inboxFrame(12))) }))
        h.runToEnd()
        assertEquals(listOf(null, 9L, 12L), h.resumes)
        assertEquals(listOf(InboxStreamLoop.REOPEN_MS, InboxStreamLoop.REOPEN_MS), h.sleeps)
        assertEquals(StreamState.CONNECTING, h.states.first())
        assertTrue(StreamState.LIVE in h.states)
        assertEquals(3, h.frames.size)
        assertEquals(12L, h.loop.cursor?.seconds)
    }

    @Test fun aStreamThatNeverGotAnywhereBacksOffAndAGoodOneResetsIt() = runTest {
        val fail = { Scripted(emptyList(), NetworkException("down")) }
        val h = Harness(mutableListOf(fail, fail, fail, { Scripted(listOf(inboxFrame(1))) }, fail))
        h.runToEnd()
        val waits = h.sleeps
        assertEquals(InboxStreamLoop.backoffMillis(0, 1), waits[0])
        assertEquals(InboxStreamLoop.backoffMillis(1, 2), waits[1])
        assertEquals(InboxStreamLoop.backoffMillis(2, 3), waits[2])
        assertEquals(InboxStreamLoop.REOPEN_MS, waits[3])
        assertEquals(InboxStreamLoop.backoffMillis(0, 5), waits[4])
    }

    @Test fun backoffDoublesUpToThirtySecondsWithAFifthOfJitterAtMost() {
        assertEquals(listOf(1000L, 2000L, 4000L, 8000L, 16000L, 30000L, 30000L), (0..6).map { InboxStreamLoop.backoffMillis(it, 0) })
        for (g in 0..40) assertTrue(InboxStreamLoop.backoffMillis(3, g) in 8000L..9600L)
    }

    @Test fun tooManyStreamsWaitsAMinute() = runTest {
        val h = Harness(mutableListOf({ Scripted(emptyList(), RpcException(RpcException.RESOURCE_EXHAUSTED, "too_many_streams")) }))
        h.runToEnd()
        assertEquals(listOf(InboxStreamLoop.TOO_MANY_STREAMS_MS), h.sleeps)
    }

    @Test fun anUnauthenticatedEndChecksTheTokenOnTheNextAttempt() = runTest {
        val h = Harness(mutableListOf(
            { Scripted(listOf(inboxFrame(3)), RpcException(RpcException.UNAUTHENTICATED, "invalid_auth_token")) },
            { Scripted(listOf(inboxFrame(4))) },
            { Scripted(emptyList()) },
        ))
        h.runToEnd()
        assertEquals(listOf(false, true, false), h.verifies.take(3))
    }

    @Test fun aFrameThatFailsWhileBeingTakenInIsAskedForAgain() = runTest {
        val resumes = mutableListOf<Long?>()
        var applied = 0
        val steps = ArrayDeque<() -> InboxConnection>(listOf({ Scripted(listOf(inboxFrame(5))) }, { Scripted(listOf(inboxFrame(5), inboxFrame(8))) }))
        val loop = InboxStreamLoop(
            connect = { resume, _ -> resumes += resume?.seconds; (steps.removeFirstOrNull() ?: throw CancellationException("done"))() },
            onState = { },
            // The first snapshot can't be applied (its mapping failed): the cursor mustn't move past it.
            onFrame = { if (applied++ == 0) throw IllegalStateException("could not apply") },
            sleep = { },
        )
        try { loop.run() } catch (_: CancellationException) { }
        assertEquals(listOf(null, null, 8L), resumes)
        assertEquals(8L, loop.cursor?.seconds)
    }

    @Test fun aServerWithoutStreamInboxIsLeftAlone() = runTest {
        val unimplemented = Harness(mutableListOf({ throw RpcException(RpcException.UNIMPLEMENTED, null) }))
        unimplemented.loop.run()
        assertEquals(StreamState.UNSUPPORTED, unimplemented.states.last())
        for (status in listOf(404, 405, 501)) {
            val h = Harness(mutableListOf({ throw HttpStatusException(status) }))
            h.loop.run()
            assertEquals(StreamState.UNSUPPORTED, h.states.last())
        }
        // Another HTTP error is just a failed attempt.
        val h = Harness(mutableListOf({ throw HttpStatusException(502) }))
        h.runToEnd()
        assertTrue(StreamState.UNSUPPORTED !in h.states)
    }

    @Test fun everyConnectionIsClosed() = runTest {
        val first = Scripted(listOf(inboxFrame(1)))
        val second = Scripted(emptyList(), NetworkException("down"))
        Harness(mutableListOf({ first }, { second })).runToEnd()
        assertTrue(first.closed && second.closed)
    }
}

@OptIn(DelicateCoroutinesApi::class)
class OkHttpStreamCancellationTests {
    @Test fun cancellingAReadWhileTheServerIsSilentEndsTheConnectionAtOnce() = kotlinx.coroutines.runBlocking {
        // (A loopback server: the request approves its own address, as an approved server's would be, so the address rule lets it through.)
        val server = java.net.ServerSocket(0, 1, java.net.InetAddress.getLoopbackAddress())
        val closedByClient = java.util.concurrent.CountDownLatch(1)
        val thread = Thread {
            try {
                server.accept().use { socket ->
                    val input = socket.getInputStream()
                    // Read the request head, answer with headers only, then say nothing.
                    val head = StringBuilder()
                    while (!head.endsWith("\r\n\r\n")) head.append(input.read().toChar())
                    socket.getOutputStream().apply { write("HTTP/1.1 200 OK\r\nContent-Type: application/grpc-web+proto\r\nTransfer-Encoding: chunked\r\n\r\n".toByteArray()); flush() }
                    // The client hanging up shows as the end of the stream.
                    if (input.read() < 0) closedByClient.countDown()
                }
            } catch (_: Exception) { closedByClient.countDown() }
        }.apply { isDaemon = true; start() }
        try {
            val stream = org.rellm.core.OkHttpTransport().open(HttpRequest("http://127.0.0.1:${server.localPort}/stream", "POST", body = ByteArray(0), privateApproved = true), 60_000)
            val reading = kotlinx.coroutines.GlobalScope.launch(kotlinx.coroutines.Dispatchers.Default) { stream.read() }
            kotlinx.coroutines.delay(300)
            kotlinx.coroutines.withTimeout(5_000) { reading.cancelAndJoin() }
            // The connection itself goes (not only the coroutine), well before the idle timeout.
            assertTrue(closedByClient.await(5, java.util.concurrent.TimeUnit.SECONDS))
            stream.close()
        } finally { server.close(); thread.join(1000) }
    }
}
