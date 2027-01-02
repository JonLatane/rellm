package org.rellm.core.feed

import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import org.rellm.core.accounts.AccountBook
import org.rellm.core.accounts.AccountError
import org.rellm.core.accounts.AccountException
import org.rellm.core.accounts.AccountRow
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.BlueskyAccount
import org.rellm.core.accounts.MastodonAccount
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.accounts.serverStarAccountId
import org.rellm.core.federation.BlueskyAdapter
import org.rellm.core.federation.MastodonAdapter
import org.rellm.core.federation.MastodonApi
import org.rellm.core.federation.MastodonException
import org.rellm.core.federation.get
import org.rellm.core.federation.text
import rellm.Events
import rellm.MediaOuterClass
import rellm.Posts
import java.time.Instant

// Stars (public, counted) and saves (private) of posts and media, on any of the three networks: what can be marked and by which ID, where a
// new mark goes, and what every switched-on server says. The rules are the web app's (`Shared.StarredPanel`) and the iOS app's
// (`StarsAndSaves.swift`); keep the three in step.

/** What can be put on a post or media item. */
enum class Mark { STAR, SAVE }

// IDs

/**
 * The one ID a post of any network has on every Rellm server (`FederatedPostRequest.post_id` in `protos/posts.proto`): `{id}@{frontend host}`,
 * `{did}~{rkey}@bluesky`, or `{id}@mastodon:{instance}` as *the instance it was posted on* numbers it. The rules are `FederatedPostId`'s in the
 * backend and `Shared.Federation.PostId`'s in the web app.
 */
object FederatedPostId {
    fun of(source: FeedSource, sourceId: String, permalink: String?): String = when (source.kind) {
        SourceKind.RELLM -> "$sourceId@${source.host.lowercase()}"
        SourceKind.BLUESKY -> "${blueskyRouteId(sourceId)}@bluesky"
        // A status has another ID on every instance: one read through some other instance goes by its public address, which has the ID it was
        // given where it was posted.
        SourceKind.MASTODON -> permalink?.let(::mastodonOrigin) ?: "$sourceId@mastodon:${source.host.lowercase()}"
    }

    fun of(post: FeedPost): String = of(post.source, post.sourceId, post.permalink)

    /** Where to read the post an ID names, and its ID there; null for anything that isn't one. */
    fun parse(id: String): Pair<FeedSource, String>? {
        val parts = id.split("@")
        if (parts.size != 2 || parts[0].isEmpty() || parts[1].isEmpty()) return null
        if (parts[1] == "bluesky") {
            val halves = parts[0].split("~")
            if (halves.size != 2 || halves[0].isEmpty() || halves[1].isEmpty()) return null
            return FeedSource.BLUESKY to "at://${halves[0]}/app.bsky.feed.post/${halves[1]}"
        }
        if (parts[1].startsWith("mastodon:")) {
            val instance = parts[1].removePrefix("mastodon:")
            return if (instance.isEmpty()) null else FeedSource(SourceKind.MASTODON, instance) to parts[0]
        }
        return FeedSource(SourceKind.RELLM, parts[1]) to parts[0]
    }

    private fun blueskyRouteId(uri: String): String =
        if (uri.startsWith("at://")) uri.removePrefix("at://").replace("/app.bsky.feed.post/", "~") else uri

    /**
     * `https://{instance}/@{name}/{id}`, `https://{instance}/users/{name}/statuses/{id}` or `https://{instance}/ap/users/{number}/statuses/{id}` as
     * `{id}@mastodon:{instance}`.
     */
    private fun mastodonOrigin(url: String): String? {
        val parts = url.split("/")
        if (parts.size < 5 || parts[0] != "https:" || parts[1].isNotEmpty() || parts[2].isEmpty()) return null
        // `/@name@elsewhere/{id}` is an instance's own page for someone else's status, so not its origin.
        val isPage = parts.size == 5 && parts[3].startsWith("@") && '@' !in parts[3].drop(1)
        val isObject = (parts.size == 7 && parts[3] == "users" && parts[5] == "statuses") ||
            (parts.size == 8 && parts[3] == "ap" && parts[4] == "users" && parts[6] == "statuses")
        val id = parts.last()
        if ((!isPage && !isObject) || id.isEmpty() || !id.all { it in '0'..'9' }) return null
        return "$id@mastodon:${parts[2].lowercase()}"
    }
}

