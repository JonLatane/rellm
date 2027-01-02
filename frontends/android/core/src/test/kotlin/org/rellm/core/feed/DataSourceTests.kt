package org.rellm.core.feed

import com.google.protobuf.Timestamp
import kotlinx.coroutines.runBlocking
import org.rellm.core.RpcException
import org.rellm.core.accounts.AccountError
import org.rellm.core.accounts.AccountException
import rellm.Authentication
import rellm.Events
import rellm.MediaOuterClass
import rellm.Messages
import rellm.Permissions
import rellm.Posts
import rellm.Users
import rellm.VisibilityModeration
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal fun stampAt(seconds: Long): Timestamp = Timestamp.newBuilder().setSeconds(seconds).build()

internal fun protoPost(id: String, at: Long = 100) = Posts.Post.newBuilder().setId(id).setPublishedAt(stampAt(at))

private fun protoEvent(id: String, vararg occasions: Pair<String, Long>): Events.Event.Builder {
    val event = Events.Event.newBuilder().setPost(protoPost(id).setTitle("Event $id"))
    for ((occasion, start) in occasions) {
        event.addOccasions(Events.Occasion.newBuilder().setEventId(id).setPost(protoPost(occasion)).setStartsAt(stampAt(start)).setEndsAt(stampAt(start + 3600)))
    }
    return event
}

private fun author(id: String, name: String = id) = MediaOuterClass.Author.newBuilder().setUserId(id).setUsername(name)

