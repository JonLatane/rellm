package org.rellm.core.feed

import kotlinx.coroutines.runBlocking
import org.rellm.core.DestinationRefusedException
import org.rellm.core.FeedMode
import org.rellm.core.NetworkException
import org.rellm.core.RpcException
import org.rellm.core.accounts.AccountBook
import org.rellm.core.accounts.AccountError
import org.rellm.core.accounts.AccountException
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.BlueskyAccount
import org.rellm.core.accounts.MastodonAccount
import org.rellm.core.accounts.SecretStore
import org.rellm.core.federation.BlueskyApi
import org.rellm.core.federation.BlueskyException
import org.rellm.core.federation.FakeWeb
import org.rellm.core.federation.MastodonApi
import org.rellm.core.federation.MastodonException
import rellm.Posts
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue

private class Memory : SecretStore {
    private var text: String? = null
    override fun read() = text
    override fun write(value: String?) { text = value }
}

private val RELLM = FeedSource(SourceKind.RELLM, "rellm.org")

class FeedLoaderRellmTests {
    private val server = FakeRellm()
    private val loader = FeedLoader(server.accounts, server.rpc, "rellm.org")
    private val filter = FeedAuthorFilter(
        "rellm.org", "me",
        federated = listOf(FederatedRellmAuthor("RELLM.org", "linked", true), FederatedRellmAuthor("other.org", "far", false), FederatedRellmAuthor("rellm.org", "me", false)),
    )

    private fun posts(vararg ids: Pair<String, Long>, more: Boolean = false) =
        Posts.GetPostsResponse.newBuilder().setHasNextPage(more).apply { ids.forEach { addPosts(protoPost(it.first, it.second)) } }.build()

    private fun requests() = server.bodies("GetPosts").map(Posts.GetPostsRequest::parseFrom)

    @Test fun theListingFollowsTheFeedModeAndTheCursorCountsPages() = runBlocking<Unit> {
        server.answer("GetPosts", posts("a" to 1, more = true))
        assertEquals("1", loader.page(RELLM, FeedMode.RECENT, null).next)
        assertEquals("3", loader.page(RELLM, FeedMode.FOLLOWING, "2").next)
        val popular = loader.page(RELLM, FeedMode.POPULAR, null)
        val (page, pin) = popular.next!!.split("@")
        assertEquals("1", page)
        loader.page(RELLM, FeedMode.POPULAR, popular.next)
        val sent = requests()
        assertEquals(
            listOf(Posts.PostListingType.ALL_ACCESSIBLE_POSTS, Posts.PostListingType.FOLLOWING_POSTS),
            sent.take(2).map { it.listingType },
        )
        assertEquals(Posts.PostListingType.RECENTLY_POPULAR_POSTS, sent[2].listingType)
        // Popular's later pages are cut at the same moment, so they stay one ranking.
        assertEquals(pin.toLong(), sent[2].publishedOrCreatedBefore.seconds)
        assertEquals(sent[2].publishedOrCreatedBefore, sent[3].publishedOrCreatedBefore)
        assertEquals(1, sent[3].page)
    }

    @Test fun aSearchIsTrimmedAndAnInvalidHostIsRefused() = runBlocking<Unit> {
        server.answer("GetPosts", posts())
        assertNull(loader.page(RELLM, FeedMode.RECENT, null, search = "  cats  ").next)
        assertEquals("cats", requests().single().searchText)
        assertFailsWith<RpcException> { loader.page(FeedSource(SourceKind.RELLM, "not a host"), FeedMode.RECENT, null) }
    }

    @Test fun aProfileWithNoLinkedAccountsAsksForTheOwnerAlone() = runBlocking<Unit> {
        server.answer("GetPosts", posts("a" to 1))
        loader.page(RELLM, FeedMode.RECENT, null, filter = FeedAuthorFilter("rellm.org", "me"))
        assertEquals("me", requests().single().authorUserId)
    }

