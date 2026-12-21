package org.rellm.core.feed

import rellm.ServerConfigurationOuterClass.AuthenticationFeature
import rellm.ServerConfigurationOuterClass.CalendarDisplayMode
import rellm.ServerConfigurationOuterClass.ContactProtocol
import rellm.ServerConfigurationOuterClass.ContactVerificationAPI
import rellm.ServerConfigurationOuterClass.CustomHomePage
import rellm.ServerConfigurationOuterClass.CustomNavigationTab
import rellm.ServerConfigurationOuterClass.CustomNavigationTabSet
import rellm.ServerConfigurationOuterClass.EmailVerificationAPI
import rellm.ServerConfigurationOuterClass.NavigationTab
import rellm.ServerConfigurationOuterClass.NavigationTabStyle
import rellm.ServerConfigurationOuterClass.PrivateUserStrategy
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import rellm.ServerConfigurationOuterClass.ServerLogo
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun edit(base: ServerConfiguration = ServerConfiguration.getDefaultInstance(), change: (ServerConfiguration.Builder) -> Unit): ServerConfiguration =
    base.toBuilder().also(change).build()

class SearchAndLogoTests {
    @Test fun searchSavesTheSwitchAndOnlyAChosenModel() {
        val base = edit { it.searchSettings = it.searchSettings.toBuilder().setEmbeddingModel("kept").build() }
        assertEquals("kept", edit(base) { SearchDraft(true, "").apply(it) }.searchSettings.embeddingModel)
        val saved = edit(base) { SearchDraft(true, "other").apply(it) }
        assertTrue(saved.searchSettings.semanticSearchEnabled)
        assertEquals("other", saved.searchSettings.embeddingModel)
        assertEquals(SearchDraft(true, "other"), SearchDraft.of(saved))
    }

    @Test fun eachLogoSlotIsItsOwn() {
        val logo = ServerLogo.newBuilder()
        LogoSlot.SQUARE.set("a", logo); LogoSlot.WIDE_DARK.set("d", logo)
        val built = logo.build()
        assertEquals(listOf("a", null, null, "d"), LogoSlot.entries.map { it.mediaId(built) })
        val cleared = built.toBuilder().also { LogoSlot.SQUARE.set(null, it) }.build()
        assertNull(LogoSlot.SQUARE.mediaId(cleared))
        assertEquals("d", LogoSlot.WIDE_DARK.mediaId(cleared))
    }
}

class NavigationDraftTests {
    @Test fun anUncustomizedServerStartsFromTheDefaultTabsNeverAnEmptyList() {
        val draft = NavigationDraft.of(ServerConfiguration.getDefaultInstance())
        assertFalse(draft.isCustomized)
        assertEquals(NavigationPages.defaultSet.size, draft.tabs.size)
        assertEquals("events", draft.tabs.first().path)
        assertEquals("📅", draft.tabs.first().emoji)
        val saved = edit { draft.apply(it) }
        assertEquals(draft.tabs.size, saved.customTabs.tabsCount)
        assertEquals("events", saved.customTabs.getTabs(0).path)
    }

    @Test fun aPageTabFallsBackToItsDefaultPathAndAPostTabNeedsItsOwn() {
        val page = NavigationTabDraft(0, NavigationTabDraft.Target.Page(NavigationTab.VIDEO_TAB), emoji = " 🎥 ")
        assertEquals("video", page.toProto().path)
        assertEquals("🎥", page.toProto().emojiIcon)
        assertTrue(page.isComplete)
        val post = NavigationTabDraft(1, NavigationTabDraft.Target.Post("p1"))
        assertFalse(post.isComplete)
        assertTrue(post.copy(path = "story").isComplete)
        assertEquals("p1", post.copy(path = "story").toProto().postId)
        assertFalse(NavigationTabDraft(2, NavigationTabDraft.Target.Profile).isComplete)
        assertTrue(NavigationTabDraft(2, NavigationTabDraft.Target.Profile, path = "me").toProto().isProfile)
    }

