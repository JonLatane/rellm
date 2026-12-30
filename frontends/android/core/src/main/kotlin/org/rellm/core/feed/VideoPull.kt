package org.rellm.core.feed

import kotlin.math.abs

/**
 * The arithmetic of pulling a full-screen video down into its small window over the page (Picture in Picture in the iOS app, whose `VideoPull` is the
 * twin). Distances are dp down the screen from where the pull began, velocities dp a second.
 */
object VideoPull {
    /**
     * Halfway between full screen and the window, as a part of the screen's height: the window is about half a screen down from the middle, where the
     * video starts.
     */
    const val HALFWAY = 0.25f

    /** A finger moving at least this fast is a flick, which says where the video goes by its direction, wherever it is. */
    const val FLICK_VELOCITY = 600f

    /** The smallest the video gets under the finger. */
    const val SMALLEST = 0.45f

    /** How far down the black behind the video has gone. */
    const val FADE_DISTANCE = 300f

    /** Whether a drag that has moved [x], [y] is a pull down, rather than a sideways or upward one. */
    fun begins(x: Float, y: Float): Boolean = y > 0f && y > abs(x) * 1.2f

    /**
     * Whether a video let go [dragged] down a screen [height] tall goes to its window rather than back to full screen: to whichever it is closer to, or
     * the way it was flicked. There is no third answer, so it never stays where it was let go.
     */
    fun floats(dragged: Float, velocity: Float, height: Float): Boolean = when {
        dragged <= 0f || !dragged.isFinite() || height <= 0f -> false
        velocity.isFinite() && abs(velocity) >= FLICK_VELOCITY -> velocity > 0f
        else -> dragged >= height * HALFWAY
    }

    /** The video's size under the finger: full where the pull began, shrinking evenly over the [height] of the screen. */
    fun scale(dragged: Float, height: Float): Float =
        if (height <= 0f || !dragged.isFinite()) 1f else 1f - (1f - SMALLEST) * (dragged / height).coerceIn(0f, 1f)

    /** How opaque the black behind the video still is. */
    fun backdrop(dragged: Float): Float = if (!dragged.isFinite()) 1f else 1f - (dragged / FADE_DISTANCE).coerceIn(0f, 1f)
}

/**
 * Growing a video from the player it is in (a post's tile, the small window) to the whole screen, and back into it. The picture is laid out full size
 * from the start and drawn smaller and moved, so its shape never changes on the way. The twin of the iOS app's `VideoExpansion`.
 */
object VideoExpansion {
    /** [x], [y]: from the middle of the screen. */
    data class Place(val scale: Float, val x: Float, val y: Float)

    /** The part of a box this size that a picture of this shape (width over height) takes up when all of it is shown. */
    fun fittedWidth(aspect: Float, width: Float, height: Float): Float = minOf(width, height * aspect)

    /** How the full-size picture has to be drawn to lie exactly over the one in the tile. Null if either has no size. */
    fun place(
        tileX: Float, tileY: Float, tileWidth: Float, tileHeight: Float,
        screenX: Float, screenY: Float, screenWidth: Float, screenHeight: Float, aspect: Float,
    ): Place? {
        if (tileWidth <= 0f || tileHeight <= 0f || screenWidth <= 0f || screenHeight <= 0f || !aspect.isFinite() || aspect <= 0f) return null
        return Place(
            fittedWidth(aspect, tileWidth, tileHeight) / fittedWidth(aspect, screenWidth, screenHeight),
            tileX + tileWidth / 2 - (screenX + screenWidth / 2),
            tileY + tileHeight / 2 - (screenY + screenHeight / 2),
        )
    }
}
