package org.rellm.core.accounts

import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.federation.BlueskyApi
import org.rellm.core.federation.BlueskyException
import org.rellm.core.federation.MastodonApi
import org.rellm.core.feed.FeedAuthor
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull

private class MemoryStore : SecretStore {
    var text: String? = null
    override fun read() = text
    override fun write(value: String?) { text = value }
}

private fun federatedPost(source: FeedSource, id: String, permalink: String? = null) = FeedPost(
    id = "${source.id}/$id", sourceId = id, source = source,
    author = FeedAuthor(id = "u", source = source, name = "u", handle = "@u", avatarUrl = null, profile = null),
    createdAt = Instant.ofEpochSecond(1), permalink = permalink,
)

private class Recorder(private val answer: (HttpRequest) -> Pair<Int, String>) : HttpTransport {
    val requests = mutableListOf<HttpRequest>()
    override suspend fun send(request: HttpRequest): HttpResponse {
        requests += request
        val (status, body) = answer(request)
        return HttpResponse(status, mapOf("content-type" to "application/json"), body.toByteArray())
    }
}

class MastodonServerStarTests {
    private fun service(net: Recorder, vararg instances: String) = AccountService(MemoryStore(), mastodonApi = MastodonApi(net), blueskyApi = BlueskyApi(net)).also { s ->
        s.update { it.copy(mastodon = instances.map { host -> MastodonAccount(instanceHost = host, username = "ann", accessToken = "tok-$host", clientId = "cid") }) }
    }

    @Test fun aPostOnTheAccountsOwnInstanceIsFavouritedByItsId() = runBlocking {
        val net = Recorder { 200 to """{"id":"109","favourites_count":5}""" }
        val accounts = service(net, "a.example")
        val post = federatedPost(FeedSource(SourceKind.MASTODON, "a.example"), "109")
        val accountId = accounts.book.serverStarAccountId(post.source)
        assertEquals("mastodon:a.example:ann", accountId)

        assertEquals(ServerStarResult.Mastodon(5), accounts.setServerStar(true, post, accountId!!))
        assertEquals(1, net.requests.size)
        assertEquals("POST", net.requests[0].method)
        assertEquals("https://a.example/api/v1/statuses/109/favourite", net.requests[0].url)
        assertEquals("Bearer tok-a.example", net.requests[0].headers["Authorization"])

        accounts.setServerStar(false, post, accountId)
        assertEquals("https://a.example/api/v1/statuses/109/unfavourite", net.requests[1].url)
    }

    @Test fun anAccountOnThePostsInstanceIsPreferred() {
        val accounts = service(Recorder { 200 to "{}" }, "a.example", "b.example")
        assertEquals("mastodon:b.example:ann", accounts.book.serverStarAccountId(FeedSource(SourceKind.MASTODON, "B.example")))
        assertEquals("mastodon:a.example:ann", accounts.book.serverStarAccountId(FeedSource(SourceKind.MASTODON, "c.example")), "else the first")
        assertNull(accounts.book.serverStarAccountId(FeedSource(SourceKind.RELLM, "a.example")))
    }

    @Test fun aPostSeenThroughAnotherInstanceIsLookedUpOnTheAccountsOwn() = runBlocking {
        val net = Recorder { request ->
            when {
                request.url.startsWith("https://origin.example/api/v1/statuses/77") -> 200 to """{"id":"77","uri":"https://origin.example/users/bob/statuses/77"}"""
                request.url.startsWith("https://a.example/api/v2/search") -> 200 to """{"statuses":[{"id":"9001"}]}"""
                request.url == "https://a.example/api/v1/statuses/9001/favourite" -> 200 to """{"id":"9001","favourites_count":2}"""
                else -> 404 to "{}"
            }
        }
        val accounts = service(net, "a.example")
        val post = federatedPost(FeedSource(SourceKind.MASTODON, "origin.example"), "77")
        assertEquals(ServerStarResult.Mastodon(2), accounts.setServerStar(true, post, "mastodon:a.example:ann"))
        val search = net.requests.first { it.url.startsWith("https://a.example/api/v2/search") }
        assertEquals("https://origin.example/users/bob/statuses/77", java.net.URLDecoder.decode(search.url.substringAfter("q=").substringBefore("&"), "UTF-8"))
        assertEquals("Bearer tok-a.example", search.headers["Authorization"])
    }