class PostReadAndWriteTests {
    @Test fun aSearchMovesToTheTextSearchListingAndKeepsTheCutoffAndAuthors() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetPosts", Posts.GetPostsResponse.newBuilder().addPosts(protoPost("a")).setHasNextPage(true).build())
        val result = server.source().posts(
            RellmDataSource.PostsRequest(page = 2, searchText = "cats", authorUserId = "u1", excludedAuthorUserIds = listOf("x"), publishedOrCreatedBefore = Instant.ofEpochSecond(50)),
        )
        assertTrue(result.hasMore)
        assertEquals(listOf("a"), result.posts.map { it.sourceId })
        val sent = Posts.GetPostsRequest.parseFrom(server.body("GetPosts"))
        assertEquals(Posts.PostListingType.TEXT_SEARCH, sent.listingType)
        assertEquals("cats", sent.searchText)
        assertEquals(2, sent.page)
        assertEquals("u1", sent.authorUserId)
        assertEquals(listOf("x"), sent.excludedAuthorUserIdsList)
        assertEquals(50, sent.publishedOrCreatedBefore.seconds)
    }

    @Test fun aServerThatDoesNotSayIfThereIsMoreIsGuessedByTheSizeOfThePage() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetPosts", Posts.GetPostsResponse.newBuilder().addPosts(protoPost("a")).build())
        assertFalse(server.source().posts(RellmDataSource.PostsRequest()).hasMore)
        assertEquals(Posts.PostListingType.ALL_ACCESSIBLE_POSTS, Posts.GetPostsRequest.parseFrom(server.body("GetPosts")).listingType)
        server.on("GetPosts") { Posts.GetPostsResponse.newBuilder().also { r -> repeat(RellmDataSource.PAGE_SIZE) { r.addPosts(protoPost("p$it")) } }.build() }
        assertTrue(server.source().posts(RellmDataSource.PostsRequest()).hasMore)
    }

    @Test fun aPostThatIsGoneIsNone() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetPosts", Posts.GetPostsResponse.getDefaultInstance())
        val source = server.source()
        assertNull(source.post("gone"))
        assertNull(source.thread("gone"))
        assertEquals(RpcException.NOT_FOUND, assertFailsWith<RpcException> { source.currentPost("gone") }.code)
        assertEquals(emptyList(), server.calls.filter { it.method == "UpdatePost" })
        Unit
    }

    @Test fun aThreadOrdersRepliesByTimeAndKnowsWhatItCanEdit() = runBlocking<Unit> {
        val server = FakeRellm()
        server.on("GetPosts") { body ->
            val request = Posts.GetPostsRequest.parseFrom(body)
            if (request.replyDepth == 0) {
                Posts.GetPostsResponse.newBuilder().addPosts(
                    protoPost("root").setContext(Posts.PostContext.EVENT).setTitle("T").setContent("C").setLink("https://example.com")
                        .setVisibility(VisibilityModeration.Visibility.SERVER_PUBLIC).setReplyToPostId("up").setAuthor(author("me"))
                        .addMedia(MediaOuterClass.MediaReference.newBuilder().setId("m1")),
                ).build()
            } else {
                Posts.GetPostsResponse.newBuilder()
                    .addPosts(protoPost("late").setCreatedAt(stampAt(20)))
                    .addPosts(protoPost("early").setCreatedAt(stampAt(10)).addReplies(protoPost("nested").setCreatedAt(stampAt(15))))
                    .build()
            }
        }
        val thread = server.source().thread("root", depth = 0)!!
        assertEquals(listOf("early", "late"), thread.replies.map { it.editable.id })
        assertEquals(3, thread.replyTotal)
        assertEquals(thread.post.id, thread.id)
        val editable = thread.editable
        assertEquals("me", editable.authorId)
        assertEquals(VisibilityModeration.Visibility.SERVER_PUBLIC, editable.visibility)
        assertEquals(listOf("m1"), editable.mediaIds)
        assertEquals("up", editable.replyToPostId)
        assertTrue(editable.isEventPost)
        assertNull(thread.replies.first().editable.visibility)
        // The replies are asked for with at least one level.
        assertTrue(server.bodies("GetPosts").map { Posts.GetPostsRequest.parseFrom(it).replyDepth }.contains(1))
    }

    @Test fun aDraftTrimsItsTextLeavesOutBlanksAndNeverTagsItsAuthor() {
        val draft = RellmDataSource.PostDraft(title = "  Hi ", content = "  ", link = "", mediaIds = listOf("m"), taggedUserIds = listOf("me", "you"))
        assertFalse(draft.isEmpty)
        assertTrue(RellmDataSource.PostDraft(title = "  ").isEmpty)
        val post = draft.proto(authorId = "me")
        assertEquals("Hi", post.title)
        assertFalse(post.hasContent())
        assertFalse(post.hasLink())
        assertEquals(Posts.PostContext.POST, post.context)
        assertEquals(listOf("you"), post.tagsList.map { it.taggedUser.userId })
        val reply = RellmDataSource.PostDraft(content = "c", link = " l ", replyToPostId = "p").proto()
        assertEquals(Posts.PostContext.REPLY, reply.context)
        assertEquals("p", reply.replyToPostId)
        assertEquals("l", reply.link)
    }

    @Test fun anEditStartsFromTheServersCopyAndReplacesTheMedia() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetPosts", Posts.GetPostsResponse.newBuilder().addPosts(protoPost("p").setTitle("old").addMedia(MediaOuterClass.MediaReference.newBuilder().setId("gone")).addReplies(protoPost("r"))).build())
        server.answer("UpdatePost", protoPost("p").setTitle("new").build())
        server.answer("CreatePost", protoPost("made").build())
        val source = server.source()
        val saved = source.updatePost(RellmDataSource.EditablePost("p", "me", "new", "body", "", VisibilityModeration.Visibility.PRIVATE, VisibilityModeration.Moderation.UNMODERATED, listOf("kept"), null))
        assertEquals("new", saved.title)
        val sent = Posts.Post.parseFrom(server.body("UpdatePost"))
        assertEquals("body", sent.content)
        assertEquals(listOf("kept"), sent.mediaList.map { it.id })
        assertEquals(0, sent.repliesCount)
        assertEquals("made", source.createPost(RellmDataSource.PostDraft(content = "x")).sourceId)
        source.deletePost("p")
        assertEquals("p", Posts.Post.parseFrom(server.body("DeletePost")).id)
    }

    @Test fun aModeratorSendsOnlyTheDecisionWithThePostAsItIs() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetPosts", Posts.GetPostsResponse.newBuilder().addPosts(protoPost("p").setContent("theirs")).build())
        server.source().moderate("p", VisibilityModeration.Moderation.REJECTED)
        val sent = Posts.Post.parseFrom(server.body("UpdatePost"))
        assertTrue(sent.moderationOnly)
        assertEquals(VisibilityModeration.Moderation.REJECTED, sent.moderation)
        assertEquals("theirs", sent.content)
    }

    @Test fun tagsAreSetAndAnswered() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("SetPostTags", protoPost("p").addTags(Posts.Tag.newBuilder().setTaggedUser(author("you")).setModeration(VisibilityModeration.Moderation.PENDING)).build())
        val source = server.source()
        assertEquals(listOf(FeedTag.Status.PENDING), source.setTags("p", listOf("you")).map { it.status })
        assertEquals(listOf("you"), Posts.SetPostTagsRequest.parseFrom(server.body("SetPostTags")).taggedUserIdsList)
        val tag = source.tagItem(Posts.Tag.newBuilder().setPostId("p").setTaggedUser(author("you")).setTaggedBy(author("them")).setPost(protoPost("p")).setCreatedAt(stampAt(3)).build())
        assertEquals("them", tag.taggedBy?.id)
        assertNotNull(tag.post)
        source.answerTag(tag, approve = true)
        source.answerTag(tag, approve = false)
        assertEquals(
            listOf(VisibilityModeration.Moderation.APPROVED, VisibilityModeration.Moderation.REJECTED),
            server.bodies("UpdateTag").map { Posts.Tag.parseFrom(it).moderation },
        )
    }
}

