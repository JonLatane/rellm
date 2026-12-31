package org.rellm.core.federation

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.rellm.core.HttpRequest
import org.rellm.core.HttpTransport
import org.rellm.core.OkHttpTransport
import java.time.Instant
import java.time.format.DateTimeFormatter
import java.time.ZoneOffset

class BlueskyException(val kind: Kind, val status: Int = 0) : Exception("bluesky $kind $status") {
    enum class Kind { INVALID_HANDLE, UNSAFE_PDS, COULD_NOT_FIND_ACCOUNT, INVALID_CREDENTIALS, EXPIRED_TOKEN, SESSION_ENDED, RATE_LIMITED, HTTP, MALFORMED,
        /** The PDS has no such record (`RecordNotFound`). */ RECORD_NOT_FOUND,
        /** A conditional write named a record version (`swapRecord`) that is no longer current (`InvalidSwap`). */ INVALID_SWAP }
}

/** Bluesky's XRPC API: sessions (an App Password, never the account password) and feeds. */
class BlueskyApi(private val transport: HttpTransport = OkHttpTransport(), private val timeoutMs: Long = 20_000) {
    data class Session(val did: String, val handle: String, val accessJwt: String, val refreshJwt: String)
    data class FeedPage(val items: List<JSON>, val cursor: String?)

    sealed interface Feed {
        data object Timeline : Feed
        data object WhatsHot : Feed
        data class Author(val actor: String) : Feed
    }

    // Finding the PDS

    suspend fun resolvePds(handle: String): String {
        val normalized = normalizeHandle(handle) ?: throw BlueskyException(BlueskyException.Kind.INVALID_HANDLE)
        val resolved = get(PUBLIC_HOST, "com.atproto.identity.resolveHandle", listOf("handle" to normalized))
        val did = resolved["did"].text ?: throw BlueskyException(BlueskyException.Kind.COULD_NOT_FIND_ACCOUNT)
        return pds(did)
    }

    suspend fun pds(did: String): String {
        val url = when {
            did.startsWith("did:plc:") -> "https://plc.directory/$did"
            did.startsWith("did:web:") -> {
                val host = did.removePrefix("did:web:").replace("%3A", ":")
                if (!isSafePdsHost(host)) throw BlueskyException(BlueskyException.Kind.UNSAFE_PDS)
                "https://$host/.well-known/did.json"
            }
            else -> throw BlueskyException(BlueskyException.Kind.COULD_NOT_FIND_ACCOUNT)
        }
        val response = transport.send(HttpRequest(url, "GET", mapOf("Accept" to "application/json"), null, timeoutMs))
        val document = if (response.status == 200) runCatching { parseJson(response.body) }.getOrNull() else null
            ?: throw BlueskyException(BlueskyException.Kind.COULD_NOT_FIND_ACCOUNT)
        for (service in document["service"].array) {
            if (service["id"].text?.endsWith("#atproto_pds") != true) continue
            val endpoint = service["serviceEndpoint"].text ?: continue
            if (!endpoint.startsWith("https://")) continue
            val host = runCatching { java.net.URI(endpoint).host }.getOrNull() ?: continue
            if (isSafePdsHost(host)) return host
        }
        throw BlueskyException(BlueskyException.Kind.UNSAFE_PDS)
    }

    // Sessions

    suspend fun createSession(pds: String, identifier: String, appPassword: String): Session {
        if (!isSafePdsHost(pds)) throw BlueskyException(BlueskyException.Kind.UNSAFE_PDS)
        val body = buildJsonObject { put("identifier", identifier); put("password", appPassword) }.toString().toByteArray()
        return session(post(pds, "com.atproto.server.createSession", body, null))
    }