    @Test fun aPostTheInstanceCantFindFailsAsNotFound() = runBlocking {
        val net = Recorder { request -> if (request.url.contains("/api/v2/search")) 200 to """{"statuses":[]}""" else 200 to """{"id":"77","uri":"https://origin.example/s/77"}""" }
        val accounts = service(net, "a.example")
        val post = federatedPost(FeedSource(SourceKind.MASTODON, "origin.example"), "77")
        assertEquals(404, assertFailsWith<org.rellm.core.federation.MastodonException> { accounts.setServerStar(true, post, "mastodon:a.example:ann") }.status)
    }
}

class BlueskyServerStarTests {
    private val uri = "at://did:plc:author/app.bsky.feed.post/3k"

    private fun service(net: Recorder) = AccountService(MemoryStore(), mastodonApi = MastodonApi(net), blueskyApi = BlueskyApi(net)).also { s ->
        s.update {
            it.copy(bluesky = listOf(BlueskyAccount(did = "did:plc:me", handle = "me.example.com", pdsHost = "pds.example.com", accessJwt = "jwt", refreshJwt = "refresh")))
        }
    }

    @Test fun aLikeCreatesTheRecordNamingThePostsVersion() = runBlocking {
        val net = Recorder { request ->
            when {
                request.url.contains("app.bsky.feed.getPosts") -> 200 to """{"posts":[{"uri":"$uri","cid":"cid-post"}]}"""
                request.url.endsWith("com.atproto.repo.createRecord") -> 200 to """{"uri":"at://did:plc:me/app.bsky.feed.like/abc"}"""
                else -> 404 to "{}"
            }
        }
        val accounts = service(net)
        val post = federatedPost(FeedSource(SourceKind.BLUESKY, "bsky.app"), uri)
        assertEquals("bluesky:did:plc:me", accounts.book.serverStarAccountId(post.source))
        val result = accounts.setServerStar(true, post, "bluesky:did:plc:me")
        assertEquals(ServerStarResult.BlueskyLiked("at://did:plc:me/app.bsky.feed.like/abc"), result)
        val create = String(net.requests.last().body!!)
        assert(create.contains("\"collection\":\"app.bsky.feed.like\"") && create.contains("\"cid\":\"cid-post\"") && create.contains(uri)) { create }
    }

    @Test fun anUnlikeDeletesOnlyTheRecordsStillLikingThisPostAndNamesTheirVersion() = runBlocking {
        val likeUri = "at://did:plc:me/app.bsky.feed.like/abc"
        val net = Recorder { request ->
            when {
                request.url.contains("app.bsky.feed.getPosts") -> 200 to """{"posts":[{"uri":"$uri","cid":"cid-post","viewer":{"like":"$likeUri"}}]}"""
                request.url.contains("com.atproto.repo.getRecord") -> 200 to """{"cid":"cid-like","value":{"subject":{"uri":"$uri"}}}"""
                request.url.endsWith("com.atproto.repo.deleteRecord") -> 200 to "{}"
                else -> 404 to "{}"
            }
        }
        val accounts = service(net)
        val post = federatedPost(FeedSource(SourceKind.BLUESKY, "bsky.app"), uri)
        assertEquals(ServerStarResult.BlueskyUnliked, accounts.setServerStar(false, post, "bluesky:did:plc:me"))
        val delete = String(net.requests.last().body!!)
        assert(delete.contains("\"rkey\":\"abc\"") && delete.contains("\"swapRecord\":\"cid-like\"")) { delete }
    }

