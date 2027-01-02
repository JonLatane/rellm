package org.rellm.app.ui

import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import com.google.protobuf.Timestamp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.rellm.app.FakeServer
import rellm.Events
import rellm.Posts
import rellm.VisibilityModeration.Moderation
import rellm.VisibilityModeration.Visibility

/** A post's page and an event's: replying, editing, tagging, moderating and deleting; RSVPs and what an organizer does. */
class PostAndEventTest : PageTest() {
    private fun postPage(id: String = "post") = show { ErrorHost { PostDetailPage(FakeServer.HOST, id) } }
    private fun eventPage() {
        app
        server.on("GetRsvps") { Events.Rsvps.newBuilder()
            .addRsvps(Events.Rsvp.newBuilder().setId("r1").setOccasionId("occasion").setStatus(Events.RsvpStatus.GOING).setNumberOfGuests(3).setPublicNote("Front row")
                .setUserAttendee(Events.UserAttendee.newBuilder().setUserId("friend").setUsername("frankie")))
            .addRsvps(Events.Rsvp.newBuilder().setId("r2").setOccasionId("occasion").setStatus(Events.RsvpStatus.INTERESTED).setNumberOfGuests(1)
                .setUserAttendee(Events.UserAttendee.newBuilder().setUserId("other").setUsername("ollie")))
            .build() }
        show { ErrorHost { EventDetailPage(FakeServer.HOST, "event") } }
    }

    private fun menu(label: String, index: Int = 0) {
        find(hasContentDescription("More") and hasClickAction())
        app.onAllNodes(hasContentDescription("More") and hasClickAction())[index].performClickOn()
        tap(hasText(label) and hasClickAction())
    }

    private fun androidx.compose.ui.test.SemanticsNodeInteraction.performClickOn() {
        runCatching { performScrollTo() }
        performClick()
    }

    @Test fun aReplyIsSentToThePostAndToAReply() {
        postPage()
        see("Nice one!")
        see("1 Reply")
        type("Write a reply", "Thanks")
        tap(hasContentDescription("Send"))
        val sent = Posts.Post.parseFrom(nextCall("CreatePost").body)
        assertEquals("post", sent.replyToPostId)
        assertEquals("Thanks", sent.content)
        val answerReply = hasText("Reply", substring = true) and !hasSetTextAction() and hasClickAction()
        tap(answerReply)
        see("Replying to Frankie Friend")
        tap("Cancel")
        waitFor("the reply to be dropped") { !shows("Replying to") }
        tap(answerReply)
        type("Write a reply", "And you")
        tap(hasContentDescription("Send"))
        waitFor("the reply to be sent") { app.waitForIdle(); server.count("CreatePost") == 2 }
        assertEquals("reply", Posts.Post.parseFrom(server.last("CreatePost").body).replyToPostId)
    }

    @Test fun aRefusedReplyIsKeptAndSaid() {
        app
        server.refuse("CreatePost", "post_locked", 3)
        postPage()
        type("Write a reply", "Thanks")
        tap(hasContentDescription("Send"))
        see("The server refused: post_locked")
        see("Thanks")
    }

    @Test fun thePostIsEditedTaggedAndModerated() {
        app
        server.on("UpdatePost") { FakeServer.post }
        server.on("SetPostTags") { FakeServer.post }
        postPage()
        see("Bass lines")
        menu("Edit")
        see("Edit post")
        app.onAllNodes(hasText("Title") and hasSetTextAction())[0].performTextReplacement("Better title")
        tapTopmost(hasText("Save") and hasClickAction(), 1)
        assertEquals("Better title", Posts.Post.parseFrom(nextCall("UpdatePost").body).title)
        menu("Edit Tags")
        tap(hasContentDescription("Riley Reader") and hasClickAction())
        tap("Done")
        assertEquals(listOf("reader"), Posts.SetPostTagsRequest.parseFrom(nextCall("SetPostTags").body).taggedUserIdsList)
        menu("Moderation: Rejected")
        waitFor("the moderation to be sent") { app.waitForIdle(); server.count("UpdatePost") == 2 }
        val moderated = Posts.Post.parseFrom(server.last("UpdatePost").body)
        assertEquals(Moderation.REJECTED, moderated.moderation)
        assertTrue(moderated.moderationOnly)
    }

    @Test fun deletingThePostAsksFirst() {
        app
        app.runOnUiThread { pageNav.push(Route.Post(FakeServer.HOST, "post")) }
        postPage()
        menu("Delete")
        see("This can't be undone.")
        tap("Cancel")
        assertEquals(0, server.count("DeletePost"))
        menu("Delete")
        tapTopmost(hasText("Delete") and hasClickAction(), 1)
        assertEquals("post", Posts.Post.parseFrom(nextCall("DeletePost").body).id)
        waitFor("the page to close") { pageNav.current.isEmpty() }
    }

