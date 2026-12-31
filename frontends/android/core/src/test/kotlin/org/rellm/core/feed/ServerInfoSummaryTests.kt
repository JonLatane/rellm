package org.rellm.core.feed

import com.google.protobuf.Timestamp
import rellm.ServerConfigurationOuterClass.CalendarDisplayMode
import rellm.ServerConfigurationOuterClass.CustomNavigationTab
import rellm.ServerConfigurationOuterClass.CustomNavigationTabSet
import rellm.ServerConfigurationOuterClass.DefaultPostsSort
import rellm.ServerConfigurationOuterClass.NavigationTab
import rellm.ServerConfigurationOuterClass.NavigationTabStyle
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun summary(config: ServerConfiguration = ServerConfiguration.getDefaultInstance(), version: String? = "1", admins: List<String>? = emptyList()) =
    ServerInfoSummary.of(config, "h.example", version, admins)

private fun ServerInfoSummary.Section?.values(): Map<String, String> = this?.rows?.associate { it.label to it.value } ?: emptyMap()

private fun config(block: ServerConfiguration.Builder.() -> Unit) = ServerConfiguration.newBuilder().apply(block).build()

/** `ServerInfoSummary` shows a non-admin exactly what the web app's Server Information page does: its About, Theme, Settings, Federation and CDN tabs. */
class ServerInfoSummaryTests {
    @Test fun sectionsFollowTheWebPagesTabs() {
        val tabs = summary().sections.map { it.tab }
        assertEquals(tabs.sortedBy { ServerInfoSummary.tabs.indexOf(it) }, tabs)
        assertEquals(ServerInfoSummary.tabs.toSet(), tabs.toSet())
        assertEquals("about", summary().sections.first().id)
    }

    @Test fun aboutShowsNameShortNameAndVersion() {
        val config = config { serverInfo = serverInfo.toBuilder().setName("Oak City").setShortName("Oak").build() }
        val summary = summary(config, "0.9.4-abc")
        val about = summary.section("about").values()
        assertEquals("Oak City", about["Name"])
        assertEquals("Oak", about["Short Name"])
        assertEquals("v0.9.4-abc", about["Version"])
        assertEquals("0.9.4-abc", summary.version)
    }

    @Test fun anUnreadableVersionIsLeftOutAsOnTheWebPage() {
        val summary = summary(version = null)
        assertNull(summary.version)
        assertNull(summary.section("about").values()["Version"])
        assertEquals("h.example", summary.section("about").values()["Name"])
    }

    @Test fun descriptionAndPoliciesAreOnlyShownWhenSet() {
        val config = config { serverInfo = serverInfo.toBuilder().setDescription("About us").setPrivacyPolicy("Privacy").build() }
        val summary = summary(config)
        assertEquals("About us", summary.section("description")?.markdown)
        assertEquals("", summary.section("description")?.title)
        assertEquals("Privacy", summary.section("privacy-policy")?.markdown)
        assertNull(summary.section("media-policy"))
        assertNull(summary().section("description"))
    }

    @Test fun adminsCanBeListedEmptyOrUnreadable() {
        assertEquals(listOf("Jon (@jon)"), summary(admins = listOf("Jon (@jon)")).section("admins")!!.rows.map { it.label })
        assertEquals(listOf("No admins found."), summary(admins = emptyList()).section("admins")!!.rows.map { it.label })
        assertEquals(listOf("Couldn't load admins."), summary(admins = null).section("admins")!!.rows.map { it.label })
    }

    @Test fun themeShowsColorsAccentImageAndTabs() {
        val tab = CustomNavigationTab.newBuilder().setTab(NavigationTab.POSTS_TAB).setEmojiIcon("📰").setTitle("News").build()
        val config = config {
            serverInfo = serverInfo.toBuilder()
                .setColors(serverInfo.colors.toBuilder().setPrimary(0xFF1B5E20.toInt()).setNavigation(0xFF424242.toInt()).build())
                .setLogo(serverInfo.logo.toBuilder().setSquareMediaId("logo-1").build())
                .build()
            customTabs = CustomNavigationTabSet.newBuilder().addTabs(tab).setTabStyle(NavigationTabStyle.NAVIGATION_TAB_ICON_AND_TEXT_RIGHT).build()
        }
        val summary = summary(config)
        val colors = summary.section("theme-colors").values()
        assertEquals("#1b5e20", colors["Primary Color"])
        assertEquals("#424242", colors["Navigation Color"])
        assertNotNull(colors["Calculated Accent Color"])
        assertEquals("logo-1", summary.section("theme-image")?.imageMediaId)
        val tabs = summary.section("theme-tabs").values()
        assertNotNull(tabs["Home"])
        assertNotNull(tabs["📰 News"])
        assertEquals("Icon + Text (Right)", tabs["Tab Style"])
        assertEquals("Yes", summary.section("theme-countabilibar").values()["Enable Countabilibar"])
    }