    @Test fun aMediaIconSurvivesUntilAnEmojiReplacesIt() {
        val tab = CustomNavigationTab.newBuilder().setTab(NavigationTab.POSTS_TAB).setIconMediaId("m1").setPath("posts").setTitle("News").build()
        val draft = NavigationTabDraft.of(0, tab)
        assertEquals("m1", draft.iconMediaId)
        assertEquals("m1", draft.toProto().iconMediaId)
        assertEquals("News", draft.title)
        val emoji = draft.copy(emoji = "📝").toProto()
        assertEquals("📝", emoji.emojiIcon)
        assertFalse(emoji.hasIconMediaId() && emoji.iconMediaId.isNotEmpty())
    }

    @Test fun choosingAnImageForATabReplacesItsEmojiAndSavesAsAMediaIcon() {
        val tab = NavigationTabDraft(0, NavigationTabDraft.Target.Page(NavigationTab.EVENTS_TAB), emoji = "📅", path = "events")
        assertFalse(tab.usesImage)
        val chosen = tab.chooseImage("m42")
        assertTrue(chosen.usesImage)
        assertEquals("", chosen.emoji)
        assertEquals("m42", chosen.toProto().iconMediaId)
        assertEquals(CustomNavigationTab.IconCase.ICON_MEDIA_ID, chosen.toProto().iconCase)
    }

    @Test fun usingAnEmojiAgainDropsTheImageAndStartsFromThePagesOwnEmoji() {
        val tab = NavigationTabDraft(0, NavigationTabDraft.Target.Page(NavigationTab.EVENTS_TAB), iconMediaId = "m42", path = "events")
        assertTrue(tab.usesImage)
        val back = tab.useEmoji()
        assertFalse(back.usesImage)
        assertEquals(NavigationPages.defaultEmoji(NavigationTab.EVENTS_TAB), back.emoji)
        assertEquals(NavigationPages.defaultEmoji(NavigationTab.EVENTS_TAB), back.toProto().emojiIcon)
        // A post or profile tab has no built-in emoji to fall back to.
        assertEquals("", NavigationTabDraft(1, NavigationTabDraft.Target.Post("p"), iconMediaId = "m1").useEmoji().emoji)
    }

    @Test fun aTabImageSurvivesASaveAndReload() {
        val tab = NavigationTabDraft(0, NavigationTabDraft.Target.Page(NavigationTab.POSTS_TAB), path = "posts").chooseImage("pic")
        val saved = edit { NavigationDraft(tabs = listOf(tab)).apply(it) }
        assertEquals("pic", saved.customTabs.getTabs(0).iconMediaId)
        val reloaded = NavigationDraft.of(saved)
        assertEquals("pic", reloaded.tabs.first().iconMediaId)
        assertTrue(reloaded.tabs.first().usesImage)
    }

    @Test fun onlyTheWideLogosArePreviewedWide() {
        assertEquals(listOf(false, false, true, true), LogoSlot.entries.map { it.isWide })
    }

    @Test fun theHomePageKeepsWhatTheEditorDoesNotShow() {
        val home = CustomHomePage.newBuilder().setTab(NavigationTab.EVENTS_TAB).addPinnedPostIds("pin").setShowEventsStrip(true).build()
        val base = edit { it.customTabs = CustomNavigationTabSet.newBuilder().setHome(home).setTabStyle(NavigationTabStyle.NAVIGATION_TAB_TEXT_ONLY).build() }
        val draft = NavigationDraft.of(base)
        assertTrue(draft.isCustomized)
        assertEquals(NavigationDraft.HomeTarget.Page(NavigationTab.EVENTS_TAB), draft.homeTarget)
        assertEquals(NavigationTabStyle.NAVIGATION_TAB_TEXT_ONLY, draft.style)
        val saved = edit(base) { draft.copy(homeTarget = NavigationDraft.HomeTarget.Post, homePostId = " p9 ", eventsStripAsRow = true).apply(it) }.customTabs.home
        assertEquals("p9", saved.postId)
        assertEquals(listOf("pin"), saved.pinnedPostIdsList)
        assertTrue(saved.defaultEventsStripToRow)
        // A home "post" with no post falls back to the home page.
        assertEquals(NavigationTab.HOME_TAB, edit(base) { draft.copy(homeTarget = NavigationDraft.HomeTarget.Post, homePostId = " ").apply(it) }.customTabs.home.tab)
    }

