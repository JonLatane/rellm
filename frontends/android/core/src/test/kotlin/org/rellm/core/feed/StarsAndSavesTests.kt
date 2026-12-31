package org.rellm.core.feed

import com.google.protobuf.MessageLite
import com.google.protobuf.Timestamp
import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.GrpcWeb
import org.rellm.core.RellmRpc
import org.rellm.core.ServerEndpoint
import org.rellm.core.accounts.AccountBook
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.MastodonAccount
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.accounts.SecretStore
import org.rellm.core.federation.BlueskyApi
import org.rellm.core.federation.MastodonApi
import rellm.MediaOuterClass
import rellm.Posts
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private const val MAIN = "rellm.org"
private val rellm = FeedSource(SourceKind.RELLM, MAIN)
private fun mastodon(host: String) = FeedSource(SourceKind.MASTODON, host)

private fun markable(id: String, on: FeedSource = rellm, count: Int = 0, starred: Boolean = false, readAt: Instant? = null) =
    Markable(FederatedPostId.of(on, id, null), on, id, count, starred, readAt = readAt)
private fun mediaMarkable(id: String, on: String) = Markable(FederatedMediaId.of(on, id), FeedSource(SourceKind.RELLM, on), id)
private fun account(host: String, user: String = "ann") = RellmAccount(host = host, userId = "u-$user", username = user, refreshToken = "r-$host", accessToken = "a-$host")
private fun book(vararg accounts: RellmAccount) = AccountBook(rellm = accounts.toList(), extraServers = accounts.map { it.host }.filter { it != MAIN })
private fun stamp(seconds: Long) = Timestamp.newBuilder().setSeconds(seconds).build()

private class NoStore : SecretStore {
    override fun read(): String? = null
    override fun write(value: String?) {}
}

/** The same cases as the web app's and the iOS app's `FederatedIdTests`, and the backend's `federated_post_id_marshaling.rs`. */
class FederatedIdTests {
    private fun id(source: FeedSource, id: String, link: String? = null) = FederatedPostId.of(source, id, link)

    @Test fun posts() {
        assertEquals("8bL@rellm.org", id(FeedSource(SourceKind.RELLM, "Rellm.org"), "8bL"))
        assertEquals("123@mastodon:mastodon.social", id(mastodon("mastodon.social"), "123", "https://mastodon.social/@ann/123"))
        assertEquals("123@mastodon:mastodon.social", id(mastodon("other.example"), "999", "https://mastodon.social/@ann/123"), "a status read through another instance goes by the ID it was posted under")
        assertEquals("123@mastodon:mastodon.social", id(mastodon("other.example"), "999", "https://mastodon.social/users/ann/statuses/123"))
        assertEquals("123@mastodon:mastodon.social", id(mastodon("other.example"), "999", "https://Mastodon.social/ap/users/456/statuses/123"))
        assertEquals("999@mastodon:other.example", id(mastodon("other.example"), "999", "https://other.example/@ann@mastodon.social/999"), "an instance's page for someone else's status isn't its origin")
        assertEquals("999@mastodon:other.example", id(mastodon("other.example"), "999", "https://peertube.example/w/abc"))
    }

    @Test fun aBlueskyPostThereAndBack() {
        val uri = "at://did:plc:abc/app.bsky.feed.post/3kxyz"
        val made = id(FeedSource.BLUESKY, uri)
        assertEquals("did:plc:abc~3kxyz@bluesky", made)
        assertEquals(FeedSource.BLUESKY to uri, FederatedPostId.parse(made))
    }

    @Test fun parsing() {
        assertEquals(mastodon("mastodon.social") to "123", FederatedPostId.parse("123@mastodon:mastodon.social"))
        for (half in listOf("", "abc", "@rellm.org", "abc@", "a@b@c", "abc@bluesky", "1@mastodon:")) assertNull(FederatedPostId.parse(half), half)
    }

