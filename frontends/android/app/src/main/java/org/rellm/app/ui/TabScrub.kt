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

    /** Where each tab is on screen (start x and width, in the window), as the bar last laid it out -- what the finger is matched against. Not state: only the gesture reads it. */
    internal val slots = HashMap<Int, Pair<Float, Float>>()

    /** The bar's left edge in the window, so a touch (relative to the bar) can be compared with [slots]. */
    internal var stripLeft = 0f
}

/**
 * Dragging along the bottom tab bar to change tabs (the iOS app's `tabScrub`): press, hold ~0.16 s, then slide. The page leans with the finger
 * ([TabPageDrag], as under a sideways swipe), the bar's highlight hops to the tab under the finger -- matched against where the tabs were actually
 * laid out ([TabScrubState.slots]), whatever their widths, the gaps between them, which tab is selected or which way the bar runs -- and on release
 * the page lands on the tab the finger is over (a flick carries a little further). A hold that never leaves its tab is a tap on it, since the hold
 * has already taken the touch from the tab's own click. The short hold is what keeps the bar's own scrolling (it scrolls when there are more tabs
 * than fit): a quick drag is still a scroll, and once the hold is recognised the gesture takes every later event first, so the strip never scrolls
 * under the finger.
 */
@Composable
internal fun Modifier.tabScrub(scrub: TabScrubState, drag: TabPageDrag, count: Int, enabled: Boolean, stripCount: Int = count): Modifier {
    if (!enabled || count < 2) return this
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    val density = LocalDensity.current
    val pageWidth = LocalConfiguration.current.screenWidthDp * density.density
    return pointerInput(count, pageWidth) {
        // A tab scrolled out of the strip mustn't claim the finger over what is beside it (the browser's button, tab `stripCount`).
        fun slots() = List(count) { index ->
            scrub.slots[index]?.let { (start, width) ->
                if (index >= stripCount || stripCount == count) return@let start..(start + width)
                val from = maxOf(start, scrub.stripLeft)
                val to = minOf(start + width, scrub.stripLeft + size.width)
                if (to > from) from..to else null
            }
        }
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

            val selected = nav.selectedTab
            val startTab = TabScrub.tabAt(scrub.stripLeft + down.position.x, slots()) ?: selected
            scrub.isScrubbing = true
            scrub.preview = startTab
            val velocity = VelocityTracker()
            var moved = false
            var x = scrub.stripLeft + down.position.x
            var lifted = false
            try {
                while (true) {
                    val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id } ?: break
                    change.consume()
                    velocity.addPointerInputChange(change)
                    x = scrub.stripLeft + change.position.x
                    val hovered = TabScrub.tabAt(x, slots()) ?: selected
                    // The hold alone is no scrub: it starts once the finger has left the tab it came down on (and only then does the page lean or the bar buzz).
                    if (!moved && hovered != startTab) { moved = true; haptic.performHapticFeedback(HapticFeedbackType.LongPress) }
                    if (moved) {
                        scope.launch { drag.offset.snapTo(TabScrub.lean(TabScrub.fractionAt(x, slots()), selected, count) * pageWidth * 0.35f) }
                        if (hovered != scrub.preview) { haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove); scrub.preview = hovered }
                    }
                    if (!change.pressed) { lifted = true; break }
                }
                if (lifted) {
                    // A flick carries a little further than where the finger lifted; a hold that never left its tab selects that tab.
                    val target = if (moved) TabScrub.tabAt(x + velocity.calculateVelocity().x * TabScrub.FLICK_SECONDS, slots()) ?: startTab else startTab
                    // (The highlight stays on the target until the selection has changed, so it never falls back to the old tab in between.)
                    scrub.preview = target
                    if (target != selected && nav.selectedTab == selected) nav.select(target)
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
