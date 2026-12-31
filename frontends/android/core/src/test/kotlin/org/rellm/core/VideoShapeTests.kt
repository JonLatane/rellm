package org.rellm.core

import org.rellm.core.federation.MastodonAdapter
import org.rellm.core.federation.parseJson
import org.rellm.core.feed.MediaAdapter
import org.rellm.core.feed.VideoShape
import rellm.MediaOuterClass
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class VideoShapeTests {
    @Test
    fun aShapeIsTheVideosOwnUnlessItIsNone() {
        assertEquals(0.5625, VideoShape.ratio(1080.0, 1920.0))
        assertEquals(2.39, VideoShape.ratio(2.39))
        assertNull(VideoShape.ratio(null))
        assertNull(VideoShape.ratio(0.0))
        assertNull(VideoShape.ratio(640.0, 0.0))
        assertNull(VideoShape.ratio(Double.NaN))
        assertNull(VideoShape.ratio(Double.POSITIVE_INFINITY))
        assertEquals(4.0, VideoShape.ratio(100.0))
        assertEquals(0.3, VideoShape.ratio(0.01))
    }

    @Test
    fun aMastodonVideosShapeIsItsSizeOrItsPreviews() {
        fun shape(meta: String) = MastodonAdapter.media(parseJson("""{"type":"video","url":"https://files.example/v.mp4","meta":$meta}""".toByteArray()))?.aspectRatio
        assertEquals(0.5625, shape("""{"original":{"width":1080,"height":1920,"duration":3.2},"small":{"width":225,"height":400,"aspect":0.5625}}"""))
        assertEquals(1.25, shape("""{"original":{"duration":3.2},"small":{"width":500,"height":400,"aspect":1.25}}"""))
        assertNull(shape("{}"))
    }

    @Test
    fun aRellmVideosShapeIsItsOriginals() {
        val size = MediaOuterClass.MediaSize.newBuilder().setConversion(MediaOuterClass.MediaConversion.MEDIA_CONVERSION_ORIGINAL).setContentType("video/mp4")
        fun shape(size: MediaOuterClass.MediaSize.Builder) = MediaAdapter(ServerEndpoint("rellm.org")!!).item(MediaOuterClass.Media.newBuilder().setId("v").addSizes(size).build()).aspectRatio
        assertNull(shape(size))
        assertEquals(0.5625, shape(size.setAspectRatio(0.5625f)))
    }

    @Test
    fun onlyAVideoTallerThanThePageIsCutDown() {
        assertEquals(640f, VideoShape.height(360f, 0.5625f, 700f, 200f))
        assertEquals(500f, VideoShape.height(360f, 0.5625f, 500f, 200f))
        assertEquals(200f, VideoShape.height(360f, 0.5625f, 90f, 200f))
    }
}