    @Test fun media() {
        val id = FederatedMediaId.of("Rellm.org", "8bL")
        assertEquals("media:8bL@rellm.org", id)
        assertTrue(FederatedMediaId.isMedia(id))
        assertFalse(FederatedMediaId.isMedia("8bL@rellm.org"))
        assertEquals("8bL", FederatedMediaId.onServer("Rellm.org", id), "its own server is asked for it by its plain ID")
        assertEquals("8bL@rellm.org", FederatedMediaId.onServer("bullcity.social", id))
        assertEquals(id, FederatedMediaId.namedBy("rellm.org", "8bL"))
        assertEquals(id, FederatedMediaId.namedBy("bullcity.social", "8bL@rellm.org"))
    }
}

class MarkPlaceTests {
    @Test fun aMarkGoesToTheAccountOnThePostsOwnServerElseTheFirstOne() {
        val own = account("rellm.org")
        val other = account("bullcity.social")
        val both = book(other, own)
        assertEquals(MarkPlace.OwnServer(own.id), both.markPlace(Mark.STAR, markable("p"), MAIN))
        assertEquals(MarkPlace.OtherServer(other.id, other.host), both.markPlace(Mark.SAVE, markable("p", FeedSource.BLUESKY), MAIN))
        assertEquals(MarkPlace.OtherServer(own.id, own.host), both.markPlace(Mark.STAR, mediaMarkable("m", "rellm.org"), MAIN), "media has one call for either")
        assertEquals(MarkPlace.OtherServer(other.id, other.host), both.markPlace(Mark.STAR, markable("p"), MAIN, setOf("rellm.org")), "a server too old to keep it is passed over")
    }

    @Test fun aPostOnMastodonOrBlueskyIsTheConnectedAccountsToMark() {
        val both = book(account("rellm.org")).copy(mastodon = listOf(MastodonAccount(instanceHost = "a.example", username = "ann", accessToken = "t", clientId = "c")))
        assertEquals(MarkPlace.Network("mastodon:a.example:ann"), both.markPlace(Mark.SAVE, markable("1", mastodon("b.example")), MAIN))
        assertEquals(both.rellm[0].id, both.markPlace(Mark.SAVE, markable("at://d/app.bsky.feed.post/1", FeedSource.BLUESKY), MAIN)?.accountId)
    }

    @Test fun withNoAccountAStarIsTheDevicesAndNothingElseCanBeMarked() {
        for (nobody in listOf(AccountBook(), book(account("rellm.org").copy(needsPassword = true)))) {
            assertEquals(MarkPlace.Device, nobody.markPlace(Mark.STAR, markable("p"), MAIN))
            assertNull(nobody.markPlace(Mark.SAVE, markable("p"), MAIN))
            assertNull(nobody.markPlace(Mark.STAR, mediaMarkable("m", "rellm.org"), MAIN))
        }
    }
}

class StarsStateTests {
    private val own = account("rellm.org")
    private val other = account("bullcity.social")

    @Test fun countsFollowTheServersThatAreOn() {
        val both = book(own, other)
        val state = StarsState()
        state.sync(both, MAIN)
        val post = markable("p", count = 3)
        assertTrue(state.show(post))
        assertFalse(state.show(post), "asked about once")
        assertEquals(listOf(StarsState.Request("bullcity.social", other.id, listOf("p@rellm.org"))), state.takeRequests(), "a post carries its own server's stars")
        assertTrue(state.takeRequests().isEmpty())
        state.record(mapOf("p@rellm.org" to MarkSay(2, starred = true)), "bullcity.social", other.id)
        assertEquals(5, state.count(post))
        assertEquals(2, state.countElsewhere(post))
        assertTrue(state.has(Mark.STAR, post))
        assertEquals(listOf<MarkPlace>(MarkPlace.OtherServer(other.id, other.host)), state.places(Mark.STAR, post, both.rellm))

        val off = both.withServerShown(false, FeedSource(SourceKind.RELLM, "bullcity.social"))
        assertTrue(state.sync(off, MAIN))
        assertEquals(3, state.count(post), "switched off, its stars go")
        assertFalse(state.has(Mark.STAR, post))
        state.record(mapOf("p@rellm.org" to MarkSay(2)), "bullcity.social", other.id)
        assertEquals(3, state.count(post), "a late answer brings nothing back")

        state.sync(both, MAIN)
        assertEquals(listOf("bullcity.social"), state.takeRequests().map { it.host }, "switched on again, it is asked again")
    }

