package org.rellm.core.feed

import rellm.MediaOuterClass.MediaConversion
import rellm.MediaOuterClass.MediaSize

/**
 * Whether a Rellm server is still making the first copies of a video (smaller ones, a preview picture). Until then there is only the
 * original, which may start slowly or not play everywhere, so the video says so. The web app's `MediaRenderer.stillProcessing` and the iOS
 * app's `VideoProcessing` are the twins.
 */
object VideoProcessing {
    const val NOTE = "Still processing…"

    /** The kinds of video a server makes copies of. */
    private val converted = setOf("video/mp4", "video/quicktime", "video/webm")

    /** [processed] is null when the server doesn't say. (It is false again after an edit, when the earlier copies are still there.) */
    fun isPending(sizes: List<MediaSize>, processed: Boolean?, isExternal: Boolean): Boolean {
        val only = sizes.singleOrNull() ?: return false
        return processed == false && !isExternal && only.conversion == MediaConversion.MEDIA_CONVERSION_ORIGINAL && only.contentType in converted
    }
}
