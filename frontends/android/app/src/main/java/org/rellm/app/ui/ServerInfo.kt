package org.rellm.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import org.rellm.core.content.MarkdownParser
import org.rellm.core.content.withoutImages
import org.rellm.core.feed.ServerInfoSummary
import org.rellm.core.feed.serverAdminNames
import org.rellm.core.feed.serviceVersion

/**
 * A server's public information -- everything anyone may read about it, in the order a person connecting to it wants it: its version, its CDN
 * (frontend/backend hosts), its navigation tabs, its public keys and app IDs, then the settings the web app's Server Information page shows an
 * anonymous visitor (features, search, default permissions, federation, theme) and the server's own words (description, privacy and media
 * policies). Every server chip in the Accounts panel opens it, and an account that isn't an admin gets it in place of the settings editor.
 */
@Composable
fun ServerInfoPage(host: String, note: String? = null) {
    val model = LocalModel.current
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    var summary by remember(host) { mutableStateOf<ServerInfoSummary?>(null) }
    var failure by remember(host) { mutableStateOf<String?>(null) }
    var attempt by remember(host) { mutableStateOf(0) }

    LaunchedEffect(host, attempt) {
        failure = null
        try {
            val data = model.dataSource(host, anonymous = true)
            val configuration = data.serverConfiguration()
            // The version and the admins are best-effort: a server that doesn't answer them still shows its settings.
            val version = try { data.serviceVersion() } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
            val admins = try { data.serverAdminNames() } catch (e: CancellationException) { throw e } catch (e: Exception) { emptyList() }
            summary = ServerInfoSummary.of(configuration, host, version, admins)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (summary == null) failure = writeFailure(e)
        }
    }

    val actions = rememberRichActions()
    fun markdown(text: String) = MarkdownParser(model.endpoint.origin).parse(text).withoutImages()

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        if (note != null) Text(note, color = theme.muted, fontSize = 13.sp)
        val loaded = summary
        when {
            loaded != null -> {
                for (section in loaded.sections) {
                    SectionCard(section)
                    // The server's own description follows its name and version.
                    if (section.id == "server" && loaded.description != null) TextCard("Description") { RichText(markdown(loaded.description!!), actions) }
                }
                loaded.privacyPolicy?.let { policy -> TextCard("Privacy policy") { RichText(markdown(policy), actions) } }
                loaded.mediaPolicy?.let { policy -> TextCard("Media policy") { RichText(markdown(policy), actions) } }
            }
            failure != null -> ErrorLine("Couldn't load $host's information. $failure", onRetry = { attempt++ })
            else -> Loading()
        }
        OutlinedButton({ nav.externalLink = "https://$host/" }, Modifier.fillMaxWidth()) { Text("Open $host in browser") }
    }
}

@Composable
private fun SectionCard(section: ServerInfoSummary.Section) {
    val theme = LocalAppTheme.current
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(section.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
        HorizontalDivider()
        SelectionContainer {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                for (row in section.rows) {
                    if (row.value.isEmpty()) {
                        Text(row.label, fontSize = 14.sp)
                    } else {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(row.label, color = theme.muted, fontSize = 14.sp, modifier = Modifier.weight(1f))
                            Text(
                                row.value, fontSize = if (row.isCode) 12.sp else 14.sp, fontFamily = if (row.isCode) FontFamily.Monospace else null,
                                textAlign = TextAlign.End, modifier = Modifier.weight(1.4f),
                            )
                        }
                    }
                }
            }
        }
        section.footer?.let { Text(it, color = theme.muted, fontSize = 12.sp) }
    }
}

@Composable
private fun TextCard(title: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
        HorizontalDivider()
        content()
    }
}