    @Test fun mediaIsAskedOfItsOwnServerToo() {
        val state = StarsState()
        state.sync(book(own, other), MAIN)
        state.show(mediaMarkable("m", "rellm.org"))
        assertEquals(listOf("bullcity.social", "rellm.org"), state.takeRequests().map { it.host })
    }

    @Test fun anAnswerIsOnlyForTheAccountItWasAskedAs() {
        val state = StarsState()
        state.sync(book(own), MAIN)
        val post = markable("1", mastodon("a.example"), count = 1)
        state.show(post)
        state.takeRequests()
        state.sync(book(account("rellm.org", "bob")), MAIN)
        state.record(mapOf(post.id to MarkSay(1, starred = true)), "rellm.org", own.id)
        assertFalse(state.has(Mark.STAR, post))
        assertEquals(1, state.takeRequests().size, "asked again as whoever is signed in now")
    }

    @Test fun aFailureIsAskedAgainButATooOldServerIsNot() {
        val state = StarsState()
        state.sync(book(own), MAIN)
        val post = markable("at://d/app.bsky.feed.post/1", FeedSource.BLUESKY)
        state.show(post)
        state.takeRequests()
        state.fail(listOf(post.id), "rellm.org", own.id, unsupported = false)
        assertEquals(1, state.takeRequests().size)
        state.fail(listOf(post.id), "rellm.org", own.id, unsupported = true)
        assertTrue(state.takeRequests().isEmpty())
        assertEquals(setOf("rellm.org"), state.unsupported)
    }

    @Test fun manyPostsAreAskedAboutInBatches() {
        val state = StarsState()
        state.sync(book(own), MAIN)
        for (n in 0 until 450) state.show(markable("at://d/app.bsky.feed.post/$n", FeedSource.BLUESKY))
        assertEquals(listOf(200, 200, 50), state.takeRequests().map { it.ids.size })
    }

    @Test fun aMarkShowsAtOnceAndCanBePutBack() {
        val state = StarsState()
        state.sync(book(own, other), MAIN)
        val post = markable("p", count = 3)
        for (place in listOf(MarkPlace.OwnServer(own.id), MarkPlace.OtherServer(other.id, other.host))) {
            state.apply(Mark.STAR, true, post, place)
            assertEquals(4, state.count(post))
            assertTrue(state.has(Mark.STAR, post))
            state.apply(Mark.STAR, false, post, place)
            assertEquals(3, state.count(post))
            state.apply(Mark.SAVE, true, post, place)
            assertEquals(3, state.count(post), "a save isn't counted")
            assertTrue(state.has(Mark.SAVE, post))
            state.apply(Mark.SAVE, false, post, place)
        }
        state.apply(Mark.STAR, true, post, MarkPlace.Device)
        assertEquals(4, state.count(post), "an unauthenticated star is only a number")
        assertFalse(state.has(Mark.STAR, post))
        state.answer(MarkSay(9), post, MarkPlace.Device)
        assertEquals(9, state.count(post))
    }

    @Test fun aCopyReadSinceTheStarHasItInItsCount() {
        val state = StarsState()
        state.sync(book(own), MAIN)
        val before = markable("p", count = 3)
        state.apply(Mark.STAR, true, before, MarkPlace.OwnServer(own.id))
        state.answer(MarkSay(4, starred = true), before, MarkPlace.OwnServer(own.id))
        assertEquals(4, state.count(before))
        assertEquals(6, state.count(markable("p", count = 6, starred = true, readAt = Instant.MAX)))
        assertEquals(4, state.count(markable("p", count = 3, readAt = Instant.MAX)), "asked for before the star, answered after")
    }

    @Test fun aCopyReadSinceAnUnauthenticatedStarCountsForItself() {
        val state = StarsState()
        state.sync(book(), MAIN)
        val before = markable("p", count = 3)
        state.apply(Mark.STAR, true, before, MarkPlace.Device)
        state.answer(MarkSay(4), before, MarkPlace.Device)
        assertEquals(4, state.count(before))
        assertEquals(4, state.count(markable("p", count = 2, readAt = Instant.MIN)), "another copy from before the star")
        assertEquals(6, state.count(markable("p", count = 6, readAt = Instant.MAX)), "others have starred it since")
        assertEquals(3, state.count(markable("p", count = 3, readAt = Instant.MAX)), "someone has taken theirs back")
    }

