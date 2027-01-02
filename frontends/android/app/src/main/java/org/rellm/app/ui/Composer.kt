package org.rellm.app.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gridItems
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AttachFile
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.PersonAdd
import androidx.compose.material.icons.filled.Photo
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material.icons.filled.Sell
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimePicker
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.feed.createNetworkPost
import org.rellm.core.feed.FeedAuthor
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.FeedUser
import org.rellm.core.feed.MediaChoice
import org.rellm.core.feed.MediaItem
import org.rellm.core.feed.RellmDataSource
import org.rellm.core.feed.VisibilityChoice
import rellm.Users
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/** What the create sheet is open for (a person's page asks for a message to them; the Messages panel for a new message). */
sealed interface ComposerRequest {
    data class Post(val host: String? = null, val text: String? = null, val files: List<android.net.Uri> = emptyList()) : ComposerRequest
    data class Event(val host: String? = null) : ComposerRequest
    data class Message(val host: String? = null, val to: List<FeedAuthor> = emptyList()) : ComposerRequest
}

private sealed interface Target {
    val id: String
    val label: String
    data class Rellm(val account: RellmAccount) : Target { override val id get() = account.id; override val label get() = "${account.shownName} · ${account.host}" }
    data class Mastodon(val accountId: String, val handle: String) : Target { override val id get() = accountId; override val label get() = handle }
    data class Bluesky(val accountId: String, val handle: String) : Target { override val id get() = accountId; override val label get() = "@$handle" }
}

private enum class Kind(val label: String) { POST("Post"), EVENT("Event"), MESSAGE("Message") }

