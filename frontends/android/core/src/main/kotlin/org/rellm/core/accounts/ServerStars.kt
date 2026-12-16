package org.rellm.core.accounts

import org.rellm.core.federation.BlueskyException
import org.rellm.core.federation.MastodonException
import org.rellm.core.federation.get
import org.rellm.core.federation.int
import org.rellm.core.federation.text
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind

// Starring a Mastodon or Bluesky post favourites / likes it on the network, through a connected account -- the web app's `StarredPanel.pushServerStar`.
// Which account: for Mastodon one on the post's own instance, else any usable one (it then looks the post up on its own instance first); for Bluesky the
// enabled account (only one is on at a time).

/** What a network star did. */
sealed interface ServerStarResult {
    /** Mastodon favourited / unfavourited it; [count] is the status's `favourites_count` afterwards, as the account's instance counts it (null when it didn't say). */
    data class Mastodon(val count: Int?) : ServerStarResult
    /** Bluesky liked it: the new like record's URI (kept -- the AppView lags behind a write, so an unlike right after needs it). */
    data class BlueskyLiked(val likeUri: String) : ServerStarResult
    data object BlueskyUnliked : ServerStarResult
    /** It already was as asked (liked, or no like to remove). */
    data object Unchanged : ServerStarResult
}

/** The account a Mastodon/Bluesky post's star goes through; null when none is connected (the star is then only kept on the device) or for a Rellm post. */
fun AccountBook.serverStarAccountId(source: FeedSource): String? = when (source.kind) {
    SourceKind.MASTODON -> (enabledMastodon.firstOrNull { it.instanceHost.equals(source.host, ignoreCase = true) } ?: enabledMastodon.firstOrNull())?.id
    SourceKind.BLUESKY -> enabledBluesky.firstOrNull()?.id
    SourceKind.RELLM -> null
}

/**
 * Favourites/likes ([starring]) or un-favourites/un-likes a Mastodon or Bluesky post through [accountId] ([serverStarAccountId]). [knownLike]: a Bluesky like
 * URI an earlier [ServerStarResult.BlueskyLiked] handed back.
 */
suspend fun AccountService.setServerStar(starring: Boolean, post: FeedPost, accountId: String, knownLike: String? = null): ServerStarResult {
    when (post.source.kind) {
        SourceKind.MASTODON -> {
            val account = book.mastodon.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
            val sameInstance = account.instanceHost.equals(post.source.host, ignoreCase = true)
            // A status ID means something only to the instance that served it: one seen through another instance is found on the account's own by its
            // ActivityPub `uri` (from its origin instance; its web address if that can't be read).
            var reference: String? = null
            if (!sameInstance) {
                val origin = runCatching { mastodonApi.status(post.sourceId, post.source.host, null) }.getOrNull()
                reference = origin["uri"].text ?: post.permalink
                if (reference == null) throw MastodonException(MastodonException.Kind.HTTP, 404)
            }
            val target = reference
            val status = performMastodon(accountId) { current ->
                var id = post.sourceId
                if (target != null) {
                    id = mastodonApi.resolveStatusId(target, current.instanceHost, current.accessToken) ?: throw MastodonException(MastodonException.Kind.HTTP, 404)
                }
                mastodonApi.setFavourite(starring, id, current.instanceHost, current.accessToken)
            }
            return ServerStarResult.Mastodon(status["favourites_count"].int)
        }
        SourceKind.BLUESKY -> return performBluesky(accountId) { account ->
            val api = blueskyApi
            val target = api.likeTarget(post.sourceId, account.pdsHost, account.accessJwt)
            // Two records may be claimed to be this account's like: the one remembered from a like made here and the one the AppView reports (which lags
            // behind writes, and another client may have removed and re-added the like). Neither is believed alone -- each is asked of the account's own
            // PDS, which knows a deletion at once -- and only those still there count.
            val candidates = listOfNotNull(knownLike, target.viewerLike).distinct()
            val live = mutableListOf<Pair<String, String?>>()
            for (uri in candidates) {
                // Still there *and* a like of this post: a record key alone doesn't say what it likes.
                val record = api.likeRecord(uri, account.did, account.pdsHost, account.accessJwt)
                if (record != null && record.subject == post.sourceId) live += uri to record.cid
            }
            when {
                starring && live.isEmpty() ->
                    ServerStarResult.BlueskyLiked(api.like(post.sourceId, target.cid, account.did, account.pdsHost, account.accessJwt))
                !starring && candidates.isNotEmpty() -> {
                    // Every live record for the post goes (one already gone needs nothing). Each delete names the version that was checked, so a record
                    // another client has replaced since is never removed: it is read again, and goes only if it still is a like of this post. A record
                    // whose version can't be named is never deleted (that would be an unconditional delete): everything is checked before the first delete,
                    // so one such record fails the unlike with nothing removed.
                    val versions = live.map { (uri, cid) ->
                        if (cid.isNullOrEmpty()) throw BlueskyException(BlueskyException.Kind.MALFORMED)
                        uri to cid
                    }
                    for ((uri, first) in versions) {
                        var cid = first
                        for (attempt in 0 until 2) {
                            try {
                                api.unlike(uri, account.did, account.pdsHost, account.accessJwt, cid)
                                break
                            } catch (e: BlueskyException) {
                                if (e.kind != BlueskyException.Kind.INVALID_SWAP || attempt != 0) throw e
                                // Gone or now a like of another post: nothing of ours left to remove. Still ours, read again.
                                val again = api.likeRecord(uri, account.did, account.pdsHost, account.accessJwt)
                                if (again == null || again.subject != post.sourceId) break
                                cid = again.cid?.takeIf { it.isNotEmpty() } ?: throw BlueskyException(BlueskyException.Kind.MALFORMED)
                            }
                        }
                    }
                    ServerStarResult.BlueskyUnliked
                }
                else -> ServerStarResult.Unchanged
            }
        }
        SourceKind.RELLM -> throw AccountException(AccountError.UNKNOWN_ACCOUNT)
    }
}
