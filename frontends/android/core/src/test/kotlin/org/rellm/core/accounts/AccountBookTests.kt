package org.rellm.core.accounts

import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun rellm(user: String, host: String = "main.example", enabled: Boolean = true, needsPassword: Boolean = false) =
    RellmAccount(host = host, userId = user, username = user, refreshToken = "r", enabled = enabled, needsPassword = needsPassword)

private fun mastodon(name: String, host: String = "m.example", enabled: Boolean = true, needsReauth: Boolean = false) =
    MastodonAccount(instanceHost = host, username = name, accessToken = "t", clientId = "c", enabled = enabled, needsReauth = needsReauth)

private fun bluesky(did: String, enabled: Boolean = true, needsReauth: Boolean = false) =
    BlueskyAccount(did = did, handle = "$did.bsky.social", pdsHost = "pds.bsky.network", accessJwt = "a", refreshJwt = "r", enabled = enabled, needsReauth = needsReauth)

class AccountBookTests {
    private val main = "main.example"

    @Test fun serverChipsPutTheAppsOwnServerFirstAndKeepTheReadersOrder() {
        val book = AccountBook(
            extraServers = listOf("b.example", "c.example"), browsedMastodon = listOf("m.example"), browsedBluesky = "public.api.bsky.app",
            serverOrder = listOf("bluesky", "rellm:c.example", "rellm:main.example", "bluesky", "rellm:gone.example"),
        )
        val keys = book.serverChips(main).map { it.key }
        assertEquals(listOf("rellm:main.example", "bluesky", "rellm:c.example", "rellm:b.example", "mastodon:m.example"), keys)
        assertEquals(keys, AccountBook(serverOrder = keys, extraServers = book.extraServers, browsedMastodon = book.browsedMastodon, browsedBluesky = "x").serverChips(main).map { it.key })
    }

    @Test fun serversMoveButNeverAheadOfTheAppsOwn() {
        val book = AccountBook(extraServers = listOf("b.example", "c.example"))
        fun order(b: AccountBook?) = b?.serverChips(main)?.map { it.key.removePrefix("rellm:").substringBefore('.') }
        assertEquals(listOf("main", "c", "b"), order(book.movingServer("rellm:c.example", -1, main)))
        assertNull(book.movingServer("rellm:b.example", -1, main))
        assertNull(book.movingServer("rellm:main.example", 1, main))
        assertNull(book.movingServer("rellm:c.example", 1, main))
        assertNull(book.movingServer("rellm:nope", 1, main))
        assertEquals(listOf("main", "c", "b"), order(book.movingServerOnto("rellm:c.example", "rellm:b.example", main)))
        assertEquals(listOf("main", "c", "b"), order(book.movingServerOnto("rellm:c.example", "rellm:main.example", main)), "onto the fixed one lands just after it")
        assertNull(book.movingServerOnto("rellm:main.example", "rellm:b.example", main))
        assertNull(book.movingServerOnto("rellm:b.example", "rellm:b.example", main))
        assertNull(book.movingServerOnto("rellm:b.example", "rellm:nope", main))
        assertNull(book.movingServerOnto("rellm:nope", "rellm:b.example", main))
    }

    @Test fun accountRowsFollowTheReadersOrderAndMove() {
        val a = rellm("a")
        val m = mastodon("m")
        val b = bluesky("did:plc:b")
        val book = AccountBook(rellm = listOf(a), mastodon = listOf(m), bluesky = listOf(b), accountOrder = listOf(b.id, "gone", a.id, b.id))
        assertEquals(listOf(b.id, a.id, m.id), book.accountRows.map { it.key })
        assertEquals(listOf(a.id, b.id, m.id), book.movingAccount(a.id, -1)!!.accountRows.map { it.key })
        assertNull(book.movingAccount(b.id, -1))
        assertNull(book.movingAccount(m.id, 1))
        assertNull(book.movingAccount("nope", 1))
        assertEquals(listOf(m.id, b.id, a.id), book.movingAccountOnto(m.id, b.id)!!.accountRows.map { it.key })
        assertNull(book.movingAccountOnto(m.id, m.id))
        assertNull(book.movingAccountOnto("nope", m.id))
        assertNull(book.movingAccountOnto(m.id, "nope"))
        assertTrue(AccountBook.canMove(0, 1, 2, firstFixed = false))
        assertFalse(AccountBook.canMove(0, 1, 2, firstFixed = true))
    }

    @Test fun theAccountsButtonShowsOnlyThoseOnAndSignedIn() {
        val book = AccountBook(
            rellm = listOf(rellm("on"), rellm("off", enabled = false), rellm("expired", "b.example", needsPassword = true)),
            mastodon = listOf(mastodon("on"), mastodon("reauth", "n.example", needsReauth = true)),
            bluesky = listOf(bluesky("did:plc:on"), bluesky("did:plc:off", enabled = false)),
        )
        assertEquals(listOf(book.rellm[0].id, book.mastodon[0].id, book.bluesky[0].id), book.menuAccounts.map { it.key })
        assertFalse(book.isEmpty)
        assertTrue(AccountBook().isEmpty)
        assertEquals(3, book.rellm.size)
        assertEquals(2, book.rellmAccounts(main).size)
    }

