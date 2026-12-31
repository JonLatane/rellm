package org.rellm.app.ui

import android.os.SystemClock
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.IntOffset
import kotlinx.coroutines.delay
import org.rellm.core.feed.Arrivals
import kotlin.math.roundToInt

/**
 * How a list's rows come, go and move, as the web app's `UI.Flip`: a row that was just loaded grows and fades in, one that is gone fades out,
 * and the rest slide to their new places. Each row takes
 * `Modifier.animateItem(null, arrivals.slide(), ArrivalState.fadeOut).arriving(arrivals, key)`. The rules are [Arrivals]' (core, tested).
 */
class ArrivalState internal constructor() {
    private val arrivals = Arrivals()
    internal var batch = 0
        private set
    private var change by mutableStateOf(Arrivals.Change.NONE)

    /** Rows are growing: how many of them are on the screen now says nothing about how far the reader has scrolled. */
    val growing: Boolean get() = change == Arrivals.Change.ARRIVED

    internal fun note(keys: List<String>) {
        val noted = arrivals.note(keys, SystemClock.uptimeMillis())
        if (noted != Arrivals.Change.NONE) { batch++; change = noted }
    }

    internal fun settled() { change = Arrivals.Change.NONE }

    internal fun entrance(key: String) = arrivals.entrance(key, SystemClock.uptimeMillis())

    /**
     * How the rows that stay get to their new places. While others grow, those push them along by themselves -- unless they open [inPlace]. At
     * any other time a row is where the list puts it: one that gets taller as its picture loads mustn't be overlapped by the next.
     */
    fun slide(inPlace: Boolean = false): FiniteAnimationSpec<IntOffset>? =
        if (change == Arrivals.Change.MOVED || (inPlace && growing)) tween(Arrivals.DURATION_MILLIS) else null

    companion object {
        val fadeOut: FiniteAnimationSpec<Float> = tween(Arrivals.DURATION_MILLIS)
    }
}

/** Follows the list of rows with these [keys]. Call it before the list has any (while it still says "Loading"), or the first ones won't animate. */
@Composable
fun rememberArrivals(keys: List<String>): ArrivalState {
    val state = remember { ArrivalState() }
    // (As the list is composed, not after: the rows made in this same pass ask how they come in. The same keys again change nothing.)
    state.note(keys)
    LaunchedEffect(state.batch) {
        delay(Arrivals.DURATION_MILLIS + 100L)
        state.settled()
    }
    return state
}

/** A row that was just loaded grows along [axis] and fades in; [inPlace], its room is kept from the start and only its picture opens. */
@Composable
fun Modifier.arriving(arrivals: ArrivalState, key: String, axis: Orientation = Orientation.Vertical, inPlace: Boolean = false): Modifier {
    val entrance = remember(key) { arrivals.entrance(key) }
    if (entrance == Arrivals.Entrance.NONE) return this
    val progress = remember(key) { Animatable(0f) }
    LaunchedEffect(key) { progress.animateTo(1f, tween(Arrivals.DURATION_MILLIS)) }
    val vertical = axis == Orientation.Vertical
    val grows = entrance == Arrivals.Entrance.GROW && !inPlace
    return this
        .graphicsLayer { alpha = progress.value; clip = progress.value < 1f }
        .layout { measurable, constraints ->
            val row = measurable.measure(constraints)
            val part = if (grows) progress.value else 1f
            layout(if (vertical) row.width else (row.width * part).roundToInt(), if (vertical) (row.height * part).roundToInt() else row.height) { row.place(0, 0) }
        }
        .drawWithContent {
            val part = progress.value
            if (grows || part >= 1f) drawContent()
            else clipRect(right = if (vertical) size.width else size.width * part, bottom = if (vertical) size.height * part else size.height) { this@drawWithContent.drawContent() }
        }
}
