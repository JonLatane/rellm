package org.rellm.core.content

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import org.rellm.core.ServerEndpoint
import org.rellm.core.feed.FeedMedia
import org.rellm.core.feed.FeedMediaKind
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.MediaAdapter
import org.rellm.core.feed.MediaItem
import org.rellm.core.feed.SourceKind
import rellm.MediaOuterClass

class MediaLinkTests {
    private val known = setOf("rellm.org", "bullcity.social", "localhost:8000")

    private fun item(contentType: String, host: String = "rellm.org"): MediaItem {
        val size = MediaOuterClass.MediaSize.newBuilder().setConversion(MediaOuterClass.MediaConversion.MEDIA_CONVERSION_ORIGINAL).setContentType(contentType)
        return MediaAdapter(ServerEndpoint(host)!!).item(MediaOuterClass.Media.newBuilder().setId("abc").addSizes(size).build())
    }

    @Test fun eachKindOfFileHasItsOwnLink() {
        assertEquals("https://rellm.org/#video-abc", MediaLink.url(item("video/mp4")))
        assertEquals("https://rellm.org/#track-abc", MediaLink.url(item("audio/mpeg")))
        assertEquals("https://rellm.org/#image-abc", MediaLink.url(item("image/png")))
        assertEquals("https://bullcity.social/#media-abc", MediaLink.url(item("application/pdf", "bullcity.social")))
    }

    @Test fun anotherNetworksFileHasNone() {
        val media = FeedMedia(FeedMediaKind.VIDEO, "https://files.example/v.mp4")
        assertNull(MediaLink.url(MediaItem.ofAttachment(media, FeedSource(SourceKind.MASTODON, "mastodon.social"))))
        // Nor a file on a Rellm post that is only an address somewhere else.
        assertNull(MediaLink.url(MediaItem.ofAttachment(media, FeedSource(SourceKind.RELLM, "rellm.org"))))
    }

    @Test fun aLinkMadeHereIsReadBack() {
        for (type in listOf("video/mp4", "audio/mpeg", "image/png", "application/pdf")) {
            assertEquals(MediaLink("rellm.org", "abc"), MediaLink.parse(MediaLink.url(item(type))!!, known), type)
        }
    }

    @Test fun theWebAppsLinkToAnotherServersItemNamesThatServer() {
        assertEquals(MediaLink("bullcity.social", "abc"), MediaLink.parse("https://rellm.org/#video-abc@bullcity.social", known))
        assertEquals(MediaLink("localhost:8000", "a-b_c"), MediaLink.parse("http://localhost:8000/#track-a-b_c", known))
        assertEquals(MediaLink("rellm.org", "abc"), MediaLink.parse("https://www.RELLM.org#image-abc", known))
    }

    @Test fun anythingElseIsNotOne() {
        for (text in listOf(
            "https://rellm.org/", "https://rellm.org/#comments", "https://rellm.org/#video-", "https://rellm.org/#video", "https://rellm.org/#clip-abc",
            "https://rellm.org/?x=1#video-abc", "https://rellm.org/events#video-abc", "https://rellm.org/#video-a/b", "https://rellm.org/#video-abc@",
            // A server the reader doesn't have is never asked, whether it is the site or the one named.
            "https://elsewhere.example/#video-abc", "https://rellm.org/#video-abc@elsewhere.example",
        )) assertNull(MediaLink.parse(text, known), text)
    }
}