    @Test fun aLikeRecordOfAnotherPostIsNeverDeleted() = runBlocking {
        val net = Recorder { request ->
            when {
                request.url.contains("app.bsky.feed.getPosts") -> 200 to """{"posts":[{"uri":"$uri","cid":"cid-post","viewer":{"like":"at://did:plc:me/app.bsky.feed.like/abc"}}]}"""
                request.url.contains("com.atproto.repo.getRecord") -> 200 to """{"cid":"cid-like","value":{"subject":{"uri":"at://other/post"}}}"""
                else -> 404 to "{}"
            }
        }
        val accounts = service(net)
        val post = federatedPost(FeedSource(SourceKind.BLUESKY, "bsky.app"), uri)
        accounts.setServerStar(false, post, "bluesky:did:plc:me")
        assertEquals(false, net.requests.any { it.url.endsWith("deleteRecord") })
    }

    @Test fun aReplacedRecordIsReadAgainOnceAndAGoneOneIsLeftAlone() = runBlocking {
        val likeUri = "at://did:plc:me/app.bsky.feed.like/abc"
        var reads = 0
        var deletes = 0
        val net = Recorder { request ->
            when {
                request.url.contains("app.bsky.feed.getPosts") -> 200 to """{"posts":[{"uri":"$uri","cid":"cid-post","viewer":{"like":"$likeUri"}}]}"""
                request.url.contains("com.atproto.repo.getRecord") -> { reads++; 200 to """{"cid":"cid-$reads","value":{"subject":{"uri":"$uri"}}}""" }
                request.url.endsWith("com.atproto.repo.deleteRecord") -> { deletes++; if (deletes == 1) 400 to """{"error":"InvalidSwap"}""" else 200 to "{}" }
                else -> 404 to "{}"
            }
        }
        val accounts = service(net)
        val post = federatedPost(FeedSource(SourceKind.BLUESKY, "bsky.app"), uri)
        assertEquals(ServerStarResult.BlueskyUnliked, accounts.setServerStar(false, post, "bluesky:did:plc:me"))
        assertEquals(2, deletes)
        assert(String(net.requests.last().body!!).contains("\"swapRecord\":\"cid-2\""))
    }

    @Test fun aRecordWithNoVersionFailsTheUnlikeWithNothingRemoved() = runBlocking {
        val net = Recorder { request ->
            when {
                request.url.contains("app.bsky.feed.getPosts") -> 200 to """{"posts":[{"uri":"$uri","cid":"cid-post","viewer":{"like":"at://did:plc:me/app.bsky.feed.like/abc"}}]}"""
                request.url.contains("com.atproto.repo.getRecord") -> 200 to """{"value":{"subject":{"uri":"$uri"}}}"""
                else -> 404 to "{}"
            }
        }
        val accounts = service(net)
        val post = federatedPost(FeedSource(SourceKind.BLUESKY, "bsky.app"), uri)
        assertFailsWith<BlueskyException> { accounts.setServerStar(false, post, "bluesky:did:plc:me") }
        assertEquals(false, net.requests.any { it.url.endsWith("deleteRecord") })
    }

    @Test fun likingAPostAlreadyLikedChangesNothing() = runBlocking {
        val likeUri = "at://did:plc:me/app.bsky.feed.like/abc"
        val net = Recorder { request ->
            when {
                request.url.contains("app.bsky.feed.getPosts") -> 200 to """{"posts":[{"uri":"$uri","cid":"cid-post","viewer":{"like":"$likeUri"}}]}"""
                request.url.contains("com.atproto.repo.getRecord") -> 200 to """{"cid":"cid-like","value":{"subject":{"uri":"$uri"}}}"""
                else -> 404 to "{}"
            }
        }
        val accounts = service(net)
        val post = federatedPost(FeedSource(SourceKind.BLUESKY, "bsky.app"), uri)
        assertEquals(ServerStarResult.Unchanged, accounts.setServerStar(true, post, "bluesky:did:plc:me"))
    }
}
