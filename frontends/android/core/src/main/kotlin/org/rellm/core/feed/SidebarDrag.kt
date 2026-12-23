package org.rellm.core.feed

/**
 * The arithmetic of swiping the sidebar open and folded (the iOS app's `SidebarDrag` is its twin). Openness is 0 folded to its icons and 1 open;
 * `travel` is how much wider the open sidebar is than the folded one.
 */
object SidebarDrag {
    /** How much further than the lift a flick carries, in seconds of its velocity. */
    const val FLICK_SECONDS = 0.12f

    /** The furthest past open the sidebar stretches, as a share of `travel`. */
    const val STRETCH = 0.08f

    /**
     * How open the sidebar is with the finger [dragged] towards open from where the swipe began: it follows the finger one to one, resists past open,
     * and never gets narrower than its icons.
     */
    fun openness(expanded: Boolean, dragged: Float, travel: Float): Float {
        val start = if (expanded) 1f else 0f
        if (travel <= 0f || !dragged.isFinite()) return start
        val raw = start + dragged / travel
        if (raw <= 1f) return maxOf(0f, raw)
        return 1f + STRETCH * (1f - 1f / ((raw - 1f) * 2f + 1f))
    }

    /** Whether a sidebar let go at [openness], moving at [velocity] a second towards open, ends up open: the nearer end, a flick counting for a bit more. */
    fun opens(openness: Float, velocity: Float, travel: Float): Boolean {
        if (travel <= 0f || !velocity.isFinite()) return openness >= 0.5f
        return openness + velocity * FLICK_SECONDS / travel >= 0.5f
    }
}
