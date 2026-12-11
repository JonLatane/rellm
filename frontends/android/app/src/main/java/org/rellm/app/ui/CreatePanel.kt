package org.rellm.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.horizontalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.RellmDataSource
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException

private sealed interface Target {
    val id: String
    val label: String
    data class Rellm(val accountId: String, val host: String, val name: String) : Target { override val id get() = accountId; override val label get() = "$name · $host" }
    data class Mastodon(val accountId: String, val handle: String) : Target { override val id get() = accountId; override val label get() = handle }
    data class Bluesky(val accountId: String, val handle: String) : Target { override val id get() = accountId; override val label get() = "@$handle" }
}

private val DATE_TIME = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm")

/** Write a post, or (to a Rellm server) an event. */
@Composable
fun CreatePanel() {
    val model = LocalModel.current
    val nav = LocalNav.current
    val book by model.accounts.bookFlow.collectAsState()
    val scope = rememberCoroutineScope()
    val targets = book.rellm.filter { it.enabled && !it.needsPassword }.map { Target.Rellm(it.id, it.host, it.shownName) } +
        book.enabledMastodon.map { Target.Mastodon(it.id, it.handle) } + book.enabledBluesky.map { Target.Bluesky(it.id, it.handle) }
    var chosen by remember { mutableStateOf<String?>(null) }
    val target = targets.firstOrNull { it.id == chosen } ?: targets.firstOrNull()
    var event by remember { mutableStateOf(false) }
    var title by remember { mutableStateOf("") }
    var content by remember { mutableStateOf("") }
    var link by remember { mutableStateOf("") }
    val zone = remember { ZoneId.systemDefault() }
    var starts by remember { mutableStateOf(LocalDateTime.of(LocalDate.now().plusDays(1), LocalTime.of(18, 0)).format(DATE_TIME)) }
    var ends by remember { mutableStateOf(LocalDateTime.of(LocalDate.now().plusDays(1), LocalTime.of(19, 0)).format(DATE_TIME)) }
    var location by remember { mutableStateOf("") }
    var rsvps by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (target == null) { EmptyState("Sign in to write", "Add a Rellm, Mastodon or Bluesky account first."); OutlinedButton({ nav.open(Panel.ACCOUNTS) }) { Text("Accounts") }; return@Column }
        SectionHeader("Post as")
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (t in targets) FilterChip(t.id == target.id, { chosen = t.id; if (t !is Target.Rellm) event = false }, label = { Text(t.label) })
        }
        if (target is Target.Rellm) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(!event, { event = false }, label = { Text("Post") }); FilterChip(event, { event = true }, label = { Text("Event") })
        }
        if (target is Target.Rellm) OutlinedTextField(title, { title = it }, label = { Text(if (event) "Title (required)" else "Title (optional)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(content, { content = it }, label = { Text(if (target is Target.Rellm) "Content (Markdown)" else "What's happening?") }, minLines = 4, modifier = Modifier.fillMaxWidth())
        if (target is Target.Rellm && !event) OutlinedTextField(link, { link = it }, label = { Text("Link (optional)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        if (event) {
            OutlinedTextField(starts, { starts = it }, label = { Text("Starts (yyyy-MM-dd HH:mm, ${zone.id})") }, singleLine = true, modifier = Modifier.fillMaxWidth())
            OutlinedTextField(ends, { ends = it }, label = { Text("Ends (yyyy-MM-dd HH:mm)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
            OutlinedTextField(location, { location = it }, label = { Text("Location") }, singleLine = true, modifier = Modifier.fillMaxWidth())
            Row(verticalAlignment = Alignment.CenterVertically) { Text("Allow RSVPs", Modifier.weight(1f)); Switch(rsvps, { rsvps = it }) }
        }
        error?.let { ErrorLine(it) }
        Button({
            busy = true; error = null
            scope.launch {
                try {
                    when (target) {
                        is Target.Rellm -> {
                            val ds = model.dataSource(target.host, target.accountId)
                            val draft = RellmDataSource.PostDraft(title = title, content = content, link = link)
                            if (event) {
                                val s = try { LocalDateTime.parse(starts.trim(), DATE_TIME) } catch (_: DateTimeParseException) { throw IllegalArgumentException("Start time should look like 2026-05-01 18:00.") }
                                val e = try { LocalDateTime.parse(ends.trim(), DATE_TIME) } catch (_: DateTimeParseException) { throw IllegalArgumentException("End time should look like 2026-05-01 19:00.") }
                                val created = ds.createEvent(RellmDataSource.EventDraft(draft, s.atZone(zone).toInstant(), e.atZone(zone).toInstant(), zone.id, location, rsvps))
                                nav.closePanel(); nav.push(Route.Event(target.host, created.id))
                            } else {
                                val created = ds.createPost(draft)
                                nav.closePanel(); nav.push(Route.Post(target.host, created.sourceId))
                            }
                        }
                        is Target.Mastodon -> { model.accounts.performMastodon(target.accountId) { a -> model.accounts.mastodonApi.post(a.instanceHost, a.accessToken, content.trim()) }; nav.closePanel() }
                        is Target.Bluesky -> { model.accounts.performBluesky(target.accountId) { a -> model.accounts.blueskyApi.createPost(a.pdsHost, a.accessJwt, a.did, content.trim()) }; nav.closePanel() }
                    }
                    model.dropPageModels("posts:"); model.dropPageModels("events:")
                } catch (e: CancellationException) { throw e } catch (e: IllegalArgumentException) { error = e.message } catch (e: Exception) { error = FeedFailure.message(e) } finally { busy = false }
            }
        }, enabled = !busy && (content.isNotBlank() || (target is Target.Rellm && (title.isNotBlank() || link.isNotBlank())))) { Text(if (busy) "Posting…" else if (event) "Create Event" else "Post") }
    }
}
