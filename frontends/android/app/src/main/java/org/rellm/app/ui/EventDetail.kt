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
import org.rellm.core.RpcException
import org.rellm.core.feed.EventCalendar
import org.rellm.core.feed.ExportLinks
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.RellmDataSource
import android.content.Intent
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.EventBusy
import androidx.compose.material.icons.filled.Groups
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.outlined.StarBorder
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextOverflow
import org.rellm.core.feed.Recurrence
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/**
 * One event: its description, a date picker for a series, the RSVP form and attendees, "Add to Calendar", and (for its owner) Manage.
 * [linkedOccasionId] is the date a link named (a web event link can be one occasion's own post): the page opens on it, once.
 * [preloaded] is the event a post page has just read for the same viewer, so it isn't asked for twice.
 */
@Composable
fun EventDetailPage(host: String, eventId: String, linkedOccasionId: String? = null, preloaded: RellmDataSource.EventDetail? = null) {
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
    var selected by remember(host, eventId) { mutableStateOf<String?>(null) }
    var rsvps by remember(host, eventId) { mutableStateOf<RellmDataSource.RsvpSummary?>(null) }
    var refreshing by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var actionError by remember { mutableStateOf<String?>(null) }
    var dialog by remember { mutableStateOf<ManageDialog?>(null) }
    val calendar = remember { EventCalendar() }

    suspend fun loadRsvps(id: String?) {
        val answer = if (id == null) null else runCatching { data.rsvps(id) }.getOrNull()
        // Answers can arrive out of order: only the date that is selected now may show its attendees.
        if (id == selected || id == null) rsvps = answer
    }
    var usedPreloaded by remember(host, eventId) { mutableStateOf(false) }
    // What this moderator last saw of an event, or a date, they moderated: once rejected it is no longer in the public listing, but they must
    // still be able to restore it. So a reload that no longer returns *that event* (or *that date*) keeps it here -- only what they moderated,
    // never a date someone deleted -- and only for the account that moderated it (a different account, or a signed-out reader, sees only what
    // the server says it may).
    var heldEvent by remember(host, eventId, account?.id) { mutableStateOf<RellmDataSource.EventDetail?>(null) }
    var heldDates by remember(host, eventId, account?.id) { mutableStateOf<Map<String, RellmDataSource.OccasionDetail>>(emptyMap()) }
    // Whether the *series* was moderated (so all of heldEvent's dates are kept), as against only some dates -- then heldEvent is just the header
    // the held dates are shown under, once the server has no visible date left to build the page from.
    var heldSeries by remember(host, eventId, account?.id) { mutableStateOf(false) }
    suspend fun load() {
        try {
            // (The link's ID may name one occasion's post; once the event is known, it is asked for by its own ID.)
            val handedOver = if (!usedPreloaded) preloaded else null
            usedPreloaded = true
            // `GetEvents` answers NOT_FOUND (not an empty list) when no date is visible any more -- a rejected series, or its last visible date.
            val fetched = handedOver ?: try { data.eventDetail(detail?.id ?: eventId) } catch (e: RpcException) { if (e.code == RpcException.NOT_FOUND) null else throw e }
            val loaded = if (fetched == null) heldEvent?.let { base ->
                // Not listed any more: the series as it was (rejected), or its header with the dates that were rejected (the last visible one).
                val dates = if (heldSeries) base.occasions else heldDates.values.sortedBy { it.startsAt }
                if (dates.isEmpty()) null else base.copy(occasions = dates)
            } else {
                // Back in the listing (restored, or never hidden): nothing to hold any more.
                heldEvent = null; heldSeries = false
                val present = fetched.occasions.map { it.id }.toSet()
                heldDates = heldDates.filterKeys { it !in present }
                if (heldDates.isEmpty()) fetched else fetched.copy(occasions = (fetched.occasions + heldDates.values).sortedBy { it.startsAt })
            }
            if (loaded == null) { missing = true; detail = null } else {
                detail = loaded; failure = null; missing = false
                if (selected == null || loaded.occasions.none { it.id == selected }) {
                    // The date the link names (an occasion's own post ID, or its ID), else the next one that hasn't ended, else the first.
                    val wanted = linkedOccasionId ?: eventId
                    val named = if (selected == null) loaded.occasions.firstOrNull { it.post.sourceId == wanted || it.id == wanted } else null
                    val now = java.time.Instant.now()
                    selected = (named ?: loaded.occasions.firstOrNull { it.endsAt >= now } ?: loaded.occasions.firstOrNull())?.id
                }
                loadRsvps(selected)
            }
        } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { if (detail == null) failure = FeedFailure.message(e) }
    }
    /** Runs a write as the signed-in account; true when it went through (the page then reloads). */
    suspend fun act(work: suspend (RellmDataSource) -> Unit): Boolean {
        if (account == null) { actionError = "Sign in to do that."; return false }
        busy = true; actionError = null
        return try { work(data); model.contentChanged(); load(); true } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { actionError = writeFailure(e); false } finally { busy = false }
    }
    LaunchedEffect(host, eventId, account?.id) { load() }
    LaunchedEffect(account?.id) { viewer = if (account != null) runCatching { data.viewer() }.getOrNull() else null }

    val d = detail
    val occasion = d?.occasions?.firstOrNull { it.id == selected } ?: d?.occasions?.firstOrNull()
    val canEdit = d != null && viewer?.canEdit(d.editable.authorId) == true
    // A moderator who isn't the author (or an admin) can't manage the event, but can still moderate its post -- as on the post page this one replaced.
    val canModerate = d != null && viewer != null && (viewer!!.can(rellm.Permissions.Permission.MODERATE_POSTS) || viewer!!.can(rellm.Permissions.Permission.MODERATE_EVENTS))
    when {
        d != null -> PullToRefreshBox(refreshing, { scope.launch { refreshing = true; load(); refreshing = false } }, Modifier.fillMaxSize()) {
            LazyColumn(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                item("event") { SourceCard(d.post.source) { _ -> PostBody(d.post, Int.MAX_VALUE, showActions = false) } }
                item("links") { EventLinks(host, d, occasion, Modifier.padding(horizontal = 12.dp)) }
                if (d.occasions.size > 1) item("picker") {
                    Column(Modifier.padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text("${d.occasions.size} occasions", fontWeight = FontWeight.SemiBold)
                        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            items(d.occasions, key = { it.id }) { o ->
                                FilterChip(
                                    selected = o.id == occasion?.id, label = { Text(occasionChip(o)) },
                                    onClick = { selected = o.id; rsvps = null; scope.launch { loadRsvps(o.id) } },
                                )
                            }
                        }
                    }
                }
                if (occasion != null) item("when") { WhenSection(occasion, Modifier.padding(horizontal = 12.dp)) }
                // What the organizer wrote for this one date (its own post), when it has its own and says something: not the series post again
                // (an occasion without a post of its own stands in with the event's).
                occasion?.post?.takeIf { own -> own.sourceId != d.post.sourceId && (!own.title.isNullOrBlank() || own.content.isNotEmpty() || own.media.isNotEmpty()) }?.let { own ->
                    item("occasion-post") { SourceCard(own.source) { _ -> PostBody(own, Int.MAX_VALUE, showActions = false) } }
                }
                if (occasion != null && d.rsvpsOpen(occasion)) item("rsvp") {
                    RsvpSection(
                        d, occasion, rsvps, signedIn = account != null, busy = busy, error = actionError,
                        onSignIn = { nav.open(Panel.ACCOUNTS) },
                        onAnswer = { choice, guests, note -> scope.launch { act { it.setRsvp(occasion.id, occasion.myRsvp, choice, guests, privateNote = note) } } },
                        onRemove = { occasion.myRsvp?.let { mine -> scope.launch { act { it.deleteRsvp(mine) } } } },
                        modifier = Modifier.padding(horizontal = 12.dp),
                    )
                }
                if (canEdit) item("manage") {
                    ManageSection(d, occasion, busy, { dialog = it }, Modifier.padding(horizontal = 12.dp))
                    actionError?.let { ErrorLine(it) }
                }
                if (canModerate) item("moderate") {
                    Column(Modifier.padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        ModerationMenu("Moderate Event") { status ->
                            val (before, beforeSeries) = heldEvent to heldSeries
                            heldEvent = d; heldSeries = true
                            scope.launch { if (!act { it.moderate(d.id, status) }) { heldEvent = before; heldSeries = beforeSeries } }
                        }
                        // A date has its own post, moderated apart from its series' (`query_visible_events!` filters on it).
                        occasion?.let { held ->
                            held.post.takeIf { own -> own.sourceId != d.post.sourceId }?.let { own ->
                                ModerationMenu("Moderate This Date") { status ->
                                    val (beforeEvent, beforeDates) = heldEvent to heldDates
                                    heldEvent = heldEvent ?: d
                                    heldDates = heldDates + (held.id to held)
                                    scope.launch { if (!act { it.moderate(own.sourceId, status) }) { heldEvent = beforeEvent; heldDates = beforeDates } }
                                }
                            }
                        }
                        actionError?.let { ErrorLine(it) }
                    }
                }
                item("end") { Box(Modifier.padding(40.dp)) }
            }
        }
        missing -> EmptyState("This event isn't available", "It may have been deleted, or you may not be allowed to see it.")
        failure != null -> ErrorLine(failure!!, onRetry = { failure = null; scope.launch { load() } })
        else -> Loading()
    }

    if (d != null) when (val open = dialog) {
        ManageDialog.EditEvent -> PostEditDialog(d.editable, "Edit event", onDismiss = { dialog = null }) { edited ->
            data.updatePost(edited); model.contentChanged(); dialog = null; load()
        }
        ManageDialog.TimeAndPlace -> if (occasion != null) OccasionEditDialog(
            occasion, error = actionError, onDismiss = { dialog = null; actionError = null },
        ) { start, end, zone, location ->
            if (act { it.updateOccasion(d.id, occasion.id, start, end, zone, location) }) { dialog = null }
        }
        ManageDialog.RsvpSettings -> RsvpSettingsDialog(d, actionError, { dialog = null; actionError = null }) { allows, anonymous, max ->
            if (act { it.updateEventDetails(d.id, allows, anonymous, max) }) dialog = null
        }
        ManageDialog.AddMore -> AddOccasionsDialog(actionError, { dialog = null; actionError = null }) { count, every ->
            if (act { it.addOccasions(d, count, every) }) { dialog = null }
        }
        ManageDialog.DeleteOccasion -> AlertDialog(
            onDismissRequest = { dialog = null }, title = { Text("Delete this occasion?") }, text = { Text("The event's other occasions stay.") },
            confirmButton = {
                TextButton(onClick = {
                    dialog = null
                    occasion?.let { o ->
                        // Forgotten (as a held date and from the held series) before the write, whose reload would otherwise bring this date back; kept again if it fails.
                        val (beforeEvent, beforeDates) = heldEvent to heldDates
                        heldDates = heldDates - o.id
                        heldEvent = heldEvent?.let { base -> base.copy(occasions = base.occasions.filter { it.id != o.id }) }
                        scope.launch { if (act { it.deleteOccasion(o.id, d) }) selected = null else { heldEvent = beforeEvent; heldDates = beforeDates } }
                    }
                }) { Text("Delete Occasion") }
            },
            dismissButton = { TextButton(onClick = { dialog = null }) { Text("Cancel") } },
        )
        ManageDialog.DeleteEvent -> AlertDialog(
            onDismissRequest = { dialog = null }, title = { Text("Delete this event?") }, text = { Text("All of its occasions and RSVPs go too. This can't be undone.") },
            confirmButton = {
                TextButton(onClick = { dialog = null; scope.launch { if (act { it.deleteEvent(d.id) }) { nav.pop() } } }) { Text("Delete Event") }
            },
            dismissButton = { TextButton(onClick = { dialog = null }) { Text("Cancel") } },
        )
        null -> {}
    }
}