/**
 * The same for a Rellm server's media items: `{media id}@{frontend host}`, with `media:` in front wherever it stands beside post IDs (a media item
 * and a post of one server can have the same ID). A Mastodon or Bluesky file has none: the post it is in is what gets marked.
 */
object FederatedMediaId {
    private const val PREFIX = "media:"

    fun of(host: String, mediaId: String): String = "$PREFIX$mediaId@${host.lowercase()}"

    fun isMedia(id: String): Boolean = id.startsWith(PREFIX)

    fun parse(id: String): Pair<FeedSource, String>? =
        if (!isMedia(id)) null else FederatedPostId.parse(id.removePrefix(PREFIX))?.takeIf { it.first.kind == SourceKind.RELLM }

    /** The ID to use in a request to the Rellm server [server]: plain on its own server. */
    fun onServer(server: String, id: String): String {
        val (source, mediaId) = parse(id) ?: return id
        return if (source.host == server.lowercase()) mediaId else "$mediaId@${source.host}"
    }

    /** The other way round: the ID of an item that [server] named. */
    fun namedBy(server: String, mediaId: String): String = if ('@' in mediaId) PREFIX + mediaId else of(server, mediaId)
}

// What is marked

/** A post, event date or media item as something to star or save. */
data class Markable(
    /** [FederatedPostId] or [FederatedMediaId]. */
    val id: String,
    val source: FeedSource,
    /** Its ID on [source]. */
    val sourceId: String,
    /** The stars it was read with: its own server's, or its network's. None for media, whose stars are always asked for. */
    val count: Int = 0,
    /** Whether the account it was read as (on its own Rellm server) has marked it. */
    val starred: Boolean = false,
    val saved: Boolean = false,
    /** When it was read ([FeedPost.readAt]); null for one that is only named. */
    val readAt: Instant? = null,
) {
    val isMedia: Boolean get() = FederatedMediaId.isMedia(id)
}

val FeedPost.markable: Markable get() = Markable(FederatedPostId.of(this), source, sourceId, likeCount, starredHere, savedHere, readAt)

/** A library's item. Null for a file of another network, or an address nobody's library has: [MediaItem.carrier] is what those are marked by. */
val MediaItem.markable: Markable?
    get() = if (source.kind != SourceKind.RELLM || carrier != null || mediaId.isEmpty() || '/' in mediaId) null
    else Markable(FederatedMediaId.of(source.host, mediaId), source, mediaId)

/** What starring or saving it marks, with the post when that is one of another network. */
val MediaItem.marked: Pair<Markable, FeedPost?>? get() = carrier?.let { it.post.markable to it.post } ?: markable?.let { it to null }

/** The Mastodon or Bluesky post a media item came in, which is what its star and save buttons mark. (Items are compared by address, not by their posts' text.) */
class CarrierPost(val post: FeedPost) {
    override fun equals(other: Any?) = other is CarrierPost && other.post.id == post.id
    override fun hashCode() = post.id.hashCode()
}

// Where a mark goes

/**
 * Where a star or save is kept. A new one goes to exactly one place, so that nobody's star counts twice; taking one off takes it off everywhere
 * it is.
 */
sealed interface MarkPlace {
    val accountId: String? get() = null

    data object Device : MarkPlace
    /** The post's own Rellm server. */
    data class OwnServer(override val accountId: String) : MarkPlace
    /** A Rellm server that keeps it under its federated ID -- or an item of media's own, which has only the one way. */
    data class OtherServer(override val accountId: String, val host: String) : MarkPlace
    /** The Mastodon or Bluesky account's own favourites, likes, bookmarks. */
    data class Network(override val accountId: String) : MarkPlace
}

/** The Rellm servers that are switched on, whose stars therefore count. */
fun AccountBook.shownRellmServers(main: String): List<String> = rellmServers(main).filter { !isPaused(FeedSource(SourceKind.RELLM, it)) }

/** The signed-in, switched-on accounts that can star and save, in the Accounts panel's order. */
fun AccountBook.markingAccounts(main: String, unsupported: Set<String> = emptySet()): List<RellmAccount> {
    val shown = shownRellmServers(main).toSet() - unsupported
    return accountRows.mapNotNull { row ->
        if (row !is AccountRow.Rellm) null else rellm.firstOrNull { it.id == row.key && it.enabled && !it.needsPassword && it.host in shown }
    }
}

