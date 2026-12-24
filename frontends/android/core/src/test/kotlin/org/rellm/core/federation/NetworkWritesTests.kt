package org.rellm.core.federation

import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.BlueskyAccount
import org.rellm.core.accounts.MastodonAccount
import org.rellm.core.accounts.SecretStore
import org.rellm.core.feed.BlueskyFacets
import org.rellm.core.feed.FeedAuthor
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.NetworkWriteException
import org.rellm.core.feed.NetworkWriteProblem
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.editNetworkPost
import org.rellm.core.feed.networkEditAccountId
import org.rellm.core.feed.reply
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue

private class MemoryStore : SecretStore {
    var text: String? = null
    override fun read() = text
    override fun write(value: String?) { text = value }
}

private class Net(private val answer: (HttpRequest) -> String) : HttpTransport {
    val requests = mutableListOf<HttpRequest>()
    override suspend fun send(request: HttpRequest): HttpResponse {
        requests += request
        return HttpResponse(200, mapOf("content-type" to "application/json"), answer(request).toByteArray())
    }
}

class NetworkWritesTests {
    private val uri = "at://did:plc:me/app.bsky.feed.post/3k"
    private val now = Instant.parse("2026-12-20T12:00:00Z")

    private fun service(net: Net) = AccountService(MemoryStore(), mastodonApi = MastodonApi(net), blueskyApi = BlueskyApi(net)).also { s ->
        s.update {
            it.copy(
                mastodon = listOf(MastodonAccount(instanceHost = "a.example", username = "ann", accessToken = "tok", clientId = "cid")),
                bluesky = listOf(BlueskyAccount(did = "did:plc:me", handle = "me.example.com", pdsHost = "pds.example.com", accessJwt = "jwt", refreshJwt = "refresh")),
            )
        }
    }

    private fun post(source: FeedSource, id: String, author: String, handle: String, editedAt: Instant? = null) = FeedPost(
        id = "${source.id}/$id", sourceId = id, source = source, author = FeedAuthor(id = author, source = source, name = author, handle = handle, avatarUrl = null, profile = null),
        createdAt = now.minusSeconds(60), editedAt = editedAt,
    )

    private val mastodonSource = FeedSource(SourceKind.MASTODON, "a.example")

    @Test fun editingIsOfferedOnlyWhereTheNetworkAllowsIt() {
        val book = service(Net { "{}" }).book
        assertEquals("mastodon:a.example:ann", book.networkEditAccountId(post(mastodonSource, "1", "9", "@ann@a.example"), now))
        assertNull(book.networkEditAccountId(post(mastodonSource, "1", "9", "@bob@a.example"), now))
        val mine = post(FeedSource.BLUESKY, uri, "did:plc:me", "@me.example.com")
        assertTrue(book.networkEditAccountId(mine, now) != null)
        assertNull(book.networkEditAccountId(mine, now.plusSeconds(300)), "after five minutes")
        assertNull(book.networkEditAccountId(mine.copy(editedAt = now), now), "a second edit")
    }

    @Test fun aMastodonReplyKeepsTheParentsVisibility() = runBlocking {
        val net = Net { """{"id":"1","visibility":"private"}""" }
        service(net).reply(post(mastodonSource, "1", "9", "@bob@a.example"), "hi", "mastodon:a.example:ann")
        val sent = net.requests.last().body!!.decodeToString()
        assertTrue("visibility=private" in sent && "in_reply_to_id=1" in sent, sent)
    }

    @Test fun aMastodonEditKeepsItsAttachmentsAndRefusesAPoll() = runBlocking {
        val net = Net { """{"id":"1","spoiler_text":"cw","sensitive":true,"media_attachments":[{"id":"5"}]}""" }
        val mine = post(mastodonSource, "1", "9", "@ann@a.example")
        service(net).editNetworkPost(mine, "new", "mastodon:a.example:ann")
        val put = net.requests.last()
        assertEquals("PUT", put.method)
        assertEquals("status=new&spoiler_text=cw&sensitive=true&media_ids%5B%5D=5", put.body!!.decodeToString())

        val polled = Net { """{"id":"1","poll":{"id":"2"}}""" }
        val failure = assertFailsWith<NetworkWriteException> { service(polled).editNetworkPost(mine, "new", "mastodon:a.example:ann") }
        assertEquals(NetworkWriteProblem.HAS_POLL, failure.problem)
        assertEquals(1, polled.requests.size)
    }