    @Test fun rowsAddMoveAndRemoveWithStableIds() {
        var draft = NavigationDraft()
        draft = draft.adding(NavigationTabDraft(-1, NavigationTabDraft.Target.Page(NavigationTab.EVENTS_TAB)))
            .adding(NavigationTabDraft(-1, NavigationTabDraft.Target.Page(NavigationTab.POSTS_TAB)))
            .adding(NavigationTabDraft(-1, NavigationTabDraft.Target.Page(NavigationTab.ABOUT_TAB)))
        assertEquals(listOf(0, 1, 2), draft.tabs.map { it.id })
        draft = draft.moving(2, -1)
        assertEquals(listOf(0, 2, 1), draft.tabs.map { it.id })
        assertEquals(draft, draft.moving(0, -1)) // past the top
        assertEquals(draft, draft.moving(1, 1)) // past the bottom
        draft = draft.removing(2).adding(NavigationTabDraft(-1, NavigationTabDraft.Target.Profile, path = "me"))
        assertEquals(listOf(0, 1, 3), draft.tabs.map { it.id })
        assertEquals("About", NavigationPages.label(NavigationTab.ABOUT_TAB))
    }
}

class SignInDraftTests {
    @Test fun modesThisAppDoesNotListAreKept() {
        val base = edit { b ->
            b.addAuthenticationFeaturesValue(AuthenticationFeature.LOGIN_WITH_SMS.number).addAuthenticationFeaturesValue(99)
            b.addSupportedContactProtocolsValue(ContactProtocol.CONTACT_PROTOCOL_TEL.number).addSupportedContactProtocolsValue(77)
        }
        val draft = SignInDraft.of(base)
        assertEquals(setOf(AuthenticationFeature.LOGIN_WITH_SMS), draft.features.filter { it != AuthenticationFeature.UNRECOGNIZED }.toSet())
        val saved = edit(base) {
            draft.copy(
                features = setOf(AuthenticationFeature.LOGIN_WITH_PASSWORD, AuthenticationFeature.CREATE_ACCOUNT_WITH_PASSWORD),
                strategy = PrivateUserStrategy.LIMITED_CREEPINESS, protocols = setOf(ContactProtocol.CONTACT_PROTOCOL_MAILTO),
            ).apply(it)
        }
        assertEquals(listOf(99, AuthenticationFeature.CREATE_ACCOUNT_WITH_PASSWORD.number, AuthenticationFeature.LOGIN_WITH_PASSWORD.number), saved.authenticationFeaturesValueList)
        assertEquals(listOf(77, ContactProtocol.CONTACT_PROTOCOL_MAILTO.number), saved.supportedContactProtocolsValueList)
        assertEquals(PrivateUserStrategy.LIMITED_CREEPINESS, saved.privateUserStrategy)
    }

    @Test fun providersAreKeptInTheOrderTheyWereTurnedOn() {
        val twilio = ContactVerificationAPI.CONTACT_VERIFICATION_API_TWILIO
        val bird = ContactVerificationAPI.CONTACT_VERIFICATION_API_BIRD
        assertEquals(listOf(bird, twilio), emptyList<ContactVerificationAPI>().toggled(bird, true).toggled(twilio, true).toggled(bird, true))
        assertEquals(listOf(twilio), listOf(bird, twilio).toggled(bird, false))
        val saved = edit { SignInDraft(emptySet(), PrivateUserStrategy.ACCOUNT_IS_FROZEN, emptySet(), listOf(bird, twilio), listOf(EmailVerificationAPI.EMAIL_VERIFICATION_API_MAILGUN)).apply(it) }
        assertEquals(listOf(bird, twilio), saved.preferredVerificationApisList)
        assertEquals(listOf(EmailVerificationAPI.EMAIL_VERIFICATION_API_MAILGUN), saved.preferredEmailApisList)
    }
}

