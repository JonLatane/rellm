package org.rellm.app.ui

import androidx.compose.ui.test.hasTestTag
import org.junit.Assert.assertEquals
import org.junit.Test
import rellm.Events
import rellm.Posts

/** Every page shows what the server has, and what can be done on it reaches the server. */
class PagesTest : AppTest() {
    @Test fun homeShowsEventsAndPosts() {
        see("Search posts and events")
        tap("Row") // (an hour from now can be next week, which the calendar doesn't show yet)
        see("Jazz night")
        scrollTo("Two pictures")
    }

    @Test fun everyTabOpens() {
        for ((page, content) in listOf(
            "events" to "Search events", "posts" to "Bass lines", "people" to "Frankie Friend", "about" to "A server for tests.", "market" to "$5.00",
            "media" to "Encore", "video" to "Encore", "audio" to "Slow blues", "images" to "That's everything",
        )) {
            openTab(page)
            see(content)
        }
    }

    @Test fun aPostIsReadAndRepliedTo() {
        openTab("posts")
        tap("Bass lines")
        see("Some bold words")
        see("Nice one!")
        type("Write a reply", "I agree")
        tap("Send")
        val sent = Posts.Post.parseFrom(waitForCall("CreatePost").body)
        assertEquals("I agree" to "post", sent.content to sent.replyToPostId)
        tap("Back")
        see("Two pictures")
    }

    @Test fun aPostIsModeratedAndDeletedByAnAdmin() {
        openLink("/post/post")
        tap("More")
        tap("Moderation: Rejected")
        assertEquals("post", Posts.Post.parseFrom(waitForCall("UpdatePost").body).id)
        tap("More")
        tap("Delete")
        see("This can't be undone.")
        tap("Delete")
        assertEquals("post", Posts.Post.parseFrom(waitForCall("DeletePost").body).id)
        dontSee("This can't be undone.")
        find(hasTestTag("tab-home"))
        dontSee("Nice one!")
    }

    @Test fun aDeletedPostThatIsATabKeepsItsReplies() {
        openTab("post")
        see("Shoes off.")
        tap("More")
        tap("Delete")
        see("This can't be undone.")
        tap("Delete")
        assertEquals("tab", Posts.Post.parseFrom(waitForCall("DeletePost").body).id)
        dontSee("Shoes off.")
        see("Nice one!")
    }

    @Test fun anEventIsReadAndRsvpedTo() {
        openLink("/event/event")
        see("Jazz night")
        see("1 Main Street")
        tap("Going")
        assertEquals("occasion", Events.Rsvp.parseFrom(waitForCall("UpsertRsvp").body).occasionId)
    }

    @Test fun theCalendarChangesItsSpan() {
        openTab("events")
        for (span in listOf("Month", "Day", "Week")) tap(span)
        tap("Next")
        tap("Today")
        tap("List")
        see("Jazz night")
    }

    @Test fun aPersonsProfileShowsWhatTheyPosted() {
        openLink("/frankie")
        see("Frankie Friend")
        see("Plays bass.")
        scrollTo("Bass lines")
    }

    @Test fun picturesOpenInAGallery() {
        openLink("/post/pictures")
        see("From last night.")
        tap("A picture")
        tap("Close")
        see("From last night.")
    }
}
