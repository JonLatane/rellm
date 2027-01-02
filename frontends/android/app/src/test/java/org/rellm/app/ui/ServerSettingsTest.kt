package org.rellm.app.ui

import androidx.compose.ui.test.hasAnySibling
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.isSelectable
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.performClick
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.rellm.app.FakeServer
import rellm.Federation
import rellm.Market
import rellm.Permissions.Permission
import rellm.ServerConfigurationOuterClass.AuthenticationFeature
import rellm.ServerConfigurationOuterClass.CalendarDisplayMode
import rellm.ServerConfigurationOuterClass.ContactProtocol
import rellm.ServerConfigurationOuterClass.ContactVerificationAPI
import rellm.ServerConfigurationOuterClass.DefaultPostsSort
import rellm.ServerConfigurationOuterClass.EmailVerificationAPI
import rellm.ServerConfigurationOuterClass.NavigationTab
import rellm.ServerConfigurationOuterClass.NavigationTabStyle
import rellm.ServerConfigurationOuterClass.PrivateUserStrategy
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import rellm.Users
import rellm.VisibilityModeration.Moderation
import rellm.VisibilityModeration.Visibility

/** The admin's editor of a server's configuration: each form shows what the server has and sends back what was changed, and only that. */
class ServerSettingsTest : PageTest() {
    private var config: ServerConfiguration = FakeServer.configuration

    /** A server that keeps what it is told, as a real one does (secrets aside, which each test answers for itself). */
    private val featured: ServerConfiguration = FakeServer.configuration.toBuilder()
        .setPeopleSettings(FakeServer.configuration.peopleSettings.toBuilder().setVisible(true).setDefaultVisibility(Visibility.SERVER_PUBLIC))
        .setPostSettings(FakeServer.configuration.postSettings.toBuilder().setVisible(true).setDefaultVisibility(Visibility.SERVER_PUBLIC))
        .build()

    private fun serve(start: ServerConfiguration = featured) {
        config = start
        server.on("GetServerConfiguration") { config }
        server.on("ConfigureServer") { config = ServerConfiguration.parseFrom(it.body); config }
    }

    private fun settings(section: String? = null) {
        show { ErrorHost { ServerSettingsPage(FakeServer.HOST, account.id) } }
        see("Features")
        if (section != null) tap(section)
    }

    /** What the last ConfigureServer carried. */
    private fun sent(after: Int = 0): ServerConfiguration = ServerConfiguration.parseFrom(nextCall("ConfigureServer", after).body)

    private fun choose(current: String, option: String) { tap(current); tapTopmost(hasText(option) and hasClickAction(), count = 1) }
    private fun save() = tap(hasText("Save") and hasClickAction() and androidx.compose.ui.test.isEnabled())

    @Test fun aboutIsSavedAndBlankTextsAreCleared() {
        serve()
        settings("About")
        see("Shown on the About tab and in link previews.")
        assertFalse(enabled(hasText("Save") and hasClickAction()))
        fill("Name", "Renamed")
        fill("Short name", "RN")
        fill("Description (Markdown)", "New words.")
        fill("Privacy policy (Markdown)", "")
        fill("Media policy (Markdown)", "Be very kind.")
        toggle("Hide the Countabilibar")
        save()
        val info = sent().serverInfo
        assertEquals("Renamed", info.name)
        assertEquals("RN", info.shortName)
        assertEquals("New words.", info.description)
        assertFalse(info.hasPrivacyPolicy())
        assertEquals("Be very kind.", info.mediaPolicy)
        assertTrue(info.disableCountabilibar)
        // Colors weren't touched.
        assertEquals(0x1565C0, info.colors.primary)
        see("✓ Saved.")
    }

    @Test fun aRefusedSaveSaysWhyAndKeepsTheDraft() {
        serve()
        settings("About")
        server.refuse("ConfigureServer", "not_an_admin", 7)
        fill("Name", "Nope")
        save()
        see("You don't have permission to do that.")
        assertTrue(enabled(hasText("Save") and hasClickAction()))
        // Going back to the list clears the report, and the form forgets the draft it never saved.
        tap("← Server Settings")
        tap("About")
        see("The Test Server")
    }