class ProviderTests {
    @Test fun everyProviderRoundTripsItsFields() {
        for (spec in Providers.phone + Providers.email + Providers.stripe + Providers.appStore) {
            var values = spec.read(ServerConfiguration.getDefaultInstance()).withSwitch("enabled", true)
            for (field in spec.texts) values = values.withText(field.key, "v-${field.key}")
            for (switch in spec.switches) values = values.withSwitch(switch.key, true)
            val saved = edit { spec.write(it, values) }
            assertEquals(values, spec.read(saved), spec.title)
        }
    }

    @Test fun savingOneProviderLeavesTheOthersAlone() {
        val base = edit { Providers.twilio.write(it, ProviderValues(mapOf("enabled" to true), mapOf("sid" to "AC1"))) }
        val saved = edit(base) { Providers.postmark.write(it, ProviderValues(mapOf("enabled" to true), mapOf("serverToken" to "t"))) }
        assertEquals("AC1", saved.twilioConfig.twilioAccountSid)
        assertTrue(saved.postmarkConfig.postmarkEnabled)
    }

    @Test fun theAppStoreConfigLivesInTheMarketSettingsAndKeepsTheRest() {
        val base = edit { it.marketSettings = it.marketSettings.toBuilder().setEnabled(true).build() }
        val saved = edit(base) { Providers.appStore.write(it, ProviderValues(mapOf("enabled" to true, "sandbox" to true), mapOf("bundleId" to "org.rellm.app"))) }
        assertTrue(saved.marketSettings.enabled)
        assertEquals("org.rellm.app", saved.marketSettings.appleConfig.appleBundleId)
        assertTrue(saved.marketSettings.appleConfig.appleAllowSandbox)
    }

    @Test fun theAppStoreConnectKeyIsWriteOnly() {
        val saved = edit { Providers.appStoreConnect.write(it, ProviderValues(texts = mapOf("issuerId" to "i", "keyId" to "k", "privateKey" to ""))) }
        assertEquals("i", saved.appStoreConnectConfig.connectIssuerId)
        assertEquals("", Providers.appStoreConnect.read(saved).text("privateKey"))
    }
}

class CdnClusterFederationTests {
    @Test fun blankCdnHostsRemoveTheConfiguration() {
        val base = edit { CdnDraft("rellm.org", "backend.rellm.org", secureMedia = true, mediaIPv4Allowlist = " 10.0.0.0/8 ").apply(it) }
        assertEquals(CdnDraft("rellm.org", "backend.rellm.org", true, "10.0.0.0/8"), CdnDraft.of(base))
        assertFalse(edit(base) { CdnDraft().apply(it) }.hasExternalCdnConfig())
    }

    @Test fun aHostLongerThanADnsNameIsFlaggedBeforeSaving() {
        assertFalse(CdnDraft("a".repeat(253), "b.example").hostTooLong)
        assertTrue(CdnDraft("a".repeat(254), "b.example").hostTooLong)
        assertTrue(CdnDraft("a.example", " " + "b".repeat(254) + " ").hostTooLong)
    }

    @Test fun theClusterKeepsTheServersOwnStateOutOfTheSave() {
        val state = rellm.ServerConfigurationOuterClass.ClusterConductorState.newBuilder().addLimits(rellm.ServerConfigurationOuterClass.ClusterResourceLimit.getDefaultInstance()).build()
        val base = edit { it.clusterResources = rellm.ServerConfigurationOuterClass.ClusterResources.newBuilder().setConductorState(state).build() }
        val saved = edit(base) { ClusterDraft(" ns ", " conductor.example ", "secret").apply(it) }
        assertEquals(ClusterDraft("ns", "conductor.example", "secret"), ClusterDraft.of(saved))
        assertFalse(saved.clusterResources.hasConductorState())
    }

