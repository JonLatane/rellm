package org.rellm.app.ui

import org.junit.AfterClass
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.BeforeClass
import org.junit.Test
import org.rellm.app.FakeServer
import org.rellm.app.TestApplication
import rellm.Authentication

/** The app as it is before anyone signs in. */
class SignedOutTest : AppTest() {
    @Test fun aGuestReadsAndIsAskedToSignIn() {
        openTab("posts")
        tap("Bass lines")
        see("Sign in to reply.")
        assertFalse(server.called("AccessToken"))
    }

    @Test fun someoneSignsIn() {
        openAccounts()
        type("Server", FakeServer.HOST)
        type("Username", "riley")
        type("Password", "secret123")
        tap("Log In")
        assertEquals("riley", Authentication.LoginRequest.parseFrom(waitForCall("Login").body).usernamePassword.username)
        see("Riley Reader")
    }

    companion object {
        @JvmStatic @BeforeClass fun signOut() { TestApplication.signedIn = false }
        @JvmStatic @AfterClass fun signIn() { TestApplication.signedIn = true }
    }
}