class EventReadAndWriteTests {
    @Test fun aListingReadsEveryPageAndKnowsHowFarItReaches() = runBlocking<Unit> {
        val server = FakeRellm()
        server.on("GetEvents") { body ->
            val page = Events.GetEventsRequest.parseFrom(body).page
            Events.GetEventsResponse.newBuilder().addEvents(protoEvent("e$page", "o$page" to 1000L * (page + 1))).setHasNextPage(page == 0).build()
        }
        val result = server.source().eventsListing(
            RellmDataSource.EventsRequest(
                startsAfter = Instant.ofEpochSecond(1), endsAfter = Instant.ofEpochSecond(2), endsBefore = Instant.ofEpochSecond(3),
                authorUserId = "u", excludedAuthorUserIds = listOf("x"), searchText = "  ",
            ),
        )
        assertEquals(listOf("o0", "o1"), result.events.map { it.occasionId })
        assertTrue(result.isComplete)
        assertEquals(Instant.MAX, result.coveredUntil)
        val sent = Events.GetEventsRequest.parseFrom(server.bodies("GetEvents").first())
        assertEquals(1, sent.timeFilter.startsAfter.seconds)
        assertEquals(2, sent.timeFilter.endsAfter.seconds)
        assertEquals(3, sent.timeFilter.endsBefore.seconds)
        assertFalse(sent.timeFilter.hasStartsBefore())
        assertEquals("u", sent.authorUserId)
        assertEquals("", sent.searchText)
    }

