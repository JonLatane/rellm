package org.rellm.core.feed

import org.rellm.core.isPrivateAddressRefusal
import org.rellm.core.FeedMode
import org.rellm.core.RellmRpc
import org.rellm.core.RpcException
import org.rellm.core.ServerEndpoint
import org.rellm.core.accounts.AccountBook
import org.rellm.core.accounts.AccountError
import org.rellm.core.accounts.AccountException
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.BlueskyAccount
import org.rellm.core.accounts.MastodonAccount
import org.rellm.core.federation.BlueskyAdapter
import org.rellm.core.federation.BlueskyApi
import org.rellm.core.federation.BlueskyException
import org.rellm.core.federation.MastodonAdapter
import org.rellm.core.federation.MastodonApi
import org.rellm.core.federation.MastodonException
import rellm.Posts
import org.rellm.core.DestinationPolicy
import java.io.IOException
import java.time.Instant

/** The person whose posts a profile page shows, on each network they are on. */
data class FeedAuthorFilter(
    val rellmHost: String? = null,
    val rellmUserId: String? = null,
    val mastodonInstance: String? = null,
    val mastodonAccountId: String? = null,
    val blueskyActor: String? = null,
    /**
     * Other Rellm profiles the person has linked (`User.federated_profiles`) whose posts and events are read along with theirs -- on other
     * servers, or other accounts on the same one. Each is `verified` only when it links back ([FederatedProfiles]).
     */
    val federated: List<FederatedRellmAuthor> = emptyList(),
) {
    /** Every Rellm user id this profile reads on `host`: the person's own first, then the linked ones there (once each). */
    fun rellmUserIds(host: String): List<String> {
        val ids = mutableListOf<String>()
        if (rellmHost != null && rellmUserId != null && FederatedProfiles.sameHost(rellmHost, host)) ids += rellmUserId
        for (author in federated) if (FederatedProfiles.sameHost(author.host, host) && author.userId !in ids) ids += author.userId
        return ids
    }

    /** The Rellm servers this profile is read from: the person's own, then the linked ones (once each). */
    val rellmHosts: List<String>
        get() {
            val hosts = mutableListOf<String>()
            fun add(host: String) { if (hosts.none { FederatedProfiles.sameHost(it, host) }) hosts += host }
            if (!rellmHost.isNullOrEmpty() && rellmUserId != null) add(rellmHost)
            for (author in federated) add(author.host)
            return hosts
        }

    /** Whether [host] is the server the person's own profile is on (not one only a linked profile named). */
    fun isOwnHost(host: String): Boolean = rellmUserId != null && rellmHost != null && FederatedProfiles.sameHost(rellmHost, host)

    /** Whether something by `userId` on `host` comes from a linked profile that doesn't link back (never the person's own). */
    fun isUnverified(host: String, userId: String): Boolean =
        federated.any { !it.verified && it.userId == userId && FederatedProfiles.sameHost(it.host, host) } &&
            !(rellmUserId == userId && rellmHost != null && FederatedProfiles.sameHost(rellmHost, host))

    /** What a profile page hands its cards to flag: `host/userId` (host lower-cased) of each linked profile that doesn't link back. */
    val unverifiedKeys: Set<String> get() = federated.filter { !it.verified }.map { "${it.host.lowercase()}/${it.userId}" }.toSet()
}

/** Reads one page of posts from one source, for the sources the account book says are on. */
class FeedLoader(val accounts: AccountService, val rpc: RellmRpc, val mainHost: String) {
    /**
     * [unfinishedAuthors]: for a page that merges several accounts on one server (each paged on its own), the ids of those with more to give
     * ([SourceFeed.unfinishedAuthors]); null for a single stream.
     */
    data class Page(val posts: List<FeedPost>, val next: String?, val unfinishedAuthors: List<String>? = null)

    suspend fun page(
        source: FeedSource, mode: FeedMode, cursor: String?, excludedAuthorIds: List<String> = emptyList(),
        filter: FeedAuthorFilter? = null, search: String? = null, before: Instant? = null,
    ): Page {
        val text = search?.trim()?.takeIf { it.isNotEmpty() }
        return when (source.kind) {
            SourceKind.RELLM -> rellmPage(source, mode, cursor, excludedAuthorIds, filter, text, before)
            SourceKind.MASTODON -> if (text != null) Page(emptyList(), null) else mastodonPage(source, mode, cursor, filter, before)
            SourceKind.BLUESKY -> blueskyPage(mode, cursor, filter, text, before)
        }
    }

