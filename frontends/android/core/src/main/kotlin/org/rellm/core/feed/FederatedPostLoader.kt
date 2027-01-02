package org.rellm.core.feed

import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import org.rellm.core.accounts.AccountService
import org.rellm.core.federation.BlueskyAdapter
import org.rellm.core.federation.JSON
import org.rellm.core.federation.MastodonAdapter
import java.time.Instant

/** A Mastodon status with its context, or a Bluesky post thread -- read from the network, as the signed-in account if there is one. */
class FederatedPostLoader(private val accounts: AccountService) {
    suspend fun load(source: FeedSource, id: String): FeedThread? = when (source.kind) {
        SourceKind.MASTODON -> mastodon(source.host, id, true)
        SourceKind.BLUESKY -> bluesky(id, true)
        SourceKind.RELLM -> null
    }

    /**
     * Just the post -- no ancestors or replies (what a list of saved posts shows): a Mastodon status without its `/context` (a failing
     * `/context` must not hide the post), a Bluesky thread of depth 0. The reading account is chosen as in [load].
     */
    suspend fun post(source: FeedSource, id: String): FeedPost? = when (source.kind) {
        SourceKind.MASTODON -> mastodon(source.host, id, false)
        SourceKind.BLUESKY -> bluesky(id, false)
        SourceKind.RELLM -> null
    }?.post

    private suspend fun mastodon(instance: String, id: String, conversation: Boolean): FeedThread? {
        val api = accounts.mastodonApi
        val account = accounts.book.enabledMastodon.firstOrNull { it.instanceHost == instance }
        var askedAt = Instant.now()
        suspend fun fetch(token: String?): Triple<JSON, List<JSON>, List<JSON>> = coroutineScope {
            askedAt = Instant.now()
            val status = async { api.status(id, instance, token) }
            if (!conversation) return@coroutineScope Triple(status.await(), emptyList(), emptyList())
            val context = async { api.context(id, instance, token) }
            val around = context.await()
            Triple(status.await(), around.first, around.second)
        }
        val (status, ancestors, descendants) = if (account != null) accounts.performMastodon(account.id) { fetch(it.accessToken) } else fetch(null)
        return MastodonAdapter(instance, account?.id, askedAt).thread(status, ancestors, descendants)
    }

    private suspend fun bluesky(uri: String, conversation: Boolean): FeedThread? {
        val api = accounts.blueskyApi
        val book = accounts.book
        val account = book.enabledBluesky.firstOrNull()
        var askedAt = Instant.now()
        val json = if (account != null) accounts.performBluesky(account.id) {
            askedAt = Instant.now()
            api.postThread(uri, it.pdsHost, it.accessJwt, conversation = conversation)
        } else api.postThread(uri, null, null, appView = book.browsedBluesky, conversation = conversation)
        return BlueskyAdapter(account?.id, askedAt).thread(json)
    }
}