    @Test fun linkedAccountsOnOneServerArePagedSeparatelyAndMergedNewestFirst() = runBlocking<Unit> {
        server.on("GetPosts") { bytes ->
            val request = Posts.GetPostsRequest.parseFrom(bytes)
            if (request.authorUserId == "me") posts("old" to 10, "both" to 30, more = true) else posts("new" to 50, "both" to 30)
        }
        val page = loader.page(RELLM, FeedMode.RECENT, null, filter = filter)
        assertEquals(listOf("new", "both", "old"), page.posts.map { it.sourceId })
        assertEquals("m:1,-", page.next)
        assertEquals(listOf("me"), page.unfinishedAuthors)
        server.answer("GetPosts", posts("older" to 5))
        val last = loader.page(RELLM, FeedMode.RECENT, page.next, filter = filter)
        assertNull(last.next)
        assertEquals(1, requests().last().page)
        assertEquals(3, requests().size, "a finished account isn't asked again")
    }

    @Test fun anAccountThatFailsPassinglyKeepsItsPlaceAndOneThatCannotBeReadIsDropped() = runBlocking<Unit> {
        server.on("GetPosts") { bytes ->
            if (Posts.GetPostsRequest.parseFrom(bytes).authorUserId == "me") posts("a" to 1, more = true) else throw FakeRellm.Refusal(13, "boom")
        }
        assertEquals("m:1,0", loader.page(RELLM, FeedMode.RECENT, null, filter = filter).next)
        server.on("GetPosts") { bytes ->
            if (Posts.GetPostsRequest.parseFrom(bytes).authorUserId == "me") posts("a" to 1) else throw FakeRellm.Refusal(5, "not_found")
        }
        assertNull(loader.page(RELLM, FeedMode.RECENT, null, filter = filter).next)
        server.refuse("GetPosts", 13)
        assertFailsWith<RpcException> { loader.page(RELLM, FeedMode.RECENT, null, filter = filter) }
    }

    @Test fun accountPlacesAreReadBackFromTheCursor() {
        assertEquals(listOf(0, 0), FeedLoader.authorPages(null, 2))
        assertEquals(listOf(3, 3), FeedLoader.authorPages("3", 2))
        assertEquals(listOf(2, null, null), FeedLoader.authorPages("m:2,-", 3))
        assertEquals("65536000", FeedLoader.mastodonMaxId(Instant.ofEpochMilli(1000)))
        assertEquals("0", FeedLoader.mastodonMaxId(Instant.ofEpochMilli(-1000)))
    }

    @Test fun theOwnersHostsAndUnverifiedLinksAreKnown() {
        assertEquals(listOf("me", "linked"), filter.rellmUserIds("rellm.org"))
        assertEquals(listOf("rellm.org", "other.org"), filter.rellmHosts)
        assertTrue(filter.isOwnHost("Rellm.org"))
        assertTrue(filter.isUnverified("Other.org", "far"))
        assertTrue(!filter.isUnverified("rellm.org", "me"), "the person is never flagged")
        assertEquals(setOf("other.org/far", "rellm.org/me"), filter.unverifiedKeys)
    }
}

class FeedLoaderNetworkTests {
    private val web = FakeWeb()
    private val accounts = AccountService(Memory(), mastodonApi = MastodonApi(web), blueskyApi = BlueskyApi(web))
    private val loader = FeedLoader(accounts, FakeRellm().rpc, "rellm.org")
    private val mastodon = FeedSource(SourceKind.MASTODON, "m.example")

    private fun status(id: String, at: String) = """{"id":"$id","created_at":"$at","account":{"username":"a"},"content":"x"}"""
    private fun item(id: String, at: String) = """{"post":{"uri":"at://d/app.bsky.feed.post/$id","author":{"handle":"a.b","did":"d"},"record":{"text":"$id","createdAt":"$at"}}}"""

    private fun signInMastodon() = accounts.update { it.copy(mastodon = listOf(MastodonAccount(instanceHost = "m.example", username = "a", accessToken = "t", clientId = "c"))) }
    private fun signInBluesky() = accounts.update {
        it.copy(bluesky = listOf(BlueskyAccount(did = "did:plc:a", handle = "a.bsky.social", pdsHost = "pds.bsky.network", accessJwt = "aj", refreshJwt = "rj")))
    }

