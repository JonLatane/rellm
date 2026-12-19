package org.rellm.core.feed

import rellm.Federation
import rellm.Permissions
import rellm.ServerConfigurationOuterClass.CustomNavigationTab
import rellm.ServerConfigurationOuterClass.CustomNavigationTabSet
import rellm.ServerConfigurationOuterClass.NavigationTab
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun summary(config: ServerConfiguration = ServerConfiguration.getDefaultInstance(), version: String? = "1", admins: List<String> = emptyList()) =
    ServerInfoSummary.of(config, "h.example", version, admins)

private fun ServerInfoSummary.Section?.values(): Map<String, String> = this?.rows?.associate { it.label to it.value } ?: emptyMap()

class ServerInfoSummaryTests {
    @Test fun versionAndHostAreFirst() {
        val config = ServerConfiguration.newBuilder().apply { serverInfo = serverInfo.toBuilder().setName("Oak City").build() }.build()
        val summary = summary(config, "0.9.4-abc")
        assertEquals("server", summary.sections.first().id)
        val server = summary.section("server").values()
        assertEquals("Oak City", server["Name"])
        assertEquals("v0.9.4-abc", server["Version"])
        assertEquals("h.example", server["Server"])
        assertEquals("0.9.4-abc", summary.version)
    }

    @Test fun anUnreadableVersionIsSaidNotHidden() {
        val summary = summary(version = null)
        assertNull(summary.version)
        assertEquals("Unavailable", summary.section("server").values()["Version"])
        assertEquals("h.example", summary.section("server").values()["Name"])
    }

    @Test fun cdnComesRightAfterTheServerAndSaysWhenThereIsNone() {
        assertEquals("cdn", summary().sections[1].id)
        assertEquals("Not used", summary().section("cdn").values()["CDN"])
        val config = ServerConfiguration.newBuilder().apply {
            externalCdnConfig = externalCdnConfig.toBuilder().setFrontendHost("rellm.org").setBackendHost("backend.rellm.org").setCdnGrpc(true).build()
        }.build()
        val cdn = summary(config).section("cdn").values()
        assertEquals("rellm.org", cdn["Frontend host"])
        assertEquals("backend.rellm.org", cdn["Backend host"])
        assertEquals("Yes", cdn["gRPC through the CDN"])
        assertEquals("No", cdn["Secure media"])
    }

    @Test fun defaultNavigationIsListedAndSaysItIsTheDefault() {
        val navigation = summary().section("navigation")!!
        assertEquals("This server shows the default tabs.", navigation.footer)
        assertTrue(navigation.rows.any { it.label.endsWith("Events") && it.value == "/events" })
    }

    @Test fun customNavigationShowsTitlesAndPaths() {
        val tab = CustomNavigationTab.newBuilder().setTab(NavigationTab.POSTS_TAB).setEmojiIcon("📰").setTitle("News").setPath("news").build()
        val config = ServerConfiguration.newBuilder().setCustomTabs(CustomNavigationTabSet.newBuilder().addTabs(tab)).build()
        val navigation = summary(config).section("navigation")!!
        assertEquals("This server has its own set of tabs.", navigation.footer)
        assertTrue(navigation.rows.any { it.label == "📰 News" && it.value == "/news" })
    }

    @Test fun publicKeysAndAppIdsAreShownButNotSecrets() {
        val config = ServerConfiguration.newBuilder().apply {
            webPushConfig = webPushConfig.toBuilder().setPublicVapidKey("BPublicKey").build()
            federationInfo = federationInfo.toBuilder()
                .setFacebookAuthConfig(Federation.FacebookAuthConfig.newBuilder().setAppId("fb-123").setAppSecret("must-not-show"))
                .setXTwitterAuthConfig(Federation.XTwitterAuthConfig.newBuilder().setClientId("x-456"))
                .addMastodonServers(Federation.MastodonServer.newBuilder().setDomain("mastodon.social").setAppId("mast-789").setAppSecret("also-secret"))
                .build()
        }.build()
        val summary = summary(config)
        val keys = summary.section("public-keys").values()
        assertEquals("BPublicKey", keys["Web Push public key (VAPID)"])
        assertEquals("fb-123", keys["Facebook app ID"])
        assertEquals("x-456", keys["X (Twitter) client ID"])
        assertEquals("mast-789", keys["Mastodon app ID · mastodon.social"])
        val everything = summary.sections.flatMap { it.rows }.joinToString("|") { it.value }
        assertFalse("must-not-show" in everything)
        assertFalse("also-secret" in everything)
    }

    @Test fun noKeysSaysSo() {
        val keys = summary().section("public-keys")!!
        assertTrue(keys.rows.isEmpty())
        assertEquals("This server publishes no public keys or app IDs.", keys.footer)
    }

    @Test fun settingsPermissionsAndFederationAreAllThere() {
        val config = ServerConfiguration.newBuilder().apply {
            postSettings = postSettings.toBuilder().setEnableReplies(false).build()
            addAnonymousUserPermissions(Permissions.Permission.VIEW_POSTS)
            federationInfo = federationInfo.toBuilder().addServers(Federation.FederatedServer.newBuilder().setHost("bull.example").setPinnedByDefault(true)).build()
            marketSettings = marketSettings.toBuilder().setEnabled(true).build()
        }.build()
        val summary = summary(config)
        assertEquals("No", summary.section("feature-posts").values()["Replies"])
        assertNotNull(summary.section("feature-media"))
        assertNotNull(summary.section("search"))
        assertEquals(listOf("View Posts"), summary.section("permissions-anonymous")!!.rows.map { it.label })
        assertEquals("enabled by default", summary.section("federation").values()["Rellm · bull.example"])
        assertEquals("Open", summary.section("market").values()["Market"])
    }

    @Test fun adminsAndPoliciesCarryThrough() {
        val config = ServerConfiguration.newBuilder().apply {
            serverInfo = serverInfo.toBuilder().setDescription("About us").setPrivacyPolicy("Privacy").build()
        }.build()
        val summary = summary(config, admins = listOf("Jon (@jon)"))
        assertEquals("About us", summary.description)
        assertEquals("Privacy", summary.privacyPolicy)
        assertNull(summary.mediaPolicy)
        assertEquals(listOf("Jon (@jon)"), summary.section("admins")!!.rows.map { it.label })
        assertNull(summary(config).section("admins"))
    }
}
