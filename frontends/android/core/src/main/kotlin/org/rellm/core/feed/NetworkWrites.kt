package org.rellm.core.feed

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.rellm.core.accounts.AccountError
import org.rellm.core.accounts.AccountException
import org.rellm.core.accounts.AccountBook
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.serverStarAccountId
import org.rellm.core.federation.BlueskyApi.StrongRef
import org.rellm.core.federation.BlueskyException
import org.rellm.core.federation.JSON
import org.rellm.core.federation.MastodonException
import org.rellm.core.federation.array
import org.rellm.core.federation.bool
import org.rellm.core.federation.date
import org.rellm.core.federation.get
import org.rellm.core.federation.int
import org.rellm.core.federation.string
import org.rellm.core.federation.text
import java.time.Duration
import java.time.Instant

// Posting, replying and editing on Mastodon and Bluesky through a connected account -- the web app's `Shared.Federation.Actions`.
// The iOS app's `NetworkWrites.swift` follows the same rules: keep them in step.

enum class NetworkWriteProblem(val message: String) {
    /** Bluesky lets a post be edited once, within five minutes. */
    EDIT_WINDOW_CLOSED("Bluesky only allows editing within five minutes of posting."),
    ALREADY_EDITED("Bluesky only allows a post to be edited once."),
    /** Mastodon drops a status's poll when it is edited without one, so such a status isn't edited here. */
    HAS_POLL("This post has a poll: edit it on your Mastodon instance."),
    /** The author limited who can reply (a Bluesky thread gate). */
    REPLIES_LIMITED("The author has limited who can reply to this post."),
    TOO_LONG("Bluesky posts can be at most ${BlueskyRules.MAX_LENGTH} characters."),
}

class NetworkWriteException(val problem: NetworkWriteProblem) : Exception(problem.message)

object BlueskyRules {
    const val MAX_LENGTH = 300
    val EDIT_WINDOW: Duration = Duration.ofMinutes(5)

    /** Characters as a reader counts them (Bluesky's limit is in graphemes). */
    fun length(text: String): Int {
        val breaks = java.text.BreakIterator.getCharacterInstance()
        breaks.setText(text)
        var count = 0
        while (breaks.next() != java.text.BreakIterator.DONE) count++
        return count
    }

    fun check(text: String) { if (length(text) > MAX_LENGTH) throw NetworkWriteException(NetworkWriteProblem.TOO_LONG) }
}

/**
 * The connected account that can edit [post], or null. Mastodon: the post's author, read from the account's own instance. Bluesky: the
 * enabled account that wrote it, while it is unedited and less than five minutes old.
 */
fun AccountBook.networkEditAccountId(post: FeedPost, now: Instant = Instant.now()): String? = when (post.source.kind) {
    SourceKind.MASTODON -> enabledMastodon.firstOrNull {
        it.instanceHost.equals(post.source.host, ignoreCase = true) && post.author.handle.equals("@${it.username}@${it.instanceHost}", ignoreCase = true)
    }?.id
    SourceKind.BLUESKY -> if (post.editedAt != null || Duration.between(post.createdAt, now) >= BlueskyRules.EDIT_WINDOW) null
    else enabledBluesky.firstOrNull { it.did == post.author.id }?.id
    SourceKind.RELLM -> null
}

/** What a reply to [post] starts with: Mastodon only threads a reply to the people it mentions, so its author's handle. */
fun AccountBook.replyPrefill(post: FeedPost): String {
    if (post.source.kind != SourceKind.MASTODON) return ""
    val account = serverStarAccountId(post.source)?.let { id -> mastodon.firstOrNull { it.id == id } } ?: return ""
    return if (post.author.handle.equals("@${account.username}@${account.instanceHost}", ignoreCase = true)) "" else post.author.handle + " "
}

