package org.rellm.core.feed

import org.rellm.core.accounts.AccountBook
import org.rellm.core.accounts.RellmAccount
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class SessionsOverviewTests {
    private fun account(host: String, user: String, enabled: Boolean = true, needsPassword: Boolean = false) =
        RellmAccount(host = host, userId = user, username = user, refreshToken = "r", enabled = enabled, needsPassword = needsPassword)

    @Test fun everyAccountWithALiveSessionIsListedSwitchedOffOnesToo() {
        val book = AccountBook(rellm = listOf(account("a.example", "1"), account("b.example", "2", enabled = false), account("a.example", "3", needsPassword = true)))
        assertEquals(listOf("1", "2"), SessionsOverview.accounts(book).map { it.userId })
    }

    @Test fun accountsFollowTheOrderTheReaderPutThemIn() {
        val rellm = listOf(account("a.example", "1"), account("b.example", "2"), account("c.example", "3"))
        val book = AccountBook(rellm = rellm, accountOrder = listOf(rellm[2].id, rellm[0].id))
        assertEquals(listOf("3", "1", "2"), SessionsOverview.accounts(book).map { it.userId })
    }

    @Test fun theAdminTabAsksAsTheFirstEnabledAdminOfEachServer() {
        val book = AccountBook(
            rellm = listOf(
                account("a.example", "off", enabled = false), account("a.example", "1"), account("a.example", "2"),
                account("b.example", "3"), account("c.example", "4"),
            ),
        )
        val admins = setOf("off", "1", "2", "3")
        assertEquals(listOf("1", "3"), SessionsOverview.adminAccounts(book) { it.userId in admins }.map { it.userId })
    }

    @Test fun theRefreshIntervalsAreTheWebAppsFour() {
        assertEquals(listOf(5, 10, 30, 60), SessionsRefreshInterval.entries.map { it.seconds })
        assertEquals(SessionsRefreshInterval.TEN_SECONDS, SessionsRefreshInterval.STANDARD)
    }

    @Test fun aProfileIsTheReadersOwnWhenAnAccountOfTheirsIsThatUserOnThatServer() {
        val book = AccountBook(rellm = listOf(account("a.example", "1"), account("a.example", "2"), account("b.example", "1")))
        assertEquals("2", book.ownRellmAccount("a.example", "2")?.userId)
        assertEquals("a.example", book.ownRellmAccount("A.Example", "2")?.host)
        // The same ID on another server is someone else; so is a user the reader has no account as.
        assertNull(book.ownRellmAccount("c.example", "1"))
        assertNull(book.ownRellmAccount("a.example", "3"))
    }

    @Test fun aSwitchedOffOrEndedAccountIsNotUsedToActAsAnOwner() {
        val book = AccountBook(rellm = listOf(account("a.example", "1", enabled = false), account("a.example", "2", needsPassword = true)))
        assertNull(book.ownRellmAccount("a.example", "1"))
        assertNull(book.ownRellmAccount("a.example", "2"))
    }
}
