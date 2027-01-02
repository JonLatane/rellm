package org.rellm.core.feed

import org.rellm.core.ServerEndpoint
import rellm.MediaOuterClass.Media
import rellm.MediaOuterClass.MediaConversion
import rellm.MediaOuterClass.MediaReference
import rellm.MediaOuterClass.MediaSize
import rellm.Posts.Post
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class VideoProcessingTests {
    private val endpoint = ServerEndpoint("rellm.org")!!
    private val original = MediaConversion.MEDIA_CONVERSION_ORIGINAL

    private fun sizes(type: String, vararg conversions: MediaConversion) = conversions.map { MediaSize.newBuilder().setConversion(it).setContentType(type).build() }

    private fun listed(sizes: List<MediaSize>, processed: Boolean, url: String? = null) =
        MediaAdapter(endpoint).item(Media.newBuilder().setId("v").addAllSizes(sizes).setProcessed(processed).apply { url?.let(::setUrl) }.build()).isProcessing

    private fun posted(sizes: List<MediaSize>, processed: Boolean?): Boolean {
        val media = MediaReference.newBuilder().setId("v").addAllSizes(sizes).apply { processed?.let(::setProcessed) }.build()
        val attached = RellmAdapter(endpoint).post(Post.newBuilder().setId("p").addMedia(media).build()).media.single()
        assertEquals(attached.isProcessing, MediaItem.ofAttachment(attached, FeedSource(SourceKind.RELLM, "rellm.org")).isProcessing)
        return attached.isProcessing
    }

    @Test
    fun aVideoWithOnlyItsOriginalIsStillProcessing() {
        assertTrue(listed(sizes("video/mp4", original), processed = false))
        assertTrue(posted(sizes("video/mp4", original), processed = false))
    }

    @Test
    fun aVideoWhoseCopiesAreThereOrWereDeletedIsNot() {
        assertFalse(listed(sizes("video/mp4", original), processed = true))
        assertFalse(posted(sizes("video/mp4", original), processed = true))
        // An edit: the copies are made again while the earlier ones are served.
        val converted = sizes("video/mp4", original, MediaConversion.VIDEO_PREVIEW_THUMBNAIL_MEDIUM)
        assertFalse(listed(converted, processed = false))
        assertFalse(posted(converted, processed = false))
    }

    @Test
    fun whatNoServerConvertsOrSaysNothingOfIsNot() {
        assertFalse(listed(sizes("video/x-matroska", original), processed = false))
        assertFalse(listed(sizes("image/png", original), processed = false))
        assertFalse(listed(sizes("video/mp4", original), processed = false, url = "https://files.example/v.mp4"))
        assertFalse(posted(sizes("video/mp4", original), processed = null))
    }
}
