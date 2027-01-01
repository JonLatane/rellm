package org.rellm.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import org.rellm.core.feed.ServerFailureItem
import org.rellm.core.feed.ServerFailuresListing

/** The panics and errors a server recorded, for an admin: the counterpart of the web app's Status tab (`ServerStatusTab.elm`). */
@Composable
internal fun ServerStatus(read: suspend () -> ServerFailuresListing) {
    var listing by remember { mutableStateOf<ServerFailuresListing?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var loading by remember { mutableStateOf(true) }
    var tries by remember { mutableIntStateOf(0) }
    LaunchedEffect(tries) {
        loading = true
        try { listing = read(); error = null } catch (e: CancellationException) { throw e } catch (e: Exception) { error = writeFailure(e) }
        loading = false
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text("Status", Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        TextButton({ tries++ }, enabled = !loading) { Text("Refresh") }
    }
    Text("Panics and errors this server recorded in the last 30 days.", color = LocalAppTheme.current.muted, fontSize = 13.sp)
    error?.let { ErrorLine(it) }
    val shown = listing
    if (shown == null) { if (loading) Loading(); return }
    if (shown.failures.isEmpty()) Text("No panics or errors.")
    for (failure in shown.failures) FailureRow(failure)
    if (shown.hasMore) Text("Only the latest ${shown.failures.size} are shown.", color = LocalAppTheme.current.muted, fontSize = 13.sp)
}

@Composable
private fun FailureRow(failure: ServerFailureItem) {
    Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(failure.kindLabel, color = if (failure.isPanic) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface, fontWeight = FontWeight.Bold, fontSize = 14.sp)
            Text(failure.title, fontSize = 14.sp)
        }
        SelectionContainer { Text(failure.message, fontFamily = FontFamily.Monospace, fontSize = 13.sp) }
        val details = listOfNotNull(
            failure.occurrencesLabel,
            failure.lastAt?.let { "Last: ${formatDateTime(it)}" },
            failure.firstAt?.takeIf { failure.occurrences > 1 }?.let { "First: ${formatDateTime(it)}" },
            failure.location.ifEmpty { null },
            failure.serverVersion.ifEmpty { null }?.let { "v$it" },
        )
        Text(details.joinToString(" · "), color = LocalAppTheme.current.muted, fontSize = 12.sp)
    }
    HorizontalDivider()
}