    @Test fun anAnswerForAnAccountThatIsNoLongerThereMarksNothing() {
        val state = StarsState()
        state.sync(book(own), MAIN)
        val post = markable("p", count = 3)
        state.apply(Mark.SAVE, true, post, MarkPlace.OwnServer(own.id))
        state.sync(book(account("rellm.org", "bob")), MAIN)
        state.answer(MarkSay(3, saved = true), post, MarkPlace.OwnServer(own.id))
        assertFalse(state.has(Mark.SAVE, post))
        state.apply(Mark.SAVE, false, post, MarkPlace.OwnServer(own.id))
        assertEquals(3, state.count(post))
    }

    @Test fun takingBackADevicesStarKeepsTheCountsOnlyAnAccountMaySee() {
        val state = StarsState()
        state.sync(book(own), MAIN)
        val post = markable("p", count = 5)
        state.apply(Mark.STAR, false, post, MarkPlace.Device)
        state.answer(MarkSay(), post, MarkPlace.Device)
        assertEquals(4, state.count(post))
        state.sync(book(), MAIN)
        state.apply(Mark.STAR, true, post, MarkPlace.Device)
        state.answer(MarkSay(), post, MarkPlace.Device)
        assertEquals(0, state.count(post), "a guest's answer is a guest's truth: this server doesn't count such stars")
    }

    @Test fun aNetworkSaysWhetherTheAccountHasSavedThePost() {
        val mastodon = org.rellm.core.federation.MastodonAdapter("a.example", "me")
        fun status(saved: String) = mastodon.post(kotlinx.serialization.json.Json.parseToJsonElement("""{"id":"1","account":{"id":"2","username":"bob","acct":"bob"},"content":"","favourited":false$saved}"""))
        assertEquals(true, status(""","bookmarked":true""")?.viewerStar?.saved)
        assertNull(status("")?.viewerStar?.saved)
        val post = """{"uri":"at://d/app.bsky.feed.post/1","author":{"did":"d","handle":"h"},"record":{"text":""},"viewer":{"bookmarked":true}}"""
        assertEquals(true, org.rellm.core.federation.BlueskyAdapter("me").post(kotlinx.serialization.json.Json.parseToJsonElement(post))?.viewerStar?.saved)
    }
}

class MarkedListTests {
    private fun item(id: String, at: Long) = MarkedItem.named(id, Instant.ofEpochSecond(at))!!

    @Test fun postsAndMediaAreMixedByWhenTheyWereMarked() {
        val posts = listOf(item("a@x.org", 50), item("b@x.org", 10))
        val media = listOf(item("media:m@x.org", 30), item("media:n@x.org", 5))
        assertEquals(listOf("a@x.org", "media:m@x.org", "b@x.org", "media:n@x.org"), MarkedItem.merge(posts, false, media, false).items.map { it.id })
        assertEquals(listOf("a@x.org", "media:m@x.org", "b@x.org"), MarkedItem.merge(posts, true, media, false).items.map { it.id }, "there may be posts from before then, not read yet")
        assertEquals(listOf("media:n@x.org"), MarkedItem.merge(posts, true, media, false).olderMedia.map { it.id }, "a list of media alone has it")
        assertEquals(emptyList(), MarkedItem.merge(posts, false, media, false).olderMedia)
    }

    @Test fun aFileInAPostIsMarkedByThatPostOnlyOnOtherNetworks() {
        val file = FeedMedia(FeedMediaKind.IMAGE, "https://files.example/a.jpg")
        for ((source, isCarried) in listOf(FeedSource(SourceKind.MASTODON, "a.example") to true, FeedSource.BLUESKY to true, rellm to false)) {
            val post = FeedPost("${source.id}/1", "1", source, FeedAuthor("u", source, "U", "@u"), Instant.EPOCH)
            assertEquals(if (isCarried) CarrierPost(post) else null, MediaItem.ofAttachment(file, source, post).carrier)
            assertNull(MediaItem.ofAttachment(file, source).carrier)
        }
    }