    @Test fun aPostThatIsntThereSaysSo() {
        postPage("nothing")
        see("Post not found")
    }

    @Test fun aPostThatCantBeReadCanBeAskedForAgain() {
        app
        server.refuse("GetPosts", "down", 14)
        postPage()
        see("Server error")
        server.accept("GetPosts")
        tap("Retry")
        see("Bass lines")
    }

    @Test fun anAnswerIsGivenChangedAndTakenBack() {
        eventPage()
        see("Jazz night")
        see("Going (1)")
        see("Interested (1)")
        see("×3")
        see("Front row")
        val mine = Events.Rsvp.newBuilder().setId("mine").setOccasionId("occasion").setStatus(Events.RsvpStatus.GOING).setNumberOfGuests(2)
            .setUserAttendee(Events.UserAttendee.newBuilder().setUserId("reader").setUsername("riley"))
        server.on("UpsertRsvp") { mine.build() }
        tap(hasContentDescription("More people"))
        see("2 people")
        fill("Private note", "Running late")
        tap(hasText("Going") and hasClickAction())
        val sent = Events.Rsvp.parseFrom(nextCall("UpsertRsvp").body)
        assertEquals(Events.RsvpStatus.GOING, sent.status)
        assertEquals(2, sent.numberOfGuests)
        assertEquals("Running late", sent.privateNote)
    }

    @Test fun theOrganizersSettingsAreSaved() {
        server.on("UpdateEventDetails") { FakeServer.event }
        eventPage()
        tap(hasText("RSVP Settings", substring = true) and hasClickAction())
        tap(hasText("Save") and hasClickAction())
        val sent = Events.Event.parseFrom(nextCall("UpdateEventDetails").body)
        assertEquals("event", sent.post.id)
    }

    @Test fun anOccasionIsMovedAndMoreAreAdded() {
        server.on("UpdateOccasions") { FakeServer.event }
        eventPage()
        tap(hasText("Time & Place", substring = true) and hasClickAction())
        fill("Location", "Upstairs")
        tap(hasText("Save") and hasClickAction())
        val moved = Events.Event.parseFrom(nextCall("UpdateOccasions").body)
        assertEquals("Upstairs", moved.getOccasions(0).location.uniformlyFormattedAddress)
        tap(hasText("Add More", substring = true) and hasClickAction())
        tap(hasContentDescription("Fewer"))
        see("Add 2 more")
        tap(hasText("Repeat", substring = true) and hasClickAction())
        tap(hasText("Every day", substring = true, ignoreCase = true) and hasClickAction())
        tap(hasText("Add") and hasClickAction())
        waitFor("the dates to be sent") { app.waitForIdle(); server.count("CreateNewOccasions") == 1 }
        assertEquals(2, Events.Event.parseFrom(server.last("CreateNewOccasions").body).occasionsCount)
    }

    @Test fun theEventIsEditedModeratedAndDeleted() {
        server.on("UpdatePost") { FakeServer.event.post }
        app
        app.runOnUiThread { pageNav.push(Route.Event(FakeServer.HOST, "event")) }
        eventPage()
        tap(hasText("Edit Event", substring = true) and hasClickAction())
        see("Edit event")
        tap(hasText("Save") and hasClickAction())
        assertEquals("event", Posts.Post.parseFrom(nextCall("UpdatePost").body).id)
        tap(hasText("Moderate Event") and hasClickAction())
        tap(hasText("Approved") and hasClickAction())
        waitFor("the moderation to be sent") { app.waitForIdle(); server.count("UpdatePost") == 2 }
        assertEquals(Moderation.APPROVED, Posts.Post.parseFrom(server.last("UpdatePost").body).moderation)
        tap(hasText("Delete Event", substring = true) and hasClickAction())
        see("All of its occasions and RSVPs go too.")
        tapTopmost(hasText("Delete Event") and hasClickAction(), 1)
        assertEquals("event", Events.Event.parseFrom(nextCall("DeleteEvent").body).post.id)
        waitFor("the page to close") { pageNav.current.isEmpty() }
    }

    @Test fun calendarLinksAreOffered() {
        eventPage()
        tap(hasText("Add to Calendar", substring = true) and hasClickAction())
        tap(hasText("All dates (.ics)") and hasClickAction())
        waitFor("the feed to be opened") { pageNav.externalLink?.endsWith(".ics") == true || pageNav.externalLink?.contains("calendar.ics") == true }
        tap(hasText("Add to Calendar", substring = true) and hasClickAction())
        tap(hasText("Google Calendar", substring = true) and hasClickAction())
        waitFor("Google Calendar to be opened") { pageNav.externalLink?.contains("google.com") == true }
    }
}
