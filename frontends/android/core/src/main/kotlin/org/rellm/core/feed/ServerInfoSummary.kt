package org.rellm.core.feed

import com.google.protobuf.Empty
import rellm.Federation
import rellm.Permissions
import rellm.ServerConfigurationOuterClass.CalendarDisplayMode
import rellm.ServerConfigurationOuterClass.DefaultPostsSort
import rellm.ServerConfigurationOuterClass.NavigationTabStyle
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import rellm.Users
import rellm.VisibilityModeration.Moderation
import rellm.VisibilityModeration.Visibility
import org.rellm.core.ColorMeta
import org.rellm.core.ServerTheme
import java.time.Instant
import java.time.ZoneOffset

/**
 * What anyone -- signed in or not, admin or not -- may read about a server: exactly what the web app's Server Information page shows an
 * anonymous visitor, no more. That page has five read-only tabs for such a reader -- About, Theme, Settings, Federation and CDN -- and this turns
 * one `GetServerConfiguration` answer (+ `GetServiceVersion` + the admins) into those tabs' sections of rows with the web app's own headings and
 * labels, so every native page draws the same facts (and the iOS `ServerInfoSummary` is its twin: keep them in step). The web app hides its
 * Sign In & Contact, Market and Cluster tabs from non-admins, and so does this: nothing here says anything the web page doesn't. Left out of the
 * Theme tab: the "Calculated Color Meta" breakdown and the custom CSS demo; left out of the CDN tab: its generated DNS setup steps.
 */
