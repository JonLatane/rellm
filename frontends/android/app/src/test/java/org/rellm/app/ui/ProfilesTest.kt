package org.rellm.app.ui

import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.performClick
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.rellm.app.FakeServer
import org.rellm.core.content.ProfileRef
import rellm.Federation
import rellm.MediaOuterClass
import rellm.Users
import rellm.VisibilityModeration.Moderation

/** A person's page (following, their follow requests, linked profiles) and the reader's own profile editor. */
class ProfilesTest : PageTest() {
    private fun follow(moderation: Moderation) = Users.Follow.newBuilder().setUserId("reader").setTargetUserId("friend").setTargetUserModeration(moderation).build()

    private fun serveUsers(friend: () -> Users.User, reader: () -> Users.User = { FakeServer.reader }) = server.on("GetUsers") { call ->
        val asked = Users.GetUsersRequest.parseFrom(call.body)
        val all = listOf(reader(), friend())
        Users.GetUsersResponse.newBuilder().setHasNextPage(false).addAllUsers(
            when (asked.listingType) {
                Users.UserListingType.FOLLOW_REQUESTS -> listOf(friend())
                else -> all.filter { (!asked.hasUsername() || it.username == asked.username) && (!asked.hasUserId() || it.id == asked.userId) }
            },
        ).build()
    }

    private fun profile(name: String) = show { ErrorHost { ProfilePage(ProfileRef.Rellm(name, FakeServer.HOST)) } }

    @Test fun someoneIsFollowedAndUnfollowed() {
        app
        var friend = FakeServer.friend
        serveUsers({ friend })
        server.on("CreateFollow") { friend = friend.toBuilder().setCurrentUserFollow(follow(Moderation.UNMODERATED)).build(); follow(Moderation.UNMODERATED) }
        server.on("DeleteFollow") { friend = FakeServer.friend; com.google.protobuf.Empty.getDefaultInstance() }
        profile("frankie")
        see("Plays")
        tap("Follow")
        val sent = Users.Follow.parseFrom(nextCall("CreateFollow").body)
        assertEquals("friend", sent.targetUserId)
        assertEquals("reader", sent.userId)
        tap("✓ Following")
        tap("Unfollow")
        nextCall("DeleteFollow")
        see("Follow")
    }

    @Test fun aRequestedFollowIsCancelledAndAFailureSaysSo() {
        app
        serveUsers({ FakeServer.friend.toBuilder().setCurrentUserFollow(follow(Moderation.PENDING)).build() })
        server.refuse("DeleteFollow", "boom")
        profile("frankie")
        tap("⏳︎ Requested")
        nextCall("DeleteFollow")
        see("The server refused: boom")
    }

    @Test fun messagingAndSharing() {
        app
        profile("frankie")
        tap("Message")
        waitFor("the composer") { app.waitForIdle(); pageNav.composer != null }
        tap("Open in Browser")
        assertTrue(pageNav.externalLink!!.endsWith("/frankie"))
    }

    @Test fun followRequestsAreAnswered() {
        app
        val waiting = FakeServer.reader.toBuilder().setDefaultFollowModeration(Moderation.PENDING).build()
        serveUsers({ FakeServer.friend }, { waiting })
        server.on("UpdateFollow") { follow(Moderation.APPROVED) }
        show { ErrorHost { UserListPage(Route.UserList(FakeServer.HOST, "reader", UserListKind.REQUESTS)) } }
        see("Frankie Friend")
        tap("✓ Approve")
        val sent = Users.Follow.parseFrom(nextCall("UpdateFollow").body)
        assertEquals(Moderation.APPROVED, sent.targetUserModeration)
        assertEquals("friend", sent.userId)
        see("No people found")
    }

    @Test fun aRefusedAnswerKeepsTheRequest() {
        app
        server.refuse("UpdateFollow", "boom")
        serveUsers({ FakeServer.friend })
        show { ErrorHost { UserListPage(Route.UserList(FakeServer.HOST, "reader", UserListKind.REQUESTS)) } }
        tap("✕ Reject")
        nextCall("UpdateFollow")
        see("Frankie Friend")
    }

    @Test fun peopleAreSearched() {
        app
        serveUsers({ FakeServer.friend })
        show { PeoplePage("people") }
        see("Frankie Friend")
        tap(hasText("Frankie Friend", substring = true) and hasClickAction())
        waitFor("the profile to be opened") { app.waitForIdle(); pageNav.current.lastOrNull() is Route.Profile }
        fill("Search people", "frank")
        waitFor("the search to be sent") { app.waitForIdle(); Users.GetUsersRequest.parseFrom(server.last("GetUsers").body).searchText == "frank" }
    }