/**
 * Where a new star or save goes: the account on the item's own server or network if there is one; else the first switched-on Rellm account, whose
 * server keeps it under its federated ID; else a star is this device's (and an unauthenticated one on the post's own Rellm server), while a save
 * needs an account, and so does anything on media.
 */
fun AccountBook.markPlace(mark: Mark, item: Markable, main: String, unsupported: Set<String> = emptySet()): MarkPlace? {
    serverStarAccountId(item.source)?.let { return MarkPlace.Network(it) }
    val accounts = markingAccounts(main, unsupported)
    if (item.source.kind == SourceKind.RELLM) accounts.firstOrNull { it.host.equals(item.source.host, ignoreCase = true) }?.let { own ->
        return if (item.isMedia) MarkPlace.OtherServer(own.id, own.host) else MarkPlace.OwnServer(own.id)
    }
    accounts.firstOrNull()?.let { return MarkPlace.OtherServer(it.id, it.host) }
    return if (mark == Mark.STAR && !item.isMedia) MarkPlace.Device else null
}

// What the servers say

/** What one Rellm server says about an item: its stars there, and whether the account it was asked as has marked it. */
data class MarkSay(val count: Int = 0, val starred: Boolean = false, val saved: Boolean = false) {
    fun has(mark: Mark): Boolean = if (mark == Mark.STAR) starred else saved

    /** As the server will say it once the mark is on (or off). */
    fun with(mark: Mark, on: Boolean): MarkSay = when {
        has(mark) == on -> this
        mark == Mark.STAR -> copy(starred = on, count = maxOf(0, count + if (on) 1 else -1))
        else -> copy(saved = on)
    }
}

/**
 * What every switched-on server says about everything shown so far. An item's count is its own (its server's or network's) plus the stars on every
 * *other* server that is switched on, which is what makes counts move as servers are switched on and off.
 */
class StarsState {
    /** [account]: who it was asked as (null: nobody). What it told one account says nothing to another. */
    private class Server(val account: String?, val asked: MutableSet<String> = mutableSetOf(), val says: MutableMap<String, MarkSay> = mutableMapOf())

    /**
     * [anonymously]: the star was given (or taken back) as nobody, which no copy of the post tells about itself. A copy of the post read after [at]
     * has the change in its count already, and maybe other people's.
     */
    private data class Own(val say: MarkSay, val anonymously: Boolean = false, val at: Instant = Instant.now())

    data class Request(val host: String, val account: String?, val ids: List<String>)

    private var servers: Map<String, Server> = emptyMap()
    private val shown = mutableSetOf<String>()

    /** What a post's own server said after a mark was put on it or taken off here, over what the copies of it on screen were read with. */
    private val own = mutableMapOf<String, Own>()

    /** Servers from before accounts could star or save. */
    var unsupported: Set<String> = emptySet()
        private set

    /**
     * Drops what servers that were switched off said, and what was said to another account; adds newly switched-on ones, with nothing asked of them
     * yet. Returns whether anything changed.
     */
    fun sync(book: AccountBook, main: String): Boolean {
        val hosts = book.shownRellmServers(main)
        val next = hosts.associateWith { host ->
            val account = book.activeRellmAccount(host)?.id
            servers[host]?.takeIf { it.account == account } ?: Server(account).also { own.keys.removeAll { id -> hostOf(id) == host.lowercase() } }
        }
        val changed = next.keys != servers.keys || next.any { (host, server) -> servers[host] !== server }
        servers = next
        unsupported = unsupported.intersect(hosts.toSet())
        return changed
    }

    /** Notes that an item is on screen. Returns whether some server has yet to be asked about it. */
    fun show(item: Markable): Boolean = shown.add(item.id)

    /**
     * What to ask, server by server; it counts as asked from here on. An item's own server isn't asked about a post (which carries its stars), but
     * is about media.
     */
    fun takeRequests(): List<Request> = servers.toSortedMap().flatMap { (host, server) ->
        if (host in unsupported) return@flatMap emptyList()
        val missing = shown.filter { it !in server.asked && (FederatedMediaId.isMedia(it) || hostOf(it) != host.lowercase()) }.sorted()
        server.asked += missing
        missing.chunked(BATCH).map { Request(host, server.account, it) }
    }

    /** Takes in an answer, unless the server was switched off or is asked as someone else by now. */
    fun record(says: Map<String, MarkSay>, from: String, account: String?) {
        servers[from]?.takeIf { it.account == account }?.says?.putAll(says)
    }