    @Test fun aListingStopsOncePastWhatWasAsked() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetEvents", Events.GetEventsResponse.newBuilder().addEvents(protoEvent("e", "o" to 5000L)).setHasNextPage(true).build())
        val result = server.source().eventsListing(RellmDataSource.EventsRequest(startsBefore = Instant.ofEpochSecond(4000)))
        assertTrue(result.isComplete)
        assertEquals(Instant.ofEpochSecond(5000), result.coveredUntil)
        assertEquals(1, server.calls.size)
    }

    @Test fun aSearchIsInNoOrderSoItReadsOnAndClaimsNoCoverage() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetEvents", Events.GetEventsResponse.newBuilder().addEvents(protoEvent("e", "o" to 5000L)).setHasNextPage(true).build())
        val result = server.source().eventsListing(RellmDataSource.EventsRequest(searchText = "party", startsBefore = Instant.ofEpochSecond(1)))
        assertFalse(result.isComplete)
        assertNull(result.coveredUntil)
        assertEquals(RellmDataSource.MAX_EVENT_PAGES, server.calls.size)
        assertEquals(Events.EventListingType.EVENT_TEXT_SEARCH, Events.GetEventsRequest.parseFrom(server.calls.first().body).listingType)
    }

    @Test fun aLaterPageThatFailsKeepsTheEarlierOnesButTheFirstFailingIsAnError() = runBlocking<Unit> {
        val server = FakeRellm()
        server.on("GetEvents") { body ->
            if (Events.GetEventsRequest.parseFrom(body).page > 0) throw FakeRellm.Refusal(13, "boom")
            Events.GetEventsResponse.newBuilder().addEvents(protoEvent("e", "o" to 9L)).setHasNextPage(true).build()
        }
        val kept = server.source().eventsListing(RellmDataSource.EventsRequest())
        assertFalse(kept.isComplete)
        assertEquals(Instant.ofEpochSecond(9), kept.coveredUntil)
        assertEquals(1, server.source().events(RellmDataSource.EventsRequest()).size)
        server.refuse("GetEvents", 13)
        assertFailsWith<RpcException> { server.source().eventsListing(RellmDataSource.EventsRequest()) }
        Unit
    }

    @Test fun anOlderServerWhoseFullAnswerHasNoNextPageFieldMayHaveBeenCutShort() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetEvents", Events.GetEventsResponse.newBuilder().addEvents(protoEvent("e", "o" to 7L)).build())
        assertTrue(server.source().eventsListing(RellmDataSource.EventsRequest()).isComplete)
        val full = Events.GetEventsResponse.newBuilder().also { r -> repeat(RellmDataSource.EVENTS_PAGE_SIZE) { r.addEvents(protoEvent("e$it", "o$it" to it.toLong())) } }.build()
        server.answer("GetEvents", full)
        val result = server.source().eventsListing(RellmDataSource.EventsRequest())
        assertFalse(result.isComplete)
        assertEquals(Instant.ofEpochSecond((RellmDataSource.EVENTS_PAGE_SIZE - 1).toLong()), result.coveredUntil)
    }

    @Test fun severalAuthorsAreOneListAndOneThatCannotBeReadLeavesTheRest() = runBlocking<Unit> {
        val server = FakeRellm()
        server.on("GetEvents") { body ->
            val who = Events.GetEventsRequest.parseFrom(body).authorUserId
            if (who == "broken") throw FakeRellm.Refusal(RpcException.NOT_FOUND, "no")
            Events.GetEventsResponse.newBuilder().addEvents(protoEvent("shared", "o" to 1L)).addEvents(protoEvent(who, "o-$who" to 2L)).setHasNextPage(false).build()
        }
        val source = server.source()
        val both = source.eventsListing(RellmDataSource.EventsRequest(), listOf("a", "b"))
        assertEquals(listOf("shared", "a", "b"), both.events.map { it.eventId })
        assertTrue(both.isComplete)
        assertEquals(Instant.MAX, both.coveredUntil)
        val partly = source.eventsListing(RellmDataSource.EventsRequest(), listOf("a", "broken"))
        assertFalse(partly.isComplete)
        assertNull(partly.coveredUntil)
        assertEquals(2, partly.events.size)
        assertFailsWith<RpcException> { source.eventsListing(RellmDataSource.EventsRequest(), listOf("broken", "broken")) }
        server.calls.clear()
        source.eventsListing(RellmDataSource.EventsRequest(), listOf("a"))
        assertEquals("a", Events.GetEventsRequest.parseFrom(server.body("GetEvents")).authorUserId)
        source.eventsListing(RellmDataSource.EventsRequest(), emptyList())
        assertEquals("", Events.GetEventsRequest.parseFrom(server.bodies("GetEvents").last()).authorUserId)
    }

    @Test fun anEventPageReadsItsSettingsAndEachDatesOwn() = runBlocking<Unit> {
        val server = FakeRellm()
        val event = protoEvent("e", "o1" to 100L)
            .setInfo(Events.EventInfo.newBuilder().setAllowsRsvps(true).setAllowsAnonymousRsvps(true).setMaxAttendees(9))
            .addOccasions(
                Events.Occasion.newBuilder().setStartsAt(stampAt(500)).setEndsAt(stampAt(100)).setTimezone("Europe/Paris")
                    .setLocation(rellm.LocationOuterClass.Location.newBuilder().setUniformlyFormattedAddress("1 Main"))
                    .setInfo(Events.OccasionInfo.newBuilder().setRsvpInfo(Events.OccasionRsvpInfo.newBuilder().setAllowsRsvps(false).setMaxAttendees(2).setGoingAttendees(1).setInterestedAttendees(3)))
                    .setCurrentUserRsvp(Events.Rsvp.newBuilder().setId("r").setStatus(Events.RsvpStatus.GOING)),
            )
        server.answer("GetEvents", Events.GetEventsResponse.newBuilder().addEvents(event).build())
        val detail = server.source().eventDetail("e")!!
        assertEquals("e", detail.id)
        assertEquals("https://rellm.org/event/e", detail.permalink)
        assertTrue(detail.allowsRsvps)
        assertTrue(detail.allowsAnonymousRsvps)
        assertEquals(9, detail.maxAttendees)
        val (first, second) = detail.occasions
        assertTrue(detail.rsvpsOpen(first))
        assertFalse(detail.rsvpsOpen(second))
        // A date with no post of its own takes the event's; one that ends before it starts ends when it starts.
        assertEquals("e", second.id)
        assertEquals(second.startsAt, second.endsAt)
        assertEquals("Europe/Paris", second.timeZoneId)
        assertEquals("1 Main", second.location)
        assertEquals(2, second.maxAttendees)
        assertEquals(1, second.goingAttendees)
        assertEquals(3, second.interestedAttendees)
        assertEquals(RellmDataSource.RsvpChoice.GOING, second.myRsvp?.choice)
        server.answer("GetEvents", Events.GetEventsResponse.getDefaultInstance())
        assertNull(server.source().eventDetail("e"))
    }

    @Test fun anEventWithNoSettingsTakesNoRsvps() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetEvents", Events.GetEventsResponse.newBuilder().addEvents(protoEvent("e", "o" to 1L)).build())
        val detail = server.source().eventDetail("e")!!
        assertFalse(detail.allowsRsvps)
        assertNull(detail.maxAttendees)
    }

    @Test fun aNewEventIsSentAsAnEventPostWithItsFirstDate() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("CreateEvent", protoEvent("made", "o" to 1L).build())
        val draft = RellmDataSource.EventDraft(RellmDataSource.PostDraft(title = "Party"), Instant.ofEpochSecond(10), Instant.ofEpochSecond(20), "UTC", " 5 Elm ", allowsRsvps = false)
        assertTrue(draft.isValid)
        assertFalse(draft.copy(endsAt = Instant.ofEpochSecond(5)).isValid)
        assertFalse(draft.copy(post = RellmDataSource.PostDraft()).isValid)
        assertEquals("made", server.source().createEvent(draft).id)
        val sent = Events.Event.parseFrom(server.body("CreateEvent"))
        assertEquals(Posts.PostContext.EVENT, sent.post.context)
        assertEquals("5 Elm", sent.getOccasions(0).location.uniformlyFormattedAddress)
        assertEquals("UTC", sent.getOccasions(0).timezone)
        assertFalse(sent.info.allowsRsvps)
        server.source().deleteEvent("made")
        assertEquals("made", Events.Event.parseFrom(server.body("DeleteEvent")).post.id)
    }

    @Test fun changingRsvpSettingsKeepsThePostAndDropsTheDatesAndReplies() = runBlocking<Unit> {
        val server = FakeRellm()
        val current = protoEvent("e", "o" to 1L).setInfo(Events.EventInfo.newBuilder().setMaxAttendees(5))
        current.setPost(current.post.toBuilder().addReplies(protoPost("r")))
        server.answer("GetEvents", Events.GetEventsResponse.newBuilder().addEvents(current).build())
        server.answer("UpdateEventDetails", current.build())
        val source = server.source()
        source.updateEventDetails("e", allowsRsvps = true, allowsAnonymousRsvps = false, maxAttendees = -3)
        source.updateEventDetails("e", allowsRsvps = true, allowsAnonymousRsvps = false, maxAttendees = null)
        val (capped, uncapped) = server.bodies("UpdateEventDetails").map { Events.Event.parseFrom(it) }
        assertEquals(0, capped.info.maxAttendees)
        assertEquals(0, capped.occasionsCount)
        assertEquals(0, capped.post.repliesCount)
        assertFalse(uncapped.info.hasMaxAttendees())
        server.answer("GetEvents", Events.GetEventsResponse.getDefaultInstance())
        assertEquals("event_not_found", assertFailsWith<RpcException> { source.updateEventDetails("e", true, true, null) }.serverMessage)
    }

    @Test fun oneDateIsChangedAndTheOthersAreNotSent() = runBlocking<Unit> {
        val server = FakeRellm()
        val current = protoEvent("e", "o1" to 100L, "o2" to 200L)
        server.answer("GetEvents", Events.GetEventsResponse.newBuilder().addEvents(current).build())
        server.answer("UpdateOccasions", current.build())
        val source = server.source()
        source.updateOccasion("e", "o2", Instant.ofEpochSecond(300), Instant.ofEpochSecond(1), "Asia/Tokyo", " Here ", title = "Second")
        source.updateOccasion("e", "o1", Instant.ofEpochSecond(300), Instant.ofEpochSecond(900), null, "  ")
        val (changed, cleared) = server.bodies("UpdateOccasions").map { Events.Event.parseFrom(it).occasionsList.single() }
        assertEquals("o2", changed.post.id)
        assertEquals("Second", changed.post.title)
        assertEquals(300, changed.endsAt.seconds)
        assertEquals("Asia/Tokyo", changed.timezone)
        assertEquals("Here", changed.location.uniformlyFormattedAddress)
        assertFalse(cleared.hasLocation())
        assertFalse(cleared.hasTimezone())
        assertEquals("occasion_not_found", assertFailsWith<RpcException> { source.updateOccasion("e", "nope", Instant.EPOCH, Instant.EPOCH, null, "") }.serverMessage)
    }

    @Test fun moreDatesCopyTheLastOnesPostPlaceAndLength() = runBlocking<Unit> {
        val server = FakeRellm()
        val current = protoEvent("e").addOccasions(
            Events.Occasion.newBuilder().setEventId("e").setStartsAt(stampAt(0)).setEndsAt(stampAt(3600)).setTimezone("UTC")
                .setPost(protoPost("o").setTitle("T").setContent("C").setLink("https://x.example").setVisibility(VisibilityModeration.Visibility.LIMITED).addMedia(MediaOuterClass.MediaReference.newBuilder().setId("m")))
                .setLocation(rellm.LocationOuterClass.Location.newBuilder().setUniformlyFormattedAddress("Hall")),
        )
        server.answer("GetEvents", Events.GetEventsResponse.newBuilder().addEvents(current).build())
        server.answer("CreateNewOccasions", current.build())
        val source = server.source()
        val detail = source.eventDetail("e")!!
        assertEquals(detail, source.addOccasions(detail, 0, Recurrence.WEEK))
        assertTrue(server.calls.none { it.method == "CreateNewOccasions" })
        source.addOccasions(detail, 2, Recurrence.DAY)
        val sent = Events.Event.parseFrom(server.body("CreateNewOccasions")).occasionsList
        assertEquals(listOf(86400L, 172800L), sent.map { it.startsAt.seconds })
        assertEquals(86400L + 3600, sent.first().endsAt.seconds)
        assertEquals("Hall", sent.first().location.uniformlyFormattedAddress)
        val post = sent.first().post
        assertEquals("", post.id)
        assertEquals("T", post.title)
        assertEquals(VisibilityModeration.Visibility.LIMITED, post.visibility)
        assertEquals(listOf("m"), post.mediaList.map { it.id })
        val empty = detail.copy(occasions = emptyList())
        assertEquals(empty, source.addOccasions(empty, 3, Recurrence.DAY))
    }

    @Test fun oneDateIsDeleted() = runBlocking<Unit> {
        val server = FakeRellm()
        val current = protoEvent("e", "o1" to 1L)
        server.answer("GetEvents", Events.GetEventsResponse.newBuilder().addEvents(current).build())
        server.answer("DeleteOccasion", current.build())
        val source = server.source()
        source.deleteOccasion("o2", source.eventDetail("e")!!)
        val sent = Events.Occasion.parseFrom(server.body("DeleteOccasion"))
        assertEquals("e" to "o2", sent.eventId to sent.post.id)
    }
}