    @Test fun aPersonsLinkedProfilesAreListedAndChecked() {
        app
        val linked = Users.User.newBuilder().setId("other").setUsername("frank2").setRealName("Other Frank")
            .addFederatedProfiles(Federation.FederatedAccount.newBuilder().setHost(FakeServer.HOST).setUserId("friend")).build()
        val friend = FakeServer.friend.toBuilder().addFederatedProfiles(Federation.FederatedAccount.newBuilder().setHost(FakeServer.HOST).setUserId("other"))
            .addFederatedProfiles(Federation.FederatedAccount.newBuilder().setHost(FakeServer.HOST).setUserId("reader")).build()
        server.on("GetUsers") { call ->
            val asked = Users.GetUsersRequest.parseFrom(call.body)
            val user = when { asked.userId == "other" -> linked; asked.userId == "reader" -> FakeServer.reader; else -> friend }
            Users.GetUsersResponse.newBuilder().addUsers(user).build()
        }
        profile("frankie")
        see("Federated Profiles")
        find(hasContentDescription("frank2 on ${FakeServer.HOST}. Both profiles link to each other"))
        find(hasContentDescription("riley on ${FakeServer.HOST}. This profile doesn", substring = true))
        see("Include events and posts from federated profiles")
        // Off by itself while a link doesn't check out; the reader may turn it on.
        tap(androidx.compose.ui.test.SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.Role, androidx.compose.ui.semantics.Role.Switch))
        app.waitForIdle()
        see("Profiles that don't link back are marked with a warning")
    }

    @Test fun theOwnerLinksAndUnlinksAccounts() {
        app
        var links = listOf<Federation.FederatedAccount>()
        server.on("GetUsers") { Users.GetUsersResponse.newBuilder().addUsers(FakeServer.reader.toBuilder().addAllFederatedProfiles(links)).build() }
        server.on("FederateProfile") { call -> Federation.FederatedAccount.parseFrom(call.body).also { links = listOf(it) } }
        server.on("DefederateProfile") { links = emptyList(); com.google.protobuf.Empty.getDefaultInstance() }
        app.runOnUiThread {
            model.accounts.update { it.copy(rellm = it.rellm + org.rellm.core.accounts.RellmAccount("other.example", "me2", "riley2", "Riley Two", refreshToken = "r2")) }
        }
        profile("riley")
        tap("Edit Federated Profiles")
        see("riley2@other.example")
        tap("Link Account")
        assertEquals("me2", Federation.FederatedAccount.parseFrom(nextCall("FederateProfile").body).userId)
        see("No other linkable accounts available.")
        tap(hasContentDescription("Unlink me2@other.example", substring = true) and hasClickAction())
        nextCall("DefederateProfile")
        tap("Done")
        see("Edit Federated Profiles")
    }

    private fun edit() {
        app
        show { ErrorHost { EditProfilePage(account.id) } }
        see("About you")
    }

    @Test fun theProfileIsEditedAndSaved() {
        server.on("UpdateUser") { Users.User.parseFrom(it.body) }
        edit()
        fill("Name", "Riley R.")
        fill("Bio (Markdown)", "New bio")
        toggle("Approve people who follow me")
        tap("Save")
        val sent = Users.User.parseFrom(nextCall("UpdateUser").body)
        assertEquals("Riley R.", sent.realName)
        assertEquals("New bio", sent.bio)
        waitFor("the account to take the name") { app.waitForIdle(); model.accounts.book.rellm.first().displayName == "Riley R." }
    }

    @Test fun contactsAreVerified() {
        var user = FakeServer.reader.toBuilder().setEmail(Users.ContactMethod.newBuilder().setValue("mailto:riley@example.com").setSupportedByServer(true).setConsentState(Users.ContactConsentState.CONTACT_CONSENT_GRANTED)).build()
        server.on("GetCurrentUser") { user }
        server.on("GetUsers") { Users.GetUsersResponse.newBuilder().addUsers(user).build() }
        server.on("VerifyContactMethod") {
            user = user.toBuilder().setEmail(user.email.toBuilder().setVerifiedAt(com.google.protobuf.Timestamp.newBuilder().setSeconds(1700000000))).build()
            com.google.protobuf.Empty.getDefaultInstance()
        }
        edit()
        tap("Send verification code")
        see("We sent a code to riley@example.com.")
        fill("Code", "123456")
        tap("Verify")
        see("✓ Verified")
    }

    @Test fun aFirstPasswordNeedsACode() {
        server.refuse("ResetPassword", "verification_required")
        edit()
        tap("Change Password")
        see("This account has no password yet.")
        fill("New password (8+ characters)", "longenough1")
        fill("New password again", "longenough1")
        tapTopmost(hasText("Save") and hasClickAction())
        see("enter the code we sent")
        server.accept("ResetPassword")
        fill("Code we sent you", "654321")
        tap("Confirm")
        dontSee("Confirm")
        val sent = rellm.Authentication.ResetPasswordRequest.parseFrom(server.last("ResetPassword").body)
        assertEquals("longenough1", sent.password)
        assertEquals("654321", sent.verificationCode)
    }

    @Test fun aPasswordThatCantBeConfirmedSaysWhy() {
        server.refuse("ResetPassword", "verification_could_not_be_sent")
        edit()
        tap("Change Password")
        fill("New password (8+ characters)", "longenough1")
        fill("New password again", "longenough1")
        tapTopmost(hasText("Save") and hasClickAction())
        see("We couldn't send a code.")
    }

    @Test fun thePictureIsChosenFromMyMediaOrRemoved() {
        server.on("GetMedia") { MediaOuterClass.GetMediaResponse.newBuilder().addAllMedia(FakeServer.media).build() }
        server.on("UpdateUser") { Users.User.parseFrom(it.body) }
        edit()
        tap("Choose from My Media")
        tap(hasContentDescription("Stage picture", substring = true) and hasClickAction())
        tap("Save")
        assertEquals("image", Users.User.parseFrom(nextCall("UpdateUser").body).avatar.id)
    }

    @Test fun theAccountIsDeleted() {
        server.on("DeleteUser") { com.google.protobuf.Empty.getDefaultInstance() }
        edit()
        tap("Delete Account")
        tap("Cancel")
        assertEquals(0, server.count("DeleteUser"))
        tap("Delete Account")
        tapTopmost(hasText("Delete Account") and hasClickAction())
        assertEquals("reader", Users.User.parseFrom(nextCall("DeleteUser").body).id)
        waitFor("the account to go") { app.waitForIdle(); model.accounts.book.rellm.isEmpty() }
    }
}
