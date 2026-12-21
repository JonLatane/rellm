package org.rellm.core.feed

import kotlin.math.roundToInt

/**
 * The arithmetic of dragging along the tab bar to change tabs -- press, hold a moment, then slide (iOS's `TabScrub`): the finger's distance becomes a
 * fractional tab index (by the tabs' measured places, [fractionAt]), the bar highlights the tab under the finger ([tabAt]), and on release the pages land on
 * that tab. The gesture itself is `Modifier.tabScrub` in the app.
 */
object TabScrub {
    /** How long a touch is held before the drag takes over (long enough that a scroll of the bar, which starts moving at once, never counts). */
    const val HOLD_MILLIS = 160L

    /** How much further a flick carries than where the finger lifted (seconds of its velocity). */
    const val FLICK_SECONDS = 0.075f

    /**
     * The tab under [x] (in whatever coordinates [slots] use: each tab's start..end along the bar, `null` for one not laid out yet, in tab order --
     * left to right in a left-to-right bar, the reverse in a mirrored one, which is why nothing here knows the direction). A finger in a gap or past
     * the bar's ends is over the tab whose edge is nearest; with no tab laid out there is none.
     */
    fun tabAt(x: Float, slots: List<ClosedFloatingPointRange<Float>?>): Int? {
        if (!x.isFinite()) return null
        var best: Int? = null
        var bestDistance = Float.MAX_VALUE
        slots.forEachIndexed { index, slot ->
            if (slot == null) return@forEachIndexed
            val distance = if (x < slot.start) slot.start - x else if (x > slot.endInclusive) x - slot.endInclusive else 0f
            if (distance < bestDistance) { best = index; bestDistance = distance }
        }
        return best
    }

    /**
     * Where [x] is as a fractional tab index, by the tabs' own centers (tabs are different widths, and `SpaceEvenly` leaves gaps, so a fixed number of
     * pixels per tab would drift from what is drawn): halfway between two neighbors' centers is `.5`, and past the ends it continues at the end
     * pair's spacing. 0 when no tab (or only one) is laid out.
     */
    fun fractionAt(x: Float, slots: List<ClosedFloatingPointRange<Float>?>): Float {
        val centers = slots.mapIndexedNotNull { index, slot -> slot?.let { index to (it.start + it.endInclusive) / 2f } }
        if (!x.isFinite() || centers.isEmpty()) return 0f
        if (centers.size == 1) return centers[0].first.toFloat()
        fun along(a: Pair<Int, Float>, b: Pair<Int, Float>): Float =
            if (b.second == a.second) a.first.toFloat() else a.first + (b.first - a.first) * (x - a.second) / (b.second - a.second)
        val first = centers[0]; val second = centers[1]
        if ((x - first.second) * (second.second - first.second) <= 0f) return along(first, second)
        val last = centers[centers.lastIndex]; val beforeLast = centers[centers.lastIndex - 1]
        if ((x - last.second) * (last.second - beforeLast.second) >= 0f) return along(beforeLast, last)
        for (i in 0 until centers.lastIndex) {
            val a = centers[i]; val b = centers[i + 1]
            if ((x - a.second) * (x - b.second) <= 0f) return along(a, b)
        }
        return along(beforeLast, last)
    }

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