    @Test fun mastodonReadsTheHomeTimelineSignedInAndTheLocalOneAnonymously() = runBlocking<Unit> {
        web.answer("/api/v1/", "[${status("5", "2026-01-02T00:00:00Z")}]")
        assertEquals("5", loader.page(mastodon, FeedMode.RECENT, null).next)
        assertTrue(web.urls.last().contains("timelines/public?limit=20&local=true"))
        signInMastodon()
        loader.page(mastodon, FeedMode.FOLLOWING, "9")
        assertTrue(web.urls.last().contains("timelines/home?limit=20&max_id=9"))
        assertEquals("Bearer t", web.requests.last().headers["Authorization"])
        loader.page(mastodon, FeedMode.POPULAR, null, before = Instant.parse("2027-01-01T00:00:00Z"))
        assertTrue(web.urls.last().endsWith("trends/statuses?limit=20"), "trends take no cutoff")
        loader.page(mastodon, FeedMode.RECENT, null, filter = FeedAuthorFilter(mastodonInstance = "m.example", mastodonAccountId = "7"))
        assertTrue(web.urls.last().contains("accounts/7/statuses"))
        // A search has nothing to ask a timeline.
        val before = web.requests.size
        assertEquals(emptyList(), loader.page(mastodon, FeedMode.RECENT, null, search = "x").posts)
        assertEquals(before, web.requests.size)
    }

    @Test fun aMastodonCutoffStartsAtThatMomentAndDropsWhatIsNewer() = runBlocking<Unit> {
        web.answer("/api/v1/", "[${status("2", "2026-03-01T00:00:00Z")},${status("1", "2026-01-01T00:00:00Z")}]")
        val cut = Instant.parse("2026-02-01T00:00:00Z")
        val page = loader.page(mastodon, FeedMode.RECENT, null, before = cut)
        assertEquals(listOf("1"), page.posts.map { it.sourceId })
        assertTrue(web.urls.last().endsWith("max_id=${FeedLoader.mastodonMaxId(cut)}"))
    }

    @Test fun blueskyReadsWhatsHotAnonymouslyAndTheTimelineSignedIn() = runBlocking<Unit> {
        web.answer("/xrpc/", """{"feed":[${item("1", "2026-01-01T00:00:00Z")}],"cursor":"c"}""")
        assertEquals("c", loader.page(FeedSource.BLUESKY, FeedMode.RECENT, null).next)
        assertTrue(web.urls.last().contains("getFeed?"))
        signInBluesky()
        loader.page(FeedSource.BLUESKY, FeedMode.RECENT, "c")
        assertTrue(web.urls.last().contains("pds.bsky.network/xrpc/app.bsky.feed.getTimeline"))
        loader.page(FeedSource.BLUESKY, FeedMode.POPULAR, null)
        assertTrue(web.urls.last().contains("getFeed?"))
        loader.page(FeedSource.BLUESKY, FeedMode.RECENT, null, filter = FeedAuthorFilter(blueskyActor = "bo.bsky.social"))
        assertTrue(web.urls.last().contains("getAuthorFeed?limit=30&actor=bo.bsky.social"))
    }

    @Test fun aSearchOrACutoffReadsTheWholeNetworkThroughSearch() = runBlocking<Unit> {
        web.answer("searchPosts", """{"posts":[${item("s", "2026-01-01T00:00:00Z")}]}""")
        loader.page(FeedSource.BLUESKY, FeedMode.RECENT, null, search = "cats")
        assertTrue(web.urls.last().contains("q=cats&sort=top"))
        signInBluesky()
        loader.page(FeedSource.BLUESKY, FeedMode.RECENT, null, before = Instant.parse("2026-02-01T00:00:00Z"))
        assertTrue(web.urls.last().contains("q=a&sort=latest") && web.urls.last().contains("pds.bsky.network"))
    }