object BlueskyFacets {
    /**
     * The rich-text facets for [text]: those of [previous] (an edited record's text and facets) whose covered text is still there -- mentions
     * and shortened links can't be told from the text alone -- and links and #tags found in the rest. Offsets are UTF-8 bytes.
     */
    fun facets(text: String, previous: Pair<String, List<JSON>>? = null): List<JSON> {
        val bytes = text.toByteArray()
        val taken = mutableListOf<IntRange>()
        val result = mutableListOf<Pair<Int, JSON>>()
        fun free(start: Int, end: Int) = taken.none { start <= it.last && it.first < end }
        fun add(start: Int, end: Int, features: JSON) {
            taken += start until end
            result += start to buildJsonObject {
                put("index", buildJsonObject { put("byteStart", start); put("byteEnd", end) })
                put("features", features)
            }
        }

        if (previous != null) {
            val old = previous.first.toByteArray()
            for (facet in previous.second) {
                val start = facet["index"]["byteStart"].int ?: continue
                val end = facet["index"]["byteEnd"].int ?: continue
                val features = facet["features"] ?: continue
                if (start < 0 || start >= end || end > old.size) continue
                val length = end - start
                val at = (0..bytes.size - length).firstOrNull { i -> free(i, i + length) && (0 until length).all { bytes[i + it] == old[start + it] } } ?: continue
                add(at, at + length, features)
            }
        }

        for (word in Regex("\\S+").findAll(text)) {
            val trimmed = word.value.trimStart('(', '[', '{', '"', '\'')
            val token = trimmed.trimEnd('.', ',', ';', ':', '!', '?', ')', ']', '}', '"', '\'')
            val start = text.substring(0, word.range.first + (word.value.length - trimmed.length)).toByteArray().size
            val end = start + token.toByteArray().size
            val feature = when {
                (token.startsWith("https://") || token.startsWith("http://")) && token.length > 8 -> buildJsonObject { put("\$type", "app.bsky.richtext.facet#link"); put("uri", token) }
                token.startsWith("#") && token.length in 2..65 && !token.drop(1).all { it.isDigit() } && '#' !in token.drop(1) -> buildJsonObject { put("\$type", "app.bsky.richtext.facet#tag"); put("tag", token.drop(1)) }
                else -> continue
            }
            if (free(start, end)) add(start, end, JsonArray(listOf(feature)))
        }
        return result.sortedBy { it.first }.map { it.second }
    }
}

/** A new top-level post as [accountId] (a Mastodon account's is public). */
suspend fun AccountService.createNetworkPost(text: String, accountId: String) {
    if (book.mastodon.any { it.id == accountId }) {
        performMastodon(accountId) { mastodonApi.post(it.instanceHost, it.accessToken, text) }
    } else {
        BlueskyRules.check(text)
        val facets = BlueskyFacets.facets(text)
        performBluesky(accountId) { blueskyApi.createPost(it.pdsHost, it.accessJwt, it.did, text, facets) }
    }
}

/** Replies to a Mastodon or Bluesky post as [accountId] ([serverStarAccountId]). */
suspend fun AccountService.reply(post: FeedPost, text: String, accountId: String) {
    when (post.source.kind) {
        SourceKind.MASTODON -> {
            val account = book.mastodon.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
            // A status ID means something only to the instance that served it (as for a star).
            var reference: String? = null
            if (!account.instanceHost.equals(post.source.host, ignoreCase = true)) {
                val origin = runCatching { mastodonApi.status(post.sourceId, post.source.host, null) }.getOrNull()
                reference = origin["uri"].text ?: post.permalink ?: throw MastodonException(MastodonException.Kind.HTTP, 404)
            }
            performMastodon(accountId) { a ->
                val id = reference?.let { mastodonApi.resolveStatusId(it, a.instanceHost, a.accessToken) ?: throw MastodonException(MastodonException.Kind.HTTP, 404) } ?: post.sourceId
                // A reply is never more public than what it answers.
                val parent = mastodonApi.status(id, a.instanceHost, a.accessToken)
                mastodonApi.post(a.instanceHost, a.accessToken, text, inReplyTo = id, visibility = parent["visibility"].text ?: "unlisted")
            }
        }
        SourceKind.BLUESKY -> {
            BlueskyRules.check(text)
            val facets = BlueskyFacets.facets(text)
            performBluesky(accountId) { a ->
                val view = blueskyApi.postView(post.sourceId, a.pdsHost, a.accessJwt)
                if (view["viewer"]["replyDisabled"].bool == true) throw NetworkWriteException(NetworkWriteProblem.REPLIES_LIMITED)
                val parent = StrongRef(post.sourceId, view["cid"].text ?: throw BlueskyException(BlueskyException.Kind.MALFORMED))
                val above = view["record"]["reply"]["root"]
                val uri = above["uri"].text
                val cid = above["cid"].text
                val root = if (uri != null && cid != null) StrongRef(uri, cid) else parent
                blueskyApi.createPost(a.pdsHost, a.accessJwt, a.did, text, facets, root to parent)
            }
        }
        SourceKind.RELLM -> throw AccountException(AccountError.UNKNOWN_ACCOUNT)
    }
}

