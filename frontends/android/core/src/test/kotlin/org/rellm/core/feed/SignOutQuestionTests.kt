package org.rellm.core.feed

import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals

class SignOutQuestionTests {
    private val now = Instant.ofEpochSecond(100 * DAY)

    private fun session(id: Long, daysAgo: Long, thisDevice: Boolean = false, name: String = "Phone") =
        RellmDataSource.SessionItem(id, name, thisDevice, now.minusSeconds(daysAgo * DAY), null)

    private fun rows(vararg items: RellmDataSource.SessionItem) = SessionListRow.rows(items.toList(), now).map { it.key }

    @Test fun thisDeviceIsFirstAndEachButtonStandsAboveWhatItSignsOut() = assertEquals(
        listOf("session-3", "sign-out-everywhere-else", "session-2", "session-5", "sign-out-inactive", "session-4", "session-1"),
        rows(session(1, 60), session(2, 1), session(3, 90, thisDevice = true), session(4, 45), session(5, 2)),
    )

    @Test fun aButtonWithNothingToDoIsNotThere() {
        assertEquals(listOf("session-1", "sign-out-everywhere-else", "session-2"), rows(session(1, 0, thisDevice = true), session(2, 1)))
        assertEquals(listOf("session-1"), rows(session(1, 60, thisDevice = true)))
        assertEquals(emptyList(), rows())
    }

    /** The web app's `SignOutTests` and iOS's `SignOutQuestionTests` expect the same words: change them in all three or in none. */
    @Test fun theQuestionsAreTheOnesTheOtherClientsAsk() {
        val account = "jon@rellm.org"
        assertEquals(SignOutQuestion("Sign Out “Phone”?", "It will need to sign in again to use jon@rellm.org.", "Sign Out"), SignOutQuestion.of(SessionListRow.Session(session(1, 1)), account))
        assertEquals("Sign Out “Unnamed device”?", SignOutQuestion.of(SessionListRow.Session(session(1, 1, name = " ")), account).heading)
        assertEquals(SignOutQuestion("Sign Out Everywhere Else?", "Every device but this one will need to sign in again to use jon@rellm.org."), SignOutQuestion.of(SessionListRow.SignOutEverywhereElse, account))
        assertEquals(SignOutQuestion("Sign Out Sessions Inactive For A Month?", "Devices that haven’t used jon@rellm.org for a month will need to sign in again."), SignOutQuestion.of(SessionListRow.SignOutInactive, account))
        assertEquals(SignOutQuestion("Sign Out?", "Sign out of jon@rellm.org on this device? You’ll need to sign in again to use it."), SignOutQuestion.account(account))
        assertEquals(SignOutQuestion("Disconnect?", "Disconnect @jon.example from this device? You’ll need to connect it again to use it.", "Disconnect"), SignOutQuestion.disconnecting("@jon.example"))
    }

    @Test fun rowsThatAreGoneLeaveFromWhereTheyStood() {
        assertEquals(listOf("a", "b", "c", "d"), LeavingRows.merge(listOf("a", "b", "c", "d"), listOf("a", "d")))
        assertEquals(listOf("a", "b"), LeavingRows.merge(listOf("a", "b"), listOf("b")))
        assertEquals(listOf("a", "b"), LeavingRows.merge(listOf("a", "b"), emptyList()))
        // One that arrives while another leaves.
        assertEquals(listOf("a", "b", "new", "c"), LeavingRows.merge(listOf("a", "b", "c"), listOf("a", "new", "c")))
    }

    private companion object { const val DAY = 86_400L }
}
