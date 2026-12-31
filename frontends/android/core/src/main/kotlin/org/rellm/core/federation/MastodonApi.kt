package org.rellm.core.federation

import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.OkHttpTransport
import org.rellm.core.ServerEndpoint
import java.net.URLEncoder

class MastodonException(val kind: Kind, val status: Int = 0) : Exception("mastodon $kind $status") {
    enum class Kind { INVALID_INSTANCE, HTTP, UNAUTHORIZED, MALFORMED, REGISTRATION_FAILED }
}

/** A Mastodon instance's REST API: OAuth (with PKCE), timelines, statuses. */
class MastodonApi(private val transport: HttpTransport = OkHttpTransport(), private val timeoutMs: Long = 20_000) {
    data class RegisteredApp(val clientId: String, val clientSecret: String?)
    data class Tokens(val accessToken: String, val refreshToken: String?)
    data class Page(val statuses: List<JSON>, val next: String?)
    data class InstanceInfo(val logoUrl: String?, val title: String?)

    sealed interface Timeline {
        data object Home : Timeline
        data object Local : Timeline
        data object Trending : Timeline
        data class Account(val id: String) : Timeline
        /** Posts with media: under a hashtag, or this instance's own. */
        data class Media(val tag: String?) : Timeline
    }

    // OAuth

    /** [approving]: the reader typed this instance in to sign in to it, which approves it for their network for this call (it may be self-hosted there). */
    suspend fun registerApp(instance: String, redirectUri: String, clientName: String, website: String?, approving: Boolean = false): RegisteredApp {
        val fields = mutableListOf("client_name" to appName(clientName), "redirect_uris" to redirectUri, "scopes" to SCOPES)
        if (website != null) fields += "website" to website
        val json = send(instance, "/api/v1/apps", "POST", form = fields, approving = approving).first
        return RegisteredApp(json["client_id"].text ?: throw MastodonException(MastodonException.Kind.REGISTRATION_FAILED), json["client_secret"].text)
    }

    suspend fun exchangeCode(instance: String, clientId: String, clientSecret: String?, code: String, verifier: String, redirectUri: String, approving: Boolean = false): Tokens {
        val fields = mutableListOf("grant_type" to "authorization_code", "client_id" to clientId, "code" to code, "redirect_uri" to redirectUri, "code_verifier" to verifier)
        if (clientSecret != null) fields += "client_secret" to clientSecret
        return tokens(send(instance, "/oauth/token", "POST", form = fields, approving = approving).first)
    }

    suspend fun refresh(instance: String, clientId: String, clientSecret: String?, refreshToken: String): Tokens {
        val fields = mutableListOf("grant_type" to "refresh_token", "client_id" to clientId, "refresh_token" to refreshToken)
        if (clientSecret != null) fields += "client_secret" to clientSecret
        val tokens = tokens(send(instance, "/oauth/token", "POST", form = fields).first)
        return if (tokens.refreshToken == null) tokens.copy(refreshToken = refreshToken) else tokens
    }

    suspend fun revoke(instance: String, clientId: String, clientSecret: String?, token: String) {
        val fields = mutableListOf("client_id" to clientId, "token" to token)
        if (clientSecret != null) fields += "client_secret" to clientSecret
        runCatching { send(instance, "/oauth/revoke", "POST", form = fields) }
    }

    private fun tokens(json: JSON) = Tokens(json["access_token"].text ?: throw MastodonException(MastodonException.Kind.MALFORMED), json["refresh_token"].text)

    // Reads

    suspend fun verifyCredentials(instance: String, token: String, approving: Boolean = false): JSON =
        send(instance, "/api/v1/accounts/verify_credentials", token = token, approving = approving).first

    suspend fun lookupAccount(acct: String, instance: String, token: String?): JSON = send(instance, "/api/v1/accounts/lookup", token = token, query = listOf("acct" to acct)).first

    suspend fun status(id: String, instance: String, token: String?): JSON = send(instance, "/api/v1/statuses/${segment(id)}", token = token).first

    suspend fun context(id: String, instance: String, token: String?): Pair<List<JSON>, List<JSON>> {
        val json = send(instance, "/api/v1/statuses/${segment(id)}/context", token = token).first
        return json["ancestors"].array to json["descendants"].array
    }

