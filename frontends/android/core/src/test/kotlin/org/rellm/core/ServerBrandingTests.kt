package org.rellm.core

import rellm.ServerConfigurationOuterClass as Sc
import rellm.Federation
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** The iOS app's `ServerBrandingTests`, for the Android port. */
class ServerBrandingTests {
    private fun config(build: Sc.ServerConfiguration.Builder.() -> Unit) = ServerBranding.decode(Sc.ServerConfiguration.newBuilder().apply(build).build().toByteArray())

    private fun tab(build: Sc.CustomNavigationTab.Builder.() -> Unit) = Sc.CustomNavigationTab.newBuilder().apply(build)

    @Test fun anEmptyConfigurationIsTheFallback() {
        val branding = config { }
        assertEquals(ServerBranding.FALLBACK, branding)
        assertEquals("My App", branding.displayName("My App"))
        assertEquals("#424242", branding.primary.hex)
        assertEquals("#ffffff", branding.navigation.hex)
        assertNull(branding.calendarSpan)
        assertNull(branding.streamsVideo)
        assertTrue(branding.hidesStartedOrLongEventsByDefault)
        assertEquals(FeedMode.RECENT, branding.defaultFeedMode)
    }

    @Test fun nameLogoColorsAndAddressAreRead() {
        val branding = config {
            serverInfo = Sc.ServerInfo.newBuilder().setName("Rellm").setShortName("short").setDescription("A description")
                .setLogo(Sc.ServerLogo.newBuilder().setSquareMediaId("logo").setSquareMediaIdDark("dark").setWideMediaId("wide").setWideMediaIdDark("widedark"))
                .setColors(Sc.ServerColors.newBuilder().setPrimary(0xFF112233.toInt()).setNavigation(0x00FFEEDD)).build()
            externalCdnConfig = Sc.ExternalCDNConfig.newBuilder().setFrontendHost("Rellm.ORG").build()
        }
        assertEquals(listOf("Rellm", "short", "A description"), listOf(branding.name, branding.shortName, branding.description))
        assertEquals(ServerBranding.Logo("logo", "dark", "wide", "widedark"), branding.logo)
        assertEquals("#112233", branding.primary.hex)
        assertEquals("#ffeedd", branding.navigation.hex)
        assertEquals("rellm.org", branding.frontendHost)
        assertNull(config { externalCdnConfig = Sc.ExternalCDNConfig.getDefaultInstance() }.frontendHost)
        val unset = config { serverInfo = Sc.ServerInfo.newBuilder().setColors(Sc.ServerColors.getDefaultInstance()).build() }
        assertNull(unset.primaryColor)
        assertNull(unset.name)
    }

    @Test fun theDisplayNamesPreferTheFullOrTheShortNameAndIgnoreBlanks() {
        var branding = ServerBranding(shortName = " Short ")
        assertEquals("Short", branding.displayName("App"))
        branding = branding.copy(name = "Full Name")
        assertEquals("Full Name", branding.displayName("App"))
        assertEquals("Short", branding.shortDisplayName("App"))
        assertEquals("Full Name", branding.copy(shortName = "  ").shortDisplayName("App"))
        assertEquals("App", branding.copy(name = "  ", shortName = "").displayName("App"))
    }

    @Test fun theLogoIsChosenByAppearanceWithTheOtherAsFallback() {
        val light = ServerBranding(logo = ServerBranding.Logo(squareMediaId = "light"))
        assertEquals("light", light.squareLogoMediaId(dark = true))
        val both = ServerBranding(logo = ServerBranding.Logo(squareMediaId = "", squareMediaIdDark = "dark"))
        assertEquals("dark", both.squareLogoMediaId(dark = false))
        assertNull(ServerBranding().squareLogoMediaId(dark = false))
    }