data class ServerInfoSummary(
    /** The server's version (`GetServiceVersion`), null when it could not be read. */
    val version: String?,
    val sections: List<Section>,
) {
    data class Row(
        val label: String, val value: String,
        /** Identifiers and hosts are drawn in a monospaced font and can be selected/copied. */
        val isCode: Boolean = false,
    )

    data class Section(
        val id: String,
        /** The web page's tab the section belongs to ("About", "Theme", "Settings", "Federation", "CDN"). */
        val tab: String,
        /** The section's heading; empty for the description, which the web page shows without one. */
        val title: String,
        val rows: List<Row> = emptyList(),
        /** The server's own Markdown (description, policies), drawn instead of rows. */
        val markdown: String? = null,
        /** A square logo's media ID (the Theme tab's "Server Image"), for the page to draw. */
        val imageMediaId: String? = null,
    )

    fun section(id: String): Section? = sections.firstOrNull { it.id == id }

    companion object {
        val tabs = listOf("About", "Theme", "Settings", "Federation", "CDN")

        /** `admins` is the people the About tab lists as admins (null: they could not be read). */
        fun of(configuration: ServerConfiguration, host: String, version: String?, admins: List<String>?): ServerInfoSummary {
            val info = configuration.serverInfo
            val shownVersion = version?.takeIf { it.isNotEmpty() }
            val sections = mutableListOf<Section>()

            // About: name, short name, version, description, policies, admins.
            val about = mutableListOf(Row("Name", if (info.hasName() && info.name.isNotEmpty()) info.name else host))
            if (info.hasShortName() && info.shortName.isNotEmpty()) about += Row("Short Name", info.shortName)
            if (shownVersion != null) about += Row("Version", "v$shownVersion", isCode = true)
            sections += Section("about", "About", "About", about)
            if (info.hasDescription() && info.description.isNotEmpty()) sections += Section("description", "About", "", markdown = info.description)
            if (info.hasPrivacyPolicy() && info.privacyPolicy.isNotEmpty()) sections += Section("privacy-policy", "About", "Privacy Policy", markdown = info.privacyPolicy)
            if (info.hasMediaPolicy() && info.mediaPolicy.isNotEmpty()) sections += Section("media-policy", "About", "Media Policy", markdown = info.mediaPolicy)
            sections += Section(
                "admins", "About", "Admins",
                when {
                    admins == null -> listOf(Row("Couldn't load admins.", ""))
                    admins.isEmpty() -> listOf(Row("No admins found.", ""))
                    else -> admins.map { Row(it, "") }
                },
            )

            sections += theme(configuration)
            sections += settings(configuration)
            sections += federation(configuration)
            sections += cdn(configuration)
            return ServerInfoSummary(shownVersion, sections)
        }

        private fun theme(configuration: ServerConfiguration): List<Section> {
            val info = configuration.serverInfo
            val primaryArgb = ServerColorField.PRIMARY.argb(info.colors)
            val navArgb = ServerColorField.NAVIGATION.argb(info.colors)
            val primary = primaryArgb?.let { ColorMeta.fromArgb(it.toLong()) } ?: ColorMeta.NEUTRAL
            val nav = navArgb?.let { ColorMeta.fromArgb(it.toLong()) } ?: ColorMeta.NEUTRAL
            val accent = ServerTheme(primary, nav, darkMode = false).accentColor

            val square = LogoSlot.SQUARE.mediaId(info.logo)
            val sections = mutableListOf(
                Section("theme-image", "Theme", "Server Image", if (square == null) listOf(Row("No server image set.", "")) else emptyList(), imageMediaId = square),
                Section(
                    "theme-colors", "Theme", "Colors",
                    listOf(
                        Row("Primary Color", primaryArgb?.let { ServerColorValue.hex(it) } ?: primary.color, isCode = true),
                        Row("Navigation Color", navArgb?.let { ServerColorValue.hex(it) } ?: nav.color, isCode = true),
                        Row("Calculated Accent Color", accent, isCode = true),
                    ),
                ),
            )

            // Navigation Tabs: Home, then each tab's icon and title (the server's own, else the page's name), then the tab style.
            val draft = NavigationDraft.of(configuration)
            val tabRows = mutableListOf(Row("Home", ""))
            for (tab in draft.tabs) {
                val title = tab.title.ifEmpty {
                    when (tab.target) {
                        is NavigationTabDraft.Target.Page -> NavigationPages.label(tab.target.page)
                        is NavigationTabDraft.Target.Post -> "Post"
                        NavigationTabDraft.Target.Profile -> "Profile"
                    }
                }
                val icon = if (tab.emoji.isBlank() && tab.iconMediaId != null) "🖼" else tab.emoji
                tabRows += Row(if (icon.isEmpty()) title else "$icon $title", "")
            }
            tabRows += Row("Tab Style", tabStyleText(draft.style))
            sections += Section("theme-tabs", "Theme", "Navigation Tabs", tabRows)
            sections += Section(
                "theme-countabilibar", "Theme", "Countabilibar",
                listOf(Row("Enable Countabilibar", yesNo(!(info.hasDisableCountabilibar() && info.disableCountabilibar)))),
            )
            return sections
        }

        private fun settings(configuration: ServerConfiguration): List<Section> {
            val sections = mutableListOf<Section>()
            for (set in PermissionSet.entries) {
                val list = set.permissions(configuration)
                sections += Section(
                    "permissions-" + set.name.lowercase(), "Settings", permissionTitle(set),
                    if (list.isEmpty()) listOf(Row("None.", "")) else list.map { Row(PermissionSet.label(it), "") },
                )
            }

            // Search: the switch, the model and the notes the web page prints under them.
            val search = configuration.searchSettings
            val enabled = if (configuration.hasSearchSettings()) search.semanticSearchEnabled else true
            val selected = search.availableModelsList.firstOrNull { it.id == search.embeddingModel }
            val modelName = selected?.name ?: search.embeddingModel.ifEmpty { "—" }
            val rows = mutableListOf(Row("Semantic Search", yesNo(enabled)), Row("Embedding Model", modelName))
            if (selected != null) {
                rows += Row("${selected.description} (${selected.downloadMegabytes} MB download, ~${selected.memoryMegabytes} MB RAM, ${if (selected.multilingual) "multilingual" else "English only"}.)", "")
            }
            rows += Row(
                if (search.embeddingServiceAvailable) {
                    "The model is run by this cluster's embedding service, one model for every server in the cluster, so it can't be chosen here."
                } else {
                    "No embedding service is configured for this server, so search is plain full-text until the embeddings service is deployed."
                },
                "",
            )
            sections += Section("search", "Settings", "Search", rows)

            for (kind in listOf(FeatureKind.PEOPLE, FeatureKind.MEDIA, FeatureKind.POSTS, FeatureKind.EVENTS, FeatureKind.GROUPS)) sections += feature(kind, configuration)
            return sections
        }

        private fun feature(kind: FeatureKind, configuration: ServerConfiguration): Section {
            val draft = FeatureDraft.of(configuration, kind)
            val rows = mutableListOf(Row("Moderation", moderationText(draft.defaultModeration)), Row("Visibility", visibilityText(draft.defaultVisibility)))
            if (kind != FeatureKind.MEDIA) {
                rows += Row("Alias (Singular)", draft.aliasSingular.ifEmpty { "—" })
                rows += Row("Alias (Plural)", draft.aliasPlural.ifEmpty { "—" })
            }
            if (kind == FeatureKind.POSTS || kind == FeatureKind.EVENTS) rows += Row("Enable Replies", yesNo(draft.enableReplies))
            if (kind == FeatureKind.POSTS) {
                rows += Row("Default Feed", sortText(draft.defaultSort))
                rows += Row("Count Stars Without an Account (Posts and Events)", yesNo(draft.anonymousStars))
            }
            if (kind == FeatureKind.EVENTS) {
                rows += Row("Calendar Lookback (Days)", draft.calendarLookbackDays.ifEmpty { "—" })
                rows += Row("Default Calendar Display Mode", NavigationPages.calendarLabel(draft.calendarDisplayMode))
                rows += Row("Show Started/Long Events by Default", yesNo(draft.showStartedOrLongEventsByDefault))
            }
            if (kind == FeatureKind.MEDIA) {
                val media = configuration.mediaSettings
                rows += Row("Licensed Media Visible Globally", yesNo(draft.licensedMediaVisibleGlobally))
                rows += Row("Block CORS Anonymous Media Access", yesNo(draft.blockCorsAnonymousMediaAccess))
                rows += Row("HLS Video Streaming", yesNo(draft.hlsStreamingEnabled))
                rows += Row("Generate Link Preview Images", yesNo(!draft.disableLinkPreviewImages))
                rows += Row("Prefer Metadata for Link Preview Images", yesNo(draft.preferMetadataForLinkPreviewImages))
                rows += Row("Default User Media Allocation", bytesText(draft.defaultUserAllocationBytes))
                rows += Row("Server Media Allocation", bytesText(draft.serverAllocationBytes))
                rows += Row("Server Media Usage", bytesText(media.serverMediaUsageBytes))
                rows += Row("Server Media Usage Calculated At", if (media.hasServerMediaUsageCalculatedAt()) momentText(media.serverMediaUsageCalculatedAt.seconds) else "—")
                rows += Row("Server Object Storage Usage", bytesText(media.serverObjectStorageUsageBytes))
                rows += Row("Server Object Storage Usage Calculated At", if (media.hasServerObjectStorageUsageCalculatedAt()) momentText(media.serverObjectStorageUsageCalculatedAt.seconds) else "—")
            }
            return Section("feature-" + kind.name.lowercase(), "Settings", kind.label, rows)
        }

        private fun federation(configuration: ServerConfiguration): List<Section> {
            val draft = FederationDraft.of(configuration)
            fun flags(host: FederatedHostDraft) = listOfNotNull(if (host.configuredByDefault) "Added by Default" else null, if (host.pinnedByDefault) "Enabled by Default" else null)
            val servers = if (draft.servers.isEmpty()) listOf(Row("This server doesn't federate with any other servers.", ""))
            else draft.servers.map { Row(it.host, flags(it).joinToString(", ").ifEmpty { "—" }) }
            val mastodon = if (draft.mastodon.isEmpty()) listOf(Row("No Mastodon instances are configured.", ""))
            else draft.mastodon.map { Row(it.host, (listOf(if (it.appId.isEmpty()) "App ID not set" else "App ID: ${it.appId}") + flags(it)).joinToString(", ")) }
            val bluesky = if (draft.bluesky.isEmpty()) listOf(Row("No Bluesky servers are configured.", ""))
            else draft.bluesky.map { Row(it.host, flags(it).joinToString(", ").ifEmpty { "—" }) }
            return listOf(
                Section("federation-servers", "Federation", "Federated Servers", servers),
                Section("federation-developer", "Federation", "Developer Access", listOf(Row("Allow federated sign-in to http://localhost", yesNo(draft.allowLocalhostAuth)))),
                Section("federation-mastodon", "Federation", "Mastodon Servers", mastodon),
                Section("federation-bluesky", "Federation", "Bluesky Servers", bluesky),
                Section(
                    "federation-facebook", "Federation", "Facebook Authentication Configuration",
                    listOf(Row("App ID", draft.facebookAppId.ifEmpty { "Not set." }, isCode = draft.facebookAppId.isNotEmpty())),
                ),
                Section(
                    "federation-x", "Federation", "X (Twitter) Authentication Configuration",
                    listOf(Row("Client ID", draft.xClientId.ifEmpty { "Not set." }, isCode = draft.xClientId.isNotEmpty())),
                ),
            )
        }

        private fun cdn(configuration: ServerConfiguration): Section {
            val hasCdn = configuration.hasExternalCdnConfig()
            val cdn = CdnDraft.of(configuration)
            val frontend = if (hasCdn && cdn.frontendHost.isNotEmpty()) cdn.frontendHost else null
            val backend = if (hasCdn && cdn.backendHost.isNotEmpty()) cdn.backendHost else null
            return Section(
                "cdn", "CDN", "CDN",
                listOf(
                    Row("External CDN HTTP Support", yesNo(hasCdn)),
                    Row("Frontend Host", frontend ?: "—", isCode = frontend != null),
                    Row("Backend Host", backend ?: "—", isCode = backend != null),
                    Row("External CDN gRPC Support", yesNo(hasCdn && cdn.cdnGrpc)),
                ),
            )
        }

        fun yesNo(value: Boolean): String = if (value) "Yes" else "No"

        fun permissionTitle(set: PermissionSet): String = when (set) {
            PermissionSet.ANONYMOUS -> "Anonymous User Permissions"
            PermissionSet.STANDARD -> "Default User Permissions"
            PermissionSet.BASIC -> "Basic User Permissions"
        }

        /** The Theme tab's wording for the tab style. */
        fun tabStyleText(style: NavigationTabStyle): String = when (style) {
            NavigationTabStyle.NAVIGATION_TAB_TEXT_ONLY -> "Text Only"
            NavigationTabStyle.NAVIGATION_TAB_ICON_AND_TEXT_BELOW -> "Icon + Text (Below)"
            NavigationTabStyle.NAVIGATION_TAB_ICON_AND_TEXT_RIGHT -> "Icon + Text (Right)"
            else -> "Icon Only"
        }

        fun moderationText(moderation: Moderation): String = when (moderation) {
            Moderation.UNMODERATED -> "Unmoderated"
            Moderation.PENDING -> "Pending"
            Moderation.APPROVED -> "Approved"
            Moderation.REJECTED -> "Rejected"
            else -> "Unknown"
        }

        fun visibilityText(visibility: Visibility): String = when (visibility) {
            Visibility.PRIVATE -> "Private"
            Visibility.LIMITED -> "Limited"
            Visibility.GLOBAL_PUBLIC -> "Global Public"
            Visibility.DIRECT -> "Direct"
            Visibility.SERVER_PUBLIC -> "Server Public"
            Visibility.LICENSED -> "Licensed"
            else -> "Unknown"
        }

        fun sortText(sort: DefaultPostsSort): String = when (sort) {
            DefaultPostsSort.DEFAULT_POSTS_SORT_POPULAR -> "Recently Popular Posts"
            DefaultPostsSort.DEFAULT_POSTS_SORT_FOLLOWING -> "Following Posts"
            else -> "Recent Posts"
        }

        /** The web page's `ByteFormat.formatBytes`: "512 B", "12.4 KB", "1 MB", "1.5 GB" -- binary units, one decimal, a whole number without ".0". */
        fun bytesText(bytes: Long): String {
            val units = listOf("GB" to (1L shl 30), "MB" to (1L shl 20), "KB" to (1L shl 10))
            val unit = units.firstOrNull { bytes >= it.second } ?: return "$bytes B"
            val tenths = Math.round(bytes.toDouble() / unit.second * 10)
            val text = if (tenths % 10 == 0L) (tenths / 10).toString() else String.format(java.util.Locale.ROOT, "%.1f", tenths / 10.0)
            return "$text ${unit.first}"
        }

        /** "2026-12-19 14:03 UTC" -- UTC, so the same facts read the same everywhere (the web page prints the reader's local time). */
        fun momentText(seconds: Long): String {
            val moment = Instant.ofEpochSecond(seconds).atOffset(ZoneOffset.UTC)
            return String.format(java.util.Locale.ROOT, "%04d-%02d-%02d %02d:%02d UTC", moment.year, moment.monthValue, moment.dayOfMonth, moment.hour, moment.minute)
        }
    }
}

/** The server's version (`GetServiceVersion`); public. */
suspend fun RellmDataSource.serviceVersion(): String =
    call("GetServiceVersion", Empty.getDefaultInstance()) { Federation.GetServiceVersionResponse.parseFrom(it) }.version

/** The admins in the first page of the server's people, as the web app's About tab lists them: "Real Name (@username)". */
suspend fun RellmDataSource.serverAdminNames(): List<String> =
    call("GetUsers", Users.GetUsersRequest.getDefaultInstance()) { Users.GetUsersResponse.parseFrom(it) }.usersList
        .filter { Permissions.Permission.ADMIN in it.permissionsList }
        .map { if (it.realName.isEmpty()) "@${it.username}" else "${it.realName} (@${it.username})" }
