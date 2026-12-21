package org.rellm.app.ui

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.input.pointer.util.addPointerInputChange
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import org.rellm.core.feed.TabScrub

/** What the bottom bar shows while a scrub is going: the tab under the finger (highlighted) and whether the bar is being scrubbed. */
@Stable
class TabScrubState {
    /** The tab the finger has reached while scrubbing (the bar highlights it); null at rest. */
    var preview by mutableStateOf<Int?>(null)
        internal set

    /** A scrub is in progress. */
    var isScrubbing by mutableStateOf(false)
        internal set
}

/**
 * Dragging along the bottom tab bar to change tabs (the iOS app's `tabScrub`): press, hold ~0.16 s, then slide. The page leans with the finger
 * ([TabPageDrag], as under a sideways swipe), the bar's highlight hops to the tab the finger has reached, and on release the page lands on the nearest
 * tab. The short hold is what keeps the bar's own scrolling (it scrolls when there are more tabs than fit): a quick drag is still a scroll, and once
 * the hold is recognised the gesture takes every later event first, so the strip never scrolls (nor a tab clicks) under the finger.
 */
@Composable
internal fun Modifier.tabScrub(scrub: TabScrubState, drag: TabPageDrag, count: Int, stripWidthPx: Int, enabled: Boolean): Modifier {
    if (!enabled || count < 2) return this
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    val density = LocalDensity.current
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val pageWidth = LocalConfiguration.current.screenWidthDp * density.density
    return pointerInput(count, rtl, stripWidthPx, pageWidth) {
        // A tab is about this wide and the gap beside it; when the bar scrolls, less, so every tab is within reach of the room it has.
        val pitch = minOf(68.dp.toPx(), stripWidthPx.toFloat() / count).coerceAtLeast(1f)
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            // Held still for the hold time? Lifting, moving off or losing the touch first means this was a tap or a scroll, left to the bar.
            val brokenOff = withTimeoutOrNull(TabScrub.HOLD_MILLIS) {
                var over = false
                while (!over) {
                    val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id }
                    over = change == null || !change.pressed || (change.position - down.position).getDistance() > viewConfiguration.touchSlop
                }
                true
            }
            if (brokenOff != null) return@awaitEachGesture

            val start = nav.selectedTab
            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
            scrub.isScrubbing = true
            scrub.preview = start
            val velocity = VelocityTracker()
            var moved = false
            var fraction = start.toFloat()
            var lifted = false
            try {
                while (true) {
                    val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id } ?: break
                    change.consume()
                    velocity.addPointerInputChange(change)
                    fraction = TabScrub.fraction(start, change.position.x - down.position.x, pitch, rtl)
                    if (!moved && kotlin.math.abs(fraction - start) >= TabScrub.MOVE_THRESHOLD) moved = true
                    if (moved) {
                        scope.launch { drag.offset.snapTo(TabScrub.lean(fraction, start, count) * pageWidth * 0.35f) }
                        val hovered = TabScrub.nearest(fraction, count)
                        if (hovered != scrub.preview) { haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove); scrub.preview = hovered }
                    }
                    if (!change.pressed) { lifted = true; break }
                }
                if (lifted && moved) {
                    // A flick carries a little further than where the finger lifted.
                    val flick = velocity.calculateVelocity().x * (if (rtl) -1f else 1f) * TabScrub.FLICK_SECONDS / pitch
                    val target = TabScrub.nearest(fraction + flick, count)
                    // (The highlight stays on the target until the selection has changed, so it never falls back to the old tab in between.)
                    scrub.preview = target
                    if (target != start && nav.selectedTab == start) nav.select(target)
                }
            } finally {
                // However it ended -- lifted, taken away, the bar left the screen -- the bar is a bar again and the page comes back.
                scrub.isScrubbing = false
                scrub.preview = null
                scope.launch { drag.offset.animateTo(0f, androidx.compose.animation.core.spring(stiffness = androidx.compose.animation.core.Spring.StiffnessMedium)) }
            }
        }
    }
}