    suspend fun instanceInfo(instance: String): InstanceInfo {
        val json = send(instance, "/api/v1/instance").first
        val thumbnail = json["thumbnail"].text ?: json["thumbnail"]["url"].text
        return InstanceInfo(MastodonAdapter.imageUrl(thumbnail), json["title"].text?.trim()?.takeIf { it.isNotEmpty() })
    }

    suspend fun favourites(instance: String, token: String, cursor: String? = null, limit: Int = 20): Page = list("favourites", instance, token, cursor, limit)

    /** The account's bookmarks (`GET /api/v1/bookmarks`), Mastodon's private saves, paged as the favourites are. */
    suspend fun bookmarks(instance: String, token: String, cursor: String? = null, limit: Int = 20): Page = list("bookmarks", instance, token, cursor, limit)

    private suspend fun list(name: String, instance: String, token: String, cursor: String?, limit: Int): Page {
        val query = mutableListOf("limit" to limit.toString())
        if (cursor != null) query += "max_id" to cursor
        val (json, response) = send(instance, "/api/v1/$name", token = token, query = query)
        val statuses = json.array
        return Page(statuses, if (statuses.isEmpty()) null else nextCursor(response.header("Link")))
    }

    suspend fun timeline(timeline: Timeline, instance: String, token: String?, cursor: String? = null, limit: Int = 20): Page {
        val query = mutableListOf("limit" to limit.toString())
        val path = when (timeline) {
            Timeline.Home -> "/api/v1/timelines/home"
            Timeline.Local -> { query += "local" to "true"; "/api/v1/timelines/public" }
            Timeline.Trending -> "/api/v1/trends/statuses"
            is Timeline.Account -> { query += "exclude_replies" to "true"; query += "exclude_reblogs" to "true"; "/api/v1/accounts/${segment(timeline.id)}/statuses" }
            is Timeline.Media -> {
                if (timeline.tag == null) query += "local" to "true"
                query += "only_media" to "true"
                if (timeline.tag == null) "/api/v1/timelines/public" else "/api/v1/timelines/tag/${segment(timeline.tag)}"
            }
        }
        if (cursor != null) query += (if (timeline == Timeline.Trending) "offset" else "max_id") to cursor
        val statuses = send(instance, path, token = token, query = query).first.array
        val next = if (timeline == Timeline.Trending) {
            if (statuses.isEmpty()) null else ((cursor?.toIntOrNull() ?: 0) + statuses.size).toString()
        } else statuses.lastOrNull()["id"].text
        return Page(statuses, next)
    }

    /** `POST /api/v1/statuses`: a status, or a reply to [inReplyTo] (an ID on this instance). Returns the created status. */
    suspend fun post(instance: String, token: String, text: String, inReplyTo: String? = null, visibility: String = "public"): JSON {
        val fields = mutableListOf("status" to text, "visibility" to visibility)
        if (inReplyTo != null) fields += "in_reply_to_id" to inReplyTo
        return send(instance, "/api/v1/statuses", "POST", token, form = fields).first
    }

    /** `GET /api/v1/statuses/:id/source`: the text as it was typed (the status itself only has HTML). */
    suspend fun statusSource(id: String, instance: String, token: String): String =
        send(instance, "/api/v1/statuses/${segment(id)}/source", token = token).first["text"].string ?: throw MastodonException(MastodonException.Kind.MALFORMED)

    /** `PUT /api/v1/statuses/:id`. Anything left out is removed by the instance, so the content warning, the sensitive flag and the attachments are sent back as they are. */
    suspend fun editStatus(id: String, text: String, spoiler: String, sensitive: Boolean, mediaIds: List<String>, instance: String, token: String) {
        val fields = listOf("status" to text, "spoiler_text" to spoiler, "sensitive" to sensitive.toString()) + mediaIds.map { "media_ids[]" to it }
        send(instance, "/api/v1/statuses/${segment(id)}", "PUT", token, form = fields)
    }

    // Favourites

    /** `POST /api/v1/statuses/:id/favourite` (or `/unfavourite`) as the account: the status afterwards (with its `favourites_count`). [id] must be the account's own instance's ID for it ([resolveStatusId]). */
    suspend fun setFavourite(favourite: Boolean, id: String, instance: String, token: String): JSON =
        send(instance, "/api/v1/statuses/${segment(id)}/${if (favourite) "favourite" else "unfavourite"}", "POST", token).first