    @Test fun aLoadFailureOffersARetry() {
        server.refuse("GetServerConfiguration", "boom", 13)
        show { ErrorHost { ServerSettingsPage(FakeServer.HOST, account.id) } }
        see("Couldn't load the settings. The server refused: boom")
        server.accept("GetServerConfiguration")
        tap("Retry")
        see("Features")
    }

    @Test fun someoneWhoIsNotAnAdminGetsTheReadOnlyPage() {
        serve()
        server.on("GetCurrentUser") { Users.User.newBuilder(FakeServer.reader).clearPermissions().build() }
        show { ErrorHost { ServerSettingsPage(FakeServer.HOST, account.id) } }
        see("Only admins can change ${FakeServer.HOST}'s settings.")
        see("A server for tests.")
    }

    @Test fun anUnknownAccountGetsTheReadOnlyPage() {
        serve()
        show { ErrorHost { ServerSettingsPage(FakeServer.HOST, "nobody") } }
        see("Sign in as an admin of ${FakeServer.HOST} to change its settings.")
    }

    @Test fun postSettingsAreSaved() {
        serve()
        settings("Posts")
        see("Hidden features are removed")
        toggle("Visible")
        choose("Moderation: Unmoderated", "Pending approval")
        choose("Visibility: Server Public", "Global Public")
        fill("Singular (e.g. Post)", "Bulletin")
        fill("Plural (e.g. Posts)", "Bulletins")
        toggle("Allow replies")
        choose("Default sort: Recent", "Popular")
        toggle("Count stars without an account")
        save()
        val posts = sent().postSettings
        assertFalse(posts.visible)
        assertEquals(Moderation.PENDING, posts.defaultModeration)
        assertEquals(Visibility.GLOBAL_PUBLIC, posts.defaultVisibility)
        assertEquals("Bulletin" to "Bulletins", posts.aliasSingular to posts.aliasPlural)
        assertFalse(posts.enableReplies)
        assertEquals(DefaultPostsSort.DEFAULT_POSTS_SORT_POPULAR, posts.defaultSort)
        assertFalse(posts.unauthenticatedStarCountsEnabled)
    }

    @Test fun eventSettingsAreSaved() {
        serve()
        settings("Events")
        fill("Days of past events to load", "30")
        choose("Default calendar view: Week", "Month")
        toggle("Show started or long events by default")
        save()
        val events = sent().eventSettings
        assertEquals(30, events.calendarLookbackDays)
        assertEquals(CalendarDisplayMode.CALENDAR_DISPLAY_MONTH, events.defaultCalendarDisplayMode)
        assertTrue(events.showStartedOrLongEventsByDefault)
    }

    @Test fun peopleAndGroupSettingsAreSaved() {
        serve()
        settings("People")
        toggle("Visible")
        save()
        assertFalse(sent().peopleSettings.visible)
        tap("← Server Settings")
        tap("Groups")
        fill("Singular (e.g. Post)", "Circle")
        save()
        assertEquals("Circle", sent(1).groupSettings.aliasSingular)
    }