    @Test fun anIdThatIsNoneIsLeftOut() {
        assertNull(MarkedItem.named("nonsense", null))
        assertNull(MarkedItem.named("media:1@bluesky", null))
        assertTrue(MarkedItem.named("media:1@x.org", null)!!.isMedia)
    }
}

class StarRpcTests {
    private class Fake(private val answers: Map<String, MessageLite>) : HttpTransport {
        val calls = mutableListOf<Pair<String, ByteArray>>()
        var sentAt: Instant = Instant.MIN
        override suspend fun send(request: HttpRequest): HttpResponse {
            sentAt = Instant.now()
            kotlinx.coroutines.delay(10)
            val method = request.url.substringAfterLast('/')
            val body = request.body
            if (body != null && body.size >= 5) calls += method to body.copyOfRange(5, body.size)
            val reply = GrpcWeb.requestBody(answers[method]?.toByteArray() ?: ByteArray(0))
            val end = GrpcWeb.requestBody("grpc-status: 0\r\n".toByteArray()).also { it[0] = 0x80.toByte() }
            return HttpResponse(200, mapOf("content-type" to "application/grpc-web+proto"), reply + end)
        }
        fun bodies(method: String) = calls.filter { it.first == method }.map { it.second }
    }

    private fun harness(vararg answers: Pair<String, MessageLite>): Pair<Fake, RellmDataSource> {
        val fake = Fake(answers.toMap())
        val rpc = RellmRpc(fake)
        return fake to RellmDataSource(ServerEndpoint("rellm.org")!!, rpc, AccountService(NoStore(), rpc = rpc))
    }

    @Test fun aPostIsDatedFromWhenItWasAskedFor() = runBlocking {
        val (fake, data) = harness("GetPosts" to Posts.GetPostsResponse.newBuilder().addPosts(Posts.Post.newBuilder().setId("p")).build())
        assertFalse(data.post("p")!!.readAt.isAfter(fake.sentAt))
    }

    @Test fun eachMarkHasItsOwnCall() = runBlocking {
        val (fake, data) = harness(
            "StarPost" to Posts.Post.newBuilder().setUnauthenticatedStarCount(2).setAuthenticatedStarCount(3).setCurrentUserStarredAt(stamp(5)).build(),
            "SaveFederatedPost" to Posts.FederatedPostStars.newBuilder().setStarCount(1).setUnauthenticatedStarCount(1).setCurrentUserSavedAt(stamp(5)).build(),
        )
        assertEquals(MarkSay(5, starred = true), data.setMark(Mark.STAR, true, markable("p"), federated = false))
        assertEquals(MarkSay(2, saved = true), data.setMark(Mark.SAVE, true, markable("p", FeedSource(SourceKind.RELLM, "x.org")), federated = true))
        assertEquals("p@x.org", Posts.FederatedPostRequest.parseFrom(fake.bodies("SaveFederatedPost").single()).postId)
        data.setMark(Mark.STAR, false, mediaMarkable("m", "x.org"), federated = true)
        data.setMark(Mark.STAR, false, mediaMarkable("m", "rellm.org"), federated = true)
        assertEquals(listOf("m@x.org", "m"), fake.bodies("UnstarMedia").map { MediaOuterClass.MediaStarRequest.parseFrom(it).mediaId })
    }

    @Test fun postsAndMediaAreAskedAboutApart() = runBlocking {
        val (_, data) = harness(
            "GetFederatedStars" to Posts.GetFederatedStarsResponse.newBuilder().addStars(Posts.FederatedPostStars.newBuilder().setPostId("p@x.org").setStarCount(1)).build(),
            "GetMediaStars" to MediaOuterClass.GetMediaStarsResponse.newBuilder().addStars(MediaOuterClass.MediaStars.newBuilder().setMediaId("m").setStarCount(4)).build(),
        )
        assertEquals(mapOf("p@x.org" to 1, "media:m@rellm.org" to 4), data.stars(listOf("p@x.org", "media:m@rellm.org")).mapValues { it.value.count })
    }

