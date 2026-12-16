package org.rellm.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ThemeAndWireTests {
    @Test fun hexRoundTripAndMalformedInput() {
        assertEquals(HexRGB(0x1a, 0x2b, 0x3c), HexRGB.parse("#1a2B3c"))
        assertEquals("#0102ff", HexRGB(1, 2, 255).hex)
        assertEquals(HexRGB(0, 0, 0), HexRGB.parse("nope"))
        assertEquals(HexRGB(0x12, 0, 0), HexRGB.parse("#12"))
    }

    @Test fun argbIgnoresAlpha() {
        assertEquals("#424242", ColorMeta.fromArgb(0xFF424242).color)
        assertEquals("#424242", ColorMeta.fromArgb(0x00424242).color)
    }

    @Test fun shadeScalesChannelsAndNudgesByOne() {
        assertEquals("#cc0000", ColorShading.shade("#ff0000", -20))
        assertEquals("#f0f0f0", ColorShading.shade("#c8c8c8", 20))
        assertEquals("#ffffff", ColorShading.shade("#ffffff", 20))
        assertEquals("#010101", ColorShading.shade("#020202", -20))
        assertEquals("#000000", ColorShading.shade("#000000", -20))
        assertEquals("#030303", ColorShading.shade("#020202", 20))
    }

    @Test fun darkBrandPairsWithWhiteText() {
        val meta = ColorMeta.fromHex("#424242")
        assertFalse(meta.isDark)
        assertEquals("#ffffff", meta.textColor)
        assertEquals("#424242", meta.darkColor)
        assertTrue(HexRGB.parse(meta.lightColor).luma >= 0.5)
    }

    @Test fun lightBrandPairsWithBlackTextAndKeepsHueInItsDarkVariant() {
        val meta = ColorMeta.fromHex("#ffd700")
        assertTrue(meta.isDark)
        assertEquals("#000000", meta.textColor)
        val dark = HexRGB.parse(meta.darkColor)
        assertTrue(dark.luma <= 0.5)
        assertTrue(dark.r > dark.g && dark.g > dark.b)
    }

    @Test fun searchTerminatesOnBlackAndWhite() {
        assertEquals(7, ColorMeta.fromHex("#000000").lightColor.length)
        assertTrue(HexRGB.parse(ColorMeta.fromHex("#ffffff").darkColor).luma <= 0.5)
    }

    @Test fun accentIsPrimaryOnlyWhenMuchMoreSaturated() {
        val red = ColorMeta.fromHex("#ff0000")
        val gray = ColorMeta.fromHex("#808080")
        assertTrue(ServerTheme(red, gray, false).accentIsPrimary)
        assertFalse(ServerTheme(gray, red, false).accentIsPrimary)
        assertFalse(ServerTheme(red, red, false).accentIsPrimary)
    }

    @Test fun grpcRequestBodyCarriesLengthBigEndian() {
        assertEquals(listOf<Byte>(0, 0, 0, 0, 0), GrpcWeb.requestBody(ByteArray(0)).toList())
        val body = GrpcWeb.requestBody(ByteArray(258) { 7 })
        assertEquals(listOf<Byte>(0, 0, 0, 1, 2), body.take(5))
        assertEquals(263, body.size)
    }

    private fun frame(flag: Int, payload: ByteArray) = byteArrayOf(flag.toByte(), 0, 0, (payload.size shr 8).toByte(), payload.size.toByte()) + payload

    @Test fun parsesDataFrameAndTrailers() {
        val trailers = "grpc-status: 0\r\ngrpc-message: ok\r\n".toByteArray()
        val response = GrpcWeb.parseResponseBody(frame(0, byteArrayOf(1, 2, 3)) + frame(0x80, trailers))
        assertEquals(listOf(listOf<Byte>(1, 2, 3)), response.messages.map { it.toList() })
        assertEquals(0, response.status)
        assertEquals("ok", response.statusMessage)
    }

    @Test fun trailersOnlyErrorHasNoMessages() {
        val response = GrpcWeb.parseResponseBody(frame(0x80, "Grpc-Status: 12\r\nGrpc-Message: unimplemented\r\n".toByteArray()))
        assertTrue(response.messages.isEmpty())
        assertEquals(12, response.status)
    }

    @Test fun truncatedFrameThrows() {
        assertFailsWith<GrpcWeb.WireException> { GrpcWeb.parseResponseBody(byteArrayOf(0, 0, 0, 0, 9, 1)) }
        assertFailsWith<GrpcWeb.WireException> { GrpcWeb.parseResponseBody(byteArrayOf(0, 0, 0)) }
    }

    @Test fun serverEndpointNormalizesAndRejectsJunk() {
        assertEquals("rellm.org", ServerEndpoint("https://Rellm.org/")?.host)
        assertEquals(null, ServerEndpoint("not a host"))
        assertEquals(null, ServerEndpoint(""))
    }
}