class RsvpCallTests {
    @Test fun attendeesAreNamedByRealNameThenUsernameThenAPlaceholder() {
        val source = FakeRellm().source()
        fun user(build: Events.UserAttendee.Builder.() -> Unit) = source.rsvpItem(Events.Rsvp.newBuilder().setUserAttendee(Events.UserAttendee.newBuilder().setUserId("u").apply(build)).build())
        assertEquals("Ann B", user { setRealName("Ann B").setUsername("ann") }.name)
        assertEquals("ann", user { setRealName("").setUsername("ann") }.name)
        assertEquals("Someone", user { }.name)
        assertNotNull(user { setAvatar(MediaOuterClass.MediaReference.newBuilder().setId("a")) }.avatarUrl)
        fun guest(name: String) = source.rsvpItem(Events.Rsvp.newBuilder().setAnonymousAttendee(Events.AnonymousAttendee.newBuilder().setName(name)).setStatus(Events.RsvpStatus.REQUESTED).build())
        assertEquals("Bo", guest("Bo").name)
        assertEquals("Guest", guest("").name)
        assertTrue(guest("Bo").requested)
        assertNull(source.rsvpItem(Events.Rsvp.getDefaultInstance()).userId)
    }

    @Test fun rsvpsAreReadWithTheirTotals() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetRsvps", Events.Rsvps.newBuilder().addRsvps(Events.Rsvp.newBuilder().setId("r")).setGoingAttendees(4).setInterestedAttendees(2).setNotGoingCount(1).build())
        val summary = server.source().rsvps("o")
        assertEquals(listOf(4, 2, 1), listOf(summary.going, summary.interested, summary.notGoing))
        assertEquals("o", Events.GetRsvpsRequest.parseFrom(server.body("GetRsvps")).occasionId)
    }

    @Test fun anRsvpIsTheSignedInUsersOwnAndKeepsTheirNotes() = runBlocking<Unit> {
        val server = FakeRellm()
        server.signIn("me")
        server.on("UpsertRsvp") { Events.Rsvp.parseFrom(it) }
        val source = server.source()
        val mine = RellmDataSource.RsvpItem("r1", "o", "me", "Me", null, RellmDataSource.RsvpChoice.INTERESTED, false, 2, "public", "private")
        source.setRsvp("o", mine, RellmDataSource.RsvpChoice.GOING, guests = 0)
        source.setRsvp("o", mine.copy(userId = "someone"), RellmDataSource.RsvpChoice.NOT_GOING, publicNote = "new")
        val (updated, fresh) = server.bodies("UpsertRsvp").map { Events.Rsvp.parseFrom(it) }
        assertEquals("r1", updated.id)
        assertEquals(1, updated.numberOfGuests)
        assertEquals("public" to "private", updated.publicNote to updated.privateNote)
        assertEquals("", fresh.id, "somebody else's RSVP is not edited")
        assertEquals("me", fresh.userAttendee.userId)
        assertEquals("new", fresh.publicNote)
        source.deleteRsvp(mine.copy(userId = null))
        assertEquals("me", Events.Rsvp.parseFrom(server.body("DeleteRsvp")).userAttendee.userId)
    }

    @Test fun nobodySignedInCannotRsvp() = runBlocking<Unit> {
        val source = FakeRellm().source()
        assertEquals(AccountError.SESSION_ENDED, assertFailsWith<AccountException> { source.setRsvp("o", null, RellmDataSource.RsvpChoice.GOING) }.error)
        val item = RellmDataSource.RsvpItem("r", "o", null, "x", null, null, false, 1, "", "")
        assertFailsWith<AccountException> { source.deleteRsvp(item) }
        assertNull(RellmDataSource.RsvpChoice.of(Events.RsvpStatus.REQUESTED))
    }
}

