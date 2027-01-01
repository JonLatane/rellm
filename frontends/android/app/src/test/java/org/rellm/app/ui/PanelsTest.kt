package org.rellm.app.ui

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import org.junit.Assert.assertEquals
import org.junit.Test
import rellm.Messages
import rellm.Posts

/** What drops over the pages (Messages, Starred, the Accounts panel, the composer) and the pages it leads to. */
class PanelsTest : AppTest() {
    @Test fun aMessageIsReadAndAnswered() {
        tap("Messages")
        tap("Are you coming tonight?")
        type("Message", "On my way")
        tap("Send")
        assertEquals("On my way", Messages.SendMessageRequest.parseFrom(waitForCall("SendMessage").body).bodyText)
    }

    @Test fun starredOpens() {
        tap("Starred")
        waitForCall("GetStarredPosts")
    }

    @Test fun aPostIsWritten() {
        tap("Create")
        type("What's on your mind?", "Hello from the tests")
        // (Its kind is chosen with a "Post" too, so this is the dialog's own button.)
        tap(hasText("Post") and hasClickAction() and SemanticsMatcher.keyNotDefined(SemanticsProperties.Selected))
        assertEquals("Hello from the tests", Posts.Post.parseFrom(waitForCall("CreatePost").body).content)
    }

    @Test fun theAccountsPanelHasSettings() {
        openAccounts()
        tap("Settings")
        see("In-App Browser")
        tap("Debug")
        see("Demo Accounts")
    }

    @Test fun sessionsAreListed() {
        openAccounts()
        tap("Manage Sessions...")
        see("This phone")
        see("Old laptop")
        tap("Admin")
        see("@frankie@")
    }

    @Test fun theProfileIsEdited() {
        openAccounts()
        tap("Riley Reader")
        tap("Edit Profile")
        see("About you")
    }

    @Test fun theServersSettingsOpenForItsAdmin() {
        openAccounts()
        tap("Riley Reader")
        tap("Server Settings")
        see("Features")
    }
}
