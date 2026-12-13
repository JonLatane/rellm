package org.rellm.core.feed

import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import org.rellm.core.accounts.AccountService
import org.rellm.core.federation.BlueskyAdapter
import org.rellm.core.federation.JSON
import org.rellm.core.federation.MastodonAdapter

/** A Mastodon status with its context, or a Bluesky post thread -- read from the network, as the signed-in account if there is one. */
class FederatedPostLoader(private val accounts: AccountService) {
    suspend fun load(source: FeedSource, id: String): FeedThread? = when (source.kind) {
        SourceKind.MASTODON -> mastodon(source.host, id)
        SourceKind.BLUESKY -> bluesky(id)
        SourceKind.RELLM -> null
    }

    private suspend fun mastodon(instance: String, id: String): FeedThread? {
        val api = accounts.mastodonApi
        val account = accounts.book.enabledMastodon.firstOrNull { it.instanceHost == instance }
        val adapter = MastodonAdapter(instance, account?.id)
        suspend fun fetch(token: String?): Triple<JSON, List<JSON>, List<JSON>> = coroutineScope {
            val status = async { api.status(id, instance, token) }
            val context = async { api.context(id, instance, token) }
            val around = context.await()
            Triple(status.await(), around.first, around.second)
        }
        val (status, ancestors, descendants) = if (account != null) accounts.performMastodon(account.id) { fetch(it.accessToken) } else fetch(null)
        return adapter.thread(status, ancestors, descendants)
    }

    private suspend fun bluesky(uri: String): FeedThread? {
        val api = accounts.blueskyApi
        val book = accounts.book
        val account = book.enabledBluesky.firstOrNull()
        val json = if (account != null) accounts.performBluesky(account.id) { api.postThread(uri, it.pdsHost, it.accessJwt) }
        else api.postThread(uri, null, null, appView = book.browsedBluesky)
        return BlueskyAdapter(account?.id).thread(json)
    }
}