/** A button opening the four moderation statuses (what a moderator may set on a post). */
@Composable
private fun ModerationMenu(label: String, onPick: (rellm.VisibilityModeration.Moderation) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        OutlinedButton(onClick = { open = true }) { Text(label) }
        DropdownMenu(open, { open = false }) {
            for ((name, status) in listOf(
                "Unmoderated" to rellm.VisibilityModeration.Moderation.UNMODERATED, "Pending" to rellm.VisibilityModeration.Moderation.PENDING,
                "Approved" to rellm.VisibilityModeration.Moderation.APPROVED, "Rejected" to rellm.VisibilityModeration.Moderation.REJECTED,
            )) DropdownMenuItem(text = { Text(name) }, onClick = { open = false; onPick(status) })
        }
    }
}

private enum class ManageDialog { EditEvent, TimeAndPlace, RsvpSettings, AddMore, DeleteOccasion, DeleteEvent }

/** "Mar 9, 9:00 AM", in the zone the event happens in. */
private fun occasionChip(o: RellmDataSource.OccasionDetail): String =
    DateTimeFormatter.ofPattern("MMM d, h:mm a").format(o.startsAt.atZone(zoneOf(o.timeZoneId)))

private fun zoneOf(id: String?): ZoneId = id?.let { runCatching { ZoneId.of(it) }.getOrNull() } ?: ZoneId.systemDefault()

