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
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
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
import org.rellm.core.feed.ApnsKeysDraft
import org.rellm.core.feed.AppStoreAdmin
import org.rellm.core.feed.AppStoreSettingsDraft
import org.rellm.core.feed.ByteUnit
import org.rellm.core.feed.CdnDraft
import org.rellm.core.feed.ClusterDraft
import org.rellm.core.feed.FcmKeyDraft
import org.rellm.core.feed.FederatedHostDraft
import org.rellm.core.feed.FederationDraft
import org.rellm.core.feed.LogoSlot
import org.rellm.core.feed.MediaChoice
import org.rellm.core.feed.NavigationDraft
import org.rellm.core.feed.NavigationPages
import org.rellm.core.feed.NavigationTabDraft
import org.rellm.core.feed.ProviderSpec
import org.rellm.core.feed.Providers
import org.rellm.core.feed.SearchDraft
import org.rellm.core.feed.SignInChoices
import org.rellm.core.feed.SignInDraft
import org.rellm.core.feed.toggled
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
import rellm.ServerConfigurationOuterClass.ContactProtocol
import rellm.ServerConfigurationOuterClass.NavigationTab
import rellm.ServerConfigurationOuterClass.DefaultPostsSort
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import rellm.VisibilityModeration.Moderation

private sealed interface SettingsSection {
    data object Home : SettingsSection
    data object About : SettingsSection
    data object Theme : SettingsSection
    data class Feature(val kind: FeatureKind) : SettingsSection
    data object Search : SettingsSection
    data object Permissions : SettingsSection
    data class PermissionList(val set: PermissionSet) : SettingsSection
    data object SignIn : SettingsSection
    data object Market : SettingsSection
    data object Federation : SettingsSection
    data object Cdn : SettingsSection
    data object Cluster : SettingsSection
}

/**
 * Server settings for an admin -- everything the web app's Server Information page edits except the custom CSS: About, theme (colors, logo
 * and navigation tabs), each feature's defaults, search, the default permission sets, sign-in and contact (with the text-message and email
 * providers), the Market and its payment providers, federation, CDN and cluster. Every save reads the configuration afresh and writes
 * back only the part that was edited.
 */
