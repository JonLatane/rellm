package org.rellm.app.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Dp
import org.rellm.core.feed.LeavingRows

private class AnimatedRow<T>(val key: String, val row: T, val visible: MutableTransitionState<Boolean>)

/** Remembers the rows last shown, so that those gone since can still be drawn while they leave. */
private class AnimatedRowList<T> {
    private var rows: List<AnimatedRow<T>>? = null

    fun show(now: List<T>, keyOf: (T) -> String): List<AnimatedRow<T>> {
        val before = rows
        // (Those that have finished leaving are dropped here.)
        val kept = before.orEmpty().filter { it.visible.targetState || it.visible.currentState }.associateBy { it.key }
        val current = now.associateBy(keyOf)
        val merged = LeavingRows.merge(kept.keys.toList(), now.map(keyOf)).map { id ->
            // The rows the list opens with are simply there; later ones grow in.
            val visible = kept[id]?.visible ?: MutableTransitionState(before == null)
            visible.targetState = id in current
            AnimatedRow(id, current[id] ?: kept.getValue(id).row, visible)
        }
        rows = merged
        return merged
    }
}

/**
 * A short list (one inside a scrolling column, where a lazy list can't be) whose rows grow and fade in, and collapse and fade out in their
 * place, showing what they last had, once they are gone from [rows]. [spacing] is below each row, so it goes with it.
 */
@Composable
fun <T> AnimatedRows(rows: List<T>, keyOf: (T) -> String, spacing: Dp, content: @Composable (T) -> Unit) {
    val list = remember { AnimatedRowList<T>() }
    val shown = remember(rows) { list.show(rows, keyOf) }
    Column(Modifier.fillMaxWidth()) {
        for (row in shown) key(row.key) {
            AnimatedVisibility(row.visible, enter = fadeIn() + expandVertically(), exit = fadeOut() + shrinkVertically()) {
                Box(Modifier.fillMaxWidth().padding(bottom = spacing)) { content(row.row) }
            }
        }
    }
}
