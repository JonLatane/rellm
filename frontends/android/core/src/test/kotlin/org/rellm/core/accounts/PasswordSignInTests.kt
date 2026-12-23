package org.rellm.core.accounts

import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class PasswordSignInTests {
    @Test
    fun onlyTheAppsOwnServerIsOfferedAPassword() {
        assertTrue(PasswordSignIn.isOffered("rellm.org", "rellm.org", otherHostsAllowed = false))
        assertTrue(PasswordSignIn.isOffered("Rellm.org", "rellm.org", otherHostsAllowed = false))
        assertFalse(PasswordSignIn.isOffered("oakcity.social", "rellm.org", otherHostsAllowed = false))
        assertFalse(PasswordSignIn.isOffered("rellm.org.example.com", "rellm.org", otherHostsAllowed = false))
    }

    @Test
    fun theDebugSwitchOffersItEverywhere() {
        assertTrue(PasswordSignIn.isOffered("oakcity.social", "rellm.org", otherHostsAllowed = true))
    }
}
