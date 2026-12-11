package org.rellm.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import org.rellm.core.feed.EventCalendar
import org.rellm.core.feed.ExportLinks
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.RellmDataSource
import java.time.format.DateTimeFormatter

/** One event: its description, each occasion with RSVP buttons and attendees, and "Add to Calendar". */
@Composable
fun EventDetailPage(host: String, eventId: String) {
    val model = LocalModel.current
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    val book by model.accounts.bookFlow.collectAsState()
    val account = book.activeRellmAccount(host)
    val data = remember(host, account?.id) { model.dataSource(host) }
    var detail by remember(host, eventId) { mutableStateOf<RellmDataSource.EventDetail?>(null) }
    var failure by remember(host, eventId) { mutableStateOf<String?>(null) }
    var missing by remember(host, eventId) { mutableStateOf(false) }
    var viewer by remember(host) { mutableStateOf<RellmDataSource.Viewer?>(null) }
    var refreshing by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    val calendar = remember { EventCalendar() }

    suspend fun load() {
        try {
            val loaded = data.eventDetail(eventId)
            if (loaded == null) missing = true else { detail = loaded; failure = null }
        } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { if (detail == null) failure = FeedFailure.message(e) }
    }
    LaunchedEffect(host, eventId, account?.id) { load() }
    LaunchedEffect(account?.id) { viewer = if (account != null) runCatching { data.viewer() }.getOrNull() else null }

    val d = detail
    when {
        d != null -> PullToRefreshBox(refreshing, { scope.launch { refreshing = true; load(); refreshing = false } }, Modifier.fillMaxSize()) {
            LazyColumn(Modifier.fillMaxSize()) {
                item("event") { SourceCard(d.post.source) { _ -> PostBody(d.post, Int.MAX_VALUE, showActions = false) } }
                item("occasions") {
                    Column(Modifier.padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        for (occasion in d.occasions) OccasionCard(d, occasion, calendar, data, account != null, viewer) { scope.launch { load() } }
                    }
                }
                item("actions") {
                    Row(Modifier.fillMaxWidth().padding(12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        AddToCalendar(host, d)
                        if (viewer?.canEdit(d.editable.authorId) == true) OutlinedButton(onClick = { deleting = true }) { Icon(Icons.Filled.Delete, null); Text(" Delete") }
                    }
                }
                item("end") { Box(Modifier.padding(40.dp)) }
            }
        }
        missing -> EmptyState("Event not found", "It may have been deleted, or you may not have access to it.")
        failure != null -> ErrorLine(failure!!, onRetry = { failure = null; scope.launch { load() } })
        else -> Loading()
    }
    if (deleting && d != null) AlertDialog(
        onDismissRequest = { deleting = false }, title = { Text("Delete this event?") }, text = { Text("This can't be undone.") },
        confirmButton = { TextButton(onClick = { deleting = false; scope.launch { runCatching { data.deleteEvent(d.id) }; nav.pop() } }) { Text("Delete") } },
        dismissButton = { TextButton(onClick = { deleting = false }) { Text("Cancel") } },
    )
}

@Composable
private fun OccasionCard(
    detail: RellmDataSource.EventDetail, occasion: RellmDataSource.OccasionDetail, calendar: EventCalendar, data: RellmDataSource, signedIn: Boolean,
    viewer: RellmDataSource.Viewer?, onChanged: () -> Unit,
) {
    val theme = LocalAppTheme.current
    val scope = rememberCoroutineScope()
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var attendees by remember { mutableStateOf<RellmDataSource.RsvpSummary?>(null) }
    val allows = occasion.allowsRsvps ?: detail.allowsRsvps
    val day = DateTimeFormatter.ofPattern("EEEE, MMMM d, yyyy").format(calendar.dayOf(occasion.startsAt))
    val pseudo = remember(occasion) { org.rellm.core.feed.FeedEvent(occasion.id, detail.id, occasion.id, occasion.post.source, occasion.post.author, "", emptyList(), occasion.startsAt, occasion.endsAt, occasion.timeZoneId) }
    Column(
        Modifier.fillMaxWidth().border(1.dp, theme.cardBorder, MaterialTheme.shapes.large).background(theme.cardWash, MaterialTheme.shapes.large).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(day, fontWeight = FontWeight.SemiBold)
        Text(calendar.timeRange(pseudo), color = theme.tint)
        if (occasion.location.isNotBlank()) Text("📍︎ ${occasion.location}", color = theme.muted, fontSize = 14.sp)
        Text("${occasion.goingAttendees} going · ${occasion.interestedAttendees} interested", color = theme.muted, fontSize = 13.sp)
        if (allows) {
            if (signedIn) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (choice in RellmDataSource.RsvpChoice.entries) {
                        FilterChip(
                            selected = occasion.myRsvp?.choice == choice, enabled = !busy, label = { Text(choice.label) },
                            onClick = {
                                busy = true; error = null
                                scope.launch {
                                    try {
                                        if (occasion.myRsvp?.choice == choice) data.deleteRsvp(occasion.myRsvp!!) else data.setRsvp(occasion.id, occasion.myRsvp, choice)
                                        onChanged()
                                    } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { error = writeFailure(e) }
                                    busy = false
                                }
                            },
                        )
                    }
                }
            } else Text("Sign in to RSVP.", color = theme.muted, fontSize = 13.sp)
        }
        error?.let { Text(it, color = MaterialTheme.colorScheme.error, fontSize = 13.sp) }
        TextButton(onClick = {
            scope.launch { attendees = if (attendees == null) runCatching { data.rsvps(occasion.id) }.getOrNull() else null }
        }) { Text(if (attendees == null) "Show attendees" else "Hide attendees") }
        attendees?.let { summary ->
            if (summary.items.isEmpty()) Text("No RSVPs yet.", color = theme.muted)
            for (item in summary.items.filter { it.choice != null }) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Avatar(item.avatarUrl, item.name, 28.dp)
                    Text(item.name, Modifier.weight(1f))
                    Text(item.choice!!.label, color = theme.muted, fontSize = 13.sp)
                }
            }
        }
    }
}

@Composable
private fun AddToCalendar(host: String, detail: RellmDataSource.EventDetail) {
    var open by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val nav = LocalNav.current
    Box {
        OutlinedButton(onClick = { open = true }) { Icon(Icons.Filled.CalendarMonth, null); Text(" Add to Calendar") }
        DropdownMenu(open, { open = false }) {
            ExportLinks.eventCalendar(host, detail.id)?.let { ics ->
                DropdownMenuItem(text = { Text("All dates (.ics)") }, onClick = { open = false; nav.externalLink = ics })
            }
            for (occasion in detail.occasions.take(6)) {
                val label = DateTimeFormatter.ofPattern("MMM d").format(java.time.LocalDate.ofInstant(occasion.startsAt, java.time.ZoneId.systemDefault()))
                DropdownMenuItem(text = { Text("Google Calendar — $label") }, onClick = {
                    open = false
                    nav.externalLink = ExportLinks.googleCalendar(detail.post.title ?: "Event", detail.post.content.joinToString("\n") { it.plainText }, detail.permalink, occasion.startsAt, occasion.endsAt, occasion.location)
                })
            }
        }
    }
}