    /** A request that failed is asked again the next time something new is shown -- but never of a server that can't answer it. */
    fun fail(ids: List<String>, from: String, account: String?, unsupported: Boolean) {
        if (unsupported) markUnsupported(from)
        servers[from]?.takeIf { it.account == account }?.asked?.removeAll(ids.toSet())
    }

    fun markUnsupported(host: String) { unsupported = unsupported + host }

    /** Everything is asked again (a pull to refresh). */
    fun forget() {
        own.clear()
        servers.values.forEach { it.asked.clear() }
    }

    /** What [item]'s own server says about it now. */
    private fun ownSay(item: Markable): MarkSay {
        val known = own[item.id] ?: return MarkSay(item.count, item.starred, item.saved)
        // (Unless it still has the reader's star the old way.)
        if (item.readAt?.isAfter(known.at) == true && (known.anonymously || known.say.starred == item.starred)) return known.say.copy(count = item.count)
        return known.say
    }

    fun count(item: Markable): Int = ownSay(item).count + countElsewhere(item)

    /** The stars from Rellm servers other than the item's own. */
    fun countElsewhere(item: Markable): Int = servers.values.sumOf { it.says[item.id]?.count ?: 0 }

    /** Whether some account of the reader's has marked it, as far as the servers have said. */
    fun has(mark: Mark, item: Markable): Boolean = ownSay(item).has(mark) || servers.values.any { it.says[item.id]?.has(mark) == true }

    /** The accounts that have, and where. */
    fun places(mark: Mark, item: Markable, accounts: List<RellmAccount>): List<MarkPlace> = accounts.mapNotNull { account ->
        if (item.source.kind == SourceKind.RELLM && !item.isMedia && account.host.equals(item.source.host, ignoreCase = true)) {
            return@mapNotNull if (ownSay(item).has(mark)) MarkPlace.OwnServer(account.id) else null
        }
        val server = servers[account.host]?.takeIf { it.account == account.id }
        if (server?.says?.get(item.id)?.has(mark) == true) MarkPlace.OtherServer(account.id, account.host) else null
    }

    /** Shows a mark that was just asked for (and, called with `!on`, puts it back). */
    fun apply(mark: Mark, on: Boolean, item: Markable, at: MarkPlace) {
        when (at) {
            is MarkPlace.OwnServer -> if (isRead(item, at.accountId)) own[item.id] = Own(ownSay(item).with(mark, on))
            // An unauthenticated star is only a number to the server.
            MarkPlace.Device -> if (item.source.kind == SourceKind.RELLM && mark == Mark.STAR) {
                val say = ownSay(item)
                own[item.id] = Own(say.copy(count = maxOf(0, say.count + if (on) 1 else -1)), anonymously = true)
            }
            is MarkPlace.OtherServer -> servers[at.host]?.takeIf { it.account == at.accountId }?.let {
                it.says[item.id] = (it.says[item.id] ?: MarkSay()).with(mark, on)
            }
            is MarkPlace.Network -> {}
        }
    }

    /** What the server answered is the truth, over what [apply] guessed. */
    fun answer(say: MarkSay, item: Markable, at: MarkPlace) {
        when (at) {
            // (Only while that account is still the one there: it says nothing about another's marks.)
            is MarkPlace.OwnServer -> if (isRead(item, at.accountId)) own[item.id] = Own(say)
            // Asked as nobody, so it says nothing about the reader's own marks.
            // Nor, if nobody may see the post, about its stars: none at all, where the reader's account was told of some, isn't an answer.
            MarkPlace.Device -> {
                val before = ownSay(item)
                if (say.count > 0 || before.count == 0 || serverOf(item)?.account == null) own[item.id] = Own(before.copy(count = say.count), anonymously = true)
            }
            is MarkPlace.OtherServer -> record(mapOf(item.id to say), at.host, at.accountId)
            is MarkPlace.Network -> {}
        }
    }

    private fun serverOf(item: Markable): Server? = servers.entries.firstOrNull { it.key.equals(item.source.host, ignoreCase = true) }?.value
    private fun isRead(item: Markable, account: String): Boolean = serverOf(item)?.account == account

    private fun hostOf(id: String): String = id.substringAfterLast('@')

    companion object {
        /** At most this many IDs to a request (a server refuses more than 500). */
        const val BATCH = 200
    }
}

