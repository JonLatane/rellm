package org.rellm.core.feed

import org.rellm.core.accounts.AccountBook
import org.rellm.core.accounts.AccountRow
import org.rellm.core.accounts.RellmAccount

/** How often the Sessions page asks the servers again (the web app's `/sessions` page offers the same four). */
enum class SessionsRefreshInterval(val seconds: Int, val label: String) {
    FIVE_SECONDS(5, "5 seconds"),
    TEN_SECONDS(10, "10 seconds"),
    THIRTY_SECONDS(30, "30 seconds"),
    ONE_MINUTE(60, "1 minute");

    companion object {
        val STANDARD = TEN_SECONDS
    }
}

/** Which accounts the Sessions page lists, as the web app's `/sessions` page decides it. */
object SessionsOverview {
    /**
     * Every Rellm account the reader is signed in to, in the Accounts panel's order -- switched-off ones too (switching an account off only stops
     * the app using it; its sessions are still signed in). Only an account whose session has ended ([RellmAccount.needsPassword]) is left out: it
     * has nothing to list.
     */
    fun accounts(book: AccountBook): List<RellmAccount> =
        book.accountRows.mapNotNull { row ->
            if (row !is AccountRow.Rellm) return@mapNotNull null
            book.rellm.firstOrNull { it.id == row.key }?.takeIf { !it.needsPassword }
        }

    /**
     * The accounts the Admin tab can ask as: enabled, signed in and an admin ([isAdmin] says which), the first of each server -- the one that
     * makes the request there -- in the panel's order.
     */
    fun adminAccounts(book: AccountBook, isAdmin: (RellmAccount) -> Boolean): List<RellmAccount> {
        val seen = HashSet<String>()
        return accounts(book).filter { it.enabled && isAdmin(it) && seen.add(it.host) }
    }
}