@Composable
fun ServerSettingsPage(host: String, accountId: String) {
    val model = LocalModel.current
    val book by model.accounts.bookFlow.collectAsState()
    // The very account whose row opened this page: another account on the same server may not be an admin.
    val account = book.rellm.firstOrNull { it.id == accountId && it.host == host && it.enabled && !it.needsPassword }
    if (account == null) { ServerInfoPage(host, "Sign in as an admin of $host to change its settings."); return }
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
        !isAdmin -> ServerInfoPage(host, "Only admins can change $host's settings.")
        else -> Column(Modifier.fillMaxSize()) {
            // A small breadcrumb back to the list.
            if (section != SettingsSection.Home) TextButton({ section = if (section is SettingsSection.PermissionList) SettingsSection.Permissions else SettingsSection.Home; error = null; notice = null }) { Text("← ${if (section is SettingsSection.PermissionList) "Permissions" else "Server Settings"}") }
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                when (val s = section) {
                    SettingsSection.Home -> SettingsHome { section = it }
                    SettingsSection.About -> AboutForm(current, saving, error, notice) { edit -> save(edit) }
                    SettingsSection.Theme -> ThemeForm(current, account, saving, error, notice) { edit -> save(edit) }
                    SettingsSection.Search -> SearchForm(current, saving, error, notice) { edit -> save(edit) }
                    SettingsSection.SignIn -> SignInForm(current, { configuration ?: current }, { error }, saving, error, notice) { edit -> save(edit) }
                    SettingsSection.Federation -> FederationForm(current, saving, error, notice) { edit -> save(edit) }
                    SettingsSection.Cdn -> CdnForm(current, saving, error, notice) { edit -> save(edit) }
                    SettingsSection.Cluster -> ClusterForm(current, saving, error, notice) { edit -> save(edit) }
                    is SettingsSection.Feature -> FeatureForm(current, s.kind, saving, error, notice) { edit -> save(edit) }
                    SettingsSection.Permissions -> {
                        Text("What each kind of visitor can do before an admin changes it for one person.", color = LocalAppTheme.current.muted, fontSize = 13.sp)
                        for (set in PermissionSet.entries) OutlinedButton({ section = SettingsSection.PermissionList(set) }, Modifier.fillMaxWidth()) { Text(set.label, Modifier.weight(1f)); Text("›") }
                    }
                    is SettingsSection.PermissionList -> PermissionListForm(current, s.set, saving, error, notice) { edit -> save(edit) }
                    SettingsSection.Market -> MarketForm(
                        current, saving, error, notice,
                        // Connecting changes the server's configuration: it is read again, so nothing saved from here afterwards undoes it.
                        setUpAppStore = { bundleId, replacing -> data.setUpAppStore(bundleId, replacing).also { if (bundleId.isNotEmpty()) load() } },
                    ) { edit -> save(edit) }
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
    row("Theme and navigation", SettingsSection.Theme)
    Text("Custom CSS is only editable in the web app.", color = theme.muted, fontSize = 12.sp)
    SectionHeader("Features", Modifier)
    for (kind in FeatureKind.entries) row(kind.label, SettingsSection.Feature(kind))
    row("Search", SettingsSection.Search)
    row("Permissions", SettingsSection.Permissions)
    SectionHeader("Accounts", Modifier)
    row("Sign-in and contact", SettingsSection.SignIn)
    row("Market and payments", SettingsSection.Market)
    SectionHeader("Network", Modifier)
    row("Federation", SettingsSection.Federation)
    row("CDN", SettingsSection.Cdn)
    row("Cluster", SettingsSection.Cluster)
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
internal fun <T> Choice(label: String, value: T, choices: List<T>, text: (T) -> String, onChange: (T) -> Unit) {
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


private typealias Save = suspend ((ServerConfiguration.Builder) -> Unit) -> Boolean

@Composable
private fun FormTitle(text: String) = Text(text, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)

@Composable
private fun Note(text: String) = Text(text, color = LocalAppTheme.current.muted, fontSize = 12.sp)

@Composable
private fun SearchForm(config: ServerConfiguration, saving: Boolean, error: String?, notice: String?, save: Save) {
    val search = config.searchSettings
    var draft by remember { mutableStateOf(SearchDraft.of(config)) }
    var saved by remember { mutableStateOf(draft) }
    FormTitle("Search")
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text("Semantic search", Modifier.weight(1f))
        androidx.compose.material3.Switch(draft.enabled, { draft = draft.copy(enabled = it) }, enabled = search.embeddingServiceAvailable)
    }
    Note(if (search.embeddingServiceAvailable) "Finds posts and events by meaning, not just words." else "This server has no embedding service running.")
    if (draft.enabled && !search.modelChosenByCluster && search.availableModelsCount > 0) {
        SectionHeader("Embedding model", Modifier)
        for (option in search.availableModelsList) {
            Row(Modifier.fillMaxWidth().clickable { draft = draft.copy(modelId = option.id) }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                androidx.compose.material3.RadioButton(draft.modelId == option.id, { draft = draft.copy(modelId = option.id) })
                Column(Modifier.weight(1f)) {
                    Text(option.name)
                    Text("${option.dimensions} dimensions · ${option.downloadMegabytes} MB download", color = LocalAppTheme.current.muted, fontSize = 12.sp)
                }
            }
        }
    }
    SaveSection(draft != saved, saving, error, notice) { val edit = draft; if (save { edit.apply(it) }) saved = edit }
}

@Composable
private fun ThemeForm(config: ServerConfiguration, account: org.rellm.core.accounts.RellmAccount, saving: Boolean, error: String?, notice: String?, save: Save) {
    val theme = LocalAppTheme.current
    val start = remember { ServerColorField.entries.associateWith { it.argb(config.serverInfo.colors) } }
    var hexes by remember { mutableStateOf(start.mapValues { (_, v) -> v?.let { ServerColorValue.hex(it) } ?: "" }) }
    var savedHexes by remember { mutableStateOf(hexes) }
    val parsed = hexes.mapValues { (_, text) -> if (text.isBlank()) null else ServerColorValue.argb(text) }
    val valid = hexes.all { (field, text) -> text.isBlank() || parsed[field] != null }
    FormTitle("Theme and navigation")
    SectionHeader("Colors", Modifier)
    for (field in ServerColorField.entries) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.size(36.dp).clip(CircleShape).background(parsed[field]?.let { Color(it) } ?: theme.surfaceVariant))
            OutlinedTextField(
                hexes[field] ?: "", { hexes = hexes + (field to it) }, Modifier.weight(1f), label = { Text(field.label) }, singleLine = true,
                placeholder = { Text("#rrggbb (blank = default)") }, isError = !(hexes[field].isNullOrBlank() || parsed[field] != null),
            )
        }
    }
    Note("Primary tints buttons and accents; Navigation the tab bar. Author, Admin and Moderator color those badges.")
    SaveSection(hexes != savedHexes && valid, saving, error, notice) {
        val values = parsed
        val ok = save { configuration ->
            val themed = configuration.serverInfo.colors.toBuilder()
            for (field in ServerColorField.entries) field.set(values[field], themed)
            configuration.serverInfo = configuration.serverInfo.toBuilder().setColors(themed).build()
        }
        if (ok) savedHexes = hexes
    }

    // Logo
    HorizontalDivider()
    SectionHeader("Logo", Modifier)
    var slot by remember { mutableStateOf<LogoSlot?>(null) }
    val scope = rememberCoroutineScope()
    suspend fun saveLogo(which: LogoSlot, mediaId: String?) {
        save { configuration ->
            val logo = configuration.serverInfo.logo.toBuilder()
            which.set(mediaId, logo)
            configuration.serverInfo = configuration.serverInfo.toBuilder().setLogo(logo).build()
        }
    }
    for (which in LogoSlot.entries) {
        val id = which.mediaId(config.serverInfo.logo)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(which.label, Modifier.weight(1f))
            if (id != null) MediaIdImage(
                account.host, id, Modifier.size(width = if (which.isWide) 64.dp else 36.dp, height = 36.dp).clip(RoundedCornerShape(8.dp)),
                contentScale = androidx.compose.ui.layout.ContentScale.Fit, description = "${which.label} logo",
            )
            if (id != null) TextButton({ scope.launch { saveLogo(which, null) } }, enabled = !saving) { Text("Remove", color = MaterialTheme.colorScheme.error) }
            TextButton({ slot = which }, enabled = !saving) { Text(if (id == null) "Choose" else "Change") }
        }
    }
    Note("Pick images from your media, or upload new ones. They must be visible to everyone to be used as a logo.")
    slot?.let { chosen ->
        // Tapping an image (or uploading a new one) saves it as the logo at once; Back, a tap outside or Cancel leaves the logo as it was.
        MediaChooserDialog(account, MediaChoice.LOGO, chosen.mediaId(config.serverInfo.logo), onCancel = { slot = null }) { item ->
            slot = null
            scope.launch { saveLogo(chosen, item.mediaId) }
        }
    }

    // Navigation
    HorizontalDivider()
    var nav by remember { mutableStateOf(NavigationDraft.of(config)) }
    var savedNav by remember { mutableStateOf(nav) }
    var editing by remember { mutableStateOf<NavigationTabDraft?>(null) }
    var adding by remember { mutableStateOf(false) }
    SectionHeader("Navigation", Modifier)
    Choice("Tab style", nav.style, NavigationPages.styles, NavigationPages::styleLabel) { nav = nav.copy(style = it) }
    if (nav.tabs.isEmpty()) Note("No tabs: only Home is shown. Add a tab, or restore the default tabs.")
    for (tab in nav.tabs) {
        Row(Modifier.fillMaxWidth().clickable { editing = tab }, verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.width(40.dp)) { TabIconPreview(tab, account.host) }
            Column(Modifier.weight(1f)) {
                Text(tab.title.ifEmpty { tab.targetName })
                Text(tab.path.ifEmpty { tab.targetName }, color = theme.muted, fontSize = 12.sp)
            }
            IconButton({ nav = nav.moving(tab.id, -1) }, enabled = tab.id != nav.tabs.first().id) { Icon(Icons.Filled.KeyboardArrowUp, "Move up") }
            IconButton({ nav = nav.moving(tab.id, 1) }, enabled = tab.id != nav.tabs.last().id) { Icon(Icons.Filled.KeyboardArrowDown, "Move down") }
            IconButton({ nav = nav.removing(tab.id) }) { Icon(Icons.Filled.Delete, "Remove ${tab.title.ifEmpty { tab.targetName }}") }
        }
        HorizontalDivider()
    }
    TextButton({ nav = nav.withDefaultTabs() }) { Text("Restore Default Tabs") }
    Box {
        OutlinedButton({ adding = true }) { Icon(Icons.Filled.Add, null); Spacer(Modifier.width(6.dp)); Text("Add Tab") }
        DropdownMenu(adding, { adding = false }) {
            for (page in NavigationPages.choosable) DropdownMenuItem(text = { Text(NavigationPages.label(page)) }, onClick = { adding = false; editing = NavigationTabDraft(-1, NavigationTabDraft.Target.Page(page)) })
            DropdownMenuItem(text = { Text("A post") }, onClick = { adding = false; editing = NavigationTabDraft(-1, NavigationTabDraft.Target.Post("")) })
            DropdownMenuItem(text = { Text("Your profile") }, onClick = { adding = false; editing = NavigationTabDraft(-1, NavigationTabDraft.Target.Profile) })
        }
    }
    SectionHeader("Home", Modifier)
    val homeChoices = listOf<NavigationDraft.HomeTarget>(NavigationDraft.HomeTarget.Home) +
        NavigationPages.homeChoices.filter { it != NavigationTab.HOME_TAB }.map { NavigationDraft.HomeTarget.Page(it) } + NavigationDraft.HomeTarget.Post
    Choice("Home page", nav.homeTarget, homeChoices, { target ->
        when (target) { NavigationDraft.HomeTarget.Home -> "Home"; is NavigationDraft.HomeTarget.Page -> NavigationPages.label(target.page); NavigationDraft.HomeTarget.Post -> "A post" }
    }) { nav = nav.copy(homeTarget = it) }
    if (nav.homeTarget == NavigationDraft.HomeTarget.Post) OutlinedTextField(nav.homePostId, { nav = nav.copy(homePostId = it) }, Modifier.fillMaxWidth(), label = { Text("Post ID") }, singleLine = true)
    ToggleRow("Show the events strip", nav.showEventsStrip) { nav = nav.copy(showEventsStrip = it) }
    if (nav.showEventsStrip) {
        ToggleRow("Strip starts as a row", nav.eventsStripAsRow) { nav = nav.copy(eventsStripAsRow = it) }
        Choice("Strip calendar view", nav.eventsStripMode, NavigationPages.calendarModes, NavigationPages::calendarLabel) { nav = nav.copy(eventsStripMode = it) }
    }
    Note("Pinned posts are chosen from a post's own page.")
    SaveSection(nav != savedNav, saving, error, notice) { val edit = nav; if (save { edit.apply(it) }) savedNav = edit }
    editing?.let { tab ->
        NavigationTabDialog(tab, account, onDismiss = { editing = null }) { done ->
            nav = if (done.id < 0) nav.adding(done) else nav.replacing(done)
            editing = null
        }
    }
}

