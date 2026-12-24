package org.rellm.core.accounts

import org.rellm.core.feed.FeedAuthor
import org.rellm.core.feed.FeedPager
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse

/** Switching accounts on one server changes how that server is read, and no other: what every feed compares to decide what to reload. */
class PerServerReloadTests {
    private val a = FeedSource(SourceKind.RELLM, "a.example")
    private val b = FeedSource(SourceKind.RELLM, "b.example")
    private val m = FeedSource(SourceKind.MASTODON, "m.example")

    private fun rellm(host: String, id: String, enabled: Boolean = true) =
        RellmAccount(host = host, userId = id, username = id, refreshToken = "t", enabled = enabled)

    private val book = AccountBook(
        rellm = listOf(rellm("a.example", "1"), rellm("a.example", "2", enabled = false), rellm("b.example", "3")),
        mastodon = listOf(MastodonAccount(instanceHost = "m.example", username = "x", accessToken = "t", clientId = "c")),
    )

    private fun changed(before: AccountBook, after: AccountBook): List<FeedSource> =
        listOf(a, b, m, FeedSource.BLUESKY).filter { before.context(it) != after.context(it) }

    @Test fun switchingOrDisablingAnAccountChangesItsServerOnly() {
        assertEquals(listOf(a), changed(book, book.withEnabled(true, "rellm:a.example:2")))
        assertEquals(listOf(b), changed(book, book.withEnabled(false, "rellm:b.example:3")))
        assertEquals(listOf(m), changed(book, book.withEnabled(false, "mastodon:m.example:x")))
    }

    @Test fun reorderingAccountsOrRefreshingATokenChangesNothing() {
        val after = book.copy(rellm = listOf(book.rellm[1].copy(refreshToken = "new"), book.rellm[0], book.rellm[2]))
        assertEquals(emptyList(), changed(book, after))
    }

    @Test fun resyncKeepsTheOtherSourcesPosts() {
        fun post(source: FeedSource, id: String, at: Long) =
            FeedPost("${source.id}/$id", id, source, FeedAuthor("u", source, "u", "@u", null), Instant.ofEpochSecond(at))
        val pager = FeedPager(listOf(a, b))
        pager.land(a, listOf(post(a, "1", 100)), null)
        pager.land(b, listOf(post(b, "2", 90)), null)

        pager.resync(listOf(a, b), setOf(a))
        assertFalse(pager.hasStarted(a))
        assertEquals(listOf("2"), pager.safe().map { it.sourceId }, "the reset source neither keeps its posts nor blanks the others")

        pager.land(a, listOf(post(a, "3", 95)), null)
        assertEquals(listOf("3", "2"), pager.safe().map { it.sourceId })

        pager.resync(listOf(a), emptySet())
        assertEquals(listOf("3"), pager.safe().map { it.sourceId }, "a source no longer listed is dropped")
    }
}
