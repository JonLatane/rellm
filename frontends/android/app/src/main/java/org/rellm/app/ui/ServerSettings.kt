package org.rellm.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.rellm.core.feed.ByteUnit
import org.rellm.core.feed.FeatureDraft
import org.rellm.core.feed.FeatureKind
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.PermissionSet
import org.rellm.core.feed.ServerAboutDraft
import org.rellm.core.feed.ServerColorField
import org.rellm.core.feed.ServerColorValue
import org.rellm.core.feed.VisibilityChoice
import rellm.Permissions
import rellm.ServerConfigurationOuterClass.CalendarDisplayMode
import rellm.ServerConfigurationOuterClass.DefaultPostsSort
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import rellm.VisibilityModeration.Moderation

private sealed interface SettingsSection {
    data object Home : SettingsSection
    data object About : SettingsSection
    data object Theme : SettingsSection
    data class Feature(val kind: FeatureKind) : SettingsSection
    data object Permissions : SettingsSection
    data class PermissionList(val set: PermissionSet) : SettingsSection
    data object Market : SettingsSection
}

/**
 * Server settings for an admin: About, Theme colors, each feature's defaults, the default permission sets and the Market switch. Every
 * save reads the configuration afresh and writes back only the part that was edited. (Navigation tabs, sign-in providers, federation
 * keys, CDN, cluster and custom CSS are edited in the web app.)
 */
@Composable
fun ServerSettingsPage(host: String) {
    val model = LocalModel.current
    val book by model.accounts.bookFlow.collectAsState()
    val account = book.activeRellmAccount(host)
    if (account == null) { EmptyState("Sign in as an admin of $host to change its settings"); return }
    val data = remember(account.id) { model.dataSource(host, account.id) }
    val scope = rememberCoroutineScope()
    var configuration by remember(account.id) { mutableStateOf<ServerConfiguration?>(null) }
    var isAdmin by remember(account.id) { mutableStateOf(true) }
    var loadFailed by remember(account.id) { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    var section by remember { mutableStateOf<SettingsSection>(SettingsSection.Home) }

    suspend fun load() {
        runCatching { data.viewer() }.getOrNull()?.let { isAdmin = it.isAdmin }
        try { configuration = data.serverConfiguration(); loadFailed = null } catch (e: CancellationException) { throw e } catch (e: Exception) { loadFailed = writeFailure(e) }
    }
    LaunchedEffect(account.id) { load() }
    /** Saves one edit; true when the server accepted it. */
    suspend fun save(edit: (ServerConfiguration.Builder) -> Unit): Boolean {
        if (saving) return false
        saving = true; error = null; notice = null
        return try {
            configuration = data.configureServer(edit); notice = "Saved."
            if (host == model.endpoint.host) model.refreshNow()
            true
        } catch (e: CancellationException) { throw e } catch (e: Exception) { error = writeFailure(e); false } finally { saving = false }
    }

    // The system back button steps out of a section first.
    androidx.activity.compose.BackHandler(section != SettingsSection.Home) { section = if (section is SettingsSection.PermissionList) SettingsSection.Permissions else SettingsSection.Home; error = null; notice = null }
    val current = configuration
    when {
        current == null -> if (loadFailed != null) ErrorLine("Couldn't load the settings. ${loadFailed}", onRetry = { loadFailed = null; scope.launch { load() } }) else Loading()
        !isAdmin -> EmptyState("Only admins can change $host's settings")
        else -> Column(Modifier.fillMaxSize()) {
            // A small breadcrumb back to the list.
            if (section != SettingsSection.Home) TextButton({ section = if (section is SettingsSection.PermissionList) SettingsSection.Permissions else SettingsSection.Home; error = null; notice = null }) { Text("← ${if (section is SettingsSection.PermissionList) "Permissions" else "Server Settings"}") }
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                when (val s = section) {
                    SettingsSection.Home -> SettingsHome { section = it }
                    SettingsSection.About -> AboutForm(current, saving, error, notice) { edit -> save(edit) }
                    SettingsSection.Theme -> ThemeForm(current, saving, error, notice) { edit -> save(edit) }
                    is SettingsSection.Feature -> FeatureForm(current, s.kind, saving, error, notice) { edit -> save(edit) }
                    SettingsSection.Permissions -> {
                        Text("What each kind of visitor can do before an admin changes it for one person.", color = LocalAppTheme.current.muted, fontSize = 13.sp)
                        for (set in PermissionSet.entries) OutlinedButton({ section = SettingsSection.PermissionList(set) }, Modifier.fillMaxWidth()) { Text(set.label, Modifier.weight(1f)); Text("›") }
                    }
                    is SettingsSection.PermissionList -> PermissionListForm(current, s.set, saving, error, notice) { edit -> save(edit) }
                    SettingsSection.Market -> MarketForm(current, saving, error, notice) { edit -> save(edit) }
                }
            }
        }
    }
}