    private suspend fun rellmPage(source: FeedSource, mode: FeedMode, cursor: String?, excluded: List<String>, filter: FeedAuthorFilter?, search: String?, before: Instant?): Page {
        val endpoint = ServerEndpoint(source.host) ?: throw RpcException(RpcException.NOT_FOUND, "invalid_server")
        val listing = when (mode) {
            FeedMode.RECENT -> Posts.PostListingType.ALL_ACCESSIBLE_POSTS
            FeedMode.POPULAR -> Posts.PostListingType.RECENTLY_POPULAR_POSTS
            FeedMode.FOLLOWING -> Posts.PostListingType.FOLLOWING_POSTS
        }
        // The cursor is the next page number, plus -- for Popular, whose ranking moves with the clock -- the moment the first page was
        // asked at ("2@1767800000"), sent as `published_or_created_before` so the pages stay one ranking.
        val parts = (cursor ?: "0").split("@", limit = 2)
        val page = parts[0].toIntOrNull() ?: 0  // (a profile read from several accounts has "m:2,-,0" here: each account's own page, below)
        var pin: Instant? = null
        var publishedBefore = before
        if (mode == FeedMode.POPULAR) {
            pin = parts.getOrNull(1)?.toLongOrNull()?.let(Instant::ofEpochSecond) ?: Instant.ofEpochSecond(Instant.now().epochSecond)
            publishedBefore = pin
        }
        val request = RellmDataSource.PostsRequest(
            listing = listing, page = page, excludedAuthorUserIds = excluded, searchText = search, publishedOrCreatedBefore = publishedBefore,
        )
        val data = RellmDataSource(endpoint, rpc, accounts)
        val next = if (pin != null) "${page + 1}@${pin.epochSecond}" else (page + 1).toString()
        val ids = filter?.rellmUserIds(source.host).orEmpty()
        if (ids.size <= 1) {
            val result = data.posts(request.copy(authorUserId = ids.firstOrNull()))
            return Page(result.posts, if (result.hasMore) next else null)
        }
        // A profile and its linked profiles on this one server: each account is asked for its own page and the answers merged, newest first.
        // Each keeps its own place ("m:2,-,0": the next page of each, "-" = read to the end), so one that fails for a reason that may pass
        // (a timeout) is asked for the same page again next time instead of being skipped, while one that can't be read at all (a private
        // account, a missing one) is dropped. All of them failing is the failure.
        val suffix = if (pin != null) "@${pin.epochSecond}" else ""
        val pages = authorPages(parts[0], ids.size).toMutableList()
        val posts = mutableListOf<FeedPost>()
        var failure: Exception? = null
        var answered = false
        val seen = HashSet<String>()
        for ((index, id) in ids.withIndex()) {
            val own = pages[index] ?: continue
            try {
                val result = data.posts(request.copy(authorUserId = id, page = own))
                answered = true
                pages[index] = if (result.hasMore) own + 1 else null
                posts += result.posts.filter { seen.add(it.id) }
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                failure = failure ?: e
                if (e is RpcException && (e.code == RpcException.NOT_FOUND || e.code == RpcException.PERMISSION_DENIED)) pages[index] = null
            }
        }
        if (!answered && failure != null) throw failure
        posts.sortByDescending { it.sortDate }
        if (pages.all { it == null }) return Page(posts, null)
        val unfinished = ids.indices.filter { pages[it] != null }.map { ids[it] }
        return Page(posts, "m:" + pages.joinToString(",") { it?.toString() ?: "-" } + suffix, unfinished)
    }

    private suspend fun mastodonPage(source: FeedSource, mode: FeedMode, cursor: String?, filter: FeedAuthorFilter?, before: Instant?): Page {
        val book = accounts.book
        val account = book.enabledMastodon.firstOrNull { it.instanceHost == source.host }
        val timeline: MastodonApi.Timeline = if (filter?.mastodonInstance == source.host && filter.mastodonAccountId != null) {
            MastodonApi.Timeline.Account(filter.mastodonAccountId)
        } else when (mode) {
            FeedMode.POPULAR -> MastodonApi.Timeline.Trending
            else -> if (account != null) MastodonApi.Timeline.Home else MastodonApi.Timeline.Local
        }
        val api = accounts.mastodonApi
        // "Before" starts the first page at the cutoff (trends are ranked, not dated: they have no such thing).
        val start = cursor ?: if (timeline == MastodonApi.Timeline.Trending) null else before?.let(::mastodonMaxId)
        var askedAt = Instant.now()
        val result = if (account != null) {
            accounts.performMastodon(account.id) { a ->
                askedAt = Instant.now()
                api.timeline(timeline, source.host, a.accessToken, start)
            }
        } else {
            api.timeline(timeline, source.host, null, start)
        }
        val adapter = MastodonAdapter(source.host, account?.id, askedAt)
        // An instance whose IDs aren't snowflakes (Pleroma, GoToSocial) may ignore the synthetic cursor: check the dates too.
        var posts = result.statuses.mapNotNull { adapter.post(it) }
        if (before != null) posts = posts.filter { it.sortDate < before }
        return Page(posts, result.next)
    }

