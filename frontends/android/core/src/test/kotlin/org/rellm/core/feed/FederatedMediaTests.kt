package org.rellm.core.feed

import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.RellmRpc
import org.rellm.core.accounts.AccountBook
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.MastodonAccount
import org.rellm.core.accounts.SecretStore
import org.rellm.core.content.RichBlock
import org.rellm.core.content.RichInline
import org.rellm.core.federation.BlueskyApi
import org.rellm.core.federation.MastodonApi
import org.rellm.core.federation.MastodonException
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** The iOS `FederatedMediaTests`, rule for rule. */
class FederatedMediaTests {
    private val instance = FeedSource(SourceKind.MASTODON, "m.example")

    private fun post(id: String, media: List<FeedMedia>, sensitive: Boolean = false, text: String = "Hello  there") = FeedPost(
        id = "${instance.id}/$id", sourceId = id, source = instance,
        author = FeedAuthor("7", instance, "Ann :cat:", "@ann@m.example", emoji = mapOf("cat" to "https://m.example/cat.png")),
        createdAt = Instant.ofEpochSecond(100), content = listOf(RichBlock.Paragraph(listOf(RichInline.Text(text)))), sensitive = sensitive, media = media,
    )

    private fun media(kind: FeedMediaKind, name: String, alt: String = "", looping: Boolean = false) =
        FeedMedia(kind, "https://files.example/$name", alt = alt, isLooping = looping)

    // Sources

    private fun book() = AccountBook(
        mastodon = listOf(MastodonAccount(instanceHost = "m.example", username = "ann", accessToken = "t", clientId = "c")),
        browsedMastodon = listOf("n.example", "m.example"), browsedBluesky = "public.api.bsky.app",
    )

    @Test fun videoAndImagesReadEveryNetworkAndAudioOnlyMastodon() {
        fun hosts(kind: MediaKind?) = FeedLoader.mediaSources(book(), "rellm.org", kind).map { it.id }
        assertEquals(listOf("mastodon:m.example", "mastodon:n.example", "bluesky:bsky.app"), hosts(MediaKind.VIDEO))
        assertEquals(listOf("mastodon:m.example", "mastodon:n.example"), hosts(MediaKind.AUDIO))
        assertEquals(hosts(MediaKind.VIDEO), hosts(MediaKind.IMAGE))
        assertEquals(emptyList(), hosts(null))
    }

    // Items

    @Test fun itemsAreThePostsOwnAttachmentsOfTheKind() {
        val posts = listOf(
            post("1", listOf(media(FeedMediaKind.IMAGE, "a.png"), media(FeedMediaKind.VIDEO, "b.mp4", "A boat"), media(FeedMediaKind.VIDEO, "c.mp4", looping = true))),
            post("2", listOf(media(FeedMediaKind.VIDEO, "d.mp4")), sensitive = true),
            post("3", listOf(media(FeedMediaKind.AUDIO, "e.mp3"))),
        )
        val videos = FederatedMedia.items(posts, MediaKind.VIDEO)
        assertEquals(listOf("A boat", "Hello there"), videos.map { it.title }, "its description, else the post's text; nothing sensitive")
        assertEquals(listOf<String?>("1", "1"), videos.map { it.postId })
        assertEquals("Ann", videos[0].authorName)
        assertEquals("7", videos[0].author?.id)
        assertEquals(Instant.ofEpochSecond(100), videos[0].createdAt)
        assertTrue(videos.all { it.isExternal && PlaybackQueue.accepts(it) }, "a GIF is a video like any other here")
        assertEquals(listOf<String?>("3"), FederatedMedia.items(posts, MediaKind.AUDIO).map { it.postId })
        assertEquals(listOf<String?>("https://files.example/a.png"), FederatedMedia.items(posts, MediaKind.IMAGE).map { it.viewUrl })
    }

    @Test fun aLongTextIsCutAndNoTextLeavesItUntitled() {
        assertEquals("a".repeat(90) + "…", FederatedMedia.title(post("1", emptyList(), text = "a".repeat(95))))
        assertEquals("😀".repeat(90) + "…", FederatedMedia.title(post("1", emptyList(), text = "😀".repeat(95))))
        assertEquals("Untitled video", FederatedMedia.items(listOf(post("1", listOf(media(FeedMediaKind.VIDEO, "a.mp4")), text = " ")), MediaKind.VIDEO).first().title)
        assertEquals("Spoilers", FederatedMedia.title(post("1", emptyList()).copy(contentWarning = "Spoilers")))
    }

    @Test fun aHashtagIsTheFirstWord() {
        assertEquals("hiphop", FederatedMedia.hashtag("  #hip-hop beats"))
        assertEquals("猫_1", FederatedMedia.hashtag("猫_1"))
        assertEquals("हिन्दी", FederatedMedia.hashtag("हिन्दी"))
        assertNull(FederatedMedia.hashtag("!!! x"))
        assertNull(FederatedMedia.hashtag(""))
    }

    // Reading on

    private fun page(videos: Int, index: Int, next: String?) =
        FeedLoader.Page(listOf(post("p$index", (0 until videos).map { media(FeedMediaKind.VIDEO, "$index-$it.mp4") })), next)