/** For a secret being typed: the keyboard's password mode, so it isn't suggested, learned or auto-corrected. */
private val SecretKeyboard = KeyboardOptions(autoCorrectEnabled = false, capitalization = KeyboardCapitalization.None, keyboardType = KeyboardType.Password)

@Composable
private fun NavigationTabDialog(initial: NavigationTabDraft, account: org.rellm.core.accounts.RellmAccount, onDismiss: () -> Unit, onDone: (NavigationTabDraft) -> Unit) {
    var tab by remember { mutableStateOf(initial) }
    var choosingImage by remember { mutableStateOf(false) }
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Tab") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                SectionHeader("Opens", Modifier)
                when (val target = tab.target) {
                    is NavigationTabDraft.Target.Page -> Choice("Page", target.page, NavigationPages.choosable, NavigationPages::label) { tab = tab.copy(target = NavigationTabDraft.Target.Page(it)) }
                    is NavigationTabDraft.Target.Post -> OutlinedTextField(target.postId, { tab = tab.copy(target = NavigationTabDraft.Target.Post(it)) }, Modifier.fillMaxWidth(), label = { Text("Post ID") }, singleLine = true)
                    NavigationTabDraft.Target.Profile -> Text("The signed-in person's profile")
                }
                SectionHeader("Icon", Modifier)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    TabIconPreview(tab, account.host, 40.dp)
                    if (tab.usesImage) Text("An image from My Media", color = LocalAppTheme.current.muted)
                    else OutlinedTextField(tab.emoji, { tab = tab.copy(emoji = it) }, Modifier.weight(1f), label = { Text("Emoji icon") }, placeholder = { Text(tab.defaultIcon) }, singleLine = true)
                }
                OutlinedButton({ choosingImage = true }) { Text(if (tab.usesImage) "Change Image…" else "Choose Image…") }
                if (tab.usesImage) TextButton({ tab = tab.useEmoji() }) { Text("Use an Emoji Instead") }
                Note("An image from your media replaces the emoji. It is shown to everyone, so it has to be visible to everyone.")
                SectionHeader("Look", Modifier)
                OutlinedTextField(tab.title, { tab = tab.copy(title = it) }, Modifier.fillMaxWidth(), label = { Text("Title (optional)") }, singleLine = true)
                OutlinedTextField(tab.path, { tab = tab.copy(path = it) }, Modifier.fillMaxWidth(), label = { Text("Path (e.g. events)") }, singleLine = true)
            }
        },
        confirmButton = { TextButton({ onDone(tab) }, enabled = tab.isComplete) { Text("Done") } },
        dismissButton = { TextButton(onDismiss) { Text("Cancel") } },
    )
    if (choosingImage) MediaChooserDialog(account, MediaChoice.TAB_ICON, tab.iconMediaId, onCancel = { choosingImage = false }) { item ->
        choosingImage = false
        tab = tab.chooseImage(item.mediaId)
    }
}

