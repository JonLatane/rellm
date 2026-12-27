package org.rellm.core.feed

import kotlin.math.abs

/**
 * The arithmetic of pulling a full-screen video down into its small window over the page (Picture in Picture in the iOS app, whose `VideoPull` is the
 * twin). Distances are dp down the screen from where the pull began, velocities dp a second.
 */
object VideoPull {
    /** How far down the video goes, when let go there. */
    const val DISTANCE = 110f

    /** How much further than the lift a moving finger carries, in seconds of its velocity. */
    const val FLICK_SECONDS = 0.15f

    /** Moving up faster than this is taking the pull back (a finger held still wavers by less). */
    const val BACK_VELOCITY = 50f

    /** The smallest the video gets under the finger. */
    const val SMALLEST = 0.45f

    /** How far down the black behind the video has gone. */
    const val FADE_DISTANCE = 300f

    /** Whether a drag that has moved [x], [y] is a pull down, rather than a sideways or upward one. */
    fun begins(x: Float, y: Float): Boolean = y > 0f && y > abs(x) * 1.2f

    /**
     * Whether a video let go [dragged] down, moving at [velocity], goes to its window. One on its way back up doesn't, however far down it still is: that
     * is how a pull is taken back.
     */
    fun floats(dragged: Float, velocity: Float): Boolean =
        dragged > 0f && velocity.isFinite() && velocity >= -BACK_VELOCITY && dragged + velocity * FLICK_SECONDS >= DISTANCE

    /** The video's size under the finger: full where the pull began, shrinking evenly over the [height] of the screen. */
    fun scale(dragged: Float, height: Float): Float =
        if (height <= 0f || !dragged.isFinite()) 1f else 1f - (1f - SMALLEST) * (dragged / height).coerceIn(0f, 1f)

    /** How opaque the black behind the video still is. */
    fun backdrop(dragged: Float): Float = if (!dragged.isFinite()) 1f else 1f - (dragged / FADE_DISTANCE).coerceIn(0f, 1f)
}
