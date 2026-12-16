package org.rellm.core

/**
 * gRPC-Web (`application/grpc-web+proto`) framing -- the same wire protocol the Elm SPA uses against a Rellm
 * server's HTTP(S) port, so no HTTP/2 or gRPC library is needed.
 */
object GrpcWeb {
    const val CONTENT_TYPE = "application/grpc-web+proto"

    /** A unary request body: one uncompressed data frame (`0x00`, big-endian length, message). */
    fun requestBody(message: ByteArray): ByteArray {
        val out = ByteArray(5 + message.size)
        out[0] = 0
        out[1] = (message.size ushr 24).toByte()
        out[2] = (message.size ushr 16).toByte()
        out[3] = (message.size ushr 8).toByte()
        out[4] = message.size.toByte()
        message.copyInto(out, 5)
        return out
    }

    class Response(val messages: List<ByteArray>, val status: Int?, val statusMessage: String?)

    class WireException(message: String) : Exception(message)

    fun parseResponseBody(body: ByteArray): Response {
        val messages = mutableListOf<ByteArray>()
        var status: Int? = null
        var statusMessage: String? = null
        var position = 0
        while (position < body.size) {
            if (body.size - position < 5) throw WireException("truncated")
            val flag = body[position].toInt() and 0xFF
            val length = ((body[position + 1].toInt() and 0xFF) shl 24) or ((body[position + 2].toInt() and 0xFF) shl 16) or
                ((body[position + 3].toInt() and 0xFF) shl 8) or (body[position + 4].toInt() and 0xFF)
            position += 5
            if (length < 0 || length > body.size - position) throw WireException("truncated")
            val payload = body.copyOfRange(position, position + length)
            position += length
            if (flag and 0x80 != 0) {
                val trailers = parseTrailers(payload)
                status = trailers["grpc-status"]?.toIntOrNull()
                statusMessage = trailers["grpc-message"]
            } else {
                // Bit 0 is "compressed"; we never send `grpc-accept-encoding`, so a server must not use it.
                if (flag and 0x01 != 0) throw WireException("compressed frame")
                messages += payload
            }
        }
        return Response(messages, status, statusMessage)
    }

    /** Trailers are HTTP-header-style text: `name: value\r\n` lines. */
    fun parseTrailers(payload: ByteArray): Map<String, String> {
        val trailers = mutableMapOf<String, String>()
        for (line in payload.toString(Charsets.UTF_8).split('\r', '\n')) {
            val colon = line.indexOf(':')
            if (colon < 0) continue
            trailers[line.substring(0, colon).trim().lowercase()] = line.substring(colon + 1).trim()
        }
        return trailers
    }

    class Frame(val flag: Int, val payload: ByteArray) {
        val isTrailers: Boolean get() = flag and 0x80 != 0
        val isCompressed: Boolean get() = flag and 0x01 != 0
    }

    /**
     * Cuts a response that arrives in arbitrary pieces (a server stream) into frames; what is left over waits for the next piece. The unfinished
     * frame is kept in one buffer that grows by doubling as bytes arrive, so a big frame delivered in small reads costs about a copy of each byte,
     * not of everything received so far for every read.
     */
    class FrameReader {
        private var buffer = ByteArray(INITIAL)
        private var start = 0
        private var end = 0

        fun feed(bytes: ByteArray): List<Frame> {
            ensureRoom(bytes.size)
            System.arraycopy(bytes, 0, buffer, end, bytes.size)
            end += bytes.size
            val frames = mutableListOf<Frame>()
            while (end - start >= 5) {
                val flag = buffer[start].toInt() and 0xFF
                val length = ((buffer[start + 1].toInt() and 0xFF) shl 24) or ((buffer[start + 2].toInt() and 0xFF) shl 16) or
                    ((buffer[start + 3].toInt() and 0xFF) shl 8) or (buffer[start + 4].toInt() and 0xFF)
                if (length < 0 || length > MAX_FRAME) throw WireException("frame too large")
                // The rest of this frame is still to come. (Room is made only for bytes that have arrived: a header that merely *declares* a big
                // frame reserves nothing, so a server can't make the app allocate by promising data.)
                if (length > end - start - 5) break
                frames += Frame(flag, buffer.copyOfRange(start + 5, start + 5 + length))
                start += 5 + length
            }
            if (start == end) { start = 0; end = 0 }
            return frames
        }

        /** Room for [extra] more bytes after `end`: by moving what is pending to the front, else by doubling. */
        private fun ensureRoom(extra: Int) {
            if (end + extra <= buffer.size) return
            val pendingBytes = end - start
            val needed = pendingBytes + extra
            if (needed <= buffer.size && start > 0) {
                System.arraycopy(buffer, start, buffer, 0, pendingBytes)
            } else {
                var capacity = buffer.size
                while (capacity < needed) capacity = if (capacity > Int.MAX_VALUE / 2) Int.MAX_VALUE - 8 else capacity * 2
                val grown = ByteArray(capacity)
                System.arraycopy(buffer, start, grown, 0, pendingBytes)
                buffer = grown
            }
            start = 0; end = pendingBytes
        }

        /** Bytes received that don't make a whole frame yet. */
        val pending: Int get() = end - start

        private companion object { const val INITIAL = 8192 }
    }

    /** More than any inbox frame; a length beyond it is a broken stream, not a big message. */
    private const val MAX_FRAME = 64 * 1024 * 1024
}
