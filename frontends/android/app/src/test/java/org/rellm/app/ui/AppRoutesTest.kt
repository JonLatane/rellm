package org.rellm.app.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.content.ProfileRef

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

    private val jon = RellmAccount(host = "bullcity.social", userId = "u1", username = "jon", refreshToken = "r")

    @Test fun deletingAnAccountGoesBackToBeforeItsProfileInEveryTab() {
        val post = Route.Post("bullcity.social", "p")
        val byId = Route.Profile(ProfileRef.Rellm("old-name", "BullCity.social", userId = "u1"))
        val namesake = Route.Profile(ProfileRef.Rellm("jon", "rellm.org"))
        val closed = mutableListOf<Route>()
        val nav = Nav { 3 }.apply { mainHost = "bullcity.social"; onPageClosed = { closed += it } }
        nav.stack(1).addAll(listOf(namesake, Route.UserList("bullcity.social", "u1", UserListKind.FOLLOWERS)))
        nav.stack(2).addAll(listOf(post, Route.Profile(ProfileRef.Rellm("Jon", null)), post))
        nav.selectedTab = 0
        nav.stack(0).addAll(listOf(post, byId, post, byId, Route.EditProfile(jon.id)))
        nav.leavePagesOfDeleted(jon) { false }
        assertEquals(listOf<Route>(post), nav.stack(0).toList())
        assertEquals(listOf<Route>(namesake), nav.stack(1).toList())
        assertEquals(listOf<Route>(post), nav.stack(2).toList())
        assertEquals(7, closed.size)
        assertEquals(0, nav.selectedTab)
    }

    @Test fun deletingAnAccountWhoseProfileIsTheTabItselfGoesHome() {
        val nav = Nav { 3 }.apply { mainHost = "bullcity.social"; selectedTab = 2 }
        nav.push(Route.EditProfile(jon.id))
        nav.leavePagesOfDeleted(jon) { it == 2 }
        assertEquals(0, nav.selectedTab)
        // From another tab, back is that tab's first page.
        nav.selectedTab = 1
        nav.push(Route.EditProfile(jon.id))
        nav.leavePagesOfDeleted(jon) { it == 2 }
        assertEquals(1, nav.selectedTab)
        assertTrue(nav.current.isEmpty())
    }

    @Test fun nothingIsLeftOverATabThatIsTheDeletedProfile() {
        val post = Route.Post("bullcity.social", "p")
        val nav = Nav { 3 }.apply { mainHost = "bullcity.social"; selectedTab = 2 }
        // A post opened from the tab's profile, then the editor opened from the Accounts panel.
        nav.stack(2).addAll(listOf(post, Route.EditProfile(jon.id)))
        nav.leavePagesOfDeleted(jon) { it == 2 }
        assertEquals(0, nav.selectedTab)
        assertTrue(nav.stack(2).isEmpty())
        // The same in a tab that isn't the selected one.
        nav.selectedTab = 1
        nav.stack(2).add(post)
        nav.leavePagesOfDeleted(jon) { it == 2 }
        assertEquals(1, nav.selectedTab)
        assertTrue(nav.stack(2).isEmpty())
    }
}
