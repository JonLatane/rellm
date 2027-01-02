package org.rellm.app.ui

import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import com.google.protobuf.Timestamp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.rellm.app.FakeServer
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.markable
import rellm.MediaOuterClass
import rellm.Posts

/** The Starred panel (what is starred on the device, and what the account starred and saved) and the star and bookmark buttons. */
class StarredTest : PageTest() {
    private val here = FeedSource(SourceKind.RELLM, FakeServer.HOST)

    private fun at(seconds: Long) = Timestamp.newBuilder().setSeconds(seconds).build()
    private fun marked(id: String, post: Posts.Post? = null, seconds: Long = 1000) =
        Posts.MarkedPost.newBuilder().setPostId(id).setMarkedAt(at(seconds)).apply { post?.let { setPost(it) } }

    /** The account's stars: a post, media, one the server can't show any more and one that can't be read; and saved: an event's date. */
    private fun lists() {
        server.on("GetStarredPosts") {
            Posts.GetStarredPostsResponse.newBuilder().addPosts(marked("post", FakeServer.post, 900)).addPosts(marked("gone", seconds = 800))
                .addPosts(marked("broken", seconds = 700)).build()
        }
        server.on("GetStarredMedia") {
            MediaOuterClass.GetStarredMediaResponse.newBuilder()
                .addMedia(MediaOuterClass.MarkedMedia.newBuilder().setMediaId("image").setMedia(FakeServer.media[0]).setMarkedAt(at(850))).build()
        }
        server.on("GetSavedPosts") {
            Posts.GetSavedPostsResponse.newBuilder().addPosts(marked("occasion", FakeServer.event.getOccasions(0).post, 600)).build()
        }
        server.on("GetPosts") { call ->
            val asked = Posts.GetPostsRequest.parseFrom(call.body)
            if (asked.postId == "broken") throw org.rellm.core.NetworkException("down")
            Posts.GetPostsResponse.newBuilder().addAllPosts(listOf(FakeServer.post, FakeServer.picturePost).filter { !asked.hasPostId() || it.id == asked.postId }).build()
        }
    }

    private fun panel() = show { ErrorHost { StarredPanel() } }

    private fun device(id: String) = app.runOnUiThread { model.stars.set(true, here, id, null); model.refreshStarBadges() }

    @Test fun whatIsStarredAndSavedIsListedByAccount() {
        app
        lists()
        app.runOnUiThread { model.starredModel.loadLists(refreshAll = true) }
        panel()
        see("Bass lines")
        see("Riley Reader")
        see("Stage picture")
        see("This isn't available any more")
        see("Couldn't load this")
        // Folding the account's heading away.
        tap(hasContentDescription("Riley Reader", substring = true) and hasClickAction())
        waitFor("the list to fold") { !shows("Bass lines") }
        tap(hasContentDescription("Riley Reader", substring = true) and hasClickAction())
        see("Bass lines")
        tap("Saved")
        see("Jazz night")
        tap("Server")
        see("Bass lines")
    }

    @Test fun aRowThatCantBeReadIsRetriedOrRemoved() {
        app
        lists()
        app.runOnUiThread { model.starredModel.loadLists(refreshAll = true) }
        panel()
        see("Couldn't load this")
        val asked = server.count("GetPosts")
        tap("Retry")
        nextCall("GetPosts", asked)
        // Both rows have a Remove; the first is the one that is gone.
        tap(hasText("Remove") and hasClickAction())
        assertEquals("gone", Posts.Post.parseFrom(nextCall("UnstarPost").body).id)
    }

    @Test fun aListThatFailsSaysSoAndCanBeReadAgain() {
        app
        server.refuse("GetStarredPosts", "down", 14)
        app.runOnUiThread { model.starredModel.loadLists(refreshAll = true) }
        panel()
        see("Couldn't load these stars.")
        server.accept("GetStarredPosts")
        lists()
        tap("Retry")
        see("Bass lines")
    }

    @Test fun thisDevicesStarsAreReadAndCanBeRemoved() {
        app
        device("pictures")
        panel()
        see("Two pictures")
        tap(hasContentDescription("Starred", substring = true) and hasClickAction())
        waitFor("the star to go") { model.stars.items.isEmpty() }
        see("Nothing saved yet")
    }

    @Test fun nothingStarredSaysSo() {
        panel()
        see("Nothing saved yet")
    }

    @Test fun aPostIsStarredAndSavedWithTheAccountAndARefusalIsShown() {
        app
        server.on("StarPost") { FakeServer.post.toBuilder().setAuthenticatedStarCount(1).setCurrentUserStarredAt(at(1)).build() }
        server.on("UnstarPost") { FakeServer.post }
        server.on("SavePost") { FakeServer.post.toBuilder().setCurrentUserSavedAt(at(1)).build() }
        server.on("UnsavePost") { FakeServer.post }
        val post = org.rellm.core.feed.RellmAdapter(org.rellm.core.ServerEndpoint(FakeServer.HOST)!!).post(FakeServer.post)
        show { ErrorHost { androidx.compose.foundation.layout.Column { MarkButtons(post) } } }
        tap(hasContentDescription("Star, ", substring = true))
        find(hasContentDescription("Starred, 1 star", substring = true))
        tap(hasContentDescription("Starred, 1 star", substring = true))
        assertEquals("post", Posts.Post.parseFrom(nextCall("UnstarPost").body).id)
        tap(hasContentDescription("Save"))
        find(hasContentDescription("Saved"))
        tap(hasContentDescription("Saved"))
        nextCall("UnsavePost")
        server.refuse("SavePost", "no", 5)
        tap(hasContentDescription("Save"))
        see("Couldn't save this. That server couldn't find it.")
    }

    @Test fun whoStarredAPostIsListedByServer() {
        app
        server.on("GetFederatedStars") { call ->
            val page = Posts.GetFederatedStarsRequest.parseFrom(call.body).page
            Posts.GetFederatedStarsResponse.newBuilder().addStars(Posts.FederatedPostStars.newBuilder().setPostId("post").setStarCount(2))
                .addStarredBy(Posts.PostStar.newBuilder().setUser(rellm.MediaOuterClass.Author.newBuilder().setUserId("u$page").setUsername("fan$page")).setStarredAt(at(1)))
                .setHasNextPage(page == 0).build()
        }
        val starred = FakeServer.post.toBuilder().setAuthenticatedStarCount(2).build()
        val post = org.rellm.core.feed.RellmAdapter(org.rellm.core.ServerEndpoint(FakeServer.HOST)!!).post(starred)
        show { androidx.compose.foundation.layout.Column { MarkButtons(post); StarredByList(post.markable) } }
        tap("Starred by")
        see("fan0")
        tap("More")
        see("fan1")
        tap("fan0")
        assertEquals("fan0", ((pageNav.current.last() as Route.Profile).ref as org.rellm.core.content.ProfileRef.Rellm).username)
        tap("Starred by")
        waitFor("the list to fold") { !shows("fan1") }
    }
}
