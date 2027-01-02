package org.rellm.app.ui

import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextReplacement
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.rellm.app.FakeServer
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.accounts.BlueskyAccount
import org.rellm.core.accounts.MastodonAccount
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import java.time.Instant

/** A Mastodon instance and Bluesky beside the app's server: their posts in the feeds, a post's own page, replies and edits, and profiles. */
class FederationTest : PageTest() {
    private val sent = java.util.Collections.synchronizedList(mutableListOf<HttpRequest>())
    private val now = Instant.now().minusSeconds(60).toString()

    private fun status(id: String, author: String, text: String, extra: String = "") =
        """{"id":"$id","created_at":"$now","content":"<p>$text</p>","url":"https://m.example/@$author/$id","uri":"https://m.example/users/$author/statuses/$id","visibility":"public",
        "favourites_count":2,"replies_count":1,"favourited":false,"bookmarked":false,"media_attachments":[],
        "account":{"id":"u-$author","username":"$author","acct":"$author","display_name":"${author.replaceFirstChar { it.uppercase() }} Toot","url":"https://m.example/@$author","note":"<p>About $author</p>",
        "followers_count":5,"following_count":6,"statuses_count":7}$extra}"""

    private fun post(uri: String, handle: String, text: String) =
        """{"uri":"$uri","cid":"cid","author":{"did":"did:plc:$handle","handle":"$handle.bsky.social","displayName":"$handle sky"},"record":{"text":"$text","createdAt":"$now"},"indexedAt":"$now","likeCount":1,"viewer":{}}"""

    private fun web(request: HttpRequest): HttpResponse? {
        sent += request
        val url = request.url
        val path = java.net.URI(url).path
        // Nothing older than the first page, as an instance says it.
        val older = java.net.URI(url).query.orEmpty().contains("max_id")
        val body = when {
            older -> "[]"
            url.startsWith("https://m.example/") -> when {
                path == "/api/v1/statuses" -> status("9", "me", "my new reply")
                path.endsWith("/source") -> """{"id":"2","text":"what I typed"}"""
                path.endsWith("/context") -> """{"ancestors":[${status("1", "ann", "the one before")}],"descendants":[${status("3", "bob", "a reply to it", ""","in_reply_to_id":"2"""")}]}"""
                path.startsWith("/api/v1/statuses/") -> status(path.substringAfterLast('/').toIntOrNull()?.toString() ?: "2", "me", "my toot")
                path == "/api/v1/timelines/home" || path == "/api/v1/timelines/public" -> "[${status("2", "me", "my toot")}]"
                path == "/api/v1/accounts/lookup" -> """{"id":"u-me","username":"me","acct":"me","display_name":"Me Toot","note":"<p>About me</p>","url":"https://m.example/@me","followers_count":5}"""
                path.endsWith("/statuses") -> "[${status("2", "me", "my toot")}]"
                else -> return HttpResponse(404, emptyMap(), "{}".toByteArray(), url)
            }
            url.contains("getPosts") -> """{"posts":[${post("at://did:plc:sue/app.bsky.feed.post/1", "sue", "a sky post")}]}"""
            url.contains("getPostThread") -> """{"thread":{"post":${post("at://did:plc:sue/app.bsky.feed.post/1", "sue", "a sky post")},"replies":[]}}"""
            url.contains("getTimeline") || url.contains("getFeed") -> """{"feed":[{"post":${post("at://did:plc:sue/app.bsky.feed.post/1", "sue", "a sky post")}}]}"""
            url.contains("getProfile") -> """{"did":"did:plc:sue","handle":"sue.bsky.social","displayName":"sue sky","description":"About sue","followersCount":3}"""
            url.contains("getAuthorFeed") -> """{"feed":[]}"""
            url.contains("createRecord") -> """{"uri":"at://did:plc:me/app.bsky.feed.post/2","cid":"c2"}"""
            else -> return HttpResponse(404, emptyMap(), "{}".toByteArray(), url)
        }
        return HttpResponse(200, mapOf("content-type" to "application/json"), body.toByteArray(), url)
    }

    private fun connect(bluesky: Boolean = false) {
        server.web = ::web
        find(androidx.compose.ui.test.hasTestTag("tab-home"))
        app.runOnUiThread {
            model.accounts.update {
                it.copy(
                    mastodon = listOf(MastodonAccount(instanceHost = "m.example", accountId = "u-me", username = "me", accessToken = "token", clientId = "c")),
                    bluesky = if (bluesky) listOf(BlueskyAccount("did:plc:me", "me.bsky.social", "Me Sky", null, "pds.example", "aj", "rj")) else emptyList(),
                )
            }
        }
        openTab("posts")
    }

    private fun posted(path: String) = synchronized(sent) { sent.firstOrNull { it.method != "GET" && java.net.URI(it.url).path == path } }

    @Test fun aMastodonPostHasItsOwnPageAndCanBeRepliedToAndEdited() {
        connect()
        tap(hasText("my toot", substring = true) and hasClickAction())
        see("the one before")
        see("a reply to it")
        see("1 Reply")
        tap(hasText("Reply") and hasClickAction())
        see("Reply")
        find(hasSetTextAction()).performTextReplacement("@bob thanks")
        app.waitForIdle()
        app.onAllNodes(hasText("Reply") and hasClickAction()).let { all -> all[all.fetchSemanticsNodes().lastIndex].performClickAndWait() }
        waitFor("the reply to be sent") { app.waitForIdle(); posted("/api/v1/statuses") != null }
        assertTrue(String(posted("/api/v1/statuses")!!.body!!).contains("in_reply_to_id=2"))
        tap(hasText("Edit") and hasClickAction())
        see("what I typed")
        find(hasSetTextAction()).performTextReplacement("better")
        tapTopmost(hasText("Save") and hasClickAction(), count = 1)
        waitFor("the edit to be sent") { app.waitForIdle(); posted("/api/v1/statuses/2") != null }
        assertTrue(String(posted("/api/v1/statuses/2")!!.body!!).contains("status=better"))
    }

    private fun androidx.compose.ui.test.SemanticsNodeInteraction.performClickAndWait() {
        performClick()
        app.waitForIdle()
    }

    @Test fun aBlueskyPostOpensAndIsRepliedTo() {
        connect(bluesky = true)
        tap(hasText("a sky post", substring = true) and hasClickAction())
        see("sue sky")
        tap(hasText("Reply") and hasClickAction())
        see("characters")
        find(hasSetTextAction()).performTextReplacement("hello sky")
        app.waitForIdle()
        app.onAllNodes(hasText("Reply") and hasClickAction()).let { all -> all[all.fetchSemanticsNodes().lastIndex].performClickAndWait() }
        waitFor("the record to be made") { app.waitForIdle(); posted("/xrpc/com.atproto.repo.createRecord") != null }
        assertTrue(String(posted("/xrpc/com.atproto.repo.createRecord")!!.body!!).contains("hello sky"))
    }

    @Test fun aPostThatIsGoneSaysSo() {
        server.web = { HttpResponse(404, emptyMap(), "{}".toByteArray(), it.url) }
        find(androidx.compose.ui.test.hasTestTag("tab-home"))
        openLink("/post/77@mastodon:gone.example")
        see("Couldn't load")
    }
}