// An account's list

/**
 * One entry of an account's stars or saves. A Rellm server sends its own posts and media whole, and only names the ones of other servers and
 * networks: those ([post] and [media] both null) are read when their row is.
 */
data class MarkedItem(
    /** [FederatedPostId] or [FederatedMediaId]. */
    val id: String,
    val source: FeedSource,
    val sourceId: String,
    /** Null on Mastodon and Bluesky, which don't say (their lists are in order). */
    val markedAt: Instant? = null,
    val post: FeedPost? = null,
    val media: MediaItem? = null,
) {
    constructor(post: FeedPost, markedAt: Instant? = null) : this(FederatedPostId.of(post), post.source, post.sourceId, markedAt, post = post)
    constructor(media: MediaItem, markedAt: Instant? = null) :
        this(FederatedMediaId.of(media.source.host, media.mediaId), media.source, media.mediaId, markedAt, media = media)

    val isMedia: Boolean get() = FederatedMediaId.isMedia(id)

    /** What is known of it without reading it. */
    val markable: Markable get() = post?.markable ?: Markable(id, source, sourceId)

    companion object {
        /** One that is only named; null if the name isn't one. */
        fun named(id: String, markedAt: Instant?): MarkedItem? =
            (if (FederatedMediaId.isMedia(id)) FederatedMediaId.parse(id) else FederatedPostId.parse(id))?.let { (source, sourceId) -> MarkedItem(id, source, sourceId, markedAt) }

        /**
         * Posts and media in one list, most recently marked first. If one kind has more than was read, what the other has from before the last item
         * read is left out: it would stand where the unread ones belong.
         */
        fun merge(posts: List<MarkedItem>, morePosts: Boolean, media: List<MarkedItem>, moreMedia: Boolean): MarkedPage {
            fun at(item: MarkedItem) = item.markedAt ?: Instant.MIN
            fun readTo(items: List<MarkedItem>, more: Boolean) = if (more) items.minOfOrNull(::at) ?: Instant.MIN else Instant.MIN
            val from = maxOf(readTo(posts, morePosts), readTo(media, moreMedia))
            val (recentMedia, olderMedia) = media.partition { at(it) >= from }
            return MarkedPage((posts.filter { at(it) >= from } + recentMedia).sortedByDescending(::at), morePosts || moreMedia, olderMedia)
        }
    }
}

/** Someone who starred an item. */
data class StarredBy(val person: FeedAuthor, val at: Instant) {
    val id: String get() = "${person.source.id}/${person.id}"
}

// The RPCs

private fun Posts.Post.say() = MarkSay((unauthenticatedStarCount + authenticatedStarCount).toInt(), hasCurrentUserStarredAt(), hasCurrentUserSavedAt())
private fun Posts.FederatedPostStars.say() = MarkSay((starCount + unauthenticatedStarCount).toInt(), hasCurrentUserStarredAt(), hasCurrentUserSavedAt())
private fun MediaOuterClass.MediaStars.say() = MarkSay(starCount.toInt(), hasCurrentUserStarredAt(), hasCurrentUserSavedAt())

/** Puts a mark on an item, or takes it off, as this data source's account. [federated]: this isn't the item's own server. */
suspend fun RellmDataSource.setMark(mark: Mark, on: Boolean, item: Markable, federated: Boolean): MarkSay {
    val verb = when (mark) {
        Mark.STAR -> if (on) "Star" else "Unstar"
        Mark.SAVE -> if (on) "Save" else "Unsave"
    }
    return when {
        item.isMedia -> call("${verb}Media", MediaOuterClass.MediaStarRequest.newBuilder().setMediaId(FederatedMediaId.onServer(endpoint.host, item.id)).build()) {
            MediaOuterClass.MediaStars.parseFrom(it)
        }.say()
        federated -> call("${verb}FederatedPost", Posts.FederatedPostRequest.newBuilder().setPostId(item.id).build()) { Posts.FederatedPostStars.parseFrom(it) }.say()
        else -> call("${verb}Post", Posts.Post.newBuilder().setId(item.sourceId).build()) { Posts.Post.parseFrom(it) }.say()
    }
}