    @Test fun mediaAllowancesAreTypedInAUnitAndMustBeNumbers() {
        serve(
            FakeServer.configuration.toBuilder().setMediaSettings(
                FakeServer.configuration.mediaSettings.toBuilder().setDefaultUserMediaAllocationBytes(512L shl 20).setServerMediaAllocationBytes(3L shl 30)
                    .setServerMediaUsageBytes(1L shl 30).setServerObjectStorageUsageBytes(5L shl 20),
            ).build(),
        )
        settings("Media")
        see("512")
        see("The server is using 1 GB of media and 5 MB of object storage.")
        fill("512", "lots")
        see("Enter sizes as numbers.")
        assertFalse(enabled(hasText("Save") and hasClickAction()))
        fill("lots", "2")
        // The unit of the per-user allowance: MB to GB.
        tap(hasText("MB") and hasClickAction())
        tap(hasText("GB") and hasClickAction() and hasAnySibling(hasText("KB")))
        toggle("Block anonymous cross-origin media access")
        toggle("Licensed media is visible to everyone")
        toggle("HLS streaming for video")
        toggle("Don't generate link preview images")
        toggle("Prefer a page's own preview image")
        save()
        val media = sent().mediaSettings
        assertEquals(2L shl 30, media.defaultUserMediaAllocationBytes)
        assertEquals(3L shl 30, media.serverMediaAllocationBytes)
        assertTrue(media.blockCorsAnonymousMediaAccess && media.licensedMediaVisibleGlobally && media.hlsStreamingEnabled)
        assertTrue(media.disableLinkPreviewImages && media.preferMetadataForLinkPreviewImages)
    }

    @Test fun searchPicksAModelWhereTheClusterDoesntAndIsOffWithoutTheService() {
        serve(
            FakeServer.configuration.toBuilder().setSearchSettings(
                rellm.ServerConfigurationOuterClass.SearchSettings.newBuilder().setEmbeddingServiceAvailable(true)
                    .addAvailableModels(rellm.ServerConfigurationOuterClass.EmbeddingModel.newBuilder().setId("small").setName("Small model").setDimensions(384).setDownloadMegabytes(90))
                    .addAvailableModels(rellm.ServerConfigurationOuterClass.EmbeddingModel.newBuilder().setId("big").setName("Big model").setDimensions(1024).setDownloadMegabytes(900)),
            ).build(),
        )
        settings("Search")
        see("Finds posts and events by meaning")
        assertFalse(shows("Embedding model"))
        tap(isToggleable())
        see("384 dimensions · 90 MB download")
        tap(hasText("Big model"))
        save()
        val search = sent().searchSettings
        assertTrue(search.semanticSearchEnabled)
        assertEquals("big", search.embeddingModel)
    }

    @Test fun searchWithoutAnEmbeddingServiceCannotBeTurnedOn() {
        serve()
        settings("Search")
        see("This server has no embedding service running.")
        assertFalse(enabled(isToggleable()))
    }

    @Test fun permissionSetsAreEditedAndKeepTheirOrder() {
        serve(
            FakeServer.configuration.toBuilder().addDefaultUserPermissions(Permission.VIEW_POSTS).addDefaultUserPermissions(Permission.CREATE_POSTS).build(),
        )
        settings("Permissions")
        see("What each kind of visitor can do")
        tap("New accounts")
        toggle("View Posts")
        toggle("View Events")
        save()
        assertEquals(listOf(Permission.CREATE_POSTS, Permission.VIEW_EVENTS), sent().defaultUserPermissionsList)
        tap("← Permissions")
        tap("Signed-out visitors")
        toggle("View Users")
        save()
        assertEquals(listOf(Permission.VIEW_USERS), sent(1).anonymousUserPermissionsList)
        tap("← Permissions")
        tap("Basic users")
        toggle("View Media")
        save()
        assertEquals(listOf(Permission.VIEW_MEDIA), sent(2).basicUserPermissionsList)
    }

    @Test fun colorsAreHexAndBadOnesCannotBeSaved() {
        serve()
        settings("Theme and navigation")
        see("#1565c0")
        fill("Primary", "nothex")
        assertFalse(enabled(hasText("Save") and hasClickAction() and hasAnySibling(hasText("Primary tints", substring = true))))
        fill("Primary", "#0a0")
        fill("Navigation", "")
        fill("Author", "#112233")
        tap(hasText("Save") and hasClickAction() and androidx.compose.ui.test.isEnabled())
        val colors = sent().serverInfo.colors
        assertEquals(0xFF00AA00.toInt(), colors.primary)
        assertFalse(colors.hasNavigation())
        assertEquals(0xFF112233.toInt(), colors.author)
    }

