package org.rellm.core.feed

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

/** The same cases as the iOS app's `VideoStreamTests`. */
class VideoStreamTests {
    private fun item(url: String, host: String = "a.example", kind: FeedMediaKind = FeedMediaKind.VIDEO, network: SourceKind = SourceKind.RELLM, loops: Boolean = false) =
        MediaItem.ofAttachment(FeedMedia(kind, url, isLooping = loops), FeedSource(network, host))

    @Test fun aServersOwnVideoHasAStream() {
        assertEquals("https://a.example/media/hls/x1/master.m3u8", VideoStream.playlist(item("https://a.example/media/x1"), 90_000))
        assertEquals("https://a.example:8443/media/hls/x1/master.m3u8", VideoStream.playlist(item("https://a.example:8443/media/x1?size=large", host = "a.example:8443"), 90_000))
    }

    @Test fun onlyALongVideoIsStreamed() {
        val video = item("https://a.example/media/x1")
        assertNull(VideoStream.playlist(video, null))
        assertNull(VideoStream.playlist(video, 59_900))
        assertEquals("https://a.example/media/hls/x1/master.m3u8", VideoStream.playlist(video, 60_000))
    }

    @Test fun nothingElseDoes() {
        assertNull(VideoStream.playlist(item("https://b.example/media/x1"), 90_000))
        assertNull(VideoStream.playlist(item("https://a.example:8443/media/x1"), 90_000))
        assertNull(VideoStream.playlist(item("https://a.example/files/x1"), 90_000))
        assertNull(VideoStream.playlist(item("https://a.example/media/x1", kind = FeedMediaKind.AUDIO), 90_000))
        assertNull(VideoStream.playlist(item("https://a.example/media/x1", network = SourceKind.MASTODON), 90_000))
        assertNull(VideoStream.playlist(item("https://a.example/media/x1", loops = true), 90_000))
        val webm = item("https://a.example/media/x1").copy(contentType = "video/webm")
        assertNull(VideoStream.playlist(webm, 90_000))
        assertEquals("x1", VideoStream.mediaId(webm))
    }
}