    @Test fun aCutoffWithNoSearchReadsOnUntilSomethingIsOlderButNotForever() = runBlocking<Unit> {
        signInBluesky()
        val cut = Instant.parse("2026-02-01T00:00:00Z")
        var served = 0
        web.on("getTimeline") {
            served++
            val date = if (served == 3) "2026-01-01T00:00:00Z" else "2026-03-01T00:00:00Z"
            FakeWeb.Reply(200, """{"feed":[${item("p$served", date)}],"cursor":"c$served"}""")
        }
        val page = loader.page(FeedSource.BLUESKY, FeedMode.FOLLOWING, null, before = cut)
        assertEquals(listOf("p3"), page.posts.map { it.content.single().plainText })
        assertEquals("c3", page.next)
        served = 100
        val nothing = loader.page(FeedSource.BLUESKY, FeedMode.FOLLOWING, null, before = cut)
        assertEquals(emptyList(), nothing.posts)
        assertEquals(100 + FeedLoader.MAX_CUTOFF_PAGES, served)
        assertEquals("c$served", nothing.next)
    }

    @Test fun theAccountsOwnLikesAndFavouritesArePages() = runBlocking<Unit> {
        signInMastodon()
        signInBluesky()
        web.answer("favourites", "[${status("5", "2026-01-02T00:00:00Z")}]")
        val favourite = loader.favourites(accounts.book.mastodon.single(), null).posts.single()
        assertTrue(favourite.viewerStar!!.starred)
        web.answer("getActorLikes", """{"feed":[${item("l", "2026-01-01T00:00:00Z")}],"cursor":"n"}""")
        assertEquals("n", loader.likes(accounts.book.bluesky.single(), null).next)
    }

    @Test fun onlyTheSourcesThatAreOnAreRead() {
        val book = AccountBook(
            extraServers = listOf("b.example", "c.example"),
            pausedSources = listOf(FeedSource(SourceKind.RELLM, "c.example").id, FeedSource(SourceKind.RELLM, "rellm.org").id),
            mastodon = listOf(MastodonAccount(instanceHost = "m.example", username = "a", accessToken = "t", clientId = "c")),
            browsedMastodon = listOf("m.example", "n.example"),
            browsedBluesky = "public.api.bsky.app",
        )
        fun ids(mode: FeedMode, filter: FeedAuthorFilter? = null, b: AccountBook = book) = FeedLoader.sources(b, "rellm.org", mode, filter).map { it.kind to it.host }
        assertEquals(
            listOf(SourceKind.RELLM to "rellm.org", SourceKind.RELLM to "b.example", SourceKind.MASTODON to "m.example", SourceKind.MASTODON to "n.example", SourceKind.BLUESKY to FeedSource.BLUESKY.host),
            ids(FeedMode.RECENT),
        )
        // Following needs a sign-in on each Rellm server, and anonymous networks have none.
        assertEquals(listOf(SourceKind.MASTODON to "m.example"), ids(FeedMode.FOLLOWING))
        val profile = FeedAuthorFilter(
            "rellm.org", "me", "m.example", "7", "a.bsky.social",
            listOf(FederatedRellmAuthor("192.168.1.2", "x", true), FederatedRellmAuthor("pub.example.org", "y", true)),
        )
        assertEquals(
            listOf(SourceKind.RELLM to "rellm.org", SourceKind.RELLM to "pub.example.org", SourceKind.MASTODON to "m.example", SourceKind.BLUESKY to FeedSource.BLUESKY.host),
            ids(FeedMode.RECENT, profile),
        )
    }

    @Test fun aFailedSourceSaysWhy() {
        val cases = listOf(
            DestinationRefusedException() to "Private address: add it to read it",
            MastodonException(MastodonException.Kind.HTTP, 403) to "Not allowed. Disconnect and reconnect this Mastodon account to grant it permission.",
            RpcException(13, "boom") to "Server error",
            RpcException(16, "invalid_auth_token") to "Sign in again",
            AccountException(AccountError.SESSION_ENDED) to "Sign in again",
            MastodonException(MastodonException.Kind.UNAUTHORIZED, 401) to "Sign in again",
            BlueskyException(BlueskyException.Kind.EXPIRED_TOKEN) to "Sign in again",
            NetworkException("down") to "Offline",
            IllegalStateException() to "Couldn't load",
        )
        cases.forEach { assertEquals(it.second, FeedFailure.message(it.first), it.first.toString()) }
    }
}