    @Test fun aLogoIsPickedFromMyMediaAndRemoved() {
        serve()
        settings("Theme and navigation")
        tap(hasText("Choose") and hasClickAction())
        tap(hasContentDescription("Stage picture", substring = true) and hasClickAction())
        assertEquals("image", sent().serverInfo.logo.squareMediaId)
        tap("Remove")
        assertFalse(sent(1).serverInfo.logo.hasSquareMediaId())
    }

    @Test fun tabsAreReorderedAddedEditedAndRemoved() {
        serve()
        settings("Theme and navigation")
        see("Rules")
        // The first tab can't go up, the last can't go down.
        tap(hasContentDescription("Remove Events"))
        tap(hasContentDescription("Remove Posts"))
        // Move "People" (now first) down.
        tap(hasContentDescription("Move down") and androidx.compose.ui.test.isEnabled())
        choose("Tab style: Icons only", "Text only")
        tap("Add Tab")
        tap(hasText("A post") and hasClickAction())
        assertFalse(enabled(hasText("Done") and hasClickAction()))
        fill("Post ID", "tab")
        fill("Path (e.g. events)", "welcome")
        fill("Title (optional)", "Welcome")
        fill("Emoji icon", "👋")
        tap("Done")
        see("Welcome")
        save()
        val tabs = sent().customTabs
        assertEquals(NavigationTabStyle.NAVIGATION_TAB_TEXT_ONLY, tabs.tabStyle)
        assertEquals(NavigationTab.ABOUT_TAB, tabs.tabsList[0].tab)
        assertEquals(NavigationTab.PEOPLE_TAB, tabs.tabsList[1].tab)
        val added = tabs.tabsList.last()
        assertEquals(listOf("tab", "welcome", "Welcome", "👋"), listOf(added.postId, added.path, added.title, added.emojiIcon))
        assertFalse(tabs.tabsList.any { it.tab == NavigationTab.EVENTS_TAB || it.tab == NavigationTab.POSTS_TAB })
    }

    @Test fun aTabCanUseAnImageOrAnEmojiAndBeAProfile() {
        serve()
        settings("Theme and navigation")
        tap("Rules")
        tap("Choose Image…")
        tap(hasContentDescription("Stage picture", substring = true) and hasClickAction())
        see("An image from My Media")
        tap("Change Image…")
        find(hasContentDescription("Stage picture", substring = true))
        tapTopmost(hasText("Cancel") and hasClickAction())
        see("An image from My Media")
        tap("Use an Emoji Instead")
        fill("Emoji icon", "🏠")
        tap("Done")
        tap("Add Tab")
        tap(hasText("Your profile") and hasClickAction())
        see("The signed-in person's profile")
        tap("Cancel")
        tap("Add Tab")
        tap(hasText("Images") and hasClickAction() and hasAnySibling(hasText("Your profile")))
        choose("Page: Images", "Audio")
        tap("Done")
        save()
        val tabs = sent().customTabs.tabsList
        assertEquals("🏠", tabs.first { it.postId == "tab" }.emojiIcon)
        assertEquals(NavigationTab.AUDIO_TAB, tabs.last().tab)
    }

    @Test fun defaultTabsAreRestored() {
        serve()
        settings("Theme and navigation")
        tap("Restore Default Tabs")
        save()
        val tabs = sent().customTabs.tabsList.map { it.tab }
        assertEquals(
            listOf(NavigationTab.EVENTS_TAB, NavigationTab.POSTS_TAB, NavigationTab.MEDIA_TAB, NavigationTab.VIDEO_TAB, NavigationTab.AUDIO_TAB, NavigationTab.PEOPLE_TAB, NavigationTab.MARKET_TAB, NavigationTab.ABOUT_TAB),
            tabs,
        )
    }

