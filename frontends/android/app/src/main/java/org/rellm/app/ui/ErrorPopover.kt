package org.rellm.app.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

// What a server refused, in a card at the top right of the page (under the app bar) wherever the page is scrolled to -- the iOS app's
// `ErrorPopover.swift`. The composable that asked says what went wrong ([ReportError]); the page, panel or full-screen dialog it is in shows it
// ([ErrorHost]). A dialog without a host of its own must not report: the card would be drawn on the page behind it.

/** The error a page is showing: the latest one reported on it. */
class ErrorNotices {
    /** [owner]: whose it is -- only that composable's own next try clears it. */
    class Notice(val owner: Any, val message: String, val retry: (() -> Unit)?, val onDismiss: () -> Unit)

    var current by mutableStateOf<Notice?>(null)
        private set

    fun report(notice: Notice) { current = notice }
    fun clear(owner: Any) { if (current?.owner === owner) current = null }
    fun dismiss() { current?.let { current = null; it.onDismiss() } }
}

private val LocalErrorNotices = staticCompositionLocalOf<ErrorNotices?> { null }

/** Shows, over [content]'s top right corner, the errors reported inside it. [card]: what the card keeps clear of there (a full-screen dialog's status bar). */
@Composable
fun ErrorHost(modifier: Modifier = Modifier, card: Modifier = Modifier, content: @Composable () -> Unit) {
    val notices = remember { ErrorNotices() }
    // (The content is measured as if this box weren't here, and the card's layer takes the size it comes to.)
    Box(modifier, propagateMinConstraints = true) {
        CompositionLocalProvider(LocalErrorNotices provides notices, content = content)
        val notice = notices.current
        // (What it said is kept while it leaves.)
        var shown by remember { mutableStateOf<ErrorNotices.Notice?>(null) }
        LaunchedEffect(notice) { if (notice != null) shown = notice }
        Box(Modifier.matchParentSize(), Alignment.TopEnd) {
            AnimatedVisibility(
                notice != null, card.padding(12.dp),
                enter = fadeIn() + slideInVertically { -it / 2 }, exit = fadeOut() + slideOutVertically { -it / 2 },
            ) { (notice ?: shown)?.let { ErrorCard(it, notices::dismiss) } }
        }
    }
}

/**
 * Shows [message] in the page's error card while it is set, and takes it away once it is cleared -- so each try must clear it first. [onDismiss] (the
 * card was closed, or its Try Again tapped) should clear it too.
 */
@Composable
fun ReportError(message: String?, retry: (() -> Unit)? = null, onDismiss: () -> Unit) {
    val notices = LocalErrorNotices.current ?: return
    val owner = remember { Any() }
    LaunchedEffect(notices, message) { if (message != null) notices.report(ErrorNotices.Notice(owner, message, retry, onDismiss)) else notices.clear(owner) }
}

@Composable
private fun ErrorCard(notice: ErrorNotices.Notice, dismiss: () -> Unit) {
    Card(
        Modifier.widthIn(max = 340.dp).semantics { liveRegion = LiveRegionMode.Assertive },
        shape = RoundedCornerShape(18.dp), elevation = CardDefaults.cardElevation(defaultElevation = 6.dp),
    ) {
        Row(Modifier.padding(start = 14.dp, top = 4.dp, bottom = 4.dp, end = 2.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(Icons.Filled.Warning, null, tint = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 12.dp).size(20.dp))
            Column(Modifier.weight(1f, fill = false).padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(notice.message, fontSize = 14.sp)
                notice.retry?.let { retry -> OutlinedButton({ dismiss(); retry() }) { Text("Try Again") } }
            }
            IconButton(dismiss) { Icon(Icons.Filled.Clear, "Dismiss", modifier = Modifier.size(16.dp)) }
        }
    }
}
