package org.rellm.core.feed

import kotlin.math.roundToInt

/**
 * The arithmetic of dragging along the tab bar to change tabs -- slide from the first touch (iOS's `TabScrub`, smooth tab scrolling): the finger's distance becomes a
 * fractional tab index *relative to the selected tab* (`pitch` pixels per tab), the bar highlights the tab nearest it, and on release the pages land on
 * that tab. The gesture itself is `Modifier.tabScrub` in the app.
 */
object TabScrub {
    /** How far (dp) a touch moves along the bar before it counts as a drag, with no hold: further than a tap's wobble, less than the strip's own scroll slop. */
    const val TOUCH_SLOP_DP = 5f

    /** A finger resting on the bar jitters a little: until it has moved this many tabs it is still a hold. */
    const val MOVE_THRESHOLD = 0.08f

    /** How much further a flick carries than where the finger lifted (seconds of its velocity). */
    const val FLICK_SECONDS = 0.075f

    /** The tab nearest a fractional index. */
    fun nearest(fraction: Float, count: Int): Int =
        if (count <= 0 || !fraction.isFinite()) 0 else fraction.roundToInt().coerceIn(0, count - 1)

    /** The fractional tab a finger that has moved [dragPx] along the bar from tab [start] is over (`pitch` pixels per tab; mirrored in a right-to-left bar). */
    fun fraction(start: Int, dragPx: Float, pitch: Float, rtl: Boolean): Float = start + (if (rtl) -dragPx else dragPx) / pitch.coerceAtLeast(1f)

    /**
     * How far the page leans while the finger is over [fraction], in page widths, in the direction a swipe to that tab would take it (negative: toward
     * the next tab). Within the tabs it follows the finger up to one page; past the first or last tab it resists.
     */
    fun lean(fraction: Float, selected: Int, count: Int): Float {
        if (count <= 0 || !fraction.isFinite()) return 0f
        val clamped = fraction.coerceIn(0f, (count - 1).toFloat())
        val over = fraction - clamped
        // (`0f - x`, not `-x`: at rest this is a plain zero, never negative zero.)
        return 0f - (clamped - selected).coerceIn(-1f, 1f) - over.coerceIn(-1f, 1f) * 0.25f
    }
}