    @Test fun theHomePageAndItsEventsStripAreSet() {
        serve()
        settings("Theme and navigation")
        choose("Home page: Home", "A post")
        fill("Post ID", "post")
        toggle("Show the events strip")
        toggle("Strip starts as a row")
        choose("Strip calendar view: Week", "Day")
        save()
        val home = sent().customTabs.home
        assertEquals("post", home.postId)
        assertTrue(home.showEventsStrip)
        assertEquals(CalendarDisplayMode.CALENDAR_DISPLAY_DAY, home.defaultEventsStripCalendarDisplayMode)
    }

    @Test fun signInFeaturesAndProvidersAreSaved() {
        serve()
        settings("Sign-in and contact")
        toggle("Create account with a password")
        toggle("Sign in with email")
        choose("Strategy: Private accounts are frozen", "Limited visibility for private accounts")
        toggle("Phone numbers")
        toggle("Email addresses")
        toggle("Twilio")
        toggle("Postmark")
        tap(hasText("Save") and hasClickAction() and androidx.compose.ui.test.isEnabled())
        val sent = sent()
        assertEquals(setOf(AuthenticationFeature.CREATE_ACCOUNT_WITH_PASSWORD, AuthenticationFeature.LOGIN_WITH_EMAIL), sent.authenticationFeaturesList.toSet())
        assertEquals(PrivateUserStrategy.LIMITED_CREEPINESS, sent.privateUserStrategy)
        assertEquals(setOf(ContactProtocol.CONTACT_PROTOCOL_TEL, ContactProtocol.CONTACT_PROTOCOL_MAILTO), sent.supportedContactProtocolsList.toSet())
        assertEquals(listOf(ContactVerificationAPI.CONTACT_VERIFICATION_API_TWILIO), sent.preferredVerificationApisList)
        assertEquals(listOf(EmailVerificationAPI.EMAIL_VERIFICATION_API_POSTMARK), sent.preferredEmailApisList)
    }

    @Test fun aProvidersKeysAreSavedByItsOwnButton() {
        serve()
        settings("Sign-in and contact")
        tap(hasText("SendGrid") and hasClickAction())
        toggle("Enabled")
        fill("API key", "SG.secret")
        fill("From address", "a@example.com")
        tap("Save SendGrid")
        val config = sent().sendgridConfig
        assertTrue(config.sendgridEnabled)
        assertEquals("SG.secret" to "a@example.com", config.sendgridApiKey to config.sendgridFromAddress)
        see("On")
        assertFalse(enabled(hasText("Save SendGrid") and hasClickAction()))
        tap(hasText("Bird") and hasClickAction())
        toggle("Check webhook signatures")
        fill("Region", "eu")
        tap("Save Bird")
        val bird = sent(1).birdConfig
        assertTrue(bird.useBirdWebhookSigningKey)
        assertEquals("eu", bird.birdRegion)
    }

    /** A server that keeps secrets to itself: it answers that a key is saved, not what it is. */
    private fun keepsPushKeys() {
        serve()
        server.on("ConfigureServer") { call ->
            val sent = ServerConfiguration.parseFrom(call.body)
            val answer = sent.toBuilder()
            if (sent.hasApnsConfig()) {
                val apns = rellm.ServerConfigurationOuterClass.ApnsConfig.newBuilder()
                if (sent.apnsConfig.hasShared()) apns.setShared(sent.apnsConfig.shared.toBuilder().setPrivateKey("").setPrivateKeySet(true))
                answer.setApnsConfig(apns)
            }
            if (sent.hasFcmConfig()) answer.setFcmConfig(
                if (sent.fcmConfig.clearServiceAccount) rellm.ServerConfigurationOuterClass.FcmConfig.getDefaultInstance()
                else rellm.ServerConfigurationOuterClass.FcmConfig.newBuilder().setServiceAccountSet(true).setProjectId("proj").setClientEmail("push@proj.example").build(),
            )
            config = answer.build(); config
        }
    }