@Composable
private fun SignInForm(config: ServerConfiguration, latest: () -> ServerConfiguration, latestError: () -> String?, saving: Boolean, error: String?, notice: String?, save: Save) {
    var draft by remember { mutableStateOf(SignInDraft.of(config)) }
    var saved by remember { mutableStateOf(draft) }
    FormTitle("Sign-in and contact")
    SectionHeader("Ways to sign up and sign in", Modifier)
    for (feature in SignInChoices.features) ToggleRow(SignInChoices.label(feature), feature in draft.features) { on -> draft = draft.copy(features = if (on) draft.features + feature else draft.features - feature) }
    SectionHeader("Private accounts", Modifier)
    Choice("Strategy", draft.strategy, SignInChoices.strategies, SignInChoices::label) { draft = draft.copy(strategy = it) }
    SectionHeader("Contact methods people can add", Modifier)
    ToggleRow("Phone numbers", ContactProtocol.CONTACT_PROTOCOL_TEL in draft.protocols) { on -> draft = draft.copy(protocols = if (on) draft.protocols + ContactProtocol.CONTACT_PROTOCOL_TEL else draft.protocols - ContactProtocol.CONTACT_PROTOCOL_TEL) }
    ToggleRow("Email addresses", ContactProtocol.CONTACT_PROTOCOL_MAILTO in draft.protocols) { on -> draft = draft.copy(protocols = if (on) draft.protocols + ContactProtocol.CONTACT_PROTOCOL_MAILTO else draft.protocols - ContactProtocol.CONTACT_PROTOCOL_MAILTO) }
    SectionHeader("Text message providers", Modifier)
    for (api in SignInChoices.phoneApis) ToggleRow(SignInChoices.label(api), api in draft.phoneApis) { draft = draft.copy(phoneApis = draft.phoneApis.toggled(api, it)) }
    Note("Used in the order they were turned on. Set up each provider's keys below.")
    SectionHeader("Email providers", Modifier)
    for (api in SignInChoices.emailApis) ToggleRow(SignInChoices.label(api), api in draft.emailApis) { draft = draft.copy(emailApis = draft.emailApis.toggled(api, it)) }
    SaveSection(draft != saved, saving, error, notice) { val edit = draft; if (save { edit.apply(it) }) saved = edit }
    HorizontalDivider()
    SectionHeader("Provider keys", Modifier)
    for (spec in Providers.phone + Providers.email) ProviderCard(spec, config, saving, save)
    HorizontalDivider()
    SectionHeader("Push notifications", Modifier)
    Note("The keys this server notifies the native apps' devices with (new Messages and fulfillment notes). Browsers use the Web Push keys on the web app. A private key is never shown again once saved.")
    ApnsKeysCard(config, latest, saving, latestError, save)
    FcmKeyCard(config, latest, saving, latestError, save)
}