/** What this server says about each of [ids] (posts and media together). */
suspend fun RellmDataSource.stars(ids: List<String>): Map<String, MarkSay> = coroutineScope {
    val (media, posts) = ids.partition(FederatedMediaId::isMedia)
    val ofPosts = async { if (posts.isEmpty()) emptyMap() else federatedStars(posts, 0).starsList.associate { it.postId to it.say() } }
    val ofMedia = async { if (media.isEmpty()) emptyMap() else mediaStars(media, 0).starsList.associate { FederatedMediaId.namedBy(endpoint.host, it.mediaId) to it.say() } }
    ofPosts.await() + ofMedia.await()
}

private suspend fun RellmDataSource.federatedStars(ids: List<String>, page: Int): Posts.GetFederatedStarsResponse =
    call("GetFederatedStars", Posts.GetFederatedStarsRequest.newBuilder().addAllPostIds(ids).setPage(page).build()) { Posts.GetFederatedStarsResponse.parseFrom(it) }

private suspend fun RellmDataSource.mediaStars(ids: List<String>, page: Int): MediaOuterClass.GetMediaStarsResponse =
    call("GetMediaStars", MediaOuterClass.GetMediaStarsRequest.newBuilder().addAllMediaIds(ids.map { FederatedMediaId.onServer(endpoint.host, it) }).setPage(page).build()) {
        MediaOuterClass.GetMediaStarsResponse.parseFrom(it)
    }

data class StarredByPage(val people: List<StarredBy>, val hasMore: Boolean)

/** The people who starred an item on this server, latest first, as far as the reader may see their profiles. */
suspend fun RellmDataSource.starredBy(id: String, page: Int): StarredByPage =
    if (FederatedMediaId.isMedia(id)) mediaStars(listOf(id), page).let { r -> StarredByPage(r.starredByList.map { StarredBy(adapter.author(it.user), it.starredAt.toInstant()) }, r.hasNextPage) }
    else federatedStars(listOf(id), page).let { r -> StarredByPage(r.starredByList.map { StarredBy(adapter.author(it.user), it.starredAt.toInstant()) }, r.hasNextPage) }

/**
 * [hasMore]: there are others. [olderMedia]: what was read, but isn't in [items] as there are posts to come before it ([MarkedItem.merge]); the list of
 * media alone has it.
 */
data class MarkedPage(val items: List<MarkedItem>, val hasMore: Boolean, val olderMedia: List<MarkedItem> = emptyList())

/** The account's stars or saves, posts and media in one list, latest first: up to [limit] of each. */
suspend fun RellmDataSource.marked(mark: Mark, limit: Int): MarkedPage = coroutineScope {
    val posts = async { collect(limit) { markedPosts(mark, it) } }
    val media = async { collect(limit) { markedMedia(mark, it) } }
    val (ofPosts, ofMedia) = posts.await() to media.await()
    MarkedItem.merge(ofPosts.items, ofPosts.hasMore, ofMedia.items, ofMedia.hasMore)
}

private suspend fun collect(limit: Int, page: suspend (Int) -> MarkedPage): MarkedPage {
    val items = mutableListOf<MarkedItem>()
    var number = 0
    while (true) {
        val next = page(number++)
        items += next.items
        if (!next.hasMore || items.size >= limit) return MarkedPage(items, next.hasMore)
    }
}

private suspend fun RellmDataSource.markedPosts(mark: Mark, page: Int): MarkedPage {
    val adapter = adapterNow()
    val (marked, hasMore) = if (mark == Mark.STAR) {
        call("GetStarredPosts", Posts.GetStarredPostsRequest.newBuilder().setPage(page).build()) { Posts.GetStarredPostsResponse.parseFrom(it) }.let { it.postsList to it.hasNextPage }
    } else {
        call("GetSavedPosts", Posts.GetSavedPostsRequest.newBuilder().setPage(page).build()) { Posts.GetSavedPostsResponse.parseFrom(it) }.let { it.postsList to it.hasNextPage }
    }
    val items = marked.mapNotNull { entry ->
        val at = entry.markedAt.toInstant()
        if (entry.hasPost()) MarkedItem(adapter.post(entry.post), at)
        else MarkedItem.named(if ('@' in entry.postId) entry.postId else "${entry.postId}@${endpoint.host.lowercase()}", at)
    }
    return MarkedPage(items, hasMore)
}

