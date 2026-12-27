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