/** "Sat, Mar 9, 9:00 AM – 10:30 AM" in the zone the event happens in. */
private fun occasionRange(o: RellmDataSource.OccasionDetail): String {
    val zone = zoneOf(o.timeZoneId)
    val day = DateTimeFormatter.ofPattern("EEE, MMM d, yyyy, h:mm a")
    val timeOnly = DateTimeFormatter.ofPattern("h:mm a")
    val start = o.startsAt.atZone(zone)
    val end = o.endsAt.atZone(zone)
    return if (start.toLocalDate() == end.toLocalDate()) "${day.format(start)} – ${timeOnly.format(end)}" else "${day.format(start)} – ${day.format(end)}"
}

@Composable
private fun WhenSection(occasion: RellmDataSource.OccasionDetail, modifier: Modifier = Modifier) {
    val theme = LocalAppTheme.current
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text("🕒︎ ${occasionRange(occasion)}", fontWeight = FontWeight.SemiBold)
        if (occasion.location.isNotBlank()) Text("📍︎ ${occasion.location}")
        occasion.timeZoneId?.let { Text(it, color = theme.muted, fontSize = 12.sp) }
        if (occasion.goingAttendees + occasion.interestedAttendees > 0) {
            Text("${occasion.goingAttendees} going · ${occasion.interestedAttendees} interested", color = theme.muted, fontSize = 14.sp)
        }
    }
}