    @Test fun aBlueskyEditKeepsTheRecordAndItsMention() = runBlocking {
        val record = """{"${'$'}type":"app.bsky.feed.post","text":"hi @bob","createdAt":"2026-12-20T11:59:00Z","langs":["en"],"embed":{"w":1000},""" +
            """"facets":[{"index":{"byteStart":3,"byteEnd":7},"features":[{"${'$'}type":"app.bsky.richtext.facet#mention","did":"did:plc:bob"}]}]}"""
        val net = Net { request ->
            when {
                "getPosts" in request.url -> """{"posts":[{"cid":"c1","indexedAt":"2026-12-20T11:59:00Z"}]}"""
                "getRecord" in request.url -> """{"cid":"c1","value":$record}"""
                else -> "{}"
            }
        }
        service(net).editNetworkPost(post(FeedSource.BLUESKY, uri, "did:plc:me", "@me.example.com"), "héllo @bob", "bluesky:did:plc:me", { now })
        val sent = net.requests.last().body!!.decodeToString()
        assertTrue(""""swapRecord":"c1"""" in sent && """"langs":["en"]""" in sent && """"embed":{"w":1000}""" in sent, sent)
        assertTrue(""""byteStart":7,"byteEnd":11""" in sent, sent)
    }

    @Test fun aLateBlueskyEditWritesNothing() = runBlocking {
        val net = Net { """{"posts":[{"cid":"c1","indexedAt":"2026-12-20T11:00:00Z"}]}""" }
        val failure = assertFailsWith<NetworkWriteException> {
            service(net).editNetworkPost(post(FeedSource.BLUESKY, uri, "did:plc:me", "@me.example.com"), "x", "bluesky:did:plc:me", { now })
        }
        assertEquals(NetworkWriteProblem.EDIT_WINDOW_CLOSED, failure.problem)
        assertEquals(1, net.requests.size)
    }

    /** Bluesky still shows the version before an edit, or the window closes while the record is read. */
    @Test fun aStaleOrTooSlowBlueskyEditWritesNothing() = runBlocking {
        val cases = listOf(
            Triple("c2", 0L, NetworkWriteProblem.ALREADY_EDITED),
            Triple("c1", 300L, NetworkWriteProblem.EDIT_WINDOW_CLOSED),
        )
        for ((cid, later, expected) in cases) {
            // The first look at the clock is in time; `later` passes while the record is read.
            var at = now
            val net = Net { request ->
                if ("getPosts" in request.url) """{"posts":[{"cid":"c1","indexedAt":"2026-12-20T11:59:00Z"}]}"""
                else """{"cid":"$cid","value":{"text":"a"}}"""
            }
            val failure = assertFailsWith<NetworkWriteException> {
                service(net).editNetworkPost(post(FeedSource.BLUESKY, uri, "did:plc:me", "@me.example.com"), "x", "bluesky:did:plc:me", { at.also { at = it.plusSeconds(later) } })
            }
            assertEquals(expected, failure.problem)
            assertEquals(2, net.requests.size)
        }
    }

    @Test fun linksAndTagsBecomeFacetsAtByteOffsets() {
        val facets = BlueskyFacets.facets("é (https://a.example/x). #tag #1")
        assertEquals(2, facets.size)
        assertEquals(4, facets[0]["index"]["byteStart"].int)
        assertEquals("https://a.example/x", facets[0]["features"][0]["uri"].text)
        assertEquals("tag", facets[1]["features"][0]["tag"].text)
    }

    @Test
    fun appNameFitsMastodonsLimit() {
        assertEquals("Rellm", MastodonApi.appName("Rellm"))
        assertEquals("Rellm", MastodonApi.appName("  "))
        val long = MastodonApi.appName("🪩".repeat(70))
        assertEquals(60, long.codePointCount(0, long.length))
    }
}