    @Test fun federationHostsAreCleanedAndSecretsStayWriteOnly() {
        var draft = FederationDraft().adding(FederationDraft.Which.SERVERS).adding(FederationDraft.Which.SERVERS).adding(FederationDraft.Which.MASTODON).adding(FederationDraft.Which.BLUESKY)
        draft = draft.editing(FederationDraft.Which.SERVERS, 0) { it.copy(host = " Example.COM ", pinnedByDefault = true) }
            .editing(FederationDraft.Which.SERVERS, 1) { it.copy(host = "example.com") } // a repeat
            .editing(FederationDraft.Which.MASTODON, 2) { it.copy(host = "mastodon.social", appId = "id", appSecret = "s3cret") }
            .editing(FederationDraft.Which.BLUESKY, 3) { it.copy(host = "bsky.social", logoUrl = " https://x/logo.png ") }
            .copy(facebookAppId = "fb", facebookAppSecret = "fbs", xClientId = "", allowLocalhostAuth = true)
        val saved = edit { draft.apply(it) }
        val info = saved.federationInfo
        assertEquals(listOf("example.com"), info.serversList.map { it.host })
        assertTrue(info.getServers(0).pinnedByDefault)
        assertEquals("s3cret", info.getMastodonServers(0).appSecret)
        assertEquals("https://x/logo.png", info.getBlueskyServers(0).logoUrl)
        assertEquals("fbs", info.facebookAuthConfig.appSecret)
        assertFalse(info.hasXTwitterAuthConfig())
        assertTrue(info.unsecureLocalhostFederatedAuthEnabled)
        val reread = FederationDraft.of(saved)
        assertEquals("id", reread.mastodon.single().appId)
        assertEquals("", reread.facebookAppSecret) // as the server hands it back
        assertEquals("fb", reread.facebookAppId)
        assertEquals("", draft.withoutSecrets().mastodon.single().appSecret)
    }

    @Test fun calendarModesHaveLabels() {
        assertEquals(listOf("Day", "Week", "Month"), NavigationPages.calendarModes.map { NavigationPages.calendarLabel(it) })
        assertEquals(CalendarDisplayMode.CALENDAR_DISPLAY_WEEK, NavigationDraft().eventsStripMode)
    }
}

class NavigationReviewTests {
    @Test fun everyTabTheEditorSavesCarriesAnIcon() {
        val drafts = listOf(
            NavigationTabDraft(0, NavigationTabDraft.Target.Page(NavigationTab.EVENTS_TAB)),
            NavigationTabDraft(1, NavigationTabDraft.Target.Post("p"), path = "story"),
            NavigationTabDraft(2, NavigationTabDraft.Target.Profile, path = "me"),
            NavigationTabDraft(3, NavigationTabDraft.Target.Page(NavigationTab.EVENTS_TAB), iconMediaId = "m"),
            NavigationTabDraft(4, NavigationTabDraft.Target.Page(NavigationTab.EVENTS_TAB), emoji = " 🎉 "),
        )
        val protos = drafts.map { it.toProto() }
        assertTrue(protos.all { it.iconCase != CustomNavigationTab.IconCase.ICON_NOT_SET })
        assertEquals("📅", protos[0].emojiIcon)
        assertEquals("📝", protos[1].emojiIcon)
        assertEquals("👤", protos[2].emojiIcon)
        assertEquals("m", protos[3].iconMediaId) // a media icon it had stays
        assertEquals("🎉", protos[4].emojiIcon)
    }

    @Test fun anEmptySavedTabSetMeansNoTabsAsOnTheWebAndNoSetMeansTheDefaults() {
        val removedAll = edit { NavigationDraft(tabs = emptyList()).apply(it) }
        val branding = org.rellm.core.NavigationTabs.from(removedAll.customTabs)
        assertTrue(branding.customized)
        assertEquals(emptyList(), branding.effectiveTabs)
        assertEquals(org.rellm.core.NavigationTab.DEFAULTS, org.rellm.core.NavigationTabs().effectiveTabs)
    }

    @Test fun restoringTheDefaultTabsKeepsTheStyleAndHome() {
        val draft = NavigationDraft(style = NavigationTabStyle.NAVIGATION_TAB_TEXT_ONLY, homeTarget = NavigationDraft.HomeTarget.Page(NavigationTab.EVENTS_TAB), isCustomized = true)
        val restored = draft.withDefaultTabs()
        assertEquals(NavigationPages.defaultSet, restored.tabs.map { (it.target as NavigationTabDraft.Target.Page).page })
        assertEquals(draft.style, restored.style)
        assertEquals(draft.homeTarget, restored.homeTarget)
        assertEquals(restored.tabs.size, restored.tabs.map { it.id }.toSet().size)
    }
}
