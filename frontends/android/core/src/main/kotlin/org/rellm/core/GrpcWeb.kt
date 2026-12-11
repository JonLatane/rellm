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

    /** Cuts a response that arrives in arbitrary pieces (a server stream) into frames; what is left over waits for the next piece. */
    class FrameReader {
        private var buffer = ByteArray(0)

        fun feed(bytes: ByteArray): List<Frame> {
            buffer = if (buffer.isEmpty()) bytes else buffer + bytes
            val frames = mutableListOf<Frame>()
            var position = 0
            while (buffer.size - position >= 5) {
                val flag = buffer[position].toInt() and 0xFF
                val length = ((buffer[position + 1].toInt() and 0xFF) shl 24) or ((buffer[position + 2].toInt() and 0xFF) shl 16) or
                    ((buffer[position + 3].toInt() and 0xFF) shl 8) or (buffer[position + 4].toInt() and 0xFF)
                if (length < 0 || length > MAX_FRAME) throw WireException("frame too large")
                if (length > buffer.size - position - 5) break
                frames += Frame(flag, buffer.copyOfRange(position + 5, position + 5 + length))
                position += 5 + length
            }
            buffer = if (position == 0) buffer else buffer.copyOfRange(position, buffer.size)
            return frames
        }

        /** Bytes received that don't make a whole frame yet. */
        val pending: Int get() = buffer.size
    }

    /** More than any inbox frame; a length beyond it is a broken stream, not a big message. */
    private const val MAX_FRAME = 64 * 1024 * 1024
}
