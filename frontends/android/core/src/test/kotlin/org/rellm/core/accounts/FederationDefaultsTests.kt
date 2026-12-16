package org.rellm.core.accounts

import org.rellm.core.FederationDefaults
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** How the server's recommended Mastodon instances are taken up (the web app's `enabled = pinned_by_default`). */
class FederationDefaultsTests {
    private fun mastodon(host: String) = FeedSource(SourceKind.MASTODON, host)

    @Test fun aConfiguredButNotPinnedInstanceIsAddedSwitchedOff() {
        val book = AccountBook().applying(FederationDefaults(mastodon = listOf(FederationDefaults.Entry("a.social", configured = true))), "main.example")
        assertEquals(listOf("a.social"), book.browsedMastodon)
        assertTrue(book.isPaused(mastodon("a.social")))
    }

    @Test fun aPinnedInstanceIsAddedSwitchedOn() {
        val book = AccountBook().applying(FederationDefaults(mastodon = listOf(FederationDefaults.Entry("a.social", configured = true, pinned = true))), "main.example")
        assertEquals(listOf("a.social"), book.browsedMastodon)
        assertFalse(book.isPaused(mastodon("a.social")))
    }

    @Test fun anInstanceTheReaderAlreadyBrowsesKeepsItsState() {
        val start = AccountBook(browsedMastodon = listOf("a.social"))
        val book = start.applying(FederationDefaults(mastodon = listOf(FederationDefaults.Entry("a.social", configured = true))), "main.example")
        assertEquals(listOf("a.social"), book.browsedMastodon)
        assertFalse(book.isPaused(mastodon("a.social")))
    }
}