class PeopleCallTests {
    @Test fun aSearchOfPeopleUsesTheListingThatReadsIt() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetUsers", Users.GetUsersResponse.newBuilder().addUsers(Users.User.newBuilder().setId("u").setUsername("ann")).setHasNextPage(true).build())
        val source = server.source()
        assertTrue(source.users(search = " ann ", page = 1).hasMore)
        source.relatedUsers(Users.UserListingType.FOLLOWERS, "me", "x")
        source.relatedUsers(Users.UserListingType.FOLLOWING, "me", "x")
        source.relatedUsers(Users.UserListingType.FRIENDS, "me", "x")
        source.relatedUsers(Users.UserListingType.FOLLOW_REQUESTS, "me", "x")
        source.relatedUsers(Users.UserListingType.EVERYONE, "me", "x")
        source.relatedUsers(Users.UserListingType.FOLLOWERS, "me", "  ")
        val sent = server.bodies("GetUsers").map { Users.GetUsersRequest.parseFrom(it) }
        assertEquals(
            listOf(
                Users.UserListingType.USERS_TEXT_SEARCH, Users.UserListingType.FOLLOWERS_TEXT_SEARCH, Users.UserListingType.FOLLOWING_TEXT_SEARCH,
                Users.UserListingType.FRIENDS_TEXT_SEARCH, Users.UserListingType.FOLLOW_REQUESTS_TEXT_SEARCH, Users.UserListingType.EVERYONE, Users.UserListingType.FOLLOWERS,
            ),
            sent.map { it.listingType },
        )
        assertEquals("ann", sent.first().searchText)
        assertEquals("", sent.last().searchText)
        assertEquals("me", sent.last().userId)
    }

    @Test fun oneUserIsFoundByIdOrNameWithTheirLinkedProfiles() = runBlocking<Unit> {
        val server = FakeRellm()
        val user = Users.User.newBuilder().setId("u").setUsername("ann").setRealName("Ann")
            .addFederatedProfiles(rellm.Federation.FederatedAccount.newBuilder().setHost("b.example").setUserId("b1")).build()
        server.answer("GetUsers", Users.GetUsersResponse.newBuilder().addUsers(user).build())
        val source = server.source()
        assertEquals("u", source.userById("u")?.id)
        assertNull(source.userById("other"), "only the user asked for")
        assertEquals("u", source.user("ann")?.id)
        assertEquals(listOf(FederatedAccountRef("b.example", "b1")), source.federatedAccounts("u"))
        assertEquals("Ann", source.federatedProfileInfo("u")?.realName)
        server.answer("GetUsers", Users.GetUsersResponse.getDefaultInstance())
        assertNull(source.federatedProfileInfo("u"))
        assertEquals(emptyList(), source.federatedAccounts("u"))
        source.federate(FederatedAccountRef("c.example", "c1"))
        source.defederate(FederatedAccountRef("c.example", "c1"))
        assertEquals("c.example", rellm.Federation.FederatedAccount.parseFrom(server.body("FederateProfile")).host)
        assertEquals("c1", rellm.Federation.FederatedAccount.parseFrom(server.body("DefederateProfile")).userId)
    }

    @Test fun theViewerSaysWhatItMayDo() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetCurrentUser", Users.User.newBuilder().setId("me").addPermissions(Permissions.Permission.MODERATE_POSTS).build())
        val viewer = server.source().viewer()
        assertFalse(viewer.isAdmin)
        assertTrue(viewer.canEdit("me"))
        assertFalse(viewer.canEdit("you"))
        assertTrue(viewer.can(Permissions.Permission.MODERATE_POSTS))
        assertFalse(viewer.can(Permissions.Permission.MODERATE_EVENTS))
        val admin = viewer.copy(permissions = setOf(Permissions.Permission.ADMIN))
        assertTrue(admin.canEdit("you") && admin.can(Permissions.Permission.MODERATE_EVENTS))
    }

    @Test fun followingIsAFollowOrARequest() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("CreateFollow", Users.Follow.newBuilder().setTargetUserModeration(VisibilityModeration.Moderation.PENDING).build())
        val source = server.source()
        assertEquals(RellmDataSource.FollowOutcome.REQUESTED, source.follow("them", "me"))
        server.answer("CreateFollow", Users.Follow.newBuilder().setTargetUserModeration(VisibilityModeration.Moderation.APPROVED).build())
        assertEquals(RellmDataSource.FollowOutcome.FOLLOWING, source.follow("them", "me"))
        source.unfollow("them", "me")
        source.answerFollowRequest("fan", "me", approve = true)
        source.answerFollowRequest("fan", "me", approve = false)
        val gone = Users.Follow.parseFrom(server.body("DeleteFollow"))
        assertEquals("me" to "them", gone.userId to gone.targetUserId)
        val answers = server.bodies("UpdateFollow").map { Users.Follow.parseFrom(it) }
        assertEquals(listOf(VisibilityModeration.Moderation.APPROVED, VisibilityModeration.Moderation.REJECTED), answers.map { it.targetUserModeration })
        assertEquals("fan" to "me", answers[0].userId to answers[0].targetUserId)
    }

    @Test fun aProfileSaveStartsFromAFreshCopy() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetCurrentUser", Users.User.newBuilder().setId("me").setUsername("me").setBio("old").build())
        server.on("UpdateUser") { Users.User.parseFrom(it) }
        val source = server.source()
        assertEquals("N", source.updateProfile("N", "B", VisibilityModeration.Visibility.PRIVATE).realName)
        source.updateProfile("N", "B")
        assertEquals("old", source.ownProfile().bio)
        assertEquals("new", source.updateProfile(ProfileChange(bio = "new")).bio)
        source.setFriendTagModeration(VisibilityModeration.Moderation.PENDING)
        val saves = server.bodies("UpdateUser").map { Users.User.parseFrom(it) }
        assertEquals(VisibilityModeration.Visibility.PRIVATE, saves[0].visibility)
        assertEquals(VisibilityModeration.Moderation.PENDING, saves.last().friendTagModeration)
        assertNull(source.avatarUrl(Users.User.getDefaultInstance()))
        assertNotNull(source.avatarUrl(Users.User.newBuilder().setAvatar(MediaOuterClass.MediaReference.newBuilder().setId("a")).build()))
    }

    @Test fun aContactIsVerifiedWithTheCodeTrimmed() = runBlocking<Unit> {
        val server = FakeRellm()
        val source = server.source()
        source.startVerification("tel:+1")
        source.verify("tel:+1", " 123456 ")
        assertEquals("tel:+1", Users.ContactMethod.parseFrom(server.body("StartContactMethodVerification")).value)
        assertEquals("123456", Users.VerifyContactMethodRequest.parseFrom(server.body("VerifyContactMethod")).code)
    }

    @Test fun changingThePasswordSaysWhatElseIsNeeded() = runBlocking<Unit> {
        val server = FakeRellm()
        val source = server.source()
        assertEquals(PasswordChangeOutcome.CHANGED, source.changePassword("me", "old", "new", ""))
        val sent = Authentication.ResetPasswordRequest.parseFrom(server.body("ResetPassword"))
        assertEquals("old", sent.currentPassword)
        assertFalse(sent.hasVerificationCode())
        server.refuse("ResetPassword", 3, "verification_required")
        assertEquals(PasswordChangeOutcome.NEEDS_CODE, source.changePassword("me", null, "new", "1"))
        server.refuse("ResetPassword", 3, "verification_could_not_be_sent")
        assertEquals(PasswordChangeOutcome.CODE_COULD_NOT_BE_SENT, source.changePassword("me", null, "new", null))
        server.refuse("ResetPassword", 3, "password_too_short")
        assertEquals("password_too_short", assertFailsWith<RpcException> { source.changePassword("me", null, "n", null) }.serverMessage)
    }
}