/** Apple Push (APNs): three key slots, a private key write-only (blank keeps the saved one). Saving replaces the server's `APNS_*` environment variables entirely. */
@Composable
private fun ApnsKeysCard(config: ServerConfiguration, latest: () -> ServerConfiguration, saving: Boolean, currentError: () -> String?, save: Save) {
    // The server's reason for this card's own last refused save (not whatever the page says later about another save).
    var refusal by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    var expanded by remember { mutableStateOf(false) }
    var draft by remember { mutableStateOf(ApnsKeysDraft.of(config)) }
    var saved by remember { mutableStateOf(draft) }
    var failure by remember { mutableStateOf<String?>(null) }
    val theme = LocalAppTheme.current
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(theme.surfaceVariant).padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth().clickable { expanded = !expanded }, verticalAlignment = Alignment.CenterVertically) {
            Text("Apple Push (APNs)", Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
            if (saved.usingEnvironment) Text("Environment", color = theme.muted, fontSize = 13.sp) else if (saved.anySaved) Text("On", color = Color(0xFF2E9E5B), fontSize = 13.sp)
            Text(if (expanded) "  ▲" else "  ▼", color = theme.muted)
        }
        if (expanded) {
            Note(
                if (draft.usingEnvironment) "No keys are saved here, so this server uses the APNS_* environment variables it was started with. Saving a key here replaces them."
                else "Keys saved here are used instead of the server's APNS_* environment variables. A private key is never shown again; leave it blank to keep the saved one (paste it again to change its IDs).",
            )
            for (which in ApnsKeysDraft.Which.entries) {
                val slot = draft[which]
                Text(which.label, fontWeight = FontWeight.Medium)
                saved[which].summary.takeIf { it.isNotEmpty() }?.let { Note(it) }
                val plain = KeyboardOptions(autoCorrectEnabled = false, capitalization = KeyboardCapitalization.Characters, keyboardType = KeyboardType.Text)
                OutlinedTextField(slot.teamId, { draft = draft.with(which, slot.copy(teamId = it)) }, Modifier.fillMaxWidth(), label = { Text("Team ID") }, singleLine = true, enabled = !saving, keyboardOptions = plain)
                OutlinedTextField(slot.keyId, { draft = draft.with(which, slot.copy(keyId = it)) }, Modifier.fillMaxWidth(), label = { Text("Key ID") }, singleLine = true, enabled = !saving, keyboardOptions = plain)
                OutlinedTextField(
                    slot.privateKey, { draft = draft.with(which, slot.copy(privateKey = it)) }, Modifier.fillMaxWidth(),
                    label = { Text(if (slot.privateKeySet) "Private key (.p8) — saved; paste to replace" else "Private key (.p8)") }, enabled = !saving, minLines = 1, maxLines = 4,
                    visualTransformation = PasswordVisualTransformation(), keyboardOptions = SecretKeyboard,
                )
            }
            refusal?.let { ErrorLine(it) }
            failure?.let { ErrorLine(it) }
            Button({
                val form = draft
                scope.launch {
                    failure = null
                    refusal = null
                    if (!save { form.apply(it) }) { refusal = currentError() ?: "The server refused the change."; return@launch }
                    // The server's answer, read back: an older server accepts the call and ignores the keys, and a saved key's IDs only change with its private key.
                    val answer = latest()
                    if (form.isConfirmedBy(answer)) { val fresh = ApnsKeysDraft.of(answer); draft = fresh; saved = fresh }
                    else failure = "The server didn't store the push keys as typed. It may be too old to keep them here, or a saved key's IDs can only change together with its private key (paste it again)."
                }
            }, Modifier.fillMaxWidth(), enabled = draft.differsFrom(saved) && !saving) { Text(if (saving) "Saving…" else "Save Apple Push keys") }
        }
    }
}

/** Firebase Push (FCM): the service account key file, write-only (a blank file keeps the saved one; Remove clears it). Saving replaces the server's `FCM_SERVICE_ACCOUNT_JSON` environment variable. */
@Composable
private fun FcmKeyCard(config: ServerConfiguration, latest: () -> ServerConfiguration, saving: Boolean, currentError: () -> String?, save: Save) {
    // The server's reason for this card's own last refused save (not whatever the page says later about another save).
    var refusal by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    var expanded by remember { mutableStateOf(false) }
    var draft by remember { mutableStateOf(FcmKeyDraft.of(config)) }
    var failure by remember { mutableStateOf<String?>(null) }
    val theme = LocalAppTheme.current
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(theme.surfaceVariant).padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth().clickable { expanded = !expanded }, verticalAlignment = Alignment.CenterVertically) {
            Text("Firebase Push (FCM)", Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
            if (draft.usingEnvironment) Text("Environment", color = theme.muted, fontSize = 13.sp) else if (draft.serviceAccountSet) Text("On", color = Color(0xFF2E9E5B), fontSize = 13.sp)
            Text(if (expanded) "  ▲" else "  ▼", color = theme.muted)
        }
        if (expanded) {
            Note(
                if (draft.usingEnvironment) "No key is saved here, so this server uses the FCM_SERVICE_ACCOUNT_JSON environment variable it was started with. Saving a key here replaces it."
                else "The Firebase service account this server notifies the Android app with. The app and this key must belong to the same Firebase project. A key saved here is used instead of FCM_SERVICE_ACCOUNT_JSON.",
            )
            draft.summary.takeIf { it.isNotEmpty() }?.let { Note(it) }
            OutlinedTextField(
                draft.serviceAccountJson, { draft = draft.copy(serviceAccountJson = it) }, Modifier.fillMaxWidth(),
                label = { Text(if (draft.serviceAccountSet) "Service account file — saved; paste to replace" else "Service account file (JSON)") }, enabled = !saving, minLines = 3, maxLines = 6,
                visualTransformation = PasswordVisualTransformation(), keyboardOptions = SecretKeyboard,
            )
            Note("In the Firebase console: Project settings, Service accounts, Generate new private key, then paste the file's contents. The account needs the Firebase Cloud Messaging API Admin (or Firebase Admin SDK Administrator) role. Leave it blank to keep the saved one.")
            refusal?.let { ErrorLine(it) }
            failure?.let { ErrorLine(it) }
            Button({
                val form = draft
                scope.launch {
                    failure = null
                    refusal = null
                    if (!save { form.apply(it) }) { refusal = currentError() ?: "The server refused the change."; return@launch }
                    // The server's answer, read back: an older server accepts the call and ignores the key.
                    val answer = latest()
                    if (form.isConfirmedBy(answer)) draft = FcmKeyDraft.of(answer) else failure = "The server didn't store the key. It may be too old to keep it here."
                }
            }, Modifier.fillMaxWidth(), enabled = draft.canSave && !saving) { Text(if (saving) "Saving…" else "Save Firebase Push key") }
            if (draft.serviceAccountSet) {
                TextButton({
                    scope.launch {
                        failure = null
                        refusal = null
                        if (!save { FcmKeyDraft.remove(it) }) { refusal = currentError() ?: "The server refused the change."; return@launch }
                        val answer = latest()
                        if (FcmKeyDraft.isRemovalConfirmedBy(answer)) draft = FcmKeyDraft.of(answer) else failure = "The server didn't remove the key. It may be too old to keep it here."
                    }
                }, enabled = !saving) { Text("Remove saved key") }
            }
        }
    }
}