    @Test fun themeFallsBackToNeutralColorsDefaultTabsAndNoImage() {
        val summary = summary()
        assertEquals("#424242", summary.section("theme-colors").values()["Primary Color"])
        assertEquals(listOf("No server image set."), summary.section("theme-image")!!.rows.map { it.label })
        assertNull(summary.section("theme-image")?.imageMediaId)
        assertTrue(summary.section("theme-tabs")!!.rows.any { it.label.endsWith("Events") })
        assertEquals("Icon + Text (Below)", summary.section("theme-tabs").values()["Tab Style"])
    }

    @Test fun settingsHavePermissionsSearchAndEveryFeatureInTheWebOrder() {
        val config = config { addAnonymousUserPermissions(rellm.Permissions.Permission.VIEW_POSTS) }
        val summary = summary(config)
        assertEquals("Anonymous User Permissions", summary.section("permissions-anonymous")?.title)
        assertEquals(listOf("View Posts"), summary.section("permissions-anonymous")!!.rows.map { it.label })
        assertEquals(listOf("None."), summary.section("permissions-basic")!!.rows.map { it.label })
        assertEquals("Yes", summary.section("search").values()["Semantic Search"])
        assertEquals(listOf("People", "Media", "Posts", "Events", "Groups"), summary.sections.filter { it.id.startsWith("feature-") }.map { it.title })
    }

    @Test fun featureRowsAreTheWebPagesFieldsForEachSet() {
        val config = config {
            postSettings = postSettings.toBuilder().setEnableReplies(true).setDefaultSort(DefaultPostsSort.DEFAULT_POSTS_SORT_POPULAR).build()
            eventSettings = eventSettings.toBuilder().setCalendarLookbackDays(14).setDefaultCalendarDisplayMode(CalendarDisplayMode.CALENDAR_DISPLAY_MONTH).build()
            mediaSettings = mediaSettings.toBuilder().setHlsStreamingEnabled(true)
                .setServerMediaUsageCalculatedAt(Timestamp.newBuilder().setSeconds(1_766_153_000L)).build()
        }
        val summary = summary(config)
        val posts = summary.section("feature-posts").values()
        assertEquals("Yes", posts["Enable Replies"])
        assertEquals("Recently Popular Posts", posts["Default Feed"])
        assertEquals("Yes", posts["Count Stars Without an Account (Posts and Events)"], "on unless it was turned off")
        assertEquals("—", posts["Alias (Singular)"])
        assertNull(posts["Visible"])
        val events = summary.section("feature-events").values()
        assertEquals("14", events["Calendar Lookback (Days)"])
        assertEquals("Month", events["Default Calendar Display Mode"])
        assertNotNull(events["Show Started/Long Events by Default"])
        val media = summary.section("feature-media").values()
        assertEquals("Yes", media["HLS Video Streaming"])
        assertEquals("Yes", media["Generate Link Preview Images"])
        assertEquals("2025-12-19 14:03 UTC", media["Server Media Usage Calculated At"])
        assertEquals("—", media["Server Object Storage Usage Calculated At"])
        assertNull(media["Alias (Singular)"])
        assertNull(summary.section("feature-people").values()["Enable Replies"])
    }