/** Star, share, open in the browser and add to a calendar. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun EventLinks(host: String, detail: RellmDataSource.EventDetail, occasion: RellmDataSource.OccasionDetail?, modifier: Modifier = Modifier) {
    val model = LocalModel.current
    val nav = LocalNav.current
    val context = LocalContext.current
    val starred = model.stars.isStarred(detail.post)
    FlowRow(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        // The link is the shown date's own (`/event/<occasion post id>`, which the web app opens on that date), even when this reader sees only one date: the
        // recipient may see more, and the series' own link would let their app pick another.
        val shareLink = detail.permalink?.let { link ->
            val own = occasion?.post?.sourceId
            if (own != null && own != detail.post.sourceId) link.replace(Regex("/event/[^/?#]+"), "/event/$own") else link
        }
        shareLink?.let { link ->
            OutlinedButton(onClick = { context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, link), null)) }) {
                Icon(Icons.Filled.Share, null, Modifier.size(18.dp)); Text(" Share")
            }
            OutlinedButton(onClick = { nav.externalLink = link }) { Icon(Icons.AutoMirrored.Filled.OpenInNew, null, Modifier.size(18.dp)); Text(" Open in Browser") }
        }
        OutlinedButton(onClick = { model.stars.toggle(detail.post); model.refreshStarBadges() }) {
            Icon(if (starred) Icons.Filled.Star else Icons.Outlined.StarBorder, null, Modifier.size(18.dp), tint = if (starred) Color(0xFFE5A100) else LocalContentColor.current)
            Text(if (starred) " Starred" else " Star")
        }
        AddToCalendar(host, detail, occasion)
    }
}

/** Going / interested, the reader's own answer, guests and note, and the people who answered. */
@Composable
private fun RsvpSection(
    detail: RellmDataSource.EventDetail, occasion: RellmDataSource.OccasionDetail, summary: RellmDataSource.RsvpSummary?, signedIn: Boolean, busy: Boolean,
    error: String?, onSignIn: () -> Unit, onAnswer: (RellmDataSource.RsvpChoice, Int, String) -> Unit, onRemove: () -> Unit, modifier: Modifier = Modifier,
) {
    val theme = LocalAppTheme.current
    val mine = occasion.myRsvp
    // The people coming, the reader included (the server needs at least one); another date has its own answer.
    var guests by remember(occasion.id, mine?.guests) { mutableStateOf(maxOf(1, mine?.guests ?: 1)) }
    var note by remember(occasion.id, mine?.privateNote) { mutableStateOf(mine?.privateNote ?: "") }
    Column(
        modifier.fillMaxWidth().border(1.dp, theme.cardBorder, MaterialTheme.shapes.large).background(theme.cardWash, MaterialTheme.shapes.large).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text("RSVP", fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
        if (!signedIn) OutlinedButton(onClick = onSignIn) { Text("Sign in to RSVP") }
        else {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (choice in RellmDataSource.RsvpChoice.entries) {
                    val on = mine?.choice == choice
                    FilterChip(
                        selected = on, enabled = !busy, label = { Text(choice.label, Modifier.fillMaxWidth(), textAlign = androidx.compose.ui.text.style.TextAlign.Center) },
                        modifier = Modifier.weight(1f), onClick = { onAnswer(choice, guests, note) },
                    )
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(if (guests == 1) "Just me" else "$guests people", Modifier.weight(1f))
                IconButton(onClick = { guests = maxOf(1, guests - 1) }, enabled = guests > 1) { Icon(Icons.Filled.Remove, "Fewer people") }
                IconButton(onClick = { guests = minOf(20, guests + 1) }, enabled = guests < 20) { Icon(Icons.Filled.Add, "More people") }
            }
            OutlinedTextField(note, { note = it }, Modifier.fillMaxWidth(), label = { Text("Private note for the host (optional)") }, singleLine = true)
            if (mine != null) TextButton(onClick = onRemove, enabled = !busy) { Text("Remove my RSVP", color = MaterialTheme.colorScheme.error) }
            if (mine?.requested == true) Text("⏳︎ Waiting for the host to approve", color = theme.muted, fontSize = 13.sp)
            error?.let { Text(it, color = MaterialTheme.colorScheme.error, fontSize = 13.sp) }
        }
        if (summary != null) {
            val going = summary.items.filter { it.choice == RellmDataSource.RsvpChoice.GOING && !it.requested }
            val interested = summary.items.filter { it.choice == RellmDataSource.RsvpChoice.INTERESTED }
            if (going.isNotEmpty()) People("Going", going)
            if (interested.isNotEmpty()) People("Interested", interested)
        }
    }
}

@Composable
private fun People(title: String, items: List<RellmDataSource.RsvpItem>) {
    val theme = LocalAppTheme.current
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text("$title (${items.size})", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        for (item in items) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Avatar(item.avatarUrl, item.name, 24.dp)
            Text(item.name, fontSize = 14.sp)
            if (item.guests > 1) Text("×${item.guests}", color = theme.muted, fontSize = 14.sp)
            if (item.publicNote.isNotEmpty()) Text("“${item.publicNote}”", color = theme.muted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ManageSection(
    detail: RellmDataSource.EventDetail, occasion: RellmDataSource.OccasionDetail?, busy: Boolean, open: (ManageDialog) -> Unit, modifier: Modifier = Modifier,
) {
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("Manage", fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = { open(ManageDialog.EditEvent) }) { Icon(Icons.Filled.Edit, null, Modifier.size(18.dp)); Text(" Edit Event") }
            if (occasion != null) OutlinedButton(onClick = { open(ManageDialog.TimeAndPlace) }) { Icon(Icons.Filled.Schedule, null, Modifier.size(18.dp)); Text(" Time & Place") }
            OutlinedButton(onClick = { open(ManageDialog.RsvpSettings) }) { Icon(Icons.Filled.Groups, null, Modifier.size(18.dp)); Text(" RSVP Settings") }
            OutlinedButton(onClick = { open(ManageDialog.AddMore) }) { Icon(Icons.Filled.Add, null, Modifier.size(18.dp)); Text(" Add More") }
            if (detail.occasions.size > 1) OutlinedButton(onClick = { open(ManageDialog.DeleteOccasion) }) {
                Icon(Icons.Filled.EventBusy, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.error); Text(" Delete Occasion", color = MaterialTheme.colorScheme.error)
            }
            OutlinedButton(onClick = { open(ManageDialog.DeleteEvent) }) {
                Icon(Icons.Filled.Delete, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.error); Text(" Delete Event", color = MaterialTheme.colorScheme.error)
            }
        }
        if (busy) Loading(Modifier.fillMaxWidth().padding(4.dp))
    }
}

/** Changes one occasion's start, end, zone and place. */
@Composable
private fun OccasionEditDialog(
    occasion: RellmDataSource.OccasionDetail, error: String?, onDismiss: () -> Unit,
    onSave: suspend (java.time.Instant, java.time.Instant, String, String) -> Unit,
) {
    val scope = rememberCoroutineScope()
    val zoneState = remember { mutableStateOf(zoneOf(occasion.timeZoneId)) }
    val zone = zoneState.value
    var starts by remember { mutableStateOf(occasion.startsAt.atZone(zone).toLocalDateTime()) }
    var ends by remember { mutableStateOf(occasion.endsAt.atZone(zone).toLocalDateTime()) }
    var location by remember { mutableStateOf(occasion.location) }
    var saving by remember { mutableStateOf(false) }
    // Choosing another zone keeps the clock time ("9:00 AM" stays 9:00 AM, now there), so the instant moves with it.
    AlertDialog(
        onDismissRequest = { if (!saving) onDismiss() }, title = { Text("Time & Place") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                DateTimeField("Starts", starts, zone) { picked ->
                    val length = java.time.Duration.between(starts, ends).coerceAtLeast(java.time.Duration.ZERO)
                    starts = picked; ends = picked.plus(length)
                }
                DateTimeField("Ends", ends, zone) { ends = it }
                TimeZoneField(zoneState)
                OutlinedTextField(location, { location = it }, Modifier.fillMaxWidth(), label = { Text("Location") }, singleLine = true)
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {
            TextButton(enabled = !saving && !ends.isBefore(starts), onClick = {
                saving = true
                scope.launch { onSave(starts.atZone(zone).toInstant(), ends.atZone(zone).toInstant(), zone.id, location); saving = false }
            }) { Text(if (saving) "Saving…" else "Save") }
        },
        dismissButton = { TextButton(enabled = !saving, onClick = onDismiss) { Text("Cancel") } },
    )
}

/** Whether the event takes RSVPs, from anyone, and how many. */
@Composable
private fun RsvpSettingsDialog(
    detail: RellmDataSource.EventDetail, error: String?, onDismiss: () -> Unit, onSave: suspend (Boolean, Boolean, Int?) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var allows by remember { mutableStateOf(detail.allowsRsvps) }
    var anonymous by remember { mutableStateOf(detail.allowsAnonymousRsvps) }
    var limited by remember { mutableStateOf(detail.maxAttendees != null) }
    var maximum by remember { mutableStateOf(detail.maxAttendees ?: 50) }
    var saving by remember { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = { if (!saving) onDismiss() }, title = { Text("RSVP Settings") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                SwitchRow("Allow RSVPs", allows, true) { allows = it }
                SwitchRow("Allow guests without an account", anonymous, allows) { anonymous = it }
                SwitchRow("Limit attendance", limited, allows) { limited = it }
                if (limited) Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("At most $maximum", Modifier.weight(1f))
                    IconButton(onClick = { maximum = maxOf(1, maximum - 1) }) { Icon(Icons.Filled.Remove, "Fewer") }
                    IconButton(onClick = { maximum = minOf(10_000, maximum + 1) }) { Icon(Icons.Filled.Add, "More") }
                }
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {
            TextButton(enabled = !saving, onClick = { saving = true; scope.launch { onSave(allows, anonymous, if (limited) maximum else null); saving = false } }) { Text(if (saving) "Saving…" else "Save") }
        },
        dismissButton = { TextButton(enabled = !saving, onClick = onDismiss) { Text("Cancel") } },
    )
}

@Composable
private fun SwitchRow(label: String, checked: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f)); Switch(checked, onChange, enabled = enabled)
    }
}