/** One provider's credentials: a collapsed card with an enabled switch, text fields (secrets hidden) and its own Save. */
@Composable
private fun ProviderCard(spec: ProviderSpec, config: ServerConfiguration, saving: Boolean, save: Save) {
    val scope = rememberCoroutineScope()
    var expanded by remember(spec.title) { mutableStateOf(false) }
    var draft by remember(spec.title) { mutableStateOf(spec.read(config)) }
    var saved by remember(spec.title) { mutableStateOf(draft) }
    var failure by remember(spec.title) { mutableStateOf<String?>(null) }
    val theme = LocalAppTheme.current
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(theme.surfaceVariant).padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth().clickable { expanded = !expanded }, verticalAlignment = Alignment.CenterVertically) {
            Text(spec.title, Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
            if (draft.switch("enabled")) Text("On", color = Color(0xFF2E9E5B), fontSize = 13.sp)
            Text(if (expanded) "  ▲" else "  ▼", color = theme.muted)
        }
        if (expanded) {
            ToggleRow("Enabled", draft.switch("enabled")) { draft = draft.withSwitch("enabled", it) }
            for (field in spec.texts) {
                OutlinedTextField(
                    draft.text(field.key), { draft = draft.withText(field.key, it) }, Modifier.fillMaxWidth(), label = { Text(field.label) }, singleLine = true,
                    visualTransformation = if (field.secret) PasswordVisualTransformation() else VisualTransformation.None,
                    keyboardOptions = if (field.secret) SecretKeyboard else KeyboardOptions(autoCorrectEnabled = false, capitalization = KeyboardCapitalization.None, keyboardType = KeyboardType.Text),
                )
            }
            for (switch in spec.switches) ToggleRow(switch.label, draft.switch(switch.key)) { draft = draft.withSwitch(switch.key, it) }
            failure?.let { ErrorLine(it) }
            Button({
                val values = draft
                scope.launch {
                    failure = null
                    if (save { spec.write(it, values) }) saved = values else failure = "Couldn't save ${spec.title}."
                }
            }, Modifier.fillMaxWidth(), enabled = draft != saved && !saving) { Text(if (saving) "Saving…" else "Save ${spec.title}") }
        }
    }
}

@Composable
private fun MarketForm(
    config: ServerConfiguration, saving: Boolean, error: String?, notice: String?, setUpAppStore: suspend (String, Boolean) -> rellm.Market.SetUpAppStoreResponse, save: Save,
) {
    var enabled by remember { mutableStateOf(config.marketSettings.enabled) }
    var saved by remember { mutableStateOf(enabled) }
    FormTitle("Market and payments")
    ToggleRow("Open the Market", enabled) { enabled = it }
    Note(if (config.marketSettings.stripeConfigured) "Stripe is set up: the web Market can take payments." else "Stripe isn't set up yet, so the web Market can't take payments.")
    Note(if (config.marketSettings.appleConfigured) "The App Store is set up: the iOS app can sell products that have an App Store product ID (create them on the Market page). Their prices are 18% above the web price." else "The App Store isn't set up yet, so the iOS app can't sell anything.")
    SaveSection(enabled != saved, saving, error, notice) { val on = enabled; if (save { it.marketSettings = it.marketSettings.toBuilder().setEnabled(on).build() }) saved = on }
    HorizontalDivider()
    SectionHeader("Payment providers", Modifier)
    ProviderCard(Providers.stripe, config, saving, save)
    AppStoreCard(config, saving, error, setUpAppStore, save)
}

/**
 * The App Store part of the Market settings: the app purchases come from, the App Store Connect API key, and connecting the two. (The web app's Market
 * tab, the iOS app's `AppStoreSettingsSection`.)
 */