    /**
     * Bookmarks a status, or takes it out. Needs the `write:bookmarks` scope, which an account connected before the app asked for it doesn't have
     * (a 403): it has to be connected again.
     */
    suspend fun setBookmark(bookmark: Boolean, id: String, instance: String, token: String): JSON =
        send(instance, "/api/v1/statuses/${segment(id)}/${if (bookmark) "bookmark" else "unbookmark"}", "POST", token).first

    /** The account's own instance's ID for a status known by its ActivityPub `uri` (or web address): `GET /api/v2/search` with `resolve=true`, which fetches it into the instance if it hasn't seen it. Null when nothing is found. */
    suspend fun resolveStatusId(reference: String, instance: String, token: String): String? =
        send(instance, "/api/v2/search", token = token, query = listOf("q" to reference, "type" to "statuses", "resolve" to "true", "limit" to "1")).first["statuses"].array.firstOrNull()["id"].text

    // Transport

    private suspend fun send(
        instance: String, path: String, method: String = "GET", token: String? = null,
        query: List<Pair<String, String>> = emptyList(), form: List<Pair<String, String>>? = null, approving: Boolean = false,
    ): Pair<JSON, HttpResponse> {
        val endpoint = ServerEndpoint(instance) ?: throw MastodonException(MastodonException.Kind.INVALID_INSTANCE)
        val url = "https://${endpoint.host}$path" + if (query.isEmpty()) "" else "?" + formEncode(query)
        val headers = mutableMapOf("Accept" to "application/json")
        if (token != null) headers["Authorization"] = "Bearer $token"
        var body: ByteArray? = null
        if (form != null) {
            headers["Content-Type"] = "application/x-www-form-urlencoded"
            body = formEncode(form).toByteArray()
        }
        val response = transport.send(HttpRequest(url, method, headers, body, timeoutMs, privateApproved = approving))
        when (response.status) {
            in 200..299 -> {}
            // Only a 401 says the token is dead: a 403 is the server refusing *this* request, which says nothing about the account.
            401 -> throw MastodonException(MastodonException.Kind.UNAUTHORIZED, 401)
            else -> throw MastodonException(MastodonException.Kind.HTTP, response.status)
        }
        val json = try { parseJson(response.body) } catch (e: Exception) { throw MastodonException(MastodonException.Kind.MALFORMED) }
        return json to response
    }

    companion object {
        const val SCOPES = "read write:favourites write:bookmarks write:statuses write:follows write:accounts write:media"

        fun authorizeUrl(instance: String, clientId: String, redirectUri: String, challenge: String, state: String): String? {
            val host = ServerEndpoint(instance)?.host ?: return null
            return "https://$host/oauth/authorize?" + formEncode(
                listOf(
                    "client_id" to clientId, "redirect_uri" to redirectUri, "response_type" to "code", "scope" to SCOPES,
                    "code_challenge" to challenge, "code_challenge_method" to "S256", "state" to state,
                ),
            )
        }

        /** The `max_id` of a `Link: <...>; rel="next"` header (favourites page by the favourite's id, not the status's). */
        fun nextCursor(header: String?): String? {
            if (header == null) return null
            for (entry in header.split(',')) {
                val parts = entry.split(';').map { it.trim() }
                if (parts.size < 2 || parts.drop(1).none { it.replace(" ", "") == "rel=\"next\"" }) continue
                if (!parts[0].startsWith("<") || !parts[0].endsWith(">")) continue
                val url = parts[0].drop(1).dropLast(1)
                return Regex("[?&]max_id=([^&]+)").find(url)?.groupValues?.get(1)
            }
            return null
        }

        /** Mastodon refuses (422) an app name over 60 characters (code points). */
        fun appName(name: String): String {
            val trimmed = name.trim().ifEmpty { "Rellm" }
            return if (trimmed.codePointCount(0, trimmed.length) <= 60) trimmed else trimmed.substring(0, trimmed.offsetByCodePoints(0, 60))
        }

        fun segment(id: String): String = URLEncoder.encode(id, "UTF-8").replace("+", "%20")

        fun formEncode(fields: List<Pair<String, String>>): String =
            fields.joinToString("&") { "${URLEncoder.encode(it.first, "UTF-8").replace("+", "%20")}=${URLEncoder.encode(it.second, "UTF-8").replace("+", "%20")}" }
    }
}