    private suspend fun blueskyPage(mode: FeedMode, cursor: String?, filter: FeedAuthorFilter?, search: String?, before: Instant?): Page {
        val book = accounts.book
        val account = book.enabledBluesky.firstOrNull()
        val api = accounts.blueskyApi
        var askedAt = Instant.now()
        fun adapter() = BlueskyAdapter(account?.id, askedAt)
        // A search -- or a cutoff, which Bluesky only knows as a search's `until` (a common word stands in for "everything", as the web
        // app does) -- reads the whole network. A person's own posts have no search, and neither does "Following": that one is read page
        // by page and cut by date below.
        if (filter == null && (search != null || (before != null && mode != FeedMode.FOLLOWING))) {
            val query = search ?: "a"
            val latest = search == null
            val found = if (account != null) {
                accounts.performBluesky(account.id) { a ->
                    askedAt = Instant.now()
                    api.searchPosts(query, latest, before, a.pdsHost, a.accessJwt, cursor)
                }
            } else {
                api.searchPosts(query, latest, before, null, null, cursor, appView = book.browsedBluesky)
            }
            return Page(found.items.mapNotNull { adapter().post(it) }, found.cursor)
        }
        val feed: BlueskyApi.Feed = if (filter?.blueskyActor != null) BlueskyApi.Feed.Author(filter.blueskyActor) else when (mode) {
            FeedMode.POPULAR -> BlueskyApi.Feed.WhatsHot
            else -> if (account != null) BlueskyApi.Feed.Timeline else BlueskyApi.Feed.WhatsHot
        }
        suspend fun fetch(c: String?): BlueskyApi.FeedPage {
            askedAt = Instant.now()
            return if (account != null) accounts.performBluesky(account.id) { a ->
                askedAt = Instant.now()
                api.feed(feed, a.pdsHost, a.accessJwt, c)
            }
            // Anonymous reads go to the recommended AppView when the admin named one (else Bluesky's own).
            else api.feed(feed, null, null, c, appView = book.browsedBluesky)
        }

        var result = fetch(cursor)
        var posts = result.items.mapNotNull { adapter().post(it) }
        if (before == null) return Page(posts, result.cursor)
        // "Posts Before": keep what is older than the cutoff, reading on (a few pages at most) while none of a page is.
        posts = posts.filter { it.sortDate < before }
        var pagesRead = 1
        while (posts.isEmpty() && result.cursor != null && pagesRead < MAX_CUTOFF_PAGES) {
            result = fetch(result.cursor)
            posts = result.items.mapNotNull { adapter().post(it) }.filter { it.sortDate < before }
            pagesRead++
        }
        // Still nothing older: the cursor stays, so the next batch carries on from here and nothing older is lost.
        return Page(posts, result.cursor)
    }

    // Stars kept on a server

    suspend fun favourites(account: MastodonAccount, cursor: String?): Page {
        var askedAt = Instant.now()
        val result = accounts.performMastodon(account.id) { a ->
            askedAt = Instant.now()
            accounts.mastodonApi.favourites(a.instanceHost, a.accessToken, cursor)
        }
        val adapter = MastodonAdapter(account.instanceHost, account.id, askedAt)
        // (Everything in the account's favourites is favourited by it.)
        return Page(result.statuses.mapNotNull { adapter.post(it)?.let { p -> p.copy(viewerStar = p.viewerStar?.copy(starred = true) ?: ViewerStar(account.id, true)) } }, result.next)
    }

    suspend fun likes(account: BlueskyAccount, cursor: String?): Page {
        var askedAt = Instant.now()
        val result = accounts.performBluesky(account.id) { a ->
            askedAt = Instant.now()
            accounts.blueskyApi.likes(a.did, a.pdsHost, a.accessJwt, cursor)
        }
        val adapter = BlueskyAdapter(readAt = askedAt)
        return Page(result.items.mapNotNull { adapter.post(it) }, result.cursor)
    }