private suspend fun RellmDataSource.markedMedia(mark: Mark, page: Int): MarkedPage {
    val (marked, hasMore) = if (mark == Mark.STAR) {
        call("GetStarredMedia", MediaOuterClass.GetStarredMediaRequest.newBuilder().setPage(page).build()) { MediaOuterClass.GetStarredMediaResponse.parseFrom(it) }.let { it.mediaList to it.hasNextPage }
    } else {
        call("GetSavedMedia", MediaOuterClass.GetSavedMediaRequest.newBuilder().setPage(page).build()) { MediaOuterClass.GetSavedMediaResponse.parseFrom(it) }.let { it.mediaList to it.hasNextPage }
    }
    val items = marked.mapNotNull { entry ->
        val at = entry.markedAt.toInstant()
        if (entry.hasMedia()) MarkedItem(MediaAdapter(endpoint).item(entry.media), at) else MarkedItem.named(FederatedMediaId.namedBy(endpoint.host, entry.mediaId), at)
    }
    return MarkedPage(items, hasMore)
}

/** The dates of events whose own posts these are (what a starred event is), each as one calendar entry. */
suspend fun RellmDataSource.occasions(postIds: List<String>): List<FeedEvent> =
    if (postIds.isEmpty()) emptyList()
    else adapterNow().let { adapter -> call("GetEvents", Events.GetEventsRequest.newBuilder().addAllOccasionPostIds(postIds).build()) { Events.GetEventsResponse.parseFrom(it) }.eventsList.flatMap(adapter::events) }

/** Adds a post to a connected account's Mastodon bookmarks or Bluesky saved posts, or takes it out. */
suspend fun AccountService.setServerSave(saving: Boolean, source: FeedSource, sourceId: String, permalink: String?, accountId: String) {
    when (source.kind) {
        SourceKind.MASTODON -> {
            val reference = mastodonReference(source, sourceId, permalink, accountId)
            performMastodon(accountId) { mastodonApi.setBookmark(saving, mastodonApi.localStatusId(sourceId, reference, it), it.instanceHost, it.accessToken) }
        }
        SourceKind.BLUESKY -> performBluesky(accountId) { blueskyApi.setBookmark(saving, sourceId, it.pdsHost, it.accessJwt) }
        SourceKind.RELLM -> throw AccountException(AccountError.UNKNOWN_ACCOUNT)
    }
}

/**
 * How the account's own instance can find a status that was read through another one: by its ActivityPub `uri` (from its origin instance; its web
 * address if that can't be read). Null when it was read through the account's own, where its ID will do.
 */
suspend fun AccountService.mastodonReference(source: FeedSource, sourceId: String, permalink: String?, accountId: String): String? {
    val account = book.mastodon.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
    if (account.instanceHost.equals(source.host, ignoreCase = true)) return null
    val origin = try {
        mastodonApi.status(sourceId, source.host, null)
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e
    } catch (e: Exception) { null }
    return origin["uri"].text ?: permalink ?: throw MastodonException(MastodonException.Kind.HTTP, 404)
}

/** The status's ID on the account's instance. */
suspend fun MastodonApi.localStatusId(id: String, reference: String?, account: MastodonAccount): String =
    if (reference == null) id else resolveStatusId(reference, account.instanceHost, account.accessToken) ?: throw MastodonException(MastodonException.Kind.HTTP, 404)

/** One page of what a connected Mastodon account has bookmarked, newest first. */
suspend fun FeedLoader.bookmarks(account: MastodonAccount, cursor: String?): FeedLoader.Page {
    var askedAt = java.time.Instant.now()
    val result = accounts.performMastodon(account.id) { a ->
        askedAt = java.time.Instant.now()
        accounts.mastodonApi.bookmarks(a.instanceHost, a.accessToken, cursor)
    }
    val adapter = MastodonAdapter(account.instanceHost, account.id, askedAt)
    return FeedLoader.Page(result.statuses.mapNotNull { adapter.post(it) }, result.next)
}

/** One page of a connected Bluesky account's saved posts, newest first. */
suspend fun FeedLoader.savedPosts(account: BlueskyAccount, cursor: String?): FeedLoader.Page {
    var askedAt = java.time.Instant.now()
    val result = accounts.performBluesky(account.id) { a ->
        askedAt = java.time.Instant.now()
        accounts.blueskyApi.bookmarks(a.pdsHost, a.accessJwt, cursor)
    }
    val adapter = BlueskyAdapter(account.id, askedAt)
    // (A saved post that is gone comes without one.)
    return FeedLoader.Page(result.items.mapNotNull { item -> item["item"]?.let(adapter::post) }, result.cursor)
}