class CallingAccountTests {
    @Test fun aCallActsAsTheSignedInAccountAndAnonymousNeverDoes() = runBlocking<Unit> {
        val server = FakeRellm()
        val me = server.signIn()
        server.source().posts(RellmDataSource.PostsRequest())
        server.source(anonymous = true).posts(RellmDataSource.PostsRequest())
        assertEquals(listOf("access", null), server.calls.map { it.token })
        assertNull(server.source(anonymous = true).activeAccount())
        assertEquals(me.id, server.source(accountId = me.id).activeAccount()?.id)
    }

    @Test fun aSessionThatEndsLeavesTheHostsPublicContentReadableButNotANamedAccounts() = runBlocking<Unit> {
        val server = FakeRellm()
        val me = server.signIn()
        server.on("GetPosts") { Posts.GetPostsResponse.getDefaultInstance() }
        server.refuse("AccessToken", 16, "not_authorized")
        server.accounts.update { it.copy(rellm = it.rellm.map { a -> a.copy(accessTokenExpiresAt = 0) }) }
        assertFalse(server.source().posts(RellmDataSource.PostsRequest()).hasMore)
        assertEquals(null, server.calls.last { it.method == "GetPosts" }.token)
        server.accounts.update { it.copy(rellm = it.rellm.map { a -> a.copy(needsPassword = false, accessTokenExpiresAt = 0) }) }
        val error = assertFailsWith<AccountException> { server.source(accountId = me.id).posts(RellmDataSource.PostsRequest()) }
        assertEquals(AccountError.SESSION_ENDED, error.error)
    }
}