    @Test fun anAccountsSourceIsItsServerOrNetwork() {
        val a = rellm("a")
        val m = mastodon("m")
        val b = bluesky("did:plc:b")
        val book = AccountBook(rellm = listOf(a), mastodon = listOf(m), bluesky = listOf(b))
        assertEquals(FeedSource(SourceKind.RELLM, main), book.sourceOfAccount(a.id))
        assertEquals(FeedSource(SourceKind.MASTODON, "m.example"), book.sourceOfAccount(m.id))
        assertEquals(FeedSource.BLUESKY, book.sourceOfAccount(b.id))
        assertNull(book.sourceOfAccount("nope"))
        val sources = listOf(FeedSource(SourceKind.RELLM, main), FeedSource.BLUESKY)
        assertEquals(sources.toSet(), book.contexts(sources).keys)
    }

    @Test fun onlyOneAccountPerServerOrBlueskyNetworkIsOnAtATime() {
        val first = rellm("1")
        val second = rellm("2", enabled = false)
        val m1 = mastodon("one")
        val m2 = mastodon("two", enabled = false)
        val b1 = bluesky("did:plc:1")
        val b2 = bluesky("did:plc:2", enabled = false)
        val paused = listOf(FeedSource(SourceKind.RELLM, main).id)
        val book = AccountBook(rellm = listOf(first, second), mastodon = listOf(m1, m2), bluesky = listOf(b1, b2), pausedSources = paused)
        val switched = book.withEnabled(true, second.id).withEnabled(true, m2.id).withEnabled(true, b2.id)
        assertEquals(listOf(false, true), switched.rellm.map { it.enabled })
        assertEquals(listOf(false, true), switched.mastodon.map { it.enabled })
        assertEquals(listOf(false, true), switched.bluesky.map { it.enabled })
        assertFalse(switched.isPaused(FeedSource(SourceKind.RELLM, main)), "turning an account on shows its server")
        // The last Bluesky account off pauses the source.
        assertTrue(switched.withEnabled(false, b2.id).isPaused(FeedSource.BLUESKY))
        assertFalse(switched.withEnabled(false, second.id).isPaused(FeedSource(SourceKind.RELLM, main)))

        val many = AccountBook(
            rellm = listOf(rellm("expired", needsPassword = true), rellm("live")), mastodon = listOf(mastodon("bad", needsReauth = true), mastodon("good")),
        ).withOneAccountPerServer()
        assertEquals(listOf(false, true), many.rellm.map { it.enabled })
        assertEquals(listOf(false, true), many.mastodon.map { it.enabled })
    }

    @Test fun theBlueskyAppViewIsOnlyReadWhileNoAccountIsOn() {
        val book = AccountBook(bluesky = listOf(bluesky("did:plc:1")))
        assertFalse(book.blueskyAppViewOn)
        val appView = book.withBlueskyAppView(true)
        assertTrue(appView.blueskyAppViewOn)
        assertFalse(appView.bluesky.single().enabled)
        assertFalse(appView.withBlueskyAppView(false).blueskyAppViewOn)
    }

    @Test fun serversAndInstancesTheReaderAddsAreApprovalAndStopCleanly() {
        val added = AccountBook(autoAddedMastodon = setOf("m.example").toList(), pausedSources = listOf(FeedSource(SourceKind.MASTODON, "m.example").id))
            .withMastodonBrowsed("m.example")
        assertEquals(listOf("m.example"), added.browsedMastodon)
        assertTrue(added.autoAddedMastodon.orEmpty().isEmpty())
        assertFalse(added.isPaused(FeedSource(SourceKind.MASTODON, "m.example")))
        assertEquals(emptyList(), added.withMastodonBrowsingStopped("m.example").browsedMastodon)
        val server = AccountBook().withServerRemembered("a.example").withServerRemembered("a.example").withServerAdded("a.example")
        assertEquals(listOf("a.example"), server.extraServers)
        assertEquals(emptyList(), server.withServerRemoved("a.example").extraServers)
        assertEquals("@ann@m.example", mastodon("ann").handle)
        assertEquals("ann", rellm("ann").shownName)
        assertEquals("Ann", rellm("ann").copy(displayName = "Ann").shownName)
        assertNull(rellm("ann").avatarUrl)
        assertEquals("https://main.example/media/x?size=small", rellm("ann").copy(avatarMediaId = "x").avatarUrl)
    }

    @Test fun theSecretStoreInMemoryKeepsWhatItIsGiven() {
        val store = InMemorySecretStore("a")
        assertEquals("a", store.read())
        store.write(null)
        assertNull(store.read())
    }
}