    @Test fun theListOfAnAccountsStarsNamesWhatIsElsewhere() = runBlocking {
        val (_, data) = harness(
            "GetStarredPosts" to Posts.GetStarredPostsResponse.newBuilder()
                .addPosts(Posts.MarkedPost.newBuilder().setPostId("p1").setPost(Posts.Post.newBuilder().setId("p1")).setMarkedAt(stamp(30)))
                .addPosts(Posts.MarkedPost.newBuilder().setPostId("d~r@bluesky").setMarkedAt(stamp(10))).build(),
            "GetStarredMedia" to MediaOuterClass.GetStarredMediaResponse.newBuilder().addMedia(MediaOuterClass.MarkedMedia.newBuilder().setMediaId("m@x.org").setMarkedAt(stamp(20))).build(),
        )
        val (items, hasMore) = data.marked(Mark.STAR, 300)
        assertEquals(listOf("p1@rellm.org", "media:m@x.org", "d~r@bluesky"), items.map { it.id })
        assertNotNull(items[0].post)
        assertEquals("at://d/app.bsky.feed.post/r", items[2].sourceId)
        assertFalse(hasMore)
    }

    @Test fun aPostCarriesItsStarsAndTheReadersMarks() {
        val post = Posts.Post.newBuilder().setId("p").setUnauthenticatedStarCount(1).setAuthenticatedStarCount(2).setCurrentUserSavedAt(stamp(1)).build()
        val read = RellmAdapter(ServerEndpoint("rellm.org")!!).post(post).markable
        assertEquals(Markable("p@rellm.org", rellm, "p", 3, starred = false, saved = true, readAt = read.readAt), read)
    }
}

class NetworkSaveTests {
    private class Net(private val answer: (HttpRequest) -> String?) : HttpTransport {
        val requests = mutableListOf<HttpRequest>()
        override suspend fun send(request: HttpRequest): HttpResponse {
            requests += request
            val body = answer(request)
            return HttpResponse(if (body == null) 404 else 200, mapOf("content-type" to "application/json"), (body ?: "{}").toByteArray())
        }
    }

    @Test fun aStatusOfAnotherInstanceIsBookmarkedByItsIdOnTheAccountsOwn() = runBlocking {
        val net = Net { request ->
            when (request.url.substringBefore('?')) {
                "https://origin.example/api/v1/statuses/77" -> """{"id":"77","uri":"https://origin.example/users/bob/statuses/77"}"""
                "https://a.example/api/v2/search" -> """{"statuses":[{"id":"9001"}]}"""
                "https://a.example/api/v1/statuses/9001/bookmark" -> """{"id":"9001","bookmarked":true}"""
                else -> null
            }
        }
        val accounts = AccountService(NoStore(), mastodonApi = MastodonApi(net))
        accounts.update { it.copy(mastodon = listOf(MastodonAccount(instanceHost = "a.example", username = "ann", accessToken = "t", clientId = "c"))) }
        accounts.setServerSave(true, mastodon("origin.example"), "77", null, "mastodon:a.example:ann")
        assertEquals("https://a.example/api/v1/statuses/9001/bookmark", net.requests.last().url)
    }

    @Test fun aBlueskyPostIsSavedByItsVersionAndTakenOffByItsAddress() = runBlocking {
        val net = Net { if ("getPosts" in it.url) """{"posts":[{"uri":"at://d/app.bsky.feed.post/1","cid":"c1"}]}""" else "" }
        val api = BlueskyApi(net)
        api.setBookmark(true, "at://d/app.bsky.feed.post/1", "pds.example", "j")
        api.setBookmark(false, "at://d/app.bsky.feed.post/1", "pds.example", "j")
        val sent = net.requests.filter { it.method == "POST" }
        assertEquals(listOf("app.bsky.bookmark.createBookmark", "app.bsky.bookmark.deleteBookmark"), sent.map { it.url.substringAfterLast('/') })
        assertEquals(listOf("""{"uri":"at://d/app.bsky.feed.post/1","cid":"c1"}""", """{"uri":"at://d/app.bsky.feed.post/1"}"""), sent.map { it.body!!.toString(Charsets.UTF_8) })
    }
}
