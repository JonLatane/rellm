package org.rellm.core.feed

import kotlinx.coroutines.runBlocking
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.BlueskyAccount
import org.rellm.core.accounts.InMemorySecretStore
import org.rellm.core.accounts.MastodonAccount
import org.rellm.core.federation.BlueskyApi
import org.rellm.core.federation.FakeWeb
import org.rellm.core.federation.MastodonApi
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** One Mastodon status or Bluesky post with its conversation, and when each read was asked for. */
class FederatedPostLoaderTests {
    private val web = FakeWeb()
    private val accounts = AccountService(InMemorySecretStore(), mastodonApi = MastodonApi(web), blueskyApi = BlueskyApi(web))
    private val loader = FederatedPostLoader(accounts)
    private val mastodon = FeedSource(SourceKind.MASTODON, "m.example")

    private fun status(id: String) = """{"id":"$id","account":{"username":"a"},"content":"$id","favourited":false}"""
    private val thread = """{"thread":{"post":{"uri":"at://d/app.bsky.feed.post/1","author":{"handle":"a.b"},"record":{"text":"one"},"viewer":{}}}}"""

    /** Answers after a moment, and remembers when it did. */
    private fun slow(part: String, body: String, answered: MutableList<Instant>) = web.on(part) {
        Thread.sleep(20)
        answered += Instant.now()
        FakeWeb.Reply(200, body)
    }

    private fun signIn() = accounts.update {
        it.copy(
            mastodon = listOf(MastodonAccount(instanceHost = "m.example", username = "a", accessToken = "t", clientId = "c")),
            bluesky = listOf(BlueskyAccount(did = "did:plc:a", handle = "a.bsky.social", pdsHost = "pds.bsky.network", accessJwt = "aj", refreshJwt = "rj")),
        )
    }

    @Test fun aMastodonStatusComesWithItsContext() = runBlocking<Unit> {
        web.answer("/api/v1/statuses/2", status("2"))
        web.answer("/context", """{"ancestors":[${status("1")}],"descendants":[]}""")
        val read = loader.load(mastodon, "2")!!
        assertEquals("2", read.post.sourceId)
        assertEquals(listOf("1"), read.ancestors.map { it.sourceId })
        assertNull(web.requests.first().headers["Authorization"])
        signIn()
        loader.load(mastodon, "2")
        assertEquals("Bearer t", web.requests.last().headers["Authorization"])
    }

    @Test fun thePostAloneNeverAsksForTheConversation() = runBlocking<Unit> {
        web.answer("/api/v1/statuses/2", status("2"))
        assertEquals("2", loader.post(mastodon, "2")!!.sourceId)
        assertTrue(web.urls.none { it.endsWith("/context") })
        web.answer("getPostThread", thread)
        assertEquals("one", loader.post(FeedSource.BLUESKY, "at://d/app.bsky.feed.post/1")!!.content.single().plainText)
        assertTrue(web.urls.last().endsWith("depth=0&parentHeight=0"))
        signIn()
        loader.load(FeedSource.BLUESKY, "at://d/app.bsky.feed.post/1")
        assertTrue(web.urls.last().startsWith("https://pds.bsky.network/"))
        val rellm = FeedSource(SourceKind.RELLM, "rellm.org")
        assertNull(loader.load(rellm, "1"))
        assertNull(loader.post(rellm, "1"))
    }

    /** A star made while a read is on its way must count as newer than what the read says, so a post is as old as the asking. */
    @Test fun aPostSaysWhenItWasAskedForNotWhenTheAnswerArrived() = runBlocking<Unit> {
        signIn()
        val answered = mutableListOf<Instant>()
        slow("/api/v1/statuses/2", status("2"), answered)
        slow("getPostThread", thread, answered)
        slow("timelines/home", "[${status("3")}]", answered)
        slow("bookmarks", "[${status("6")}]", answered)
        slow("getBookmarks", """{"bookmarks":[{"item":{"uri":"at://d/app.bsky.feed.post/7","author":{"handle":"a.b"},"record":{"text":"y"}}}]}""", answered)
        slow("favourites", "[${status("4")}]", answered)
        slow("getTimeline", """{"feed":[{"post":{"uri":"at://d/app.bsky.feed.post/5","author":{"handle":"a.b"},"record":{"text":"x"}}}]}""", answered)
        val rellm = FakeRellm()
        val feed = FeedLoader(accounts, rellm.rpc, "rellm.org")
        val reads: List<suspend () -> FeedPost> = listOf(
            { loader.post(mastodon, "2")!! },
            { loader.post(FeedSource.BLUESKY, "at://d/app.bsky.feed.post/1")!! },
            { feed.page(mastodon, org.rellm.core.FeedMode.RECENT, null).posts.single() },
            { feed.favourites(accounts.book.mastodon.single(), null).posts.single() },
            { feed.page(FeedSource.BLUESKY, org.rellm.core.FeedMode.RECENT, null).posts.single() },
            { feed.bookmarks(accounts.book.mastodon.single(), null).posts.single() },
            { feed.savedPosts(accounts.book.bluesky.single(), null).posts.single() },
        )
        for (read in reads) {
            val post = read()
            assertTrue(post.readAt.isBefore(answered.last()), "read at ${post.readAt}, answered at ${answered.last()}")
        }
    }
}