    @Test fun postEventAndMediaSettingsAreRead() {
        fun sort(value: Sc.DefaultPostsSort) = config { postSettings = Sc.PostSettings.newBuilder().setDefaultSort(value).build() }.defaultFeedMode
        assertEquals(FeedMode.POPULAR, sort(Sc.DefaultPostsSort.DEFAULT_POSTS_SORT_POPULAR))
        assertEquals(FeedMode.FOLLOWING, sort(Sc.DefaultPostsSort.DEFAULT_POSTS_SORT_FOLLOWING))
        assertEquals(FeedMode.RECENT, sort(Sc.DefaultPostsSort.DEFAULT_POSTS_SORT_RECENT))
        assertEquals(true, config { mediaSettings = Sc.MediaSettings.newBuilder().setHlsStreamingEnabled(true).build() }.streamsVideo)
        assertEquals(false, config { mediaSettings = Sc.MediaSettings.getDefaultInstance() }.streamsVideo)
        val events = config { eventSettings = Sc.EventSettings.newBuilder().setShowStartedOrLongEventsByDefault(true).setCalendarLookbackDays(30).setDefaultCalendarDisplayModeValue(3).build() }
        assertEquals(CalendarSpan.DAY, events.calendarSpan)
        assertEquals(30, events.calendarLookbackDays)
        assertFalse(events.hidesStartedOrLongEventsByDefault)
        val plain = config { eventSettings = Sc.EventSettings.getDefaultInstance() }
        assertEquals(CalendarSpan.WEEK, plain.calendarSpan)
        assertNull(plain.calendarLookbackDays)
        assertEquals(CalendarSpan.WEEK, CalendarSpan.of(99))
    }

    @Test fun customTabsAreReadAndUnknownOrNowhereOnesDropped() {
        val tabs = config {
            customTabs = Sc.CustomNavigationTabSet.newBuilder()
                .addTabs(tab { setTabValue(10); emojiIcon = "\uD83C\uDFAA"; title = "Gigs"; path = "gigs" })
                .addTabs(tab { postId = "abc"; iconMediaId = "icon"; path = "weddings-and_more" })
                .addTabs(tab { isProfile = true; path = "jon" })
                .addTabs(tab { tabValue = 16 })
                .addTabs(tab { tabValue = 99; path = "future" })
                .addTabs(tab { tabValue = 0 })
                .addTabs(tab { postId = "orphan" })
                .addTabs(tab { isProfile = false; path = "x" })
                .addTabs(tab { path = "nothing" })
                .build()
        }.tabs
        assertTrue(tabs.customized)
        val shown = tabs.effectiveTabs
        assertEquals(listOf("/gigs", "/weddings-and_more", "/jon", "/market"), shown.map { it.webPath })
        assertEquals(listOf("Gigs", "Weddings and more", "Jon", "Market"), shown.map { it.resolvedTitle })
        assertEquals(NavigationTab.Target.Page(PredefinedPage.EVENTS), shown[0].target)
        assertEquals("\uD83C\uDFAA", shown[0].emoji)
        assertEquals("icon", shown[1].iconMediaId)
        assertEquals(NavigationTab.Target.Profile, shown[2].target)
        assertEquals("tab:/jon", shown[2].id)
        assertEquals("/", NavigationTab(NavigationTab.Target.Post("p"), "").webPath)
        assertEquals("Page", NavigationTab(NavigationTab.Target.Profile, "").resolvedTitle)
        assertEquals(listOf("/events", "/posts", "/people", "/about"), NavigationTabs().effectiveTabs.map { it.webPath })
        assertEquals(emptyList(), config { customTabs = Sc.CustomNavigationTabSet.getDefaultInstance() }.tabs.effectiveTabs)
    }

    @Test fun aPlainInfoEmojiIsDrawnAsTheInfoIcon() {
        fun isInfo(emoji: String?) = NavigationTab(NavigationTab.Target.Page(PredefinedPage.ABOUT), "about", emoji = emoji).emojiIsInfo
        assertTrue(isInfo("i"))
        assertTrue(isInfo("\u2139\uFE0F"))
        assertFalse(isInfo("\uD83D\uDCC5"))
        assertFalse(isInfo(null))
    }

