package org.rellm.app.ui

import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToIndex
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.rellm.app.FakeServer
import org.rellm.core.HttpResponse
import rellm.Authentication
import rellm.Market
import rellm.ServerConfigurationOuterClass.AuthenticationFeature
import rellm.ServerConfigurationOuterClass.ContactProtocol
import rellm.Users

/** The Accounts panel: accounts and servers, signing in and up, its settings, and the policies it asks a reader to accept. */
class AccountsPanelTest : PageTest() {
    private fun addForm() {
        openAccounts()
        tap("Add Account/Server…")
    }

    private val switches = androidx.compose.ui.test.SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.Role, androidx.compose.ui.semantics.Role.Switch)

    /** The panel's own list (after the page's), brought to one of its items. */
    private fun panelItem(index: Int) {
        app.onAllNodes(androidx.compose.ui.test.hasScrollToIndexAction())[1].performScrollToIndex(index)
        app.waitForIdle()
    }

    private fun clear() = tap(hasContentDescription("Clear") and hasClickAction())

    private fun contacts() = server.on("GetServerConfiguration") {
        FakeServer.configuration.toBuilder()
            .addAuthenticationFeatures(AuthenticationFeature.LOGIN_WITH_SMS).addAuthenticationFeatures(AuthenticationFeature.LOGIN_WITH_EMAIL)
            .addSupportedContactProtocols(ContactProtocol.CONTACT_PROTOCOL_TEL).addSupportedContactProtocols(ContactProtocol.CONTACT_PROTOCOL_MAILTO).build()
    }

    @Test fun anAccountShowsWhatItHasAndCanBeSignedOut() {
        server.on("GetMediaStorageInfo") { Users.User.getDefaultInstance() }
        openAccounts()
        tap(hasText("Riley Reader") and hasClickAction())
        see("Subscriptions")
        see("AI models")
        tap("My Media")
        see("Upload Files")
        openAccounts()
        tap(hasContentDescription("Sign Out Riley Reader", substring = true) and hasClickAction())
        tap(hasText("Cancel") and hasClickAction())
        assertFalse(server.called("DeleteRefreshTokens"))
        tap(hasContentDescription("Sign Out Riley Reader", substring = true) and hasClickAction())
        tapTopmost(hasText("Sign Out", substring = true) and hasClickAction(), 1)
        waitForCall("DeleteRefreshTokens")
        waitFor("the account to go") { app.waitForIdle(); model.accounts.book.rellm.isEmpty() }
    }

    @Test fun anAccountSwitchedOffStays() {
        openAccounts()
        see("Riley Reader")
        find(switches)
        app.onAllNodes(switches)[1].performClick()
        waitFor("it to be off") { app.waitForIdle(); !model.accounts.book.rellm.first().enabled }
    }

    @Test fun signingInWithAPassword() {
        server.on("Login") {
            Authentication.RefreshTokenResponse.newBuilder()
                .setRefreshToken(Authentication.ExpirableToken.newBuilder().setToken("other"))
                .setAccessToken(Authentication.ExpirableToken.newBuilder().setToken("access"))
                .setUser(FakeServer.friend).build()
        }
        addForm()
        fill("Server", FakeServer.HOST)
        fill("Username", "frankie")
        fill("Password", "secret123")
        tap("Log In")
        val sent = Authentication.LoginRequest.parseFrom(waitForCall("Login").body).usernamePassword
        assertEquals("frankie", sent.username)
        assertEquals("secret123", sent.password)
        see("Frankie Friend")
    }

    @Test fun aWrongPasswordSaysSo() {
        server.refuse("Login", "invalid_credentials", 16)
        addForm()
        fill("Server", FakeServer.HOST)
        fill("Username", "riley")
        fill("Password", "wrong")
        tap("Log In")
        see("That username or password isn't right.")
    }

    @Test fun anAccountIsMadeOnlyAfterTheTermsAreAccepted() {
        addForm()
        fill("Server", FakeServer.HOST)
        fill("Username", "newby")
        fill("Password", "secret123")
        tap("Create Account")
        see("We keep nothing.")
        see("Be kind.")
        assertEquals(0, server.count("CreateAccount"))
        tapTopmost(hasText("Cancel") and hasClickAction(), 1)
        tap("Create Account")
        server.on("CreateAccount") {
            Authentication.RefreshTokenResponse.newBuilder().setRefreshToken(Authentication.ExpirableToken.newBuilder().setToken("new"))
                .setAccessToken(Authentication.ExpirableToken.newBuilder().setToken("access")).setUser(FakeServer.friend).build()
        }
        tap("Accept and Continue")
        assertEquals("newby", Authentication.CreateAccountRequest.parseFrom(waitForCall("CreateAccount").body).username)
    }

    @Test fun signingInWithATextedCode() {
        contacts()
        server.on("Login") { call ->
            val request = Authentication.LoginRequest.parseFrom(call.body)
            if (request.sms.hasCode()) Authentication.RefreshTokenResponse.newBuilder().setRefreshToken(Authentication.ExpirableToken.newBuilder().setToken("sms"))
                .setAccessToken(Authentication.ExpirableToken.newBuilder().setToken("access")).setUser(FakeServer.friend).build()
            else Authentication.RefreshTokenResponse.newBuilder()
                .setVerificationChallenge(Authentication.VerificationChallenge.newBuilder().addSentTo("tel:+19195551234")).build()
        }
        addForm()
        fill("Server", FakeServer.HOST)
        tap("Text message")
        fill("Phone number", "+1 (919) 555-1234")
        assertFalse(enabled(hasText("Send Code") and hasClickAction()))
        app.onAllNodes(isToggleable()).let { it[it.fetchSemanticsNodes().lastIndex].performClick() }
        tap("Send Code")
        see("We sent a code to +19195551234.")
        tap("Back")
        see("Send Code")
        tap("Send Code")
        fill("6-digit code", "12 34 56")
        tap("Resend Code")
        fill("6-digit code", "123456")
        tap("Sign In")
        waitFor("the code to be sent") { app.waitForIdle(); Authentication.LoginRequest.parseFrom(server.last("Login").body).sms.code == "123456" }
        assertEquals("+19195551234", Authentication.LoginRequest.parseFrom(server.last("Login").body).sms.phoneNumber)
        see("Frankie Friend")
    }

    @Test fun aRefusedCodeSaysWhy() {
        contacts()
        server.refuse("Login", "too_many_verification_requests")
        addForm()
        fill("Server", FakeServer.HOST)
        tap("Email")
        fill("Email address", "riley@example.com")
        app.onAllNodes(isToggleable()).let { it[it.fetchSemanticsNodes().lastIndex].performClick() }
        tap("Send Code")
        see("Too many codes requested. Wait a while and try again.")
    }

    @Test fun anotherServerIsAddedAndSignedInToThroughItsOwnPage() {
        server.web = { request ->
            if (request.url.startsWith("https://other.example/")) HttpResponse(404, emptyMap(), ByteArray(0), request.url) else null
        }
        addForm()
        fill("Server", "other.example")
        see("Add Server")
        clear()
        tap("←")
        see("Add Account/Server…")
        assertEquals(1, model.accounts.book.rellm.size)
    }

    @Test fun aServerIsAddedAndRemovedAgain() {
        addForm()
        fill("Server", "nowhere.example")
        tap("Add Server")
        waitFor("the server to be added") { app.waitForIdle(); "nowhere.example" in model.accounts.book.extraServers }
        tap(hasContentDescription("Remove nowhere.example", substring = true) and hasClickAction())
        waitFor("it to go") { app.waitForIdle(); "nowhere.example" !in model.accounts.book.extraServers }
    }

    @Test fun mastodonAndBlueskyHaveTheirOwnTabs() {
        addForm()
        tap("Mastodon")
        fill("Server (e.g. mastodon.social)", "mastodon.example")
        tap(hasText("Add Server") and hasClickAction())
        waitFor("the instance to be read") { app.waitForIdle(); model.accounts.book.browsedMastodon.contains("mastodon.example") }
        see("mastodon.example")
        tap(hasContentDescription("Remove mastodon.example") and hasClickAction())
        waitFor("it to go") { app.waitForIdle(); !model.accounts.book.browsedMastodon.contains("mastodon.example") }
        tap("Bluesky")
        see("Use an App Password, not your account password.")
        fill("Handle", "someone.bsky.social")
        fill("App Password", "abcd")
        tap(hasText("Connect") and hasClickAction())
        see("Can't reach the server.")
    }

    @Test fun settingsChangeHowTheAppBehaves() {
        openAccounts()
        tap("Settings")
        tap("In-App Browser")
        app.onAllNodes(isToggleable())[0].performClick()
        find(switches)
        app.onAllNodes(switches)[1].performClick()
        app.waitForIdle()
        panelItem(2)
        tapTopmost(hasText("Recent Posts") and hasClickAction())
        tap(hasText("Recently Popular Posts") and hasClickAction())
        assertEquals(org.rellm.core.FeedMode.POPULAR, model.prefs.defaultFeed)
        tap("Use the server's choice")
        assertEquals(null, model.prefs.defaultFeed)
        panelItem(3)
        see("Embed YouTube Links")
        panelItem(4)
        see("Open Events as a calendar")
    }

    @Test fun theDebugTabIsAnAdminsAndChangesWhatIsShown() {
        openAccounts()
        tap("Debug")
        see("Demo Accounts")
        panelItem(4)
        tapTopmost(switches, 1)
        assertTrue(model.prefs.showSensitiveMedia)
    }

    @Test fun changedPoliciesAreAcceptedOrTheAccountTurnedOff() {
        val when0 = com.google.protobuf.Timestamp.newBuilder().setSeconds(1_700_000_000).build()
        val pending = FakeServer.reader.toBuilder().setPendingPolicies(Users.PendingPolicies.newBuilder().setPrivacyPolicyUpdatedAt(when0)).build()
        server.on("GetCurrentUser") { pending }
        server.on("GetServerConfiguration") {
            FakeServer.configuration.toBuilder().setServerInfo(FakeServer.configuration.serverInfo.toBuilder().setPrivacyPolicyUpdatedAt(when0)).build()
        }
        server.refuse("AcceptPolicies", "boom")
        see("The policies changed.")
        tap("Accept and Continue")
        see("Couldn't save your answer.")
        server.accept("AcceptPolicies")
        server.on("AcceptPolicies") { FakeServer.reader }
        server.on("GetCurrentUser") { FakeServer.reader }
        tap("Accept and Continue")
        dontSee("The policies changed. Accept them to keep using @riley.")
        assertTrue(server.called("AcceptPolicies"))
        assertTrue(model.accounts.book.rellm.first().enabled)
    }

    @Test fun refusingTheNewPoliciesTurnsTheAccountOff() {
        val when0 = com.google.protobuf.Timestamp.newBuilder().setSeconds(1_700_000_000).build()
        server.on("GetCurrentUser") { FakeServer.reader.toBuilder().setPendingPolicies(Users.PendingPolicies.newBuilder().setMediaPolicyUpdatedAt(when0)).build() }
        server.on("GetServerConfiguration") {
            FakeServer.configuration.toBuilder().setServerInfo(FakeServer.configuration.serverInfo.toBuilder().setMediaPolicyUpdatedAt(when0)).build()
        }
        tap("Turn Off Account")
        waitFor("the account to be off") { app.waitForIdle(); !model.accounts.book.rellm.first().enabled }
    }
}
