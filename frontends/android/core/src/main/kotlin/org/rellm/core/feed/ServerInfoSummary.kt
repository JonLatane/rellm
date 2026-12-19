package org.rellm.core.feed

import com.google.protobuf.Empty
import rellm.Federation
import rellm.Permissions
import rellm.ServerConfigurationOuterClass.ContactProtocol
import rellm.ServerConfigurationOuterClass.DefaultPostsSort
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import rellm.Users
import rellm.VisibilityModeration.Moderation
import rellm.VisibilityModeration.Visibility

/**
 * What anyone -- signed in or not, admin or not -- may read about a server: the web app's Server Information page shows an anonymous
 * visitor its About, Theme, Settings, Federation and CDN tabs read-only, and the server also sends the public halves of its sign-in,
 * Market and push settings (secrets come back blank or are left out). This turns one `GetServerConfiguration` answer (+ `GetServiceVersion`
 * + the admins) into plain sections of rows, so every native page draws the same facts (and the iOS `ServerInfoSummary` is its twin: keep
 * them in step).
 *
 * The order is deliberate: what a person connecting to a server most needs -- its version, its CDN, its navigation, its public keys and app IDs --
 * comes first; the settings an admin can change follow, in the web app's tab order.
 */
data class ServerInfoSummary(
    /** Markdown shown with the sections: the server's own words. */
    val description: String?,
    val privacyPolicy: String?,
    val mediaPolicy: String?,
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
        val id: String, val title: String,
        /** A sentence about what the section is for (or a hint when it is empty). */
        val footer: String?, val rows: List<Row>,
    )

    fun section(id: String): Section? = sections.firstOrNull { it.id == id }

    companion object {
        fun of(configuration: ServerConfiguration, host: String, version: String?, admins: List<String> = emptyList()): ServerInfoSummary {
            val info = configuration.serverInfo
            val shownVersion = version?.takeIf { it.isNotEmpty() }
            val sections = mutableListOf<Section>()

            val server = mutableListOf(Row("Name", if (info.hasName() && info.name.isNotEmpty()) info.name else host))
            if (info.hasShortName() && info.shortName.isNotEmpty()) server += Row("Short name", info.shortName)
            server += Row("Version", shownVersion?.let { "v$it" } ?: "Unavailable", isCode = shownVersion != null)
            server += Row("Server", host, isCode = true)
            sections += Section("server", "Server", null, server)

            sections += connection(configuration, host)
            sections += navigation(configuration)
            sections += publicKeys(configuration)
            sections += signIn(configuration)
            sections += market(configuration)
            if (admins.isNotEmpty()) sections += Section("admins", "Admins", null, admins.map { Row(it, "") })
            for (kind in FeatureKind.entries) sections += feature(kind, configuration)
            sections += search(configuration)
            for (set in PermissionSet.entries) sections += permissions(set, configuration)
            sections += federation(configuration)
            sections += theme(configuration)

            return ServerInfoSummary(
                description = if (info.hasDescription() && info.description.isNotEmpty()) info.description else null,
                privacyPolicy = if (info.hasPrivacyPolicy() && info.privacyPolicy.isNotEmpty()) info.privacyPolicy else null,
                mediaPolicy = if (info.hasMediaPolicy() && info.mediaPolicy.isNotEmpty()) info.mediaPolicy else null,
                version = shownVersion,
                sections = sections,
            )
        }

        private fun connection(configuration: ServerConfiguration, host: String): Section {
            val cdn = CdnDraft.of(configuration)
            if (cdn.frontendHost.isEmpty() && cdn.backendHost.isEmpty()) {
                return Section("cdn", "Connection and CDN", "This server isn't behind a CDN: apps and browsers talk to $host directly.", listOf(Row("CDN", "Not used")))
            }
            val rows = mutableListOf(
                Row("CDN", "In front of this server"),
                Row("Frontend host", cdn.frontendHost.ifEmpty { "—" }, isCode = cdn.frontendHost.isNotEmpty()),
                Row("Backend host", cdn.backendHost.ifEmpty { "—" }, isCode = cdn.backendHost.isNotEmpty()),
                Row("gRPC through the CDN", yesNo(cdn.cdnGrpc)),
                Row("Secure media", yesNo(cdn.secureMedia)),
            )
            if (cdn.mediaIPv4Allowlist.isNotEmpty()) rows += Row("Media allowed from (IPv4)", cdn.mediaIPv4Allowlist, isCode = true)
            if (cdn.mediaIPv6Allowlist.isNotEmpty()) rows += Row("Media allowed from (IPv6)", cdn.mediaIPv6Allowlist, isCode = true)
            return Section(
                "cdn", "Connection and CDN",
                "The frontend host is the address people visit; the backend host is where the server really runs. Apps ask the frontend host at /backend_host which backend to use.",
                rows,
            )
        }

        private fun navigation(configuration: ServerConfiguration): Section {
            val nav = NavigationDraft.of(configuration)
            val rows = mutableListOf(Row("Tab style", NavigationPages.styleLabel(nav.style)))
            rows += when (val home = nav.homeTarget) {
                NavigationDraft.HomeTarget.Home -> Row("Home page", "Home feed")
                is NavigationDraft.HomeTarget.Page -> Row("Home page", NavigationPages.label(home.page))
                NavigationDraft.HomeTarget.Post -> Row("Home page", "A post")
            }
            for (tab in nav.tabs) {
                val name = tab.title.ifEmpty { tab.targetName }
                val destination = tab.path.ifEmpty {
                    when (val target = tab.target) {
                        is NavigationTabDraft.Target.Page -> NavigationPages.defaultPath(target.page)
                        is NavigationTabDraft.Target.Post -> "post ${target.postId}"
                        NavigationTabDraft.Target.Profile -> ""
                    }
                }
                val icon = if (tab.emoji.isBlank() && tab.iconMediaId != null) "🖼" else tab.emoji
                rows += Row(if (icon.isEmpty()) name else "$icon $name", if (destination.isEmpty()) "" else "/" + destination.trim('/'), isCode = true)
            }
            return Section("navigation", "Navigation", if (nav.isCustomized) "This server has its own set of tabs." else "This server shows the default tabs.", rows)
        }

        private fun publicKeys(configuration: ServerConfiguration): Section {
            val rows = mutableListOf<Row>()
            if (configuration.hasWebPushConfig() && configuration.webPushConfig.publicVapidKey.isNotEmpty()) {
                rows += Row("Web Push public key (VAPID)", configuration.webPushConfig.publicVapidKey, isCode = true)
            }
            val federation = configuration.federationInfo
            if (federation.hasFacebookAuthConfig() && federation.facebookAuthConfig.appId.isNotEmpty()) rows += Row("Facebook app ID", federation.facebookAuthConfig.appId, isCode = true)
            if (federation.hasXTwitterAuthConfig() && federation.xTwitterAuthConfig.clientId.isNotEmpty()) rows += Row("X (Twitter) client ID", federation.xTwitterAuthConfig.clientId, isCode = true)
            for (mastodon in federation.mastodonServersList) if (mastodon.appId.isNotEmpty()) rows += Row("Mastodon app ID · ${mastodon.domain}", mastodon.appId, isCode = true)
            val market = configuration.marketSettings
            if (market.hasAppleConfig() && market.appleConfig.appleBundleId.isNotEmpty()) rows += Row("App Store bundle ID", market.appleConfig.appleBundleId, isCode = true)
            return Section(
                "public-keys", "Public keys and app IDs",
                if (rows.isEmpty()) "This server publishes no public keys or app IDs." else "Identifiers that are meant to be public. The matching secrets and private keys never leave the server.",
                rows,
            )
        }

        private fun signIn(configuration: ServerConfiguration): Section {
            val rows = mutableListOf<Row>()
            val features = configuration.authenticationFeaturesList
            for (feature in SignInChoices.features) if (feature in features) rows += Row(SignInChoices.label(feature), "On")
            if (features.isEmpty()) rows += Row("Sign-in", "Password")
            rows += Row("Private accounts", SignInChoices.label(configuration.privateUserStrategy))
            val protocols = configuration.supportedContactProtocolsList
            rows += Row("Text messages (SMS)", yesNo(ContactProtocol.CONTACT_PROTOCOL_TEL in protocols))
            rows += Row("Email", yesNo(ContactProtocol.CONTACT_PROTOCOL_MAILTO in protocols))
            if (configuration.availableVerificationApisList.isNotEmpty()) rows += Row("Phone verification", configuration.availableVerificationApisList.joinToString(", ") { SignInChoices.label(it) })
            if (configuration.availableEmailApisList.isNotEmpty()) rows += Row("Email delivery", configuration.availableEmailApisList.joinToString(", ") { SignInChoices.label(it) })
            return Section("sign-in", "Sign-in and contact", "How people can create accounts and sign in here.", rows)
        }

        private fun market(configuration: ServerConfiguration): Section {
            val market = configuration.marketSettings
            return Section(
                "market", "Market", null,
                listOf(
                    Row("Market", if (market.enabled) "Open" else "Closed"),
                    Row("Card payments (Stripe)", if (market.stripeConfigured) "Available" else "Not set up"),
                    Row("App Store purchases", if (market.appleConfigured) "Available" else "Not set up"),
                ),
            )
        }

        private fun feature(kind: FeatureKind, configuration: ServerConfiguration): Section {
            val draft = FeatureDraft.of(configuration, kind)
            val rows = mutableListOf(
                Row("Shown in the app", yesNo(draft.visible)),
                Row("New content: moderation", moderationText(draft.defaultModeration)),
                Row("New content: visibility", visibilityText(draft.defaultVisibility)),
            )
            if (kind != FeatureKind.MEDIA) {
                rows += Row("Name (singular)", draft.aliasSingular.ifEmpty { "—" })
                rows += Row("Name (plural)", draft.aliasPlural.ifEmpty { "—" })
            }
            if (kind == FeatureKind.POSTS || kind == FeatureKind.EVENTS) rows += Row("Replies", yesNo(draft.enableReplies))
            if (kind == FeatureKind.POSTS) rows += Row("Default feed", sortText(draft.defaultSort))
            if (kind == FeatureKind.EVENTS) {
                rows += Row("Calendar lookback (days)", draft.calendarLookbackDays.ifEmpty { "—" })
                rows += Row("Default calendar view", NavigationPages.calendarLabel(draft.calendarDisplayMode))
                rows += Row("Started/long events shown by default", yesNo(draft.showStartedOrLongEventsByDefault))
            }
            if (kind == FeatureKind.MEDIA) {
                val media = configuration.mediaSettings
                rows += Row("Storage per user", bytesText(draft.defaultUserAllocationBytes))
                rows += Row("Storage for the server", bytesText(draft.serverAllocationBytes))
                rows += Row("Media in use", bytesText(media.serverMediaUsageBytes))
                rows += Row("Object storage in use", bytesText(media.serverObjectStorageUsageBytes))
                rows += Row("HLS video streaming", yesNo(draft.hlsStreamingEnabled))
                rows += Row("Licensed media visible to everyone", yesNo(draft.licensedMediaVisibleGlobally))
                rows += Row("Anonymous cross-origin media blocked", yesNo(draft.blockCorsAnonymousMediaAccess))
                rows += Row("Link preview images", yesNo(!draft.disableLinkPreviewImages))
                rows += Row("Prefer a page's own preview image", yesNo(draft.preferMetadataForLinkPreviewImages))
            }
            return Section("feature-" + kind.name.lowercase(), kind.label, null, rows)
        }

        private fun search(configuration: ServerConfiguration): Section {
            val search = configuration.searchSettings
            val rows = mutableListOf(
                Row("Semantic search", if (!search.semanticSearchEnabled) "Off" else if (search.embeddingServiceAvailable) "On" else "On, but no embedding service is running"),
            )
            if (search.embeddingModel.isNotEmpty()) rows += Row("Embedding model", search.availableModelsList.firstOrNull { it.id == search.embeddingModel }?.name ?: search.embeddingModel)
            return Section("search", "Search", null, rows)
        }

        private fun permissions(set: PermissionSet, configuration: ServerConfiguration): Section {
            val list = set.permissions(configuration)
            return Section("permissions-" + set.name.lowercase(), set.label, null, if (list.isEmpty()) listOf(Row("None", "")) else list.map { Row(PermissionSet.label(it), "") })
        }

        private fun federation(configuration: ServerConfiguration): Section {
            val draft = FederationDraft.of(configuration)
            fun flags(host: FederatedHostDraft) = listOfNotNull(if (host.configuredByDefault) "added by default" else null, if (host.pinnedByDefault) "enabled by default" else null).joinToString(", ")
            val rows = mutableListOf<Row>()
            for (host in draft.servers) rows += Row("Rellm · ${host.host}", flags(host))
            for (host in draft.mastodon) rows += Row("Mastodon · ${host.host}", flags(host))
            for (host in draft.bluesky) rows += Row("Bluesky · ${host.host}", flags(host))
            rows += Row("Federated sign-in to http://localhost", yesNo(draft.allowLocalhostAuth))
            return Section("federation", "Federation", "Servers this one federates with, and which of them apps add or switch on by default.", rows)
        }

        private fun theme(configuration: ServerConfiguration): Section {
            val info = configuration.serverInfo
            val rows = mutableListOf<Row>()
            for (field in ServerColorField.entries) field.argb(info.colors)?.let { rows += Row(field.label + " color", ServerColorValue.hex(it), isCode = true) }
            for (slot in LogoSlot.entries) if (slot.mediaId(info.logo) != null) rows += Row(slot.label + " logo", "Set")
            rows += Row("Countabilibar", yesNo(!(info.hasDisableCountabilibar() && info.disableCountabilibar)))
            return Section("theme", "Theme", null, rows)
        }

        fun yesNo(value: Boolean): String = if (value) "Yes" else "No"

        fun moderationText(moderation: Moderation): String = when (moderation) {
            Moderation.PENDING -> "Held for approval"
            Moderation.APPROVED -> "Approved"
            Moderation.REJECTED -> "Rejected"
            else -> "Unmoderated"
        }

        fun visibilityText(visibility: Visibility): String = when (visibility) {
            Visibility.PRIVATE -> "Private"
            Visibility.LIMITED -> "Limited"
            Visibility.GLOBAL_PUBLIC -> "Global public"
            else -> "Server public"
        }

        fun sortText(sort: DefaultPostsSort): String = when (sort) {
            DefaultPostsSort.DEFAULT_POSTS_SORT_POPULAR -> "Popular"
            DefaultPostsSort.DEFAULT_POSTS_SORT_FOLLOWING -> "Following"
            else -> "Recent"
        }

        fun bytesText(bytes: Long): String = ByteUnit.display(bytes).let { "${it.first} ${it.second.label}" }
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