    @Test fun itReadsOnUntilThereIsEnough() = runBlocking {
        val asked = mutableListOf<String?>()
        val result = FederatedMedia.collect(MediaKind.VIDEO, "start") { asked += it; page(5, asked.size, "c${asked.size}") }
        assertEquals(listOf<String?>("start", "c1", "c2"), asked)
        assertEquals(15, result.items.size)
        assertEquals("c3", result.next)
    }

    @Test fun itStopsAtTheEndAfterEnoughPagesAndWhenTimeIsUp() = runBlocking {
        val ended = FederatedMedia.collect(MediaKind.VIDEO, null) { page(1, 1, null) }
        assertEquals(1, ended.items.size)
        assertNull(ended.next)

        var asked = 0
        val sparse = FederatedMedia.collect(MediaKind.VIDEO, null) { asked++; page(0, asked, "c$asked") }
        assertEquals(FederatedMedia.MAX_PAGES, asked)
        assertEquals("c5", sparse.next, "nothing found is no end: the next load goes on from there")

        asked = 0
        var clock = 0L
        FederatedMedia.collect(MediaKind.VIDEO, null, now = { clock }) { asked++; clock += 6_000; page(0, asked, "c") }
        assertEquals(2, asked)
    }

    @Test fun aFailureKeepsWhatWasFoundAndAsksForThatPageAgain() = runBlocking {
        val failure = MastodonException(MastodonException.Kind.HTTP, 500)
        var asked = 0
        val result = FederatedMedia.collect(MediaKind.VIDEO, null) { asked++; if (asked == 2) throw failure; page(1, asked, "c$asked") }
        assertEquals(1, result.items.size)
        assertEquals("c1", result.next)
        assertFailsWith<MastodonException> { FederatedMedia.collect(MediaKind.VIDEO, null) { throw failure } }
        Unit
    }

    // Requests

    private class Store : SecretStore {
        private var text: String? = null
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

    private fun loader(net: Net) = FeedLoader(AccountService(Store(), mastodonApi = MastodonApi(net), blueskyApi = BlueskyApi(net)), RellmRpc(net), "rellm.org")

    @Test fun mastodonIsAskedForPostsWithMediaOrAHashtag() = runBlocking {
        val body = """[{"id":"9","created_at":"2026-03-01T00:00:00Z","account":{"id":"1","username":"a"},"content":"<p>x</p>","media_attachments":[{"id":"5","type":"audio","url":"https://m.example/a.mp3"}]}]"""
        val net = Net { if ("max_id" in it.url) "[]" else body }
        val loader = loader(net)
        val found = loader.mediaPage(instance, MediaKind.AUDIO, null, "")
        assertEquals(listOf("x"), found.items.map { it.title })
        assertNull(found.next, "the empty page after it is the end")
        assertEquals("https://m.example/api/v1/timelines/public?limit=40&local=true&only_media=true", net.requests[0].url)

        loader.mediaPage(instance, MediaKind.AUDIO, "20", "jazz trio")
        assertEquals("https://m.example/api/v1/timelines/tag/jazz?limit=40&only_media=true&max_id=20", net.requests[2].url)

        assertTrue(loader.mediaPage(instance, MediaKind.AUDIO, null, "!!!").items.isEmpty())
        assertEquals(3, net.requests.size)
    }

    @Test fun blueskyReadsWhatsHotOrSearches() = runBlocking {
        val net = Net { """{"feed":[],"posts":[]}""" }
        val loader = loader(net)
        loader.mediaPage(FeedSource.BLUESKY, MediaKind.VIDEO, null, " ")
        assertTrue("/xrpc/app.bsky.feed.getFeed?" in net.requests[0].url)
        loader.mediaPage(FeedSource.BLUESKY, MediaKind.VIDEO, null, "boats")
        assertTrue("/xrpc/app.bsky.feed.searchPosts?" in net.requests[1].url && "sort=top" in net.requests[1].url)
    }

    // The merged list

    @Test fun theListKeepsEachSourcesCursorAndShowsAFileOnce() {
        val other = FeedSource(SourceKind.MASTODON, "n.example")
        val video = FederatedMedia.items(listOf(post("1", listOf(media(FeedMediaKind.VIDEO, "a.mp4")))), MediaKind.VIDEO)
        val state = MediaFeedState()
        state.reset(listOf(instance, other))
        state.record(video + video, "c1", instance)
        state.record(video, null as String?, other)
        assertEquals(1, state.items.size)
        assertEquals("c1", state.cursor(instance))
        assertEquals(listOf(instance), state.pending)
        state.resync(listOf(instance, other), setOf(instance))
        assertNull(state.cursor(instance))
    }

    @Test fun theBarCountsAndHidesMedia() {
        val video = FederatedMedia.items(listOf(post("1", listOf(media(FeedMediaKind.VIDEO, "a.mp4")))), MediaKind.VIDEO)[0]
        val bar = Countabilibar()
        assertEquals(mapOf(CountKind.VIDEO to 1), bar.counts(listOfNotNull(video.countable()), listOf(instance)).first().kinds)
        assertTrue(bar.toggle(video.author!!).isHidden(video))
        val unnamed = video.copy(author = null)
        assertFalse(bar.isHidden(unnamed))
        assertTrue(bar.toggle(instance).isHidden(unnamed))
    }
}
