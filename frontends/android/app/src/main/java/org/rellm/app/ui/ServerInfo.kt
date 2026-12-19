package org.rellm.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.draw.clip
import coil3.compose.AsyncImage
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
 * A server's public information: exactly what the web app's Server Information page shows an anonymous visitor -- its About, Theme, Settings,
 * Federation and CDN tabs, read-only, with that page's headings (`ServerInfoSummary` decides what is shown, so this stays in step with the web
 * page). Every server chip in the Accounts panel opens it, and an account that isn't an admin gets it in place of the settings editor.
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
            val admins = try { data.serverAdminNames() } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
            summary = ServerInfoSummary.of(configuration, host, version, admins)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (summary == null) failure = writeFailure(e)
        }
    }

    val actions = rememberRichActions()
    fun markdown(text: String) = MarkdownParser(org.rellm.core.ServerEndpoint(host)?.origin ?: model.endpoint.origin).parse(text).withoutImages()

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        if (note != null) Text(note, color = theme.muted, fontSize = 13.sp)
        val loaded = summary
        when {
            loaded != null -> {
                for (tab in ServerInfoSummary.tabs) {
                    Text(tab, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                    for (section in loaded.sections.filter { it.tab == tab }) {
                        when {
                            section.markdown != null -> TextCard(section.title) { RichText(markdown(section.markdown!!), actions) }
                            section.imageMediaId != null -> TextCard(section.title) {
                                AsyncImage(
                                    org.rellm.core.ServerEndpoint(host)?.mediaUrl(section.imageMediaId!!, "medium"), "Server image",
                                    Modifier.size(160.dp).clip(RoundedCornerShape(12.dp)),
                                )
                            }
                            else -> SectionCard(section)
                        }
                    }
                }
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
    }
}

@Composable
private fun TextCard(title: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        // The description has no heading on the web page.
        if (title.isNotEmpty()) {
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
            HorizontalDivider()
        }
        content()
    }
}
