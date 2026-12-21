package org.rellm.core.accounts

import kotlinx.coroutines.runBlocking
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class DemoAccountsTests {
    @Test fun theDemoBookHasEachKindOfAccountAndNoRealCredentials() {
        val book = DemoAccounts.book("rellm.org")
        assertEquals(2, book.rellm.size)
        assertEquals("rellm.org", book.rellm.first().host)
        assertEquals(1, book.mastodon.size)
        assertEquals(1, book.bluesky.size)
        assertEquals(2, book.extraServers.size)
        assertFalse("rellm.org" in book.extraServers, "the app's own server is never an extra one")
        assertTrue(book.rellm.all { it.refreshToken == DemoAccounts.PLACEHOLDER && it.accessToken == null && it.enabled && !it.needsPassword })
        assertTrue(book.mastodon.all { it.accessToken == DemoAccounts.PLACEHOLDER })
        assertTrue(book.bluesky.all { it.accessJwt == DemoAccounts.PLACEHOLDER })
    }

    @Test fun anyBrandsServerGetsTwoOthers() {
        for (host in DemoAccounts.otherServers) {
            val book = DemoAccounts.book(host)
            assertEquals(2, book.extraServers.size, host)
            assertFalse(host in book.extraServers, host)
            assertEquals(2, book.rellm.map { it.host }.toSet().size, host)
        }
    }

    @Test fun theStoreHoldsTheBookAndLoadsAsOne() {
        val service = AccountService(DemoAccounts.store("bullcity.social"), isDemo = true)
        service.load()
        assertEquals(DemoAccounts.book("bullcity.social"), service.book)
    }

    /** Demo accounts never reach a server and never read as signed out (the panel would then ask for passwords). */
    @Test fun demoAccountsAreNeverUsedNorEnded() = runBlocking {
        val service = AccountService(DemoAccounts.store("rellm.org"), isDemo = true)
        service.load()
        val before = service.book
        val rellm = before.rellm.first()
        val error = assertFailsWith<AccountException> { service.accessToken(rellm.id) }
        assertEquals(AccountError.SESSION_ENDED, error.error)
        assertFailsWith<AccountException> { service.refreshedAccessToken(rellm.id) }
        assertFailsWith<AccountException> { service.performMastodon(before.mastodon.first().id) { 1 } }
        assertFailsWith<AccountException> { service.performBluesky(before.bluesky.first().id) { 1 } }
        assertEquals(before, service.book, "nothing was marked signed out")
    }
}