    @Test fun applePushKeysAreSavedAndConfirmed() {
        keepsPushKeys()
        settings("Sign-in and contact")
        tap(hasText("Apple Push (APNs)") and hasClickAction())
        see("Keys saved here are used instead")
        fill("Team ID", "TEAM123456")
        fill("Key ID", "KEY1234567")
        fill("Private key (.p8)", "-----BEGIN PRIVATE KEY-----")
        tap("Save Apple Push keys")
        val apns = sent().apnsConfig
        assertEquals(listOf("TEAM123456", "KEY1234567", "-----BEGIN PRIVATE KEY-----"), listOf(apns.shared.teamId, apns.shared.keyId, apns.shared.privateKey))
        assertFalse(apns.hasProduction())
        see("KEY1234567 (team TEAM123456) — private key saved")
        see("On")
        assertFalse(enabled(hasText("Save Apple Push keys") and hasClickAction()))
    }

    @Test fun aServerThatDropsTheApplePushKeysSaysSo() {
        serve()
        server.on("ConfigureServer") { FakeServer.configuration }
        settings("Sign-in and contact")
        tap(hasText("Apple Push (APNs)") and hasClickAction())
        fill("Team ID", "TEAM123456")
        tap("Save Apple Push keys")
        see("The server didn't store the push keys as typed.")
    }

    @Test fun theFirebaseKeyIsSavedRemovedAndAnIgnoringServerIsReported() {
        keepsPushKeys()
        settings("Sign-in and contact")
        tap(hasText("Firebase Push (FCM)") and hasClickAction())
        see("FCM_SERVICE_ACCOUNT_JSON")
        assertFalse(enabled(hasText("Save Firebase Push key") and hasClickAction()))
        fill("Service account file (JSON)", "  {\"type\":\"service_account\"}  ")
        tap("Save Firebase Push key")
        assertEquals("{\"type\":\"service_account\"}", sent().fcmConfig.serviceAccountJson)
        see("push@proj.example (project proj) — private key saved")
        tap("Remove saved key")
        assertTrue(sent(1).fcmConfig.clearServiceAccount)
        dontSee("Remove saved key")
    }

    @Test fun aServerThatIgnoresTheFirebaseKeySaysSo() {
        serve()
        server.on("ConfigureServer") { FakeServer.configuration }
        settings("Sign-in and contact")
        tap(hasText("Firebase Push (FCM)") and hasClickAction())
        fill("Service account file (JSON)", "{}")
        tap("Save Firebase Push key")
        see("The server didn't store the key.")
    }

    @Test fun federationHostsAreAddedAndTidied() {
        serve()
        settings("Federation")
        tap(hasText("Add Server") and hasClickAction())
        fill("example.com", "  Other.Example.com ")
        toggle("Pinned by default")
        fill("App ID", "fb-id")
        fill("Client ID", "x-id")
        fill("App secret (blank keeps the saved one)", "fb-secret")
        fill("Client secret (blank keeps the saved one)", "x-secret")
        toggle("Allow unsecured federated sign-in from localhost")
        save()
        val info = sent().federationInfo
        assertEquals(listOf(Federation.FederatedServer.newBuilder().setHost("other.example.com").setPinnedByDefault(true).build()), info.serversList)
        assertEquals("fb-id" to "fb-secret", info.facebookAuthConfig.appId to info.facebookAuthConfig.appSecret)
        assertEquals("x-id", info.xTwitterAuthConfig.clientId)
        assertTrue(info.unsecureLocalhostFederatedAuthEnabled)
        see("✓ Saved.")
        // The secrets aren't kept in the form once saved.
        assertFalse(shows("••"))
    }

    @Test fun mastodonAndBlueskyServersHaveTheirOwnFields() {
        serve()
        settings("Federation")
        val adds = hasText("Add Server") and hasClickAction()
        find(adds)
        app.onAllNodes(adds)[1].performClick()
        fill("mastodon.social", "mas.example")
        fill("App ID", "app")
        app.onAllNodes(adds)[2].performClick()
        fill("bsky.social", "pds.example")
        fill("Logo URL (optional)", "https://pds.example/logo.png")
        toggle("Configured by default")
        save()
        val info = sent().federationInfo
        assertEquals("mas.example" to "app", info.mastodonServersList.single().domain to info.mastodonServersList.single().appId)
        assertEquals("https://pds.example/logo.png", info.blueskyServersList.single().logoUrl)
    }