    suspend fun refreshSession(pds: String, refreshJwt: String): Session {
        if (!isSafePdsHost(pds)) throw BlueskyException(BlueskyException.Kind.UNSAFE_PDS)
        return try {
            session(post(pds, "com.atproto.server.refreshSession", null, refreshJwt))
        } catch (e: BlueskyException) {
            if (e.kind == BlueskyException.Kind.INVALID_CREDENTIALS || e.kind == BlueskyException.Kind.EXPIRED_TOKEN) throw BlueskyException(BlueskyException.Kind.SESSION_ENDED)
            throw e
        }
    }

    private fun session(json: JSON) = Session(
        json["did"].text ?: throw BlueskyException(BlueskyException.Kind.MALFORMED), json["handle"].text ?: json["did"].text!!,
        json["accessJwt"].text ?: throw BlueskyException(BlueskyException.Kind.MALFORMED), json["refreshJwt"].text ?: throw BlueskyException(BlueskyException.Kind.MALFORMED),
    )

    // Reads

    suspend fun feed(feed: Feed, host: String?, accessJwt: String?, cursor: String? = null, limit: Int = 30, appView: String? = null): FeedPage {
        val query = mutableListOf("limit" to limit.toString())
        val method = when (feed) {
            Feed.Timeline -> { query += "algorithm" to "reverse-chronological"; "app.bsky.feed.getTimeline" }
            Feed.WhatsHot -> { query += "feed" to WHATS_HOT_FEED; "app.bsky.feed.getFeed" }
            is Feed.Author -> { query += "actor" to feed.actor; query += "filter" to "posts_no_replies"; "app.bsky.feed.getAuthorFeed" }
        }
        if (cursor != null) query += "cursor" to cursor
        // An anonymous read goes to the AppView the server recommends (a public-looking name), else to Bluesky's own.
        val anonymous = appView?.takeIf(::isSafePdsHost) ?: PUBLIC_HOST
        val json = get(if (accessJwt == null) anonymous else (host ?: DEFAULT_PDS), method, query, accessJwt)
        return FeedPage(json["feed"].array, json["cursor"].text)
    }

    suspend fun searchPosts(query: String, latest: Boolean, until: Instant?, host: String?, accessJwt: String?, cursor: String? = null, limit: Int = 20, appView: String? = null): FeedPage {
        val items = mutableListOf("q" to query, "sort" to if (latest) "latest" else "top", "limit" to limit.toString())
        if (until != null) items += "until" to timestamp(until)
        if (cursor != null) items += "cursor" to cursor
        val anonymous = (appView?.takeIf(::isSafePdsHost) ?: PUBLIC_HOST).let { if (it == PUBLIC_HOST) "api.bsky.app" else it }
        val json = get(if (accessJwt == null) anonymous else (host ?: DEFAULT_PDS), "app.bsky.feed.searchPosts", items, accessJwt)
        return FeedPage(json["posts"].array, json["cursor"].text)
    }

    suspend fun likes(actor: String, host: String?, accessJwt: String, cursor: String? = null, limit: Int = 30): FeedPage {
        val query = mutableListOf("actor" to actor, "limit" to limit.toString())
        if (cursor != null) query += "cursor" to cursor
        val json = get(host ?: DEFAULT_PDS, "app.bsky.feed.getActorLikes", query, accessJwt)
        return FeedPage(json["feed"].array, json["cursor"].text)
    }

    /** `app.bsky.bookmark.getBookmarks`: the account's own saved posts, newest first (each item's post is its `item`). */
    suspend fun bookmarks(host: String, accessJwt: String, cursor: String? = null, limit: Int = 30): FeedPage {
        val query = mutableListOf("limit" to limit.toString())
        if (cursor != null) query += "cursor" to cursor
        val json = get(host, "app.bsky.bookmark.getBookmarks", query, accessJwt)
        return FeedPage(json["bookmarks"].array, json["cursor"].text)
    }