    companion object {
        /**
         * Where each of [count] accounts on one server is: a plain page number (a feed's first request, or one that read a single account)
         * applies to all of them; "m:2,-,0" is each one's own next page, "-" meaning it has been read to the end.
         */
        fun authorPages(cursor: String?, count: Int): List<Int?> {
            if (cursor == null || !cursor.startsWith("m:")) return List(count) { cursor?.toIntOrNull() ?: 0 }
            val parts = cursor.removePrefix("m:").split(",").map { it.toIntOrNull() }
            return List(count) { parts.getOrNull(it) }
        }
        const val MAX_CUTOFF_PAGES = 5

        /** A Mastodon snowflake ID for a moment: milliseconds shifted 16 bits, so `max_id` starts the timeline there. */
        fun mastodonMaxId(date: Instant): String = (maxOf(0L, date.toEpochMilli()) shl 16).toString()

        fun sources(book: AccountBook, mainHost: String, mode: FeedMode, filter: FeedAuthorFilter? = null): List<FeedSource> {
            val result = mutableListOf<FeedSource>()
            if (filter != null) {
                // A profile reads only the networks the person is on.
                // A linked profile's server is somewhere the profile *named*: it is read only if it is a public address or a server the reader has
                // approved (DestinationPolicy) -- the person's own server is where the reader opened them.
                val trusted = book.approvedRellmServers(mainHost)
                for (host in filter.rellmHosts) {
                    if (filter.isOwnHost(host) || DestinationPolicy.allows(host, trusted)) result += FeedSource(SourceKind.RELLM, host)
                }
                if (filter.mastodonInstance != null && filter.mastodonAccountId != null) result += FeedSource(SourceKind.MASTODON, filter.mastodonInstance)
                if (filter.blueskyActor != null) result += FeedSource.BLUESKY
                return result
            }
            for (host in book.rellmServers(mainHost)) {
                // "Following" only means something where the reader is signed in.
                if (mode == FeedMode.FOLLOWING && book.activeRellmAccount(host) == null) continue
                val source = FeedSource(SourceKind.RELLM, host)
                // The app's own server is always read; the others can be switched off.
                if (host != mainHost && book.isPaused(source)) continue
                result += source
            }
            val seen = HashSet<String>()
            for (account in book.enabledMastodon) {
                if (!seen.add(account.instanceHost)) continue
                val source = FeedSource(SourceKind.MASTODON, account.instanceHost)
                if (!book.isPaused(source)) result += source
            }
            // An instance read anonymously has no "Following": only its public timelines.
            if (mode != FeedMode.FOLLOWING) {
                for (host in book.browsedMastodon) {
                    if (!seen.add(host)) continue
                    val source = FeedSource(SourceKind.MASTODON, host)
                    if (!book.isPaused(source)) result += source
                }
            }
            if (book.enabledBluesky.isNotEmpty()) {
                if (!book.isPaused(FeedSource.BLUESKY)) result += FeedSource.BLUESKY
            } else if (mode != FeedMode.FOLLOWING && book.browsedBluesky != null && !book.isPaused(FeedSource.BLUESKY)) {
                result += FeedSource.BLUESKY
            }
            return result
        }
    }
}

/** The short reason a source's page failed, shown on its chip. */
object FeedFailure {
    fun message(error: Throwable): String = when {
        // A private address only the server's recommendations named: add it (or sign in there) to read it.
        error is org.rellm.core.DestinationRefusedException || error.isPrivateAddressRefusal() -> "Private address: add it to read it"
        error is NetworkWriteException -> error.problem.message
        error is MastodonException && error.status == 403 -> "Not allowed. Disconnect and reconnect this Mastodon account to grant it permission."
        error is RpcException -> if (error.isInvalidAuthToken || error.isSessionEnded) "Sign in again" else "Server error"
        error is AccountException && error.error == AccountError.SESSION_ENDED -> "Sign in again"
        error is MastodonException && error.kind == MastodonException.Kind.UNAUTHORIZED -> "Sign in again"
        error is BlueskyException && error.kind == BlueskyException.Kind.EXPIRED_TOKEN -> "Sign in again"
        error is IOException || error is org.rellm.core.NetworkException -> "Offline"
        else -> "Couldn't load"
    }
}