@Composable
private fun AppStoreCard(config: ServerConfiguration, saving: Boolean, saveError: String?, setUp: suspend (String, Boolean) -> rellm.Market.SetUpAppStoreResponse, save: Save) {
    val scope = rememberCoroutineScope()
    val theme = LocalAppTheme.current
    var expanded by remember { mutableStateOf(false) }
    // The form starts over whenever what the server has changes: a save, or connecting to an app.
    val opened = remember(config.marketSettings.appleConfig, config.appStoreConnectConfig) { AppStoreSettingsDraft.of(config) }
    var draft by remember(config.marketSettings.appleConfig, config.appStoreConnectConfig) { mutableStateOf(opened) }
    var listed by remember { mutableStateOf<rellm.Market.SetUpAppStoreResponse?>(null) }
    var connected by remember { mutableStateOf<rellm.Market.SetUpAppStoreResponse?>(null) }
    var asking by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    fun ask(bundleId: String, replacing: Boolean) {
        asking = true; failure = null
        scope.launch {
            try {
                val response = setUp(bundleId, replacing)
                if (bundleId.isEmpty()) listed = response else connected = response
            } catch (e: CancellationException) { throw e } catch (e: Exception) { failure = appStoreFailure(e) } finally { asking = false }
        }
    }
    val plain = KeyboardOptions(autoCorrectEnabled = false, capitalization = KeyboardCapitalization.None)
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(theme.surfaceVariant).padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth().clickable { expanded = !expanded }, verticalAlignment = Alignment.CenterVertically) {
            Text("App Store", Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
            if (opened.enabled) Text("On", color = Color(0xFF2E9E5B), fontSize = 13.sp)
            Text(if (expanded) "  ▲" else "  ▼", color = theme.muted)
        }
        if (!expanded) return@Column
        ToggleRow("Enabled", draft.enabled) { draft = draft.copy(enabled = it) }
        OutlinedTextField(draft.bundleId, { draft = draft.copy(bundleId = it) }, Modifier.fillMaxWidth(), label = { Text("Bundle ID of the iOS app") }, singleLine = true, keyboardOptions = plain)
        ToggleRow("Accept sandbox (TestFlight) purchases", draft.allowSandbox) { draft = draft.copy(allowSandbox = it) }
        Note(AppStoreSettingsDraft.SANDBOX_NOTE)
        Text("App Store Connect API key: ${AppStoreSettingsDraft.keySummary(config)}", fontSize = 13.sp)
        OutlinedTextField(draft.issuerId, { draft = draft.copy(issuerId = it) }, Modifier.fillMaxWidth(), label = { Text("Issuer ID") }, singleLine = true, keyboardOptions = plain)
        OutlinedTextField(draft.keyId, { draft = draft.copy(keyId = it) }, Modifier.fillMaxWidth(), label = { Text("Key ID") }, singleLine = true, keyboardOptions = plain)
        OutlinedTextField(
            draft.privateKey, { draft = draft.copy(privateKey = it) }, Modifier.fillMaxWidth(),
            label = { Text(if (config.appStoreConnectConfig.connectPrivateKeySet) "Private key (.p8), saved; paste to replace" else "Private key (.p8 file's contents)") },
            singleLine = true, visualTransformation = PasswordVisualTransformation(), keyboardOptions = SecretKeyboard,
        )
        Note(AppStoreSettingsDraft.KEY_NOTE)
        saveError?.let { ErrorLine(it) }
        Button({
            val form = draft
            scope.launch { if (save { form.apply(it, opened) }) draft = draft.copy(privateKey = "") }
        }, Modifier.fillMaxWidth(), enabled = draft != opened && !saving && !asking) { Text(if (saving) "Saving…" else "Save App Store") }
        if (AppStoreSettingsDraft.hasKey(config)) {
            val done = connected
            if (done != null) Text("✓ ${AppStoreAdmin.connectedText(done)}", color = Color(0xFF2E9E5B), fontSize = 13.sp)
            else {
                OutlinedButton({ ask("", false) }, Modifier.fillMaxWidth(), enabled = !asking && !saving) { Text(if (asking) "Asking App Store Connect…" else "Connect to App Store Connect") }
                listed?.let { list ->
                    if (list.appsList.isEmpty()) Note("The API key's team has no apps in App Store Connect.")
                    for (app in list.appsList) {
                        Text("${app.name} (${app.bundleId})", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                        Note(AppStoreAdmin.appStatus(list.notificationUrl, app) + ".")
                        OutlinedButton({ ask(app.bundleId, AppStoreAdmin.needsReplacing(list.notificationUrl, app)) }, enabled = !asking && !saving) { Text(AppStoreAdmin.useAppTitle(list.notificationUrl, app)) }
                    }
                }
            }
            failure?.let { ErrorLine(it) }
        }
        AppStoreLinks(
            AppStoreAdmin.apiKeysLink, AppStoreAdmin.agreementsLink, AppStoreAdmin.appInfoLink(config.marketSettings.appleConfig.appleAppId),
            AppStoreAdmin.notificationsHelpLink, AppStoreAdmin.reviewHelpLink,
        )
    }
}

@Composable
private fun FederationForm(config: ServerConfiguration, saving: Boolean, error: String?, notice: String?, save: Save) {
    var draft by remember { mutableStateOf(FederationDraft.of(config)) }
    var saved by remember { mutableStateOf(draft) }
    val noCaps = KeyboardOptions(autoCorrectEnabled = false, capitalization = KeyboardCapitalization.None)
    FormTitle("Federation")
    @Composable
    fun hosts(title: String, note: String, which: FederationDraft.Which, list: List<FederatedHostDraft>, placeholder: String) {
        SectionHeader(title, Modifier)
        Note(note)
        for (server in list) {
            Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(server.host, { draft = draft.editing(which, server.id) { s -> s.copy(host = it) } }, Modifier.weight(1f), label = { Text(placeholder) }, singleLine = true, keyboardOptions = noCaps)
                    IconButton({ draft = draft.removing(which, server.id) }) { Icon(Icons.Filled.Delete, "Remove ${server.host.ifBlank { "server" }}") }
                }
                if (which == FederationDraft.Which.MASTODON) {
                    OutlinedTextField(server.appId, { draft = draft.editing(which, server.id) { s -> s.copy(appId = it) } }, Modifier.fillMaxWidth(), label = { Text("App ID") }, singleLine = true, keyboardOptions = noCaps)
                    OutlinedTextField(server.appSecret, { draft = draft.editing(which, server.id) { s -> s.copy(appSecret = it) } }, Modifier.fillMaxWidth(), label = { Text("App secret (blank keeps the saved one)") }, singleLine = true, visualTransformation = PasswordVisualTransformation(), keyboardOptions = SecretKeyboard)
                }
                if (which == FederationDraft.Which.BLUESKY) OutlinedTextField(server.logoUrl, { draft = draft.editing(which, server.id) { s -> s.copy(logoUrl = it) } }, Modifier.fillMaxWidth(), label = { Text("Logo URL (optional)") }, singleLine = true, keyboardOptions = noCaps)
                ToggleRow("Configured by default", server.configuredByDefault) { draft = draft.editing(which, server.id) { s -> s.copy(configuredByDefault = it) } }
                ToggleRow("Pinned by default", server.pinnedByDefault) { draft = draft.editing(which, server.id) { s -> s.copy(pinnedByDefault = it) } }
                HorizontalDivider()
            }
        }
        OutlinedButton({ draft = draft.adding(which) }) { Icon(Icons.Filled.Add, null); Spacer(Modifier.width(6.dp)); Text("Add Server") }
    }
    hosts("Rellm servers", "Servers whose posts and events can be shown alongside this one.", FederationDraft.Which.SERVERS, draft.servers, "example.com")
    hosts("Mastodon servers", "Each needs an app registered on that server.", FederationDraft.Which.MASTODON, draft.mastodon, "mastodon.social")
    hosts("Bluesky servers", "PDS hosts people can sign in with.", FederationDraft.Which.BLUESKY, draft.bluesky, "bsky.social")
    SectionHeader("Facebook", Modifier)
    OutlinedTextField(draft.facebookAppId, { draft = draft.copy(facebookAppId = it) }, Modifier.fillMaxWidth(), label = { Text("App ID") }, singleLine = true, keyboardOptions = noCaps)
    OutlinedTextField(draft.facebookAppSecret, { draft = draft.copy(facebookAppSecret = it) }, Modifier.fillMaxWidth(), label = { Text("App secret (blank keeps the saved one)") }, singleLine = true, visualTransformation = PasswordVisualTransformation(), keyboardOptions = SecretKeyboard)
    SectionHeader("X (Twitter)", Modifier)
    OutlinedTextField(draft.xClientId, { draft = draft.copy(xClientId = it) }, Modifier.fillMaxWidth(), label = { Text("Client ID") }, singleLine = true, keyboardOptions = noCaps)
    OutlinedTextField(draft.xClientSecret, { draft = draft.copy(xClientSecret = it) }, Modifier.fillMaxWidth(), label = { Text("Client secret (blank keeps the saved one)") }, singleLine = true, visualTransformation = PasswordVisualTransformation(), keyboardOptions = SecretKeyboard)
    ToggleRow("Allow unsecured federated sign-in from localhost", draft.allowLocalhostAuth) { draft = draft.copy(allowLocalhostAuth = it) }
    Note("For development only.")
    SaveSection(draft != saved, saving, error, notice) {
        val edit = draft
        if (save { edit.apply(it) }) { draft = edit.withoutSecrets(); saved = draft }
    }
}