    /**
     * Saves the post at [uri] for the account, or takes it off its saved posts. Unlike a like this is no record in the account's repository, just
     * the AppView's own private note, so it shows in [bookmarks] at once and both are fine to repeat.
     */
    suspend fun setBookmark(save: Boolean, uri: String, pds: String, accessJwt: String) {
        val cid = if (save) likeTarget(uri, pds, accessJwt).cid else null
        val body = buildJsonObject { put("uri", uri); if (cid != null) put("cid", cid) }.toString().toByteArray()
        // (Neither answers with a body.)
        send(pds, "app.bsky.bookmark.${if (save) "createBookmark" else "deleteBookmark"}", body, accessJwt)
    }

    suspend fun postThread(uri: String, host: String?, accessJwt: String?, appView: String? = null, conversation: Boolean = true): JSON {
        val anonymous = appView?.takeIf(::isSafePdsHost) ?: PUBLIC_HOST
        return get(if (accessJwt == null) anonymous else (host ?: DEFAULT_PDS), "app.bsky.feed.getPostThread", listOf("uri" to uri, "depth" to (if (conversation) "6" else "0"), "parentHeight" to (if (conversation) "20" else "0")), accessJwt)
    }

    suspend fun profile(actor: String, host: String?, accessJwt: String?): JSON =
        get(if (accessJwt == null) PUBLIC_HOST else (host ?: DEFAULT_PDS), "app.bsky.actor.getProfile", listOf("actor" to actor), accessJwt)

    /** An `at://` record and the version of it, as a reply names its root and parent. */
    data class StrongRef(val uri: String, val cid: String) {
        internal fun json() = buildJsonObject { put("uri", uri); put("cid", cid) }
    }

    /** Creates an `app.bsky.feed.post` on the account's PDS (a reply when [reply] names its root and parent): the new record's URI. */
    suspend fun createPost(pds: String, accessJwt: String, did: String, text: String, facets: List<JSON> = emptyList(), reply: Pair<StrongRef, StrongRef>? = null): String {
        val record = buildJsonObject {
            put("\$type", "app.bsky.feed.post"); put("text", text); put("createdAt", timestamp(Instant.now()))
            if (facets.isNotEmpty()) put("facets", JsonArray(facets))
            if (reply != null) put("reply", buildJsonObject { put("root", reply.first.json()); put("parent", reply.second.json()) })
        }
        val body = buildJsonObject { put("repo", did); put("collection", "app.bsky.feed.post"); put("record", record) }.toString().toByteArray()
        return post(pds, "com.atproto.repo.createRecord", body, accessJwt)["uri"].text ?: throw BlueskyException(BlueskyException.Kind.MALFORMED)
    }

    /** The post as the AppView has it, seen by the account (`getPosts`). */
    suspend fun postView(uri: String, pds: String, accessJwt: String): JSON =
        get(pds, "app.bsky.feed.getPosts", listOf("uris" to uri), accessJwt)["posts"].array.firstOrNull() ?: throw BlueskyException(BlueskyException.Kind.RECORD_NOT_FOUND)

    /** The post's record on the account's own PDS, with the `cid` of this version of it. */
    suspend fun postRecord(uri: String, repo: String, pds: String, accessJwt: String): Pair<String, JsonObject> {
        val json = get(pds, "com.atproto.repo.getRecord", listOf("repo" to repo, "collection" to "app.bsky.feed.post", "rkey" to uri.substringAfterLast('/')), accessJwt)
        return (json["cid"].text ?: throw BlueskyException(BlueskyException.Kind.MALFORMED)) to (json["value"] as? JsonObject ?: throw BlueskyException(BlueskyException.Kind.MALFORMED))
    }

    /** Replaces the post's record (`putRecord`), only while [swapRecord] is still its current version. */
    suspend fun putPostRecord(uri: String, value: JsonObject, repo: String, pds: String, accessJwt: String, swapRecord: String) {
        val rkey = uri.substringAfterLast('/').takeIf { it.isNotEmpty() } ?: throw BlueskyException(BlueskyException.Kind.MALFORMED)
        val body = buildJsonObject { put("repo", repo); put("collection", "app.bsky.feed.post"); put("rkey", rkey); put("record", value); put("swapRecord", swapRecord) }.toString().toByteArray()
        post(pds, "com.atproto.repo.putRecord", body, accessJwt)
    }

