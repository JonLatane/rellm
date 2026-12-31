package org.rellm.core.feed

/**
 * The shape of a video's card on the Video page: the video's own, so its preview is the whole picture and nothing changes when it starts to
 * play. Only one too tall for the page is cut down to it, with black beside the picture. (The iOS `VideoShape`, the web app's
 * `MediaRenderer.videoCardShape`.)
 */
object VideoShape {
    /** For a video whose shape nothing tells: neither its server nor its preview. */
    const val USUAL = 16.0 / 9.0

    /** A width over a height as it can be used: null if it is no shape at all, and never so long or tall that the player's controls have no room. */
    fun ratio(width: Double?, height: Double? = 1.0): Double? {
        if (width == null || height == null || !(width > 0) || !(height > 0) || !(width / height).isFinite()) return null
        return (width / height).coerceIn(0.3, 4.0)
    }

    /** How tall the card's picture is. [room]: the height the page shows at once; [least]: what it never goes under (200 dp). */
    fun height(width: Float, ratio: Float, room: Float, least: Float): Float = minOf(width / ratio, maxOf(room, least))
}
