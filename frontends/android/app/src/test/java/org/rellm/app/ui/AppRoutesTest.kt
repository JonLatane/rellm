package org.rellm.app.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The fallback link parser must never read a page of the server (`/videos?...`) as a person's profile. */
class AppRoutesTest {
    @Test fun aServerPageWithAQueryIsNotAProfile() {
        for (page in listOf("posts", "events", "people", "about", "market", "media", "video", "videos", "audio", "images")) {
            assertNull(page, AppRoutes.parse("https://bullcity.social/$page?search_text=x", "bullcity.social"))
        }
    }

    @Test fun aPlainUsernameStillOpensAProfile() {
        assertTrue(AppRoutes.parse("https://bullcity.social/jon", "bullcity.social") is Route.Profile)
    }

    @Test fun theProtocolDocsAreAWebPageNotAProfile() {
        assertNull(AppRoutes.parse("https://bullcity.social/docs", "bullcity.social"))
    }

    @Test fun aLinkToAMediaItemOpensItsPageOnTheServersTheReaderHas() {
        val nav = Nav { 1 }.apply { mainHost = "bullcity.social"; serverHosts = setOf("bullcity.social", "rellm.org") }
        nav.openLink("https://bullcity.social/#video-abc")
        nav.openLink("https://bullcity.social/#media-def@rellm.org")
        assertEquals(listOf(Route.Media("bullcity.social", "abc"), Route.Media("rellm.org", "def")), nav.current.toList())
        nav.openLink("https://elsewhere.example/#video-abc")
        assertEquals("https://elsewhere.example/#video-abc", nav.externalLink)
    }
}