/** The text an edit of [post] starts from: what was typed, not what is drawn. */
suspend fun AccountService.networkEditSource(post: FeedPost, accountId: String): String = when (post.source.kind) {
    SourceKind.MASTODON -> performMastodon(accountId) { mastodonApi.statusSource(post.sourceId, it.instanceHost, it.accessToken) }
    SourceKind.BLUESKY -> performBluesky(accountId) { blueskyApi.postRecord(post.sourceId, it.did, it.pdsHost, it.accessJwt).second["text"].string.orEmpty() }
    SourceKind.RELLM -> throw AccountException(AccountError.UNKNOWN_ACCOUNT)
}

/** Replaces the text of the account's own post, keeping everything else about it. */
suspend fun AccountService.editNetworkPost(post: FeedPost, text: String, accountId: String, now: () -> Instant = { Instant.now() }) {
    when (post.source.kind) {
        SourceKind.MASTODON -> performMastodon(accountId) { a ->
            val status = mastodonApi.status(post.sourceId, a.instanceHost, a.accessToken)
            if (status["poll"] != null) throw NetworkWriteException(NetworkWriteProblem.HAS_POLL)
            mastodonApi.editStatus(
                post.sourceId, text, status["spoiler_text"].text.orEmpty(), status["sensitive"].bool ?: false,
                status["media_attachments"].array.mapNotNull { it["id"].text }, a.instanceHost, a.accessToken,
            )
        }
        SourceKind.BLUESKY -> {
            BlueskyRules.check(text)
            performBluesky(accountId) { a ->
                // Checked before writing: the PDS takes any edit, and one Bluesky then refuses would leave the record and the post everyone
                // sees saying different things.
                val view = blueskyApi.postView(post.sourceId, a.pdsHost, a.accessJwt)
                if (view["editedAt"] != null) throw NetworkWriteException(NetworkWriteProblem.ALREADY_EDITED)
                val indexed = view["indexedAt"].date
                if (indexed == null || Duration.between(indexed, now()) >= BlueskyRules.EDIT_WINDOW) throw NetworkWriteException(NetworkWriteProblem.EDIT_WINDOW_CLOSED)
                val (cid, value) = blueskyApi.postRecord(post.sourceId, a.did, a.pdsHost, a.accessJwt)
                // Bluesky may not show an edit yet: a record that differs from the post it shows has already had one.
                if (view["cid"].text != cid) throw NetworkWriteException(NetworkWriteProblem.ALREADY_EDITED)
                val facets = BlueskyFacets.facets(text, (value["text"].string.orEmpty()) to value["facets"].array)
                val edited = (value + ("text" to JsonPrimitive(text))).toMutableMap()
                if (facets.isEmpty()) edited.remove("facets") else edited["facets"] = JsonArray(facets)
                // Again, after the reads (and any token refresh before a retry), which take time.
                if (Duration.between(indexed, now()) >= BlueskyRules.EDIT_WINDOW) throw NetworkWriteException(NetworkWriteProblem.EDIT_WINDOW_CLOSED)
                blueskyApi.putPostRecord(post.sourceId, JsonObject(edited), a.did, a.pdsHost, a.accessJwt, cid)
            }
        }
        SourceKind.RELLM -> throw AccountException(AccountError.UNKNOWN_ACCOUNT)
    }
}