    // Likes

    /** What a post's like needs: its `cid` (a like names the exact version it likes) and the account's own like of it, if any (`viewer.like`, the like record's `at://` URI), as the account's PDS sees the post. */
    data class LikeTarget(val cid: String, val viewerLike: String?)

    suspend fun likeTarget(uri: String, pds: String, accessJwt: String): LikeTarget {
        val post = get(pds, "app.bsky.feed.getPosts", listOf("uris" to uri), accessJwt)["posts"].array.firstOrNull()
        return LikeTarget(post["cid"].text ?: throw BlueskyException(BlueskyException.Kind.MALFORMED), post["viewer"]["like"].text)
    }

    /** Likes the post (`createRecord` of an `app.bsky.feed.like`): the new like record's URI. */
    suspend fun like(uri: String, cid: String, repo: String, pds: String, accessJwt: String, now: Instant = Instant.now()): String {
        val record = buildJsonObject {
            put("\$type", "app.bsky.feed.like"); put("createdAt", timestamp(now))
            put("subject", buildJsonObject { put("uri", uri); put("cid", cid) })
        }
        val body = buildJsonObject { put("repo", repo); put("collection", "app.bsky.feed.like"); put("record", record) }.toString().toByteArray()
        return post(pds, "com.atproto.repo.createRecord", body, accessJwt)["uri"].text ?: throw BlueskyException(BlueskyException.Kind.MALFORMED)
    }

    /**
     * Removes a like (`deleteRecord`, by the last part of its URI), only if [swapRecord] (the CID of the version that was checked) is still current: the PDS
     * answers `InvalidSwap` ([BlueskyException.Kind.INVALID_SWAP]) when another client has replaced it. The CID is required, never optional: a delete that
     * could drop it would be an unconditional one.
     */
    suspend fun unlike(likeUri: String, repo: String, pds: String, accessJwt: String, swapRecord: String) {
        val rkey = likeUri.split('/').lastOrNull()?.takeIf { it.isNotEmpty() } ?: throw BlueskyException(BlueskyException.Kind.MALFORMED)
        val body = buildJsonObject { put("repo", repo); put("collection", "app.bsky.feed.like"); put("rkey", rkey); put("swapRecord", swapRecord) }.toString().toByteArray()
        post(pds, "com.atproto.repo.deleteRecord", body, accessJwt)
    }

    /** A like record as the account's own PDS has it: the post it likes and the record's `cid`. */
    data class LikeRecord(val subject: String, val cid: String?)

    /**
     * The like record at [likeUri] on the account's own PDS (`getRecord`, which -- unlike the AppView's `viewer.like` -- knows a deletion at once, and one made by
     * another client), or null when the PDS says it has no such record (`RecordNotFound` only: any other failure is thrown, so an outage never reads as "not
     * liked"). A record key says nothing about which post it likes, so a caller about to delete one checks `subject` first.
     */
    suspend fun likeRecord(likeUri: String, repo: String, pds: String, accessJwt: String): LikeRecord? {
        val rkey = likeUri.split('/').lastOrNull()?.takeIf { it.isNotEmpty() } ?: return null
        return try {
            val record = get(pds, "com.atproto.repo.getRecord", listOf("repo" to repo, "collection" to "app.bsky.feed.like", "rkey" to rkey), accessJwt)
            LikeRecord(record["value"]["subject"]["uri"].text ?: "", record["cid"].text)
        } catch (e: BlueskyException) {
            if (e.kind == BlueskyException.Kind.RECORD_NOT_FOUND) null else throw e
        }
    }

