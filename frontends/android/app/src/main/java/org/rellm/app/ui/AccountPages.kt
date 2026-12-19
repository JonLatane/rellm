package org.rellm.app.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.rellm.core.FeedMode
import org.rellm.core.content.EmbedNetwork
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.RellmDataSource

/** Reader preferences: the default feed, social embeds, the events layout, and the debug switches. */
@Composable
fun SettingsPage() {
    val model = LocalModel.current
    val prefs = model.prefs
    val branding by model.branding.collectAsState()
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("Settings", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        NotificationsSetting()
        SectionHeader("Default Posts Feed")
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(prefs.defaultFeed == null, { prefs.chooseDefaultFeed(null) }, label = { Text("Server's (${branding.defaultFeedMode.title})") })
            for (mode in FeedMode.entries) FilterChip(prefs.defaultFeed == mode, { prefs.chooseDefaultFeed(mode) }, label = { Text(mode.title) })
        }
        SectionHeader("Events")
        ToggleRow("Open Events as a calendar", prefs.prefersCalendar) { prefs.choosePrefersCalendar(it) }
        SectionHeader("Calendar")
        ToggleRow("Group Crowded Events", prefs.groupsCrowdedEvents) { prefs.chooseGroupsCrowdedEvents(it) }
        Text("In the calendar's week and day, events at about the same time (starting within minutes of each other, ending within half an hour) become one block that opens all of them. Off, each is its own block, side by side.", fontSize = 12.sp, color = LocalAppTheme.current.muted)
        SectionHeader("Embed Social Links")
        for (network in EmbedNetwork.entries) ToggleRow("Embed ${network.title} links", network !in prefs.disabledEmbeds) { prefs.setEmbedEnabled(network, it) }
        SectionHeader("Debug")
        ToggleRow("Show posts linked to custom tabs", prefs.showFeaturedPosts) { prefs.showFeaturedPosts = it }
        ToggleRow("Show Mastodon/Bluesky posts with sensitive media", prefs.showSensitiveMedia) { prefs.showSensitiveMedia = it }
        Text("Debug switches last until the app is closed.", fontSize = 12.sp, color = LocalAppTheme.current.muted)
    }
}

@Composable
fun ToggleRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Switch(checked, onChange)
    }
}