    @Test fun aFederatedServerIsRemoved() {
        serve(
            FakeServer.configuration.toBuilder().setFederationInfo(
                Federation.FederationInfo.newBuilder().addServers(Federation.FederatedServer.newBuilder().setHost("gone.example")),
            ).build(),
        )
        settings("Federation")
        tap(hasContentDescription("Remove gone.example"))
        save()
        assertTrue(sent().federationInfo.serversList.isEmpty())
    }

    @Test fun theCdnHostsAreSetAndALongOneIsRefused() {
        serve()
        settings("CDN")
        fill("Frontend host (e.g. rellm.org)", "a".repeat(254))
        see("A host name can be at most 253 characters.")
        assertFalse(enabled(hasText("Save") and hasClickAction()))
        fill("Frontend host (e.g. rellm.org)", "front.example")
        fill("Backend host (e.g. backend.rellm.org)", "back.example")
        toggle("Secure media")
        toggle("Serve gRPC through the CDN")
        fill("Allowed IPv4 ranges", "10.0.0.0/8")
        fill("Allowed IPv6 ranges", "::1")
        save()
        val cdn = sent().externalCdnConfig
        assertEquals(listOf("front.example", "back.example", "10.0.0.0/8", "::1"), listOf(cdn.frontendHost, cdn.backendHost, cdn.mediaIpv4Allowlist, cdn.mediaIpv6Allowlist))
        assertTrue(cdn.secureMedia && cdn.cdnGrpc)
    }

    @Test fun theClusterIsSet() {
        serve()
        settings("Cluster")
        fill("Namespace ID", "ns")
        fill("Conductor host", "conductor.example")
        fill("Shared secret", "hush")
        save()
        val cluster = sent().clusterResources
        assertEquals(listOf("ns", "conductor.example", "hush"), listOf(cluster.namespaceId, cluster.conductorHost, cluster.clusterSharedSecret))
    }

    @Test fun theMarketIsOpenedAndClosed() {
        serve()
        settings("Market and payments")
        see("Stripe isn't set up yet")
        see("The App Store isn't set up yet")
        toggle("Open the Market")
        save()
        assertFalse(sent().marketSettings.enabled)
        tap(hasText("Stripe") and hasClickAction())
        toggle("Enabled")
        see("Save Stripe")
    }

    @Test fun theAppStoreKeyIsSavedAndTheServerConnectedToItsApp() {
        serve()
        server.on("ConfigureServer") { call ->
            val sent = ServerConfiguration.parseFrom(call.body)
            config = sent.toBuilder().setAppStoreConnectConfig(
                sent.appStoreConnectConfig.toBuilder().setConnectPrivateKey("").setConnectPrivateKeySet(true),
            ).build()
            config
        }
        var asked = 0
        server.on("SetUpAppStore") { call ->
            val request = Market.SetUpAppStoreRequest.parseFrom(call.body)
            if (request.bundleId.isEmpty()) {
                asked++
                Market.SetUpAppStoreResponse.newBuilder().setNotificationUrl("https://here/webhooks/apple")
                    .addApps(Market.AppStoreApp.newBuilder().setName("Rellm").setBundleId("org.rellm.app").setNotificationUrl("https://there/webhooks/apple").setSandboxNotificationUrl("https://there/webhooks/apple"))
                    .build()
            } else Market.SetUpAppStoreResponse.newBuilder().setConfiguredBundleId(request.bundleId).setNotificationUrl("https://here/webhooks/apple").build()
        }
        settings("Market and payments")
        tap(hasText("App Store") and hasClickAction())
        see("App Store Connect API key: None")
        assertFalse(shows("Connect to App Store Connect"))
        toggle("Enabled")
        fill("Bundle ID of the iOS app", "org.rellm.app")
        toggle("Accept sandbox (TestFlight) purchases")
        fill("Issuer ID", "issuer")
        fill("Key ID", "KEY")
        fill("Private key (.p8 file's contents)", "secret-p8")
        tap("Save App Store")
        val saved = sent()
        assertEquals("org.rellm.app", saved.marketSettings.appleConfig.appleBundleId)
        assertTrue(saved.marketSettings.appleConfig.appleEnabled && saved.marketSettings.appleConfig.appleAllowSandbox)
        assertEquals("secret-p8", saved.appStoreConnectConfig.connectPrivateKey)
        see("KEY (private key saved)")
        tap("Connect to App Store Connect")
        see("Rellm (org.rellm.app)")
        see("Its notifications go to https://there/webhooks/apple.")
        tap("Use This App, Moving Its Notifications Here")
        see("Connected to org.rellm.app.")
        val connect = Market.SetUpAppStoreRequest.parseFrom(server.last("SetUpAppStore").body)
        assertTrue(connect.replaceNotificationUrl)
        assertEquals(1, asked)
    }

