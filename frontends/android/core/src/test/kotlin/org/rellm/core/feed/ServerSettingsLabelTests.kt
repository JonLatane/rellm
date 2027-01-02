package org.rellm.core.feed

import rellm.ServerConfigurationOuterClass.NavigationTab
import rellm.ServerConfigurationOuterClass.NavigationTabStyle
import rellm.ServerConfigurationOuterClass.ServerColors
import rellm.ServerConfigurationOuterClass.ServerLogo
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** What the server settings editor calls things, and how each field of a color, logo or tab is written. */
class ServerSettingsLabelTests {
    @Test fun everyNavigationPageHasALabelAPathAndAnIcon() {
        val pages = NavigationPages.choosable
        assertEquals(listOf("Events", "Posts", "People", "About", "Market", "Media", "Video", "Audio", "Images"), pages.map(NavigationPages::label))
        assertEquals(pages.map { NavigationPages.label(it).lowercase() }, pages.map(NavigationPages::defaultPath))
        assertEquals(listOf("📅", "📝", "👥", "i", "🛒", "🎨", "🎥", "🎵", "🖼️"), pages.map(NavigationPages::defaultEmoji))
        assertEquals("Home", NavigationPages.label(NavigationTab.HOME_TAB))
        assertEquals("", NavigationPages.defaultPath(NavigationTab.HOME_TAB))
        assertEquals("", NavigationPages.defaultEmoji(NavigationTab.HOME_TAB))
        assertEquals("Page", NavigationPages.label(NavigationTab.UNRECOGNIZED))
        assertEquals(
            listOf("Icons only", "Text only", "Icons with text below", "Icons with text beside"),
            NavigationPages.styles.map(NavigationPages::styleLabel),
        )
        assertEquals("Icons only", NavigationPages.styleLabel(NavigationTabStyle.UNRECOGNIZED))
    }

    @Test fun aTabSaysWhatItOpensAndWhatItStillNeeds() {
        fun tab(target: NavigationTabDraft.Target, path: String = "") = NavigationTabDraft(1, target, path = path)
        val page = tab(NavigationTabDraft.Target.Page(NavigationTab.EVENTS_TAB))
        val post = tab(NavigationTabDraft.Target.Post("p"))
        val profile = tab(NavigationTabDraft.Target.Profile)
        assertEquals(listOf("Events", "A post", "Profile"), listOf(page, post, profile).map { it.targetName })
        assertEquals(listOf("📅", "📝", "👤"), listOf(page, post, profile).map { it.defaultIcon })
        assertEquals("•", tab(NavigationTabDraft.Target.Page(NavigationTab.HOME_TAB)).defaultIcon)
        assertEquals(listOf(true, false, false), listOf(page, post, profile).map { it.isComplete })
        assertTrue(post.copy(path = "x").isComplete && profile.copy(path = "ann").isComplete)
        assertFalse(tab(NavigationTabDraft.Target.Post(" "), "x").isComplete)
    }

    @Test fun eachColorAndLogoSlotSetsAndClearsOnlyItsOwnField() {
        ServerColorField.entries.forEach { field ->
            val colors = ServerColors.newBuilder()
            assertNull(field.argb(colors.build()), field.label)
            field.set(7, colors)
            assertEquals(ServerColorField.entries.map { if (it == field) 7 else null }, ServerColorField.entries.map { it.argb(colors.build()) })
            field.set(null, colors)
            assertNull(field.argb(colors.build()))
        }
        LogoSlot.entries.forEach { slot ->
            val logo = ServerLogo.newBuilder()
            slot.set("m", logo)
            assertEquals(LogoSlot.entries.map { if (it == slot) "m" else null }, LogoSlot.entries.map { it.mediaId(logo.build()) })
            slot.set(null, logo)
            assertNull(slot.mediaId(logo.build()))
        }
        assertEquals(listOf(false, false, true, true), LogoSlot.entries.map { it.isWide })
    }

    @Test fun everySignInChoiceHasItsWords() {
        val features = SignInChoices.features.map(SignInChoices::label)
        val others = SignInChoices.strategies.map(SignInChoices::label) + SignInChoices.phoneApis.map(SignInChoices::label) + SignInChoices.emailApis.map(SignInChoices::label)
        assertEquals((features + others).size, (features + others).toSet().size)
        assertFalse("Unknown" in features + others)
    }

    @Test fun rowsOfAFederationListAreEditedAndRemovedByList() {
        var draft = FederationDraft()
        FederationDraft.Which.entries.forEach { draft = draft.adding(it) }
        FederationDraft.Which.entries.forEach { which ->
            val id = when (which) {
                FederationDraft.Which.SERVERS -> draft.servers
                FederationDraft.Which.MASTODON -> draft.mastodon
                FederationDraft.Which.BLUESKY -> draft.bluesky
            }.single().id
            val edited = draft.editing(which, id) { it.copy(host = "h.example") }
            assertEquals(1, (edited.servers + edited.mastodon + edited.bluesky).count { it.host == "h.example" })
            val removed = draft.removing(which, id)
            assertEquals(2, (removed.servers + removed.mastodon + removed.bluesky).size)
        }
        val secrets = draft.copy(facebookAppSecret = "f", xClientSecret = "x", mastodon = draft.mastodon.map { it.copy(appSecret = "m") }).withoutSecrets()
        assertEquals("", secrets.facebookAppSecret + secrets.xClientSecret + secrets.mastodon.single().appSecret)
    }
}