@Composable
private fun SettingsHome(open: (SettingsSection) -> Unit) {
    val theme = LocalAppTheme.current
    @Composable
    fun row(title: String, target: SettingsSection) {
        Row(Modifier.fillMaxWidth().clickable { open(target) }.padding(vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(title, Modifier.weight(1f)); Text("›", color = theme.muted)
        }
        HorizontalDivider()
    }
    row("About", SettingsSection.About)
    row("Theme colors", SettingsSection.Theme)
    SectionHeader("Features", Modifier)
    for (kind in FeatureKind.entries) row(kind.label, SettingsSection.Feature(kind))
    SectionHeader("Accounts", Modifier)
    row("Default permissions", SettingsSection.Permissions)
    SectionHeader("Commerce", Modifier)
    row("Market", SettingsSection.Market)
    Text(
        "Navigation tabs, sign-in providers, federation keys, CDN, cluster and custom CSS are edited in the web app.",
        color = theme.muted, fontSize = 12.sp,
    )
}

/** What the last save said, and the Save button. */
@Composable
private fun SaveSection(dirty: Boolean, saving: Boolean, error: String?, notice: String?, onSave: suspend () -> Unit) {
    val scope = rememberCoroutineScope()
    error?.let { ErrorLine(it) }
    if (notice != null && !dirty) Text("✓ $notice", color = Color(0xFF2E9E5B), fontSize = 13.sp)
    Button({ scope.launch { onSave() } }, Modifier.fillMaxWidth(), enabled = dirty && !saving) { Text(if (saving) "Saving…" else "Save") }
}

@Composable
private fun AboutForm(config: ServerConfiguration, saving: Boolean, error: String?, notice: String?, save: suspend ((ServerConfiguration.Builder) -> Unit) -> Boolean) {
    var draft by remember { mutableStateOf(ServerAboutDraft.of(config)) }
    var saved by remember { mutableStateOf(draft) }
    Text("About", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
    OutlinedTextField(draft.name, { draft = draft.copy(name = it) }, Modifier.fillMaxWidth(), label = { Text("Name") }, singleLine = true)
    OutlinedTextField(draft.shortName, { draft = draft.copy(shortName = it) }, Modifier.fillMaxWidth(), label = { Text("Short name") }, singleLine = true)
    OutlinedTextField(draft.description, { draft = draft.copy(description = it) }, Modifier.fillMaxWidth(), label = { Text("Description (Markdown)") }, minLines = 3, maxLines = 12, supportingText = { Text("Shown on the About tab and in link previews.") })
    OutlinedTextField(draft.privacyPolicy, { draft = draft.copy(privacyPolicy = it) }, Modifier.fillMaxWidth(), label = { Text("Privacy policy (Markdown)") }, minLines = 3, maxLines = 12)
    OutlinedTextField(draft.mediaPolicy, { draft = draft.copy(mediaPolicy = it) }, Modifier.fillMaxWidth(), label = { Text("Media policy (Markdown)") }, minLines = 3, maxLines = 12)
    ToggleRow("Hide the Countabilibar", draft.disableCountabilibar) { draft = draft.copy(disableCountabilibar = it) }
    SaveSection(draft != saved, saving, error, notice) { val edit = draft; if (save { edit.apply(it) }) saved = edit }
}

@Composable
private fun <T> Choice(label: String, value: T, choices: List<T>, text: (T) -> String, onChange: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        OutlinedButton({ open = true }, Modifier.fillMaxWidth()) { Text("$label: ${text(value)}", Modifier.weight(1f)) }
        DropdownMenu(open, { open = false }) { for (choice in choices) DropdownMenuItem(text = { Text(text(choice)) }, onClick = { open = false; onChange(choice) }) }
    }
}

@Composable
private fun FeatureForm(config: ServerConfiguration, kind: FeatureKind, saving: Boolean, error: String?, notice: String?, save: suspend ((ServerConfiguration.Builder) -> Unit) -> Boolean) {
    var draft by remember(kind) { mutableStateOf(FeatureDraft.of(config, kind)) }
    var saved by remember(kind) { mutableStateOf(draft) }
    val (userText, userUnit) = remember(kind) { ByteUnit.display(draft.defaultUserAllocationBytes) }
    val (serverText, serverUnit) = remember(kind) { ByteUnit.display(draft.serverAllocationBytes) }
    var userAllocation by remember(kind) { mutableStateOf(userText) }
    var userUnitChoice by remember(kind) { mutableStateOf(userUnit) }
    var serverAllocation by remember(kind) { mutableStateOf(serverText) }
    var serverUnitChoice by remember(kind) { mutableStateOf(serverUnit) }
    val allocationsValid = kind != FeatureKind.MEDIA || (userUnitChoice.bytesForText(userAllocation) != null && serverUnitChoice.bytesForText(serverAllocation) != null)
    val effective = if (kind == FeatureKind.MEDIA) draft.copy(
        defaultUserAllocationBytes = userUnitChoice.bytesForText(userAllocation) ?: draft.defaultUserAllocationBytes,
        serverAllocationBytes = serverUnitChoice.bytesForText(serverAllocation) ?: draft.serverAllocationBytes,
    ) else draft
    val muted = LocalAppTheme.current.muted
    Text(kind.label, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
    ToggleRow("Visible", draft.visible) { draft = draft.copy(visible = it) }
    Text("Hidden features are removed from navigation and refuse new content.", color = muted, fontSize = 12.sp)
    SectionHeader("New content defaults", Modifier)
    Choice("Moderation", draft.defaultModeration, listOf(Moderation.UNMODERATED, Moderation.PENDING), { if (it == Moderation.PENDING) "Pending approval" else "Unmoderated" }) { draft = draft.copy(defaultModeration = it) }
    Choice("Visibility", VisibilityChoice.of(draft.defaultVisibility) ?: VisibilityChoice.SERVER_PUBLIC, listOf(VisibilityChoice.PRIVATE, VisibilityChoice.LIMITED, VisibilityChoice.SERVER_PUBLIC, VisibilityChoice.GLOBAL_PUBLIC), { it.label }) { draft = draft.copy(defaultVisibility = it.proto) }
    if (kind != FeatureKind.MEDIA) {
        SectionHeader("Names", Modifier)
        OutlinedTextField(draft.aliasSingular, { draft = draft.copy(aliasSingular = it) }, Modifier.fillMaxWidth(), label = { Text("Singular (e.g. Post)") }, singleLine = true)
        OutlinedTextField(draft.aliasPlural, { draft = draft.copy(aliasPlural = it) }, Modifier.fillMaxWidth(), label = { Text("Plural (e.g. Posts)") }, singleLine = true)
    }
    if (kind == FeatureKind.POSTS || kind == FeatureKind.EVENTS) ToggleRow("Allow replies", draft.enableReplies) { draft = draft.copy(enableReplies = it) }
    if (kind == FeatureKind.POSTS) {
        SectionHeader("Posts page", Modifier)
        Choice("Default sort", draft.defaultSort, listOf(DefaultPostsSort.DEFAULT_POSTS_SORT_RECENT, DefaultPostsSort.DEFAULT_POSTS_SORT_POPULAR, DefaultPostsSort.DEFAULT_POSTS_SORT_FOLLOWING), {
            when (it) { DefaultPostsSort.DEFAULT_POSTS_SORT_POPULAR -> "Popular"; DefaultPostsSort.DEFAULT_POSTS_SORT_FOLLOWING -> "Following"; else -> "Recent" }
        }) { draft = draft.copy(defaultSort = it) }
    }
    if (kind == FeatureKind.EVENTS) {
        SectionHeader("Calendar", Modifier)
        OutlinedTextField(draft.calendarLookbackDays, { draft = draft.copy(calendarLookbackDays = it) }, Modifier.fillMaxWidth(), label = { Text("Days of past events to load") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
        Choice("Default calendar view", draft.calendarDisplayMode, listOf(CalendarDisplayMode.CALENDAR_DISPLAY_DAY, CalendarDisplayMode.CALENDAR_DISPLAY_WEEK, CalendarDisplayMode.CALENDAR_DISPLAY_MONTH), {
            when (it) { CalendarDisplayMode.CALENDAR_DISPLAY_DAY -> "Day"; CalendarDisplayMode.CALENDAR_DISPLAY_MONTH -> "Month"; else -> "Week" }
        }) { draft = draft.copy(calendarDisplayMode = it) }
        ToggleRow("Show started or long events by default", draft.showStartedOrLongEventsByDefault) { draft = draft.copy(showStartedOrLongEventsByDefault = it) }
    }
    if (kind == FeatureKind.MEDIA) {
        SectionHeader("Storage allowance", Modifier)
        @Composable
        fun allocation(title: String, text: String, unit: ByteUnit, onText: (String) -> Unit, onUnit: (ByteUnit) -> Unit) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(title, Modifier.weight(1f))
                OutlinedTextField(text, onText, Modifier.size(width = 110.dp, height = 56.dp), singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                var open by remember { mutableStateOf(false) }
                Box {
                    OutlinedButton({ open = true }) { Text(unit.label) }
                    DropdownMenu(open, { open = false }) { for (u in ByteUnit.entries) DropdownMenuItem(text = { Text(u.label) }, onClick = { open = false; onUnit(u) }) }
                }
            }
        }
        allocation("Per user", userAllocation, userUnitChoice, { userAllocation = it }, { userUnitChoice = it })
        allocation("Whole server", serverAllocation, serverUnitChoice, { serverAllocation = it }, { serverUnitChoice = it })
        if (!allocationsValid) ErrorLine("Enter sizes as numbers.")
        val settings = config.mediaSettings
        fun size(bytes: Long) = ByteUnit.display(bytes).let { "${it.first} ${it.second.label}" }
        Text("The server is using ${size(settings.serverMediaUsageBytes)} of media and ${size(settings.serverObjectStorageUsageBytes)} of object storage.", color = muted, fontSize = 12.sp)
        SectionHeader("Serving", Modifier)
        ToggleRow("Block anonymous cross-origin media access", draft.blockCorsAnonymousMediaAccess) { draft = draft.copy(blockCorsAnonymousMediaAccess = it) }
        ToggleRow("Licensed media is visible to everyone", draft.licensedMediaVisibleGlobally) { draft = draft.copy(licensedMediaVisibleGlobally = it) }
        ToggleRow("HLS streaming for video", draft.hlsStreamingEnabled) { draft = draft.copy(hlsStreamingEnabled = it) }
        SectionHeader("Link previews", Modifier)
        ToggleRow("Don't generate link preview images", draft.disableLinkPreviewImages) { draft = draft.copy(disableLinkPreviewImages = it) }
        ToggleRow("Prefer a page's own preview image", draft.preferMetadataForLinkPreviewImages) { draft = draft.copy(preferMetadataForLinkPreviewImages = it) }
    }
    SaveSection(effective != saved && allocationsValid, saving, error, notice) { val edit = effective; if (save { edit.apply(it, kind) }) saved = edit }
}

@Composable
private fun PermissionListForm(config: ServerConfiguration, set: PermissionSet, saving: Boolean, error: String?, notice: String?, save: suspend ((ServerConfiguration.Builder) -> Unit) -> Boolean) {
    val initial = remember(set) { set.permissions(config).toSet() }
    var chosen by remember(set) { mutableStateOf(initial) }
    var saved by remember(set) { mutableStateOf(initial) }
    Text(set.label, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
    for (permission in PermissionSet.grantable) ToggleRow(PermissionSet.label(permission), permission in chosen) { on -> chosen = if (on) chosen + permission else chosen - permission }
    SaveSection(chosen != saved, saving, error, notice) {
        // Keep the server's own order for what it already had, then add the rest.
        val existing = set.permissions(config).filter { it in chosen }
        val list = existing + PermissionSet.grantable.filter { it in chosen && it !in existing }
        if (save { set.set(list, it) }) saved = chosen
    }
}

@Composable
private fun ThemeForm(config: ServerConfiguration, saving: Boolean, error: String?, notice: String?, save: suspend ((ServerConfiguration.Builder) -> Unit) -> Boolean) {
    val start = remember { ServerColorField.entries.associateWith { it.argb(config.serverInfo.colors) } }
    var hexes by remember { mutableStateOf(start.mapValues { (_, v) -> v?.let { ServerColorValue.hex(it) } ?: "" }) }
    var saved by remember { mutableStateOf(hexes) }
    val parsed = hexes.mapValues { (_, text) -> if (text.isBlank()) null else ServerColorValue.argb(text) }
    val valid = hexes.all { (field, text) -> text.isBlank() || parsed[field] != null }
    Text("Theme colors", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
    for (field in ServerColorField.entries) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.size(36.dp).clip(CircleShape).background(parsed[field]?.let { Color(it) } ?: LocalAppTheme.current.surfaceVariant))
            OutlinedTextField(
                hexes[field] ?: "", { hexes = hexes + (field to it) }, Modifier.weight(1f), label = { Text(field.label) }, singleLine = true,
                placeholder = { Text("#rrggbb (blank = default)") }, isError = !(hexes[field].isNullOrBlank() || parsed[field] != null),
            )
        }
    }
    Text("Primary tints buttons and accents; Navigation the tab bar. Author, Admin and Moderator color those badges.", color = LocalAppTheme.current.muted, fontSize = 12.sp)
    SaveSection(hexes != saved && valid, saving, error, notice) {
        val values = parsed
        val ok = save { configuration ->
            val themed = configuration.serverInfo.colors.toBuilder()
            for (field in ServerColorField.entries) field.set(values[field], themed)
            configuration.serverInfo = configuration.serverInfo.toBuilder().setColors(themed).build()
        }
        if (ok) saved = hexes
    }
}

@Composable
private fun MarketForm(config: ServerConfiguration, saving: Boolean, error: String?, notice: String?, save: suspend ((ServerConfiguration.Builder) -> Unit) -> Boolean) {
    var enabled by remember { mutableStateOf(config.marketSettings.enabled) }
    var saved by remember { mutableStateOf(enabled) }
    val muted = LocalAppTheme.current.muted
    Text("Market", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
    ToggleRow("Open the Market", enabled) { enabled = it }
    Text(if (config.marketSettings.stripeConfigured) "Stripe is set up: the web Market can take payments." else "Stripe isn't set up yet, so the web Market can't take payments.", color = muted, fontSize = 12.sp)
    Text("Stripe keys and App Store details are edited in the web app.", color = muted, fontSize = 12.sp)
    SaveSection(enabled != saved, saving, error, notice) { val on = enabled; if (save { it.marketSettings = it.marketSettings.toBuilder().setEnabled(on).build() }) saved = on }
}
