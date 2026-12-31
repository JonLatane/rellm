package org.rellm.core.feed

import java.time.Instant

/**
 * What signing sessions out is called, and what is asked before it is done: the same words in every client (Elm's `Components.SignOut`,
 * iOS's `SignOutQuestion`; keep the three in step). [action] is what the button that goes ahead says.
 */
data class SignOutQuestion(val heading: String, val message: String, val action: String = ACTION) {
    companion object {
        const val ACTION = "Sign Out"
        const val EVERYWHERE_ELSE = "Sign Out Everywhere Else"
        const val INACTIVE = "Sign Out Sessions Inactive For A Month"

        /** [account] is the account's `username@server`. */
        fun of(sessions: SessionListRow, account: String) = when (sessions) {
            is SessionListRow.Session -> SignOutQuestion("Sign Out “${sessions.item.shownName}”?", "It will need to sign in again to use $account.")
            SessionListRow.SignOutEverywhereElse -> SignOutQuestion("$EVERYWHERE_ELSE?", "Every device but this one will need to sign in again to use $account.")
            SessionListRow.SignOutInactive -> SignOutQuestion("$INACTIVE?", "Devices that haven’t used $account for a month will need to sign in again.")
        }

        /** Signing this device out of an account altogether (the Accounts panel). */
        fun account(account: String) = SignOutQuestion("Sign Out?", "Sign out of $account on this device? You’ll need to sign in again to use it.")

        /** Taking a Mastodon or Bluesky account off this device. */
        fun disconnecting(account: String) =
            SignOutQuestion("Disconnect?", "Disconnect $account from this device? You’ll need to connect it again to use it.", "Disconnect")
    }
}

/** One row of an account's sessions: a session, or a button that signs out the ones below it (there only while it has any to sign out). */
sealed interface SessionListRow {
    val key: String

    data class Session(val item: RellmDataSource.SessionItem) : SessionListRow { override val key get() = "session-${item.id}" }
    data object SignOutEverywhereElse : SessionListRow { override val key get() = "sign-out-everywhere-else" }
    data object SignOutInactive : SessionListRow { override val key get() = "sign-out-inactive" }

    companion object {
        /** This device, the button for all the others, those, and -- under a button of their own -- the ones not active for a month. */
        fun rows(items: List<RellmDataSource.SessionItem>, now: Instant): List<SessionListRow> {
            val (here, elsewhere) = items.sortedWith(RellmDataSource.SessionItem.ORDER).partition { it.isThisDevice }
            val (inactive, active) = elsewhere.partition { it.isInactive(now) }
            return buildList {
                here.mapTo(this) { Session(it) }
                if (elsewhere.isNotEmpty()) add(SignOutEverywhereElse)
                active.mapTo(this) { Session(it) }
                if (inactive.isNotEmpty()) add(SignOutInactive)
                inactive.mapTo(this) { Session(it) }
            }
        }
    }
}