@Composable
private fun CdnForm(config: ServerConfiguration, saving: Boolean, error: String?, notice: String?, save: Save) {
    var draft by remember { mutableStateOf(CdnDraft.of(config)) }
    var saved by remember { mutableStateOf(draft) }
    val noCaps = KeyboardOptions(autoCorrectEnabled = false, capitalization = KeyboardCapitalization.None)
    FormTitle("CDN")
    SectionHeader("Hosts", Modifier)
    OutlinedTextField(draft.frontendHost, { draft = draft.copy(frontendHost = it) }, Modifier.fillMaxWidth(), label = { Text("Frontend host (e.g. rellm.org)") }, singleLine = true, keyboardOptions = noCaps)
    OutlinedTextField(draft.backendHost, { draft = draft.copy(backendHost = it) }, Modifier.fillMaxWidth(), label = { Text("Backend host (e.g. backend.rellm.org)") }, singleLine = true, keyboardOptions = noCaps)
    Note("Leave both blank when the server isn't behind a CDN.")
    if (draft.hostTooLong) Text("A host name can be at most ${CdnDraft.MAX_HOST_LENGTH} characters.", color = MaterialTheme.colorScheme.error, fontSize = 13.sp)
    SectionHeader("Media", Modifier)
    ToggleRow("Secure media", draft.secureMedia) { draft = draft.copy(secureMedia = it) }
    ToggleRow("Serve gRPC through the CDN", draft.cdnGrpc) { draft = draft.copy(cdnGrpc = it) }
    OutlinedTextField(draft.mediaIPv4Allowlist, { draft = draft.copy(mediaIPv4Allowlist = it) }, Modifier.fillMaxWidth(), label = { Text("Allowed IPv4 ranges") }, minLines = 2, maxLines = 6, keyboardOptions = noCaps)
    OutlinedTextField(draft.mediaIPv6Allowlist, { draft = draft.copy(mediaIPv6Allowlist = it) }, Modifier.fillMaxWidth(), label = { Text("Allowed IPv6 ranges") }, minLines = 2, maxLines = 6, keyboardOptions = noCaps)
    SaveSection(draft != saved && !draft.hostTooLong, saving, error, notice) { val edit = draft; if (save { edit.apply(it) }) saved = edit }
}

@Composable
private fun ClusterForm(config: ServerConfiguration, saving: Boolean, error: String?, notice: String?, save: Save) {
    var draft by remember { mutableStateOf(ClusterDraft.of(config)) }
    var saved by remember { mutableStateOf(draft) }
    val noCaps = KeyboardOptions(autoCorrectEnabled = false, capitalization = KeyboardCapitalization.None)
    FormTitle("Cluster")
    OutlinedTextField(draft.namespaceId, { draft = draft.copy(namespaceId = it) }, Modifier.fillMaxWidth(), label = { Text("Namespace ID") }, singleLine = true, keyboardOptions = noCaps)
    OutlinedTextField(draft.conductorHost, { draft = draft.copy(conductorHost = it) }, Modifier.fillMaxWidth(), label = { Text("Conductor host") }, singleLine = true, keyboardOptions = noCaps)
    OutlinedTextField(draft.sharedSecret, { draft = draft.copy(sharedSecret = it) }, Modifier.fillMaxWidth(), label = { Text("Shared secret") }, singleLine = true, visualTransformation = PasswordVisualTransformation(), keyboardOptions = SecretKeyboard)
    Note("Servers in one cluster share heavy work (browsers, ffmpeg, ImageMagick) through the conductor. Needs the cluster-settings permission.")
    SaveSection(draft != saved, saving, error, notice) { val edit = draft; if (save { edit.apply(it) }) saved = edit }
}