    // Transport

    private suspend fun get(host: String, method: String, query: List<Pair<String, String>>, bearer: String? = null): JSON {
        val url = "https://$host/xrpc/$method" + if (query.isEmpty()) "" else "?" + MastodonApi.formEncode(query)
        val headers = mutableMapOf("Accept" to "application/json")
        if (bearer != null) headers["Authorization"] = "Bearer $bearer"
        return json(run(HttpRequest(url, "GET", headers, null, timeoutMs)))
    }

    private suspend fun post(host: String, method: String, body: ByteArray?, bearer: String?): JSON = json(send(host, method, body, bearer))

    /** [post] for a method that may answer with nothing. */
    private suspend fun send(host: String, method: String, body: ByteArray?, bearer: String?): ByteArray {
        val headers = mutableMapOf("Accept" to "application/json")
        if (body != null) headers["Content-Type"] = "application/json"
        if (bearer != null) headers["Authorization"] = "Bearer $bearer"
        return run(HttpRequest("https://$host/xrpc/$method", "POST", headers, body ?: ByteArray(0), timeoutMs))
    }

    private fun json(body: ByteArray): JSON = try { parseJson(body) } catch (e: Exception) { throw BlueskyException(BlueskyException.Kind.MALFORMED) }

    private suspend fun run(request: HttpRequest): ByteArray {
        val response = transport.send(request)
        if (response.status !in 200..299) {
            val error = runCatching { parseJson(response.body)["error"].text }.getOrNull()
            throw when {
                error == "ExpiredToken" || error == "InvalidToken" || error == "AuthenticationRequired" -> BlueskyException(BlueskyException.Kind.EXPIRED_TOKEN)
                response.status == 401 || (response.status == 400 && error == "AuthFactorTokenRequired") -> BlueskyException(BlueskyException.Kind.INVALID_CREDENTIALS)
                response.status == 429 -> BlueskyException(BlueskyException.Kind.RATE_LIMITED)
                error == "RecordNotFound" -> BlueskyException(BlueskyException.Kind.RECORD_NOT_FOUND)
                error == "InvalidSwap" -> BlueskyException(BlueskyException.Kind.INVALID_SWAP)
                else -> BlueskyException(BlueskyException.Kind.HTTP, response.status)
            }
        }
        return response.body
    }

    companion object {
        const val PUBLIC_HOST = "public.api.bsky.app"
        const val WHATS_HOT_FEED = "at://did:plc:z72i7hdynmk6r22z27h6tvur/app.bsky.feed.generator/whats-hot"
        const val DEFAULT_PDS = "bsky.social"

        /** A credential is only ever sent to an HTTPS, public-looking hostname: never an IP literal or an internal name. */
        fun isSafePdsHost(host: String): Boolean {
            val lower = host.lowercase()
            if (!lower.contains('.') || lower.length > 253 || lower.startsWith(".") || lower.endsWith(".") || lower.contains("..")) return false
            if (!lower.all { it.code < 128 && (it.isLetterOrDigit() || it == '-' || it == '.') }) return false
            if (lower.split('.').all { part -> part.all { it.isDigit() } }) return false
            val internal = listOf(".local", ".internal", ".localhost", ".lan", ".home", ".corp", ".intranet", ".test", ".invalid", ".example")
            return internal.none { lower.endsWith(it) } && lower != "localhost"
        }

        fun normalizeHandle(input: String): String? {
            var handle = input.trim().lowercase()
            if (handle.startsWith("@")) handle = handle.drop(1)
            if (handle.startsWith("at://")) handle = handle.drop(5)
            if (!handle.contains('.') || handle.length > 253 || !handle.all { it.code < 128 && (it.isLetterOrDigit() || it == '-' || it == '.') }) return null
            return handle
        }

        fun timestamp(date: Instant): String = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss'Z'").withZone(ZoneOffset.UTC).format(date)
    }
}
