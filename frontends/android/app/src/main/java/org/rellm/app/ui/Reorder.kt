package org.rellm.app.ui

import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.foundation.border
import androidx.compose.ui.graphics.Color
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.unit.dp

/**
 * Lift-and-drop reordering (the Android counterpart of iOS's `ReorderDrag` and the web app's drag): long-press an item and drag it
 * onto another; the item dropped on takes its place. The arrows on each item do the same one step at a time. Positions are measured
 * in the window, so the same state serves a row of chips and a column of accounts.
 */
class ReorderState {
    internal val bounds = HashMap<String, Rect>()
    var dragging by mutableStateOf<String?>(null)
        internal set
    var target by mutableStateOf<String?>(null)
        internal set
    var offset by mutableStateOf(Offset.Zero)
        internal set

    internal fun keyAt(point: Offset, except: String): String? = bounds.entries.firstOrNull { it.key != except && it.value.contains(point) }?.key
}

@Composable
fun rememberReorderState() = remember { ReorderState() }

/** Marks an item as reorderable: [fixed] ones can't be lifted (the app's own server stays first) but can still be dropped on. */
fun Modifier.reorderable(state: ReorderState, key: String, fixed: Boolean = false, onDrop: (dragged: String, onto: String) -> Unit): Modifier = composed {
    val haptic = LocalHapticFeedback.current
    var dropTarget by remember { mutableStateOf(false) }
    this
        .onGloballyPositioned { state.bounds[key] = it.boundsInRoot() }
        .graphicsLayer {
            if (state.dragging == key) { translationX = state.offset.x; translationY = state.offset.y; scaleX = 1.04f; scaleY = 1.04f; shadowElevation = 12f }
        }
        .alpha(if (state.dragging == key) 0.92f else 1f)
        .then(if (state.target == key) Modifier.border(2.dp, Color(0xFF3B82F6), RoundedCornerShape(10.dp)) else Modifier)
        .then(
            if (fixed) Modifier else Modifier.pointerInput(key) {
                detectDragGesturesAfterLongPress(
                    onDragStart = { state.dragging = key; state.offset = Offset.Zero; haptic.performHapticFeedback(HapticFeedbackType.LongPress) },
                    onDrag = { change, amount ->
                        change.consume()
                        state.offset += amount
                        val here = state.bounds[key]?.center?.plus(state.offset)
                        state.target = here?.let { state.keyAt(it, key) }
                    },
                    onDragEnd = {
                        val onto = state.target
                        state.dragging = null; state.target = null; state.offset = Offset.Zero
                        if (onto != null) onDrop(key, onto)
                    },
                    onDragCancel = { state.dragging = null; state.target = null; state.offset = Offset.Zero },
                )
            },
        )
}