    @Test fun federationListsServersFlagsAndAppIdsButNoSecrets() {
        val config = config {
            federationInfo = federationInfo.toBuilder()
                .addServers(rellm.Federation.FederatedServer.newBuilder().setHost("bull.example").setConfiguredByDefault(true).setPinnedByDefault(true))
                .addMastodonServers(rellm.Federation.MastodonServer.newBuilder().setDomain("mastodon.social").setAppId("mast-789").setAppSecret("also-secret"))
                .setFacebookAuthConfig(rellm.Federation.FacebookAuthConfig.newBuilder().setAppId("fb-123").setAppSecret("must-not-show"))
                .build()
        }
        val summary = summary(config)
        assertEquals("Added by Default, Enabled by Default", summary.section("federation-servers").values()["bull.example"])
        assertEquals("App ID: mast-789", summary.section("federation-mastodon").values()["mastodon.social"])
        assertEquals("fb-123", summary.section("federation-facebook").values()["App ID"])
        assertEquals("Not set.", summary.section("federation-x").values()["Client ID"])
        assertEquals(listOf("No Bluesky servers are configured."), summary.section("federation-bluesky")!!.rows.map { it.label })
        val everything = summary.sections.flatMap { it.rows }.joinToString("|") { it.label + it.value }
        assertFalse(everything.contains("must-not-show"))
        assertFalse(everything.contains("also-secret"))
    }

    @Test fun cdnIsTheFourRowsTheWebTabShows() {
        val none = summary().section("cdn").values()
        assertEquals("No", none["External CDN HTTP Support"])
        assertEquals("—", none["Frontend Host"])
        val config = config {
            externalCdnConfig = externalCdnConfig.toBuilder().setFrontendHost("rellm.org").setBackendHost("backend.rellm.org").setCdnGrpc(true).setSecureMedia(true).build()
        }
        val section = summary(config).section("cdn")
        val cdn = section.values()
        assertEquals("Yes", cdn["External CDN HTTP Support"])
        assertEquals("rellm.org", cdn["Frontend Host"])
        assertEquals("backend.rellm.org", cdn["Backend Host"])
        assertEquals("Yes", cdn["External CDN gRPC Support"])
        assertEquals(4, section!!.rows.size)
    }

    @Test fun nothingTheWebPageHidesFromNonAdminsIsShown() {
        val config = config {
            webPushConfig = webPushConfig.toBuilder().setPublicVapidKey("BPublicKey").build()
            marketSettings = marketSettings.toBuilder().setEnabled(true)
                .setAppleConfig(marketSettings.appleConfig.toBuilder().setAppleBundleId("org.rellm.app")).build()
            externalCdnConfig = externalCdnConfig.toBuilder().setSecureMedia(true).setMediaIpv4Allowlist("10.0.0.0/8").build()
        }
        val summary = summary(config)
        val everything = summary.sections.flatMap { it.rows }.joinToString("|") { it.label + it.value }
        for (hidden in listOf("BPublicKey", "org.rellm.app", "10.0.0.0/8", "VAPID", "Secure")) assertFalse(everything.contains(hidden), hidden)
        assertNull(summary.section("market"))
        assertNull(summary.section("sign-in"))
        assertNull(summary.section("public-keys"))
    }

    @Test fun visibilityLabelsAreTheWebPagesIncludingLicensed() {
        assertEquals("Licensed", ServerInfoSummary.visibilityText(rellm.VisibilityModeration.Visibility.LICENSED))
        assertEquals("Server Public", ServerInfoSummary.visibilityText(rellm.VisibilityModeration.Visibility.SERVER_PUBLIC))
        assertEquals("Global Public", ServerInfoSummary.visibilityText(rellm.VisibilityModeration.Visibility.GLOBAL_PUBLIC))
        assertEquals("Unknown", ServerInfoSummary.visibilityText(rellm.VisibilityModeration.Visibility.VISIBILITY_UNKNOWN))
    }

    @Test fun byteSizesFollowTheWebPagesFormat() {
        assertEquals("0 B", ServerInfoSummary.bytesText(0))
        assertEquals("1023 B", ServerInfoSummary.bytesText(1023))
        assertEquals("1 KB", ServerInfoSummary.bytesText(1024))
        assertEquals("1.5 KB", ServerInfoSummary.bytesText(1536))
        assertEquals("488.3 KB", ServerInfoSummary.bytesText(500_000))
        assertEquals("15 MB", ServerInfoSummary.bytesText(15L * 1024 * 1024))
        assertEquals("1.5 GB", ServerInfoSummary.bytesText(3L shl 29))
    }
}