    @Test fun anAppStoreFailureIsShown() {
        serve(
            FakeServer.configuration.toBuilder().setAppStoreConnectConfig(
                rellm.ServerConfigurationOuterClass.AppStoreConnectConfig.newBuilder().setUsingEnvironment(true),
            ).build(),
        )
        server.refuse("SetUpAppStore", "not_an_admin", 7)
        settings("Market and payments")
        tap(hasText("App Store") and hasClickAction())
        see("In use from the server's environment")
        tap("Connect to App Store Connect")
        see("Only the server's admins can do that.")
    }

    @Test fun aKeyWithNoAppsSaysSo() {
        serve(
            FakeServer.configuration.toBuilder().setAppStoreConnectConfig(
                rellm.ServerConfigurationOuterClass.AppStoreConnectConfig.newBuilder().setConnectPrivateKeySet(true),
            ).build(),
        )
        server.on("SetUpAppStore") { Market.SetUpAppStoreResponse.getDefaultInstance() }
        settings("Market and payments")
        tap(hasText("App Store") and hasClickAction())
        tap("Connect to App Store Connect")
        see("The API key's team has no apps in App Store Connect.")
    }

    @Test fun theStatusListsWhatTheServerRecorded() {
        serve()
        server.on("GetServerFailures") {
            rellm.ServerConfigurationOuterClass.GetServerFailuresResponse.newBuilder().setHasMore(true)
                .addFailures(
                    rellm.ServerConfigurationOuterClass.ServerFailure.newBuilder().setId("1").setKind(rellm.ServerConfigurationOuterClass.ServerFailureKind.SERVER_FAILURE_PANIC)
                        .setComponent("sync_sources").setSource(rellm.ServerConfigurationOuterClass.ServerFailureSource.SERVER_FAILURE_BACKGROUND_JOB).setMessage("index out of bounds")
                        .setOccurrences(3).setLocation("src/a.rs:1").setServerVersion("0.5.1")
                        .setFirstAt(com.google.protobuf.Timestamp.newBuilder().setSeconds(1_000_000)).setLastAt(com.google.protobuf.Timestamp.newBuilder().setSeconds(2_000_000)),
                ).build()
        }
        settings("Status")
        see("Panics and errors this server recorded in the last 30 days.")
        see("index out of bounds")
        see("Panic")
        see("3 times")
        see("src/a.rs:1")
        see("v0.5.1")
        see("Only the latest 1 are shown.")
        server.on("GetServerFailures") { rellm.ServerConfigurationOuterClass.GetServerFailuresResponse.getDefaultInstance() }
        tap("Refresh")
        see("No panics or errors.")
        server.refuse("GetServerFailures", "boom", 13)
        tap("Refresh")
        see("The server refused: boom")
    }
}
