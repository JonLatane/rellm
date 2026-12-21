package org.rellm.core.accounts

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class OwnAccountIdentityTests {
    private fun account(host: String, user: String) = RellmAccount(host = host, userId = user, username = user, refreshToken = "r")

    @Test fun aSavedProfileUpdatesTheStoredAccountsNameAndPicture() {
        val book = AccountBook(rellm = listOf(account("a.example", "1")))
        val id = book.rellm[0].id
        val updated = book.withRellmIdentity(id, "new", "New Name", "m9")!!
        assertEquals("new", updated.rellm[0].username)
        assertEquals("New Name", updated.rellm[0].shownName)
        assertEquals("m9", updated.rellm[0].avatarMediaId)
        assertNull(updated.withRellmIdentity(id, "new", "New Name", "m9"), "nothing changed")
        // A removed picture and a cleared name are stored as absent, not as empty strings.
        val cleared = updated.withRellmIdentity(id, "new", "", null)!!
        assertNull(cleared.rellm[0].displayName)
        assertNull(cleared.rellm[0].avatarMediaId)
        assertNull(cleared.withRellmIdentity("rellm:none:0", "x", null, null))
    }

    @Test fun anAccountsPictureIsItsMediaOnItsOwnServer() {
        val plain = account("a.example", "1")
        assertNull(plain.avatarUrl)
        val url = plain.copy(avatarMediaId = "m9").avatarUrl ?: ""
        assertTrue("m9" in url, url)
        assertTrue("a.example" in url, url)
        assertFalse(url.isEmpty())
    }
}
