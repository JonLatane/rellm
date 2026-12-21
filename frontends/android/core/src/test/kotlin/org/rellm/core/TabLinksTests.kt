package org.rellm.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** The iOS app's `TabLinkTests`, for the Android port. */
class TabLinksTests {
    private val hosts = setOf("bullcity.social", "rellm.org")
    private val defaults = NavigationTabs()  // the server didn't customize: Events, Posts, People, About
    private fun page(p: PredefinedPage, path: String = p.defaultPath) = NavigationTab(NavigationTab.Target.Page(p), path)
    private fun resolve(url: String, tabs: NavigationTabs = defaults) = TabLinks.resolve(url, "bullcity.social", hosts, tabs)

    @Test fun aPageTheServerHasATabForSelectsIt() {
        assertEquals(TabLinks.Resolution.Existing(page(PredefinedPage.EVENTS)), resolve("https://bullcity.social/events"))
        assertEquals(TabLinks.Resolution.Existing(page(PredefinedPage.POSTS)), resolve("https://www.bullcity.social/posts/"))
    }

    @Test fun aLinkThatSelectsSomethingInAPageStaysInTheBrowser() {
        for (url in listOf(
            "https://bullcity.social/events?display=calendar&search_text=jam", "https://bullcity.social/posts?search_text=x",
            "https://bullcity.social/people#top", "https://bullcity.social/audio?x=1", "https://bullcity.social/?x=1",
        )) assertNull(resolve(url), url)
    }

    @Test fun anotherServersPagesAreNotThisServersTabs() {
        // The app passes only its own server's host: a link to another signed-in server's page isn't one of these tabs.
        assertNull(TabLinks.resolve("https://rellm.org/events", "bullcity.social", setOf("bullcity.social"), defaults))
        assertNull(TabLinks.resolve("https://rellm.org/audio", "bullcity.social", setOf("bullcity.social"), defaults))
    }

    @Test fun aPageWithNoTabGetsADynamicOneNamedAfterTheAddress() {
        val audio = resolve("https://bullcity.social/audio") as TabLinks.Resolution.Dynamic
        assertEquals("Audio", audio.tab.resolvedTitle)
        assertEquals(NavigationTab.Target.Page(PredefinedPage.AUDIO), audio.tab.target)
        assertEquals("tab:/audio", audio.tab.id)
        val videos = resolve("https://bullcity.social/videos") as TabLinks.Resolution.Dynamic
        assertEquals("Videos", videos.tab.resolvedTitle)
        assertEquals(NavigationTab.Target.Page(PredefinedPage.VIDEO), videos.tab.target)
        assertEquals("Video", (resolve("https://bullcity.social/video") as TabLinks.Resolution.Dynamic).tab.resolvedTitle)
    }

    @Test fun videosAndVideoAreOnePageSoAVideoTabCoversBoth() {
        val tabs = NavigationTabs(tabs = listOf(page(PredefinedPage.VIDEO)), customized = true)
        assertEquals(TabLinks.Resolution.Existing(page(PredefinedPage.VIDEO)), resolve("https://bullcity.social/videos", tabs))
    }

    @Test fun aCustomPathOfTheServersOwnWinsAndANewPageNamedLikeItsPathStillWorks() {
        val music = page(PredefinedPage.AUDIO, "music")
        val tabs = NavigationTabs(tabs = listOf(music), customized = true)
        assertEquals(TabLinks.Resolution.Existing(music), resolve("https://bullcity.social/music", tabs))
        assertEquals(TabLinks.Resolution.Existing(music), resolve("https://bullcity.social/audio", tabs))  // the page it shows
        val pinned = NavigationTab(NavigationTab.Target.Post("p1"), "visit-us")
        assertEquals(TabLinks.Resolution.Existing(pinned), resolve("https://bullcity.social/visit-us", NavigationTabs(tabs = listOf(pinned), customized = true)))
    }

    @Test fun theRootAndHomeAreTheHomeTab() {
        assertEquals(TabLinks.Resolution.Home, resolve("https://bullcity.social"))
        assertEquals(TabLinks.Resolution.Home, resolve("https://bullcity.social/"))
        assertEquals(TabLinks.Resolution.Home, resolve("https://bullcity.social/home"))
    }

    @Test fun otherHostsDeeperPathsAndUnknownAddressesAreNotTabLinks() {
        assertNull(resolve("https://evil.example/audio"))
        assertNull(resolve("https://bullcity.social/post/abc"))
        assertNull(resolve("https://bullcity.social/audio/extra"))
        assertNull(resolve("https://bullcity.social/some-user"))
        assertNull(resolve("ftp://bullcity.social/audio"))
        assertNull(resolve("not a url"))
    }

    @Test fun aKnownOtherServerOpensTheSamePageTab() {
        assertTrue(resolve("https://rellm.org/audio") is TabLinks.Resolution.Dynamic)
        assertTrue(resolve("/audio") is TabLinks.Resolution.Dynamic)  // a relative link is the main server's
    }

    @Test fun titlesComeFromTheLastSegment() {
        assertEquals("Audio", TabLinks.title("audio"))
        assertEquals("Live Music", TabLinks.title("live-music"))
        assertEquals("Open Mic Night", TabLinks.title("/a/open_mic_night/"))
        assertEquals("Page", TabLinks.title(""))
    }

    @Test fun dynamicTabsAreBoundedMostRecentLastAndDroppedOnceTheServerCoversThem() {
        fun dyn(s: String) = (resolve("https://bullcity.social/$s") as TabLinks.Resolution.Dynamic).tab
        var list = emptyList<NavigationTab>()
        for (s in listOf("audio", "videos", "images", "market")) list = TabLinks.adding(dyn(s), list)
        assertEquals(listOf("tab:/videos", "tab:/images", "tab:/market"), list.map { it.id })
        list = TabLinks.adding(dyn("videos"), list)  // seen again: moved to the end, not duplicated
        assertEquals(listOf("tab:/images", "tab:/market", "tab:/videos"), list.map { it.id })
        val served = NavigationTabs(tabs = listOf(page(PredefinedPage.MARKET, "shop"), page(PredefinedPage.EVENTS)), customized = true)
        assertEquals(listOf("tab:/images", "tab:/videos"), TabLinks.stillNeeded(list, served).map { it.id })
    }

    @Test fun twoAddressesOfOnePageAreOneTab() {
        fun dyn(s: String) = (resolve("https://bullcity.social/$s") as TabLinks.Resolution.Dynamic).tab
        var list = TabLinks.adding(dyn("video"), emptyList())
        list = TabLinks.adding(dyn("videos"), list)
        assertEquals(listOf("tab:/videos"), list.map { it.id }, "the address asked for last names the one tab")
        list = TabLinks.adding(dyn("video"), list)
        assertEquals(listOf("tab:/video"), list.map { it.id })
    }

    @Test fun tabsKeepTheirPlaceByIdWhenTheBarChanges() {
        // A dynamic tab dropped from the middle, one added at the end, one moved: each surviving tab is found at its new position.
        assertEquals(listOf(0, 1, -1, 2), TabLinks.carryOver(listOf("home", "tab:/events", "tab:/audio", "tab:/images"), listOf("home", "tab:/events", "tab:/images", "tab:/market")))
        assertEquals(listOf(0, 2, 1), TabLinks.carryOver(listOf("home", "a", "b"), listOf("home", "b", "a")))
        assertEquals(emptyList(), TabLinks.carryOver(emptyList(), listOf("home")))
    }
}