/** Adds more occasions to a series: how many, and how far apart. */
@Composable
private fun AddOccasionsDialog(error: String?, onDismiss: () -> Unit, onAdd: suspend (Int, Recurrence) -> Unit) {
    val scope = rememberCoroutineScope()
    var count by remember { mutableStateOf(3) }
    var every by remember { mutableStateOf(Recurrence.WEEK) }
    var menu by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = { if (!saving) onDismiss() }, title = { Text("Add More") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Add $count more", Modifier.weight(1f))
                    IconButton(onClick = { count = maxOf(1, count - 1) }) { Icon(Icons.Filled.Remove, "Fewer") }
                    IconButton(onClick = { count = minOf(52, count + 1) }) { Icon(Icons.Filled.Add, "More") }
                }
                Box {
                    OutlinedButton(onClick = { menu = true }, Modifier.fillMaxWidth()) { Text("Repeat", Modifier.weight(1f)); Text(every.label) }
                    DropdownMenu(menu, { menu = false }) {
                        for (option in Recurrence.entries) DropdownMenuItem(text = { Text(option.label) }, onClick = { every = option; menu = false })
                    }
                }
                Text("Each new occasion has the same length and place as the last one.", color = LocalAppTheme.current.muted, fontSize = 13.sp)
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = { TextButton(enabled = !saving, onClick = { saving = true; scope.launch { onAdd(count, every); saving = false } }) { Text(if (saving) "Adding…" else "Add") } },
        dismissButton = { TextButton(enabled = !saving, onClick = onDismiss) { Text("Cancel") } },
    )
}

@Composable
private fun AddToCalendar(host: String, detail: RellmDataSource.EventDetail, selected: RellmDataSource.OccasionDetail? = null) {
    var open by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val nav = LocalNav.current
    Box {
        OutlinedButton(onClick = { open = true }) { Icon(Icons.Filled.CalendarMonth, null); Text(" Add to Calendar") }
        DropdownMenu(open, { open = false }) {
            ExportLinks.eventCalendar(host, detail.id)?.let { ics ->
                DropdownMenuItem(text = { Text("All dates (.ics)") }, onClick = { open = false; nav.externalLink = ics })
            }
            for (occasion in (selected?.let { listOf(it) } ?: detail.occasions.take(6))) {
                val label = DateTimeFormatter.ofPattern("MMM d").format(occasion.startsAt.atZone(java.time.ZoneId.systemDefault()).toLocalDate())
                DropdownMenuItem(text = { Text("Google Calendar — $label") }, onClick = {
                    open = false
                    nav.externalLink = ExportLinks.googleCalendar(detail.post.title ?: "Event", detail.post.content.joinToString("\n") { it.plainText }, detail.permalink, occasion.startsAt, occasion.endsAt, occasion.location)
                })
            }
        }
    }
}