    @Test fun theHomePageAndItsPinnedPostsAreRead() {
        fun home(build: Sc.CustomHomePage.Builder.() -> Unit) = config {
            customTabs = Sc.CustomNavigationTabSet.newBuilder().setHome(Sc.CustomHomePage.newBuilder().apply(build)).build()
        }.tabs.home!!
        assertEquals(HomeConfig.Target.Events, home { tabValue = PredefinedPage.EVENTS.raw }.target)
        assertEquals(HomeConfig.Target.Posts, home { tabValue = PredefinedPage.POSTS.raw }.target)
        assertEquals(HomeConfig.Target.Feed, home { tabValue = 12 }.target)
        assertEquals(HomeConfig.Target.Feed, home { postId = "" }.target)
        assertEquals(HomeConfig.Target.Feed, home { }.target)
        val post = home { postId = "p"; addPinnedPostIds("a"); addPinnedPostIds(""); showEventsStrip = false; defaultEventsStripToRow = true; defaultEventsStripCalendarDisplayModeValue = 1 }
        assertEquals(HomeConfig.Target.Post("p"), post.target)
        assertEquals(listOf("a"), post.pinnedPostIds)
        assertTrue(post.stripAsRow)
        assertEquals(CalendarSpan.MONTH, post.stripCalendarSpan)
        assertFalse(post.showsEventsStrip)
        assertFalse(post.searchable)
        assertTrue(post.copy(showEventsStrip = true).searchable)
        assertTrue(HomeConfig().showsEventsStrip && HomeConfig().searchable)
        assertFalse(HomeConfig(HomeConfig.Target.Events).showsEventsStrip)
        val branding = ServerBranding(
            tabs = NavigationTabs(listOf(NavigationTab(NavigationTab.Target.Post("t"), "t")), true, post),
        )
        assertEquals(setOf("t", "p", "a"), branding.customNavPostIds)
        assertEquals(emptySet(), ServerBranding().customNavPostIds)
    }

    @Test fun federationRecommendationsKeepUsableHostsOnce() {
        val defaults = config {
            federationInfo = Federation.FederationInfo.newBuilder()
                .addServers(Federation.FederatedServer.newBuilder().setHost(" B.example ").setConfiguredByDefault(true))
                .addServers(Federation.FederatedServer.newBuilder().setHost("b.example"))
                .addServers(Federation.FederatedServer.newBuilder().setHost("not a host"))
                .addMastodonServers(Federation.MastodonServer.newBuilder().setDomain("m.example").setPinnedByDefault(true))
                .addBlueskyServers(Federation.BlueskyServer.newBuilder().setHost("bsky.app").setLogoUrl("https://x.example/l.png"))
                .addBlueskyServers(Federation.BlueskyServer.newBuilder().setHost("other.example").setLogoUrl("http://x.example/l.png"))
                .build()
        }.federation
        assertEquals(listOf(FederationDefaults.Entry("b.example", configured = true)), defaults.servers)
        assertTrue(defaults.mastodon.single().added)
        assertEquals(listOf("https://x.example/l.png", null), defaults.bluesky.map { it.logoUrl })
        assertFalse(defaults.isEmpty)
        assertTrue(FederationDefaults().isEmpty)
    }

    @Test fun whatTheFeedShowsFollowsTheSearchThenTheCutoffThenTheSort() {
        val now = Instant.now()
        assertEquals(FeedMode.RECENT, FeedMode.POPULAR.effective("x", null))
        assertEquals(FeedMode.RECENT, FeedMode.POPULAR.effective(null, now))
        assertEquals(FeedMode.FOLLOWING, FeedMode.FOLLOWING.effective(" ", now))
        assertEquals(FeedOrder.RANK, FeedMode.RECENT.order("x"))
        assertEquals(FeedOrder.RANK, FeedMode.POPULAR.order(null))
        assertEquals(FeedOrder.RECENCY, FeedMode.POPULAR.order(null, now))
    }
}