/** The create sheet: a post, an event or a message as one of the reader's Rellm accounts -- or a post to a connected Mastodon or Bluesky account. */
@Composable
fun CreatePanel() {
    val model = LocalModel.current
    val nav = LocalNav.current
    val book by model.accounts.bookFlow.collectAsState()
    val scope = rememberCoroutineScope()
    val inbox = rememberInbox()
    val request = remember { nav.composer.also { nav.composer = null } }
    val targets = book.rellm.filter { it.enabled && !it.needsPassword }.map { Target.Rellm(it) } +
        book.enabledMastodon.map { Target.Mastodon(it.id, it.handle) } + book.enabledBluesky.map { Target.Bluesky(it.id, it.handle) }
    var kind by remember { mutableStateOf(when (request) { is ComposerRequest.Event -> Kind.EVENT; is ComposerRequest.Message -> Kind.MESSAGE; else -> Kind.POST }) }
    val wantedHost = when (request) { is ComposerRequest.Post -> request.host; is ComposerRequest.Event -> request.host; is ComposerRequest.Message -> request.host; null -> null }
    // People picked on a server mean someone there: a message to them can only be sent from an account on that server.
    val requiredHost = (request as? ComposerRequest.Message)?.takeIf { it.to.isNotEmpty() }?.host
    var chosen by remember { mutableStateOf<String?>(null) }
    val target = targets.firstOrNull { it.id == chosen }
        ?: targets.firstOrNull { it is Target.Rellm && it.account.host == (requiredHost ?: wantedHost) && model.accounts.book.activeRellmAccount(it.account.host)?.id == it.account.id }
        ?: targets.firstOrNull { it is Target.Rellm && it.account.host == (requiredHost ?: wantedHost) }
        ?: targets.firstOrNull { it is Target.Rellm && it.account.host == model.endpoint.host }
        ?: targets.firstOrNull()
    // The account picked has gone (signed out, or to be signed in again): nothing else is posted as in its place.
    val lostAccount = chosen != null && targets.none { it.id == chosen }
    // A network account a draft starts on stays its account, picked or not.
    LaunchedEffect(target?.id) { if (chosen == null && (target is Target.Mastodon || target is Target.Bluesky)) chosen = target.id }
    var title by remember { mutableStateOf("") }
    // Something shared from another app: a lone link becomes the post's link, any other text its body.
    val shared = request as? ComposerRequest.Post
    val sharedLink = shared?.text?.trim()?.takeIf { Regex("^https?://\\S+$").matches(it) }
    var content by remember { mutableStateOf(if (sharedLink == null) shared?.text.orEmpty() else "") }
    // A message is private: its draft is never what a post or event sends, and the other way round.
    var messageBody by remember { mutableStateOf("") }
    var link by remember { mutableStateOf(sharedLink.orEmpty()) }
    // Only a Rellm post has a link field: posting a shared link from a Mastodon or Bluesky account puts it in the text instead.
    LaunchedEffect(target) { if (target != null && target !is Target.Rellm && link.isNotBlank() && content.isBlank()) { content = link; link = "" } }
    var subject by remember { mutableStateOf("") }
    var location by remember { mutableStateOf("") }
    var rsvps by remember { mutableStateOf(true) }
    var visibility by remember { mutableStateOf(VisibilityChoice.GLOBAL_PUBLIC) }
    val zoneState = remember { mutableStateOf<ZoneId>(ZoneId.systemDefault()) }
    val zone = zoneState.value
    var starts by remember { mutableStateOf(LocalDateTime.of(LocalDate.now(), LocalTime.of(LocalTime.now().hour, 0)).plusHours(1)) }
    var ends by remember { mutableStateOf(starts.plusHours(1)) }
    val attached = remember { mutableStateListOf<MediaItem>() }
    val tagged = remember { mutableStateListOf<FeedAuthor>() }
    val recipients = remember { mutableStateListOf<FeedAuthor>().also { list -> (request as? ComposerRequest.Message)?.to?.let(list::addAll) } }
    var picking by remember { mutableStateOf(false) }
    var attaching by remember { mutableStateOf(shared?.files?.isNotEmpty() == true) }
    val sharedFiles = remember { shared?.files.orEmpty() }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val rellmTarget = target as? Target.Rellm

    // Tells the sheet's owner whether there is a draft to lose, so a share arriving now asks before replacing it.
    val initialContent = remember { content }
    val initialLink = remember { link }
    val initialRecipients = remember { recipients.size }
    val dirty = title.isNotBlank() || content != initialContent || messageBody.isNotBlank() || link != initialLink || subject.isNotBlank() ||
        location.isNotBlank() || attached.isNotEmpty() || tagged.isNotEmpty() || recipients.size != initialRecipients
    androidx.compose.runtime.SideEffect { nav.composerDirty = dirty }
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { nav.composerDirty = false } }
    nav.waitingCompose?.let { waiting ->
        AlertDialog(
            onDismissRequest = { nav.keepDraft() },
            title = { Text("Replace your draft?") },
            text = { Text(if (waiting is ComposerRequest.Post && (waiting.text != null || waiting.files.isNotEmpty())) "Something was shared with the app. Start a new post with it, discarding what you've written here?" else "Start a new one, discarding what you've written here?") },
            confirmButton = { TextButton({ nav.replaceDraft() }) { Text("Replace draft") } },
            dismissButton = { TextButton({ nav.keepDraft() }) { Text("Keep draft") } },
        )
    }

    // The people and files picked belong to the account they were picked as (its library, its server's people).
    LaunchedEffect(rellmTarget?.account?.id) { if (attached.isNotEmpty() || tagged.isNotEmpty() || (requiredHost == null && recipients.isNotEmpty())) { attached.clear(); tagged.clear(); if (requiredHost == null) recipients.clear() } }

    Column(Modifier.fillMaxWidth().imePadding().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(when (kind) { Kind.POST -> "New Post"; Kind.EVENT -> "New Event"; Kind.MESSAGE -> "New Message" }, style = androidx.compose.material3.MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            IconButton({ nav.closePanel() }) { Icon(Icons.Filled.Close, "Close") }
        }
        if (target == null) { EmptyState("Sign in first", "Posting, events and messages need an account on a Rellm server."); OutlinedButton({ nav.open(Panel.ACCOUNTS) }) { Text("Open Accounts") }; return@Column }
        val missing = requiredHost?.takeIf { host -> rellmTarget?.account?.host != host }
        if (missing != null) { ErrorLine("Sign in to $missing to message them."); return@Column }
        SectionHeader(if (kind == Kind.MESSAGE) "Send as" else "Post as", Modifier.padding(horizontal = 0.dp))
        Row(Modifier.fadingHorizontalScroll(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (t in targets) {
                if (requiredHost != null && !(t is Target.Rellm && t.account.host == requiredHost)) continue
                if (kind != Kind.POST && t !is Target.Rellm) continue
                FilterChip(!lostAccount && t.id == target.id, { chosen = t.id }, label = { Text(t.label, maxLines = 1) })
            }
        }
        if (target is Target.Rellm) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (k in Kind.entries) FilterChip(kind == k, { kind = k; error = null }, label = { Text(k.label) })
        } else kind = Kind.POST

        when (kind) {
            Kind.MESSAGE -> {
                SectionHeader("To", Modifier.padding(horizontal = 0.dp))
                PeopleList(recipients, "Add people", Icons.Filled.PersonAdd) { picking = true }
                OutlinedTextField(subject, { subject = it }, label = { Text("Subject (optional)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(messageBody, { messageBody = it }, label = { Text("Message") }, minLines = 4, modifier = Modifier.fillMaxWidth())
            }
            else -> {
                if (target is Target.Rellm) OutlinedTextField(title, { title = it }, label = { Text(if (kind == Kind.EVENT) "Title" else "Title (optional)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(
                    content, { content = it },
                    label = { Text(when { target !is Target.Rellm -> "What's happening?"; kind == Kind.EVENT -> "Description"; else -> "What's on your mind?" }) },
                    supportingText = if (target is Target.Rellm) ({ Text("Markdown. Mention people with @username.") }) else null,
                    minLines = 4, modifier = Modifier.fillMaxWidth(),
                )
                if (target is Target.Rellm && kind == Kind.POST) OutlinedTextField(link, { link = it }, label = { Text("Link (optional)") }, singleLine = true, keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = KeyboardType.Uri), modifier = Modifier.fillMaxWidth())
                if (kind == Kind.EVENT) {
                    OutlinedTextField(location, { location = it }, label = { Text("Location") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    SectionHeader("When", Modifier.padding(horizontal = 0.dp))
                    DateTimeField("Starts", starts, zone) { picked ->
                        // Moving the start moves the end with it, so the length is kept.
                        val length = java.time.Duration.between(starts, ends).coerceAtLeast(java.time.Duration.ZERO)
                        starts = picked; ends = picked.plus(length)
                    }
                    DateTimeField("Ends", ends, zone) { ends = it }
                    TimeZoneField(zoneState)
                    Row(verticalAlignment = Alignment.CenterVertically) { Text("Allow RSVPs", Modifier.weight(1f)); Switch(rsvps, { rsvps = it }) }
                }
                if (target is Target.Rellm) {
                    VisibilityField(visibility) { visibility = it }
                    SectionHeader("Attachments", Modifier.padding(horizontal = 0.dp))
                    for (item in attached.toList()) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        MediaThumb(item, Modifier.size(44.dp).clip(RoundedCornerShape(6.dp)))
                        Text(item.title, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                        IconButton({ attached.remove(item) }) { Icon(Icons.Filled.Close, "Remove ${item.title}") }
                    }
                    OutlinedButton({ attaching = true }) { Icon(Icons.Filled.AttachFile, null, Modifier.size(18.dp)); Text("  Add media") }
                    if (kind == Kind.POST) {
                        SectionHeader("Tag people", Modifier.padding(horizontal = 0.dp))
                        PeopleList(tagged, "Tag someone", Icons.Filled.Sell) { picking = true }
                    }
                }
            }
        }
        if (lostAccount) ErrorLine("That account isn't available any more. Choose another to post this.")
        ReportError(error) { error = null }
        val canSend = !busy && !lostAccount && when (kind) {
            Kind.MESSAGE -> recipients.isNotEmpty() && messageBody.isNotBlank()
            Kind.EVENT -> title.isNotBlank() && !ends.isBefore(starts)
            Kind.POST -> content.isNotBlank() || (target is Target.Rellm && (title.isNotBlank() || link.isNotBlank() || attached.isNotEmpty()))
        }
        Button({
            busy = true; error = null
            scope.launch {
                try {
                    when (target) {
                        is Target.Rellm -> {
                            val account = target.account
                            val ds = model.dataSource(account.host, account.id)
                            when (kind) {
                                Kind.MESSAGE -> {
                                    ds.sendMessage(recipients.map { it.id }, subject, messageBody.trim())
                                    nav.closePanel()
                                    inbox.refresh()
                                }
                                Kind.EVENT -> {
                                    val draft = RellmDataSource.PostDraft(title = title, content = content, visibility = visibility.proto, mediaIds = attached.map { it.mediaId })
                                    val created = ds.createEvent(RellmDataSource.EventDraft(draft, starts.atZone(zone).toInstant(), ends.atZone(zone).toInstant(), zone.id, location, rsvps), account.userId)
                                    model.contentChanged()
                                    nav.closePanel(); nav.push(Route.Event(account.host, created.id))
                                }
                                Kind.POST -> {
                                    val draft = RellmDataSource.PostDraft(title = title, content = content, link = link, visibility = visibility.proto, mediaIds = attached.map { it.mediaId }, taggedUserIds = tagged.map { it.id })
                                    val created = ds.createPost(draft, account.userId)
                                    nav.closePanel(); nav.push(Route.Post(account.host, created.sourceId))
                                }
                            }
                        }
                        is Target.Mastodon -> { model.accounts.createNetworkPost(content.trim(), target.accountId); nav.closePanel() }
                        is Target.Bluesky -> { model.accounts.createNetworkPost(content.trim(), target.accountId); nav.closePanel() }
                    }
                    model.dropPageModels("posts:"); model.dropPageModels("events:")
                } catch (e: CancellationException) { throw e } catch (e: Exception) { error = FeedFailure.message(e) } finally { busy = false }
            }
        }, enabled = canSend, modifier = Modifier.fillMaxWidth()) { Text(if (busy) "Sending…" else when (kind) { Kind.MESSAGE -> "Send"; Kind.EVENT -> "Create Event"; Kind.POST -> "Post" }) }
    }

    if (picking && rellmTarget != null) {
        val list = if (kind == Kind.MESSAGE) recipients else tagged
        UserPickerDialog(rellmTarget.account, setOf(rellmTarget.account.userId), list, if (kind == Kind.MESSAGE) "Send to" else "Tag people", onCancel = { picking = false }) { picking = false }
    }
    if (attaching && rellmTarget != null) MediaAttachDialog(rellmTarget.account, attached, uploadFirst = sharedFiles) { attaching = false }
}

@Composable
private fun PeopleList(people: MutableList<FeedAuthor>, addLabel: String, icon: androidx.compose.ui.graphics.vector.ImageVector, onAdd: () -> Unit) {
    for (person in people.toList()) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Avatar(person, 28.dp)
        Text(person.name, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
        IconButton({ people.remove(person) }) { Icon(Icons.Filled.Close, "Remove ${person.name}") }
    }
    OutlinedButton(onAdd) { Icon(icon, null, Modifier.size(18.dp)); Text("  $addLabel") }
}

@Composable
internal fun VisibilityField(
    value: VisibilityChoice, label: String = "Who can see it", choices: List<VisibilityChoice> = VisibilityChoice.entries, onChange: (VisibilityChoice) -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    Column {
        Box {
            OutlinedButton({ open = true }, Modifier.fillMaxWidth()) { Text("$label: ${value.label}", Modifier.weight(1f)) }
            DropdownMenu(open, { open = false }) {
                for (choice in choices) DropdownMenuItem(text = { Column { Text(choice.label); Text(choice.summary, fontSize = 12.sp, color = LocalAppTheme.current.muted) } }, onClick = { open = false; onChange(choice) })
            }
        }
        Text(value.summary, fontSize = 12.sp, color = LocalAppTheme.current.muted, modifier = Modifier.padding(start = 4.dp, top = 2.dp))
    }
}

private val DISPLAY = DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)

/** A date and time, each picked in its own dialog (in the event's time zone). */
@Composable
internal fun DateTimeField(label: String, value: LocalDateTime, zone: ZoneId, onChange: (LocalDateTime) -> Unit) {
    var step by remember { mutableStateOf(0) }
    var pickedDate by remember { mutableStateOf(value.toLocalDate()) }
    OutlinedButton({ pickedDate = value.toLocalDate(); step = 1 }, Modifier.fillMaxWidth().semantics { contentDescription = "$label ${DISPLAY.format(value)}" }) {
        Text(label, Modifier.weight(1f)); Text(DISPLAY.format(value))
    }
    if (step == 1) {
        val state = rememberDatePickerState(initialSelectedDateMillis = value.toLocalDate().atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli())
        DatePickerDialog(
            onDismissRequest = { step = 0 },
            confirmButton = { TextButton({ state.selectedDateMillis?.let { pickedDate = Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate() }; step = 2 }) { Text("Next") } },
            dismissButton = { TextButton({ step = 0 }) { Text("Cancel") } },
        ) { DatePicker(state) }
    }
    if (step == 2) {
        val state = rememberTimePickerState(initialHour = value.hour, initialMinute = value.minute, is24Hour = android.text.format.DateFormat.is24HourFormat(androidx.compose.ui.platform.LocalContext.current))
        AlertDialog(
            onDismissRequest = { step = 0 }, title = { Text("$label — ${zone.id}") }, text = { TimePicker(state) },
            confirmButton = { TextButton({ onChange(LocalDateTime.of(pickedDate, LocalTime.of(state.hour, state.minute))); step = 0 }) { Text("OK") } },
            dismissButton = { TextButton({ step = 0 }) { Text("Cancel") } },
        )
    }
}

@Composable
internal fun TimeZoneField(zone: androidx.compose.runtime.MutableState<ZoneId>) {
    var open by remember { mutableStateOf(false) }
    OutlinedButton({ open = true }, Modifier.fillMaxWidth()) { Text("Time zone", Modifier.weight(1f)); Text(zone.value.id) }
    if (open) {
        var query by remember { mutableStateOf("") }
        val zones = remember { ZoneId.getAvailableZoneIds().filter { '/' in it && !it.startsWith("Etc/") && !it.startsWith("SystemV/") }.sorted() }
        AlertDialog(
            onDismissRequest = { open = false }, title = { Text("Time zone") },
            text = {
                Column {
                    OutlinedTextField(query, { query = it }, label = { Text("Search") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    LazyColumn(Modifier.heightIn(max = 320.dp)) {
                        items(zones.filter { it.contains(query.trim().replace(' ', '_'), ignoreCase = true) }, key = { it }) { id ->
                            Text(id, Modifier.fillMaxWidth().clickable { zone.value = ZoneId.of(id); open = false }.padding(vertical = 10.dp), fontWeight = if (id == zone.value.id) androidx.compose.ui.text.font.FontWeight.Bold else null)
                        }
                    }
                }
            },
            confirmButton = { TextButton({ open = false }) { Text("Close") } },
        )
    }
}

@Composable
fun MediaThumb(item: MediaItem, modifier: Modifier = Modifier) {
    val model = LocalModel.current
    Box(modifier.background(LocalAppTheme.current.surfaceVariant), Alignment.Center) {
        if (item.thumbnailUrl != null) AsyncImage(model.authorize(item, item.thumbnailUrl!!), item.title, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        else Text(when (item.kind) { org.rellm.core.feed.MediaKind.VIDEO -> "🎬"; org.rellm.core.feed.MediaKind.AUDIO -> "🎵"; org.rellm.core.feed.MediaKind.IMAGE -> "🖼️"; else -> "📄" }, fontSize = 20.sp)
    }
}

// Pickers

/** Picks people on one server (to tag, to message), with a search that waits for the typing to settle. */
@Composable
fun UserPickerDialog(account: RellmAccount, excluding: Set<String>, selected: MutableList<FeedAuthor>, title: String, onCancel: () -> Unit = {}, onDone: () -> Unit) {
    val model = LocalModel.current
    // Picking edits a copy: only Done commits it to [selected] (and runs [onDone], which may save), so Back or a tap outside changes nothing.
    val draft = remember { androidx.compose.runtime.mutableStateListOf<FeedAuthor>().also { it.addAll(selected) } }
    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<FeedUser>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var failed by remember { mutableStateOf(false) }
    LaunchedEffect(query) {
        if (query.isNotEmpty()) delay(250)
        loading = true; failed = false
        try {
            val text = query.trim()
            results = model.dataSource(account.host, account.id).users(if (text.isEmpty()) Users.UserListingType.EVERYONE else Users.UserListingType.USERS_TEXT_SEARCH, text.ifEmpty { null }).users
        } catch (e: CancellationException) { throw e } catch (e: Exception) { results = emptyList(); failed = true }
        loading = false
    }
    AlertDialog(
        onDismissRequest = onCancel, title = { Text(title) },
        text = {
            Column(Modifier.heightIn(max = 420.dp)) {
                PageSearchField(query, { query = it }, "Search people")
                if (failed) ErrorLine("Couldn't search people. Try again.")
                if (loading) Loading(Modifier.fillMaxWidth().padding(8.dp))
                LazyColumn {
                    items(results.filter { it.author.id !in excluding }, key = { it.listId }) { user ->
                        val isSelected = draft.any { it.id == user.author.id }
                        Row(
                            Modifier.fillMaxWidth().clickable { if (isSelected) draft.removeAll { it.id == user.author.id } else draft.add(user.author) }.padding(vertical = 6.dp)
                                .semantics { contentDescription = user.author.name + if (isSelected) ", selected" else "" },
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Avatar(user.author, 36.dp)
                            Column(Modifier.weight(1f)) {
                                Text(user.author.name, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(user.author.handle, fontSize = 12.sp, color = LocalAppTheme.current.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                            if (isSelected) Icon(Icons.Filled.CheckCircle, null, tint = LocalAppTheme.current.tint)
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton({ selected.clear(); selected.addAll(draft); onDone() }) { Text("Done") } },
        dismissButton = { TextButton(onCancel) { Text("Cancel") } },
    )
}

/**
 * Picks (and uploads) media from one account's library to attach to a post. With [onCancel], dismissing it (Back, a tap outside, Cancel) is that and
 * not [onDone].
 */
@Composable
fun MediaAttachDialog(
    account: RellmAccount, selected: MutableList<MediaItem>, uploadFirst: List<android.net.Uri> = emptyList(),
    onCancel: (() -> Unit)? = null, onDone: () -> Unit,
) = MediaLibraryDialog(account, selected, uploadFirst, null, null, null, onCancel, onDone)

/**
 * The one way to pick a single picture from My Media, whatever it is for -- a profile picture, a server logo, a navigation tab's icon (the Elm app's
 * `MyMediaPanel` in its `SingleSelect` mode, iOS's `MediaChooserSheet`); [choice] says what each place accepts. Tapping an image (or uploading a new
 * one) hands it to [onChoose] and closes the dialog; [currentMediaId] is highlighted, and what can't be picked is dimmed. Anything new that needs "an
 * image from the reader's media" is one more [MediaChoice] and one more caller of this, never a second picker.
 */
@Composable
fun MediaChooserDialog(account: RellmAccount, choice: MediaChoice, currentMediaId: String?, onCancel: () -> Unit, onChoose: (MediaItem) -> Unit) =
    MediaLibraryDialog(account, mutableListOf<MediaItem>(), emptyList(), choice, currentMediaId, onChoose, onCancel) {}

@Composable
private fun MediaLibraryDialog(
    account: RellmAccount, selected: MutableList<MediaItem>, uploadFirst: List<android.net.Uri>,
    choice: MediaChoice?, currentMediaId: String?, onChoose: ((MediaItem) -> Unit)?,
    onCancel: (() -> Unit)?, onDone: () -> Unit,
) {
    val model = LocalModel.current
    val scope = rememberCoroutineScope()
    val choosing = onChoose != null
    val media = remember(account.id) { MediaModel(model, account.host, choice?.kind, account.id) }
    val uploader = remember { MediaUploader(model) }
    LaunchedEffect(media) { media.reload() }
    // A picture whose upload finished after the dialog was closed is not a choice anyone made.
    var open by remember { mutableStateOf(true) }
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { open = false } }
    fun choose(item: MediaItem) {
        if (!open || choice?.accepts(item) == false) return
        onChoose?.invoke(item)
    }
    // What was just uploaded (by its IDs, not "whatever is new") is attached as soon as the library shows it, however long the refresh takes.
    var pending by remember { mutableStateOf(emptySet<String>()) }
    var missing by remember { mutableStateOf(false) }
    // Choosing: one photo picked and uploaded is the choice as soon as the library shows it. Several are all uploaded but left for the reader to pick
    // from -- the order a picker returns them in isn't a promise, and a batch that fell partway shouldn't close the only place its error shows.
    var autoChoose by remember { mutableStateOf(false) }
    LaunchedEffect(media.items, media.loading, pending) {
        if (pending.isEmpty()) return@LaunchedEffect
        val found = media.items.filter { it.mediaId in pending }
        if (choosing) {
            if (!autoChoose) { pending = emptySet(); return@LaunchedEffect }
            found.firstOrNull { choice?.accepts(it) ?: true }?.let { pending = emptySet(); autoChoose = false; choose(it); return@LaunchedEffect }
        }
        else for (item in found) if (selected.none { it.id == item.id }) selected.add(item)
        pending = pending - found.map { it.mediaId }.toSet()
        // The refresh is over and some are still not in the library: say so rather than leaving them out silently.
        if (pending.isNotEmpty() && !media.loading) { missing = true; pending = emptySet() }
    }
    fun upload(uris: List<android.net.Uri>) {
        if (uris.isEmpty()) return
        scope.launch {
            val ids = uploader.upload(uris, account).toSet()
            // Added to what is still awaited: an earlier batch the library hasn't shown yet stays awaited.
            if (ids.isNotEmpty()) { missing = false; autoChoose = uris.size == 1; pending = pending + ids; media.reload() }
        }
    }
    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(10)) { upload(it) }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { upload(it) }
    // Files shared from another app wait for the reader to say so: uploaded media is public on the server, so nothing goes up just
    // because the dialog opened (a draft closed without posting leaves nothing behind).
    var shared by remember { mutableStateOf(uploadFirst) }
    AlertDialog(
        onDismissRequest = onCancel ?: onDone, title = { Text(choice?.title ?: "Add media") },
        text = {
            ErrorHost { Column(Modifier.heightIn(max = 480.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                // (While a batch is going up the grid can't be tapped: a choice closes the dialog, and its uploads with it.)
                val busy = uploader.state is MediaUploader.State.Uploading
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    val request = PickVisualMediaRequest(if (choice?.kind == org.rellm.core.feed.MediaKind.IMAGE) ActivityResultContracts.PickVisualMedia.ImageOnly else ActivityResultContracts.PickVisualMedia.ImageAndVideo)
                    OutlinedButton({ photos.launch(request) }, enabled = !busy) { Icon(Icons.Filled.PhotoLibrary, null, Modifier.size(18.dp)); Text(if (choosing) "  Upload a New Image" else "  Photos") }
                    if (!choosing) OutlinedButton({ files.launch(arrayOf("*/*")) }, enabled = !busy) { Icon(Icons.Filled.AttachFile, null, Modifier.size(18.dp)); Text("  Files") }
                }
                if (choosing) Text("You can pick several: they all go to My Media, then tap the one to use.", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (shared.isNotEmpty()) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(if (shared.size == 1) "1 shared file" else "${shared.size} shared files", Modifier.weight(1f))
                    TextButton({ shared = emptyList() }) { Text("Discard") }
                    Button({ upload(shared); shared = emptyList() }, enabled = uploader.state !is MediaUploader.State.Uploading) { Text("Upload") }
                }
                UploadStatus(uploader)
                if (missing) ErrorLine("Uploaded, but it isn't showing in your library yet. Pick it from the list when it appears.")
                media.error?.let { ErrorLine(it, onRetry = media::reload) }
                if (media.items.isEmpty() && !media.loading) Text(if (choice?.kind == org.rellm.core.feed.MediaKind.IMAGE) "No images in your media yet." else "Nothing in your media yet.", color = LocalAppTheme.current.muted)
                LazyVerticalGrid(GridCells.Adaptive(88.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.weight(1f, fill = false)) {
                    gridItems(media.items, key = { it.id }) { item ->
                        val refusal = choice?.refusal(item)
                        val isSelected = if (choosing) item.mediaId == currentMediaId else selected.any { it.id == item.id }
                        val label = item.title + when { refusal == MediaChoice.Refusal.NOT_PUBLIC -> ", not visible to everyone"; isSelected -> ", selected"; else -> "" }
                        Box(
                            Modifier.size(88.dp).clip(RoundedCornerShape(10.dp)).alpha(if (refusal == null) 1f else 0.35f)
                                .then(if (isSelected && choosing) Modifier.border(3.dp, LocalAppTheme.current.tint, RoundedCornerShape(10.dp)) else Modifier)
                                .clickable(enabled = refusal == null && !(choosing && busy)) { if (choosing) choose(item) else if (isSelected) selected.removeAll { it.id == item.id } else selected.add(item) }
                                .semantics { contentDescription = label },
                        ) {
                            MediaThumb(item, Modifier.fillMaxSize())
                            if (refusal != null) Icon(Icons.Filled.VisibilityOff, null, tint = androidx.compose.ui.graphics.Color.White, modifier = Modifier.align(Alignment.TopEnd).padding(4.dp).background(androidx.compose.ui.graphics.Color.Black.copy(alpha = 0.6f), androidx.compose.foundation.shape.CircleShape).padding(2.dp).size(16.dp))
                            else if (!choosing || isSelected) Icon(
                                if (isSelected) Icons.Filled.CheckCircle else Icons.Filled.RadioButtonUnchecked, null,
                                tint = if (isSelected) LocalAppTheme.current.tint else androidx.compose.ui.graphics.Color.White, modifier = Modifier.align(Alignment.TopEnd).padding(4.dp),
                            )
                        }
                        LaunchedEffect(item.id) { if (item.id == media.items.lastOrNull()?.id) media.loadMore() }
                    }
                }
                choice?.footer?.let { Text(it, color = LocalAppTheme.current.muted, fontSize = 12.sp) }
            } }
        },
        confirmButton = { if (!choosing) TextButton(onDone) { Text("Done") } },
        dismissButton = if (choosing) ({ TextButton(onCancel ?: onDone) { Text("Cancel") } }) else onCancel?.let { cancel -> { TextButton(cancel) { Text("Cancel") } } },
    )
}

/** A picture of a server's media drawn from its bare ID (a stored logo, a tab's icon): the thumbnail, or a placeholder while it loads or when the media is gone.
 * [authorizer]: whose private image it may be (logos and icons are public). */
@Composable
fun MediaIdImage(host: String, mediaId: String, modifier: Modifier = Modifier, size: String = "small", contentScale: ContentScale = ContentScale.Crop, description: String? = null, authorizer: org.rellm.core.feed.MediaAuthorizer? = null) {
    val url = org.rellm.core.ServerEndpoint(host)?.mediaUrl(mediaId, size)?.let { authorizer?.authorize(it) ?: it }
    val placeholder = @Composable { Box(modifier.background(LocalAppTheme.current.surfaceVariant), Alignment.Center) { Icon(Icons.Filled.Photo, null, tint = LocalAppTheme.current.muted) } }
    if (url == null) placeholder()
    else coil3.compose.SubcomposeAsyncImage(url, description, modifier, contentScale = contentScale, loading = { placeholder() }, error = { placeholder() })
}

/** What a navigation tab's icon looks like in the editor: its image, else its emoji, else a dot. */
@Composable
fun TabIconPreview(tab: org.rellm.core.feed.NavigationTabDraft, host: String, size: androidx.compose.ui.unit.Dp = 30.dp) {
    if (tab.usesImage && tab.iconMediaId != null) MediaIdImage(host, tab.iconMediaId!!, Modifier.size(size).clip(RoundedCornerShape(size * 0.24f)))
    else Box(Modifier.size(size), Alignment.Center) { Text(tab.emoji.ifEmpty { "•" }, fontSize = (size.value * 0.7f).sp) }
}
