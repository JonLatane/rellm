package org.rellm.core.feed

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

/** The same cases as the iOS app's `VideoStreamTests`. */
class VideoStreamTests {
    private fun item(url: String, host: String = "a.example", kind: FeedMediaKind = FeedMediaKind.VIDEO, network: SourceKind = SourceKind.RELLM, loops: Boolean = false) =
        MediaItem.ofAttachment(FeedMedia(kind, url, isLooping = loops), FeedSource(network, host))

    @Test fun aServersOwnVideoHasAStream() {
        assertEquals("https://a.example/media/hls/x1/master.m3u8", VideoStream.playlist(item("https://a.example/media/x1")))
        assertEquals("https://a.example:8443/media/hls/x1/master.m3u8", VideoStream.playlist(item("https://a.example:8443/media/x1?size=large", host = "a.example:8443")))
    }

    @Test fun nothingElseDoes() {
        assertNull(VideoStream.playlist(item("https://b.example/media/x1")))
        assertNull(VideoStream.playlist(item("https://a.example:8443/media/x1")))
        assertNull(VideoStream.playlist(item("https://a.example/files/x1")))
        assertNull(VideoStream.playlist(item("https://a.example/media/x1", kind = FeedMediaKind.AUDIO)))
        assertNull(VideoStream.playlist(item("https://a.example/media/x1", network = SourceKind.MASTODON)))
        assertNull(VideoStream.playlist(item("https://a.example/media/x1", loops = true)))
        val webm = item("https://a.example/media/x1").copy(contentType = "video/webm")
        assertNull(VideoStream.playlist(webm))
        assertEquals("x1", VideoStream.mediaId(webm))
    }
}
