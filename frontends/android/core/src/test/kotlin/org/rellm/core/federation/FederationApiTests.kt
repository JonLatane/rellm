package org.rellm.core.federation

import kotlinx.coroutines.runBlocking
import org.rellm.core.content.ProfileRef
import org.rellm.core.content.RichBlock
import org.rellm.core.content.RichInline
import org.rellm.core.feed.FeedMediaKind
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue

class MastodonApiTests {
    private val web = FakeWeb()
    private val api = MastodonApi(web)

    private fun kindOf(block: suspend () -> Unit) = assertFailsWith<MastodonException> { runBlocking { block() } }.kind

    @Test fun anAppIsRegisteredAndItsCodeTradedForTokens() = runBlocking<Unit> {
        web.answer("/api/v1/apps", """{"client_id":"id","client_secret":"sec"}""")
        val app = api.registerApp("M.example", "rellm://cb", "x".repeat(80), "https://rellm.org")
        assertEquals(MastodonApi.RegisteredApp("id", "sec"), app)
        val sent = web.requests.single()
        assertEquals("https://m.example/api/v1/apps", sent.url)
        assertTrue(sent.bodyText().contains("client_name=" + "x".repeat(60) + "&"), "the name is cut to 60")
        assertTrue(sent.bodyText().contains("website=https%3A%2F%2Frellm.org"))

        web.answer("/oauth/token", """{"access_token":"at","refresh_token":"rt"}""")
        assertEquals(MastodonApi.Tokens("at", "rt"), api.exchangeCode("m.example", "id", "sec", "code", "ver", "rellm://cb"))
        assertTrue(web.requests.last().bodyText().contains("client_secret=sec"))
        assertTrue(web.requests.last().bodyText().contains("code_verifier=ver"))

        // A refresh that returns no new refresh token keeps the old one.
        web.answer("/oauth/token", """{"access_token":"at2"}""")
        assertEquals(MastodonApi.Tokens("at2", "old"), api.refresh("m.example", "id", "sec", "old"))

        api.revoke("m.example", "id", "sec", "at2")
        assertEquals("https://m.example/oauth/revoke", web.urls.last())
    }

    @Test fun anInstanceThatRefusesIsReportedByWhatItRefused() {
        web.answer("/api/v1/apps", "{}")
        assertEquals(MastodonException.Kind.REGISTRATION_FAILED, kindOf { api.registerApp("m.example", "r", "Rellm", null) })
        web.answer("/oauth/token", "{}")
        assertEquals(MastodonException.Kind.MALFORMED, kindOf { api.exchangeCode("m.example", "id", null, "c", "v", "r") })
        web.answer("verify_credentials", "{}", status = 401)
        assertEquals(MastodonException.Kind.UNAUTHORIZED, kindOf { api.verifyCredentials("m.example", "t") })
        web.answer("verify_credentials", "{}", status = 403)
        assertEquals(403, assertFailsWith<MastodonException> { runBlocking { api.verifyCredentials("m.example", "t") } }.status)
        web.answer("verify_credentials", "<html>")
        assertEquals(MastodonException.Kind.MALFORMED, kindOf { api.verifyCredentials("m.example", "t") })
        assertEquals(MastodonException.Kind.INVALID_INSTANCE, kindOf { api.verifyCredentials("not a host", "t") })
        runBlocking { api.revoke("m.example", "id", null, "t") } // a revocation the instance refuses is not an error
    }

    @Test fun eachTimelineAsksItsOwnAddressAndPagesItsOwnWay() = runBlocking<Unit> {
        web.answer("/api/v1/", """[{"id":"9"},{"id":"7"}]""")
        suspend fun asked(timeline: MastodonApi.Timeline, cursor: String? = null): Pair<String, String?> {
            val page = api.timeline(timeline, "m.example", null, cursor)
            return web.urls.last().removePrefix("https://m.example/api/v1/") to page.next
        }
        assertEquals("timelines/home?limit=20" to "7", asked(MastodonApi.Timeline.Home))
        assertEquals("timelines/public?limit=20&local=true&max_id=5" to "7", asked(MastodonApi.Timeline.Local, "5"))
        assertEquals("trends/statuses?limit=20" to "2", asked(MastodonApi.Timeline.Trending))
        assertEquals("trends/statuses?limit=20&offset=2" to "4", asked(MastodonApi.Timeline.Trending, "2"))
        assertEquals("accounts/a%2Fb/statuses?limit=20&exclude_replies=true&exclude_reblogs=true" to "7", asked(MastodonApi.Timeline.Account("a/b")))
        assertEquals("timelines/public?limit=20&local=true&only_media=true" to "7", asked(MastodonApi.Timeline.Media(null)))
        assertEquals("timelines/tag/cats?limit=20&only_media=true" to "7", asked(MastodonApi.Timeline.Media("cats")))
        web.answer("/api/v1/", "[]")
        assertNull(api.timeline(MastodonApi.Timeline.Trending, "m.example", null).next)
    }

    @Test fun favouritesAndBookmarksPageByTheLinkHeader() = runBlocking<Unit> {
        val link = """<https://m.example/api/v1/favourites?limit=20&max_id=55>; rel="next", <https://m.example/x?min_id=1>; rel="prev""""
        web.answer("favourites", """[{"id":"1"}]""", headers = mapOf("Link" to link))
        assertEquals("55", api.favourites("m.example", "t").next)
        api.favourites("m.example", "t", "55")
        assertTrue(web.urls.last().endsWith("max_id=55"))
        web.answer("bookmarks", "[]", headers = mapOf("Link" to link))
        assertNull(api.bookmarks("m.example", "t").next, "an empty page is the last")
        assertNull(MastodonApi.nextCursor(null))
        assertNull(MastodonApi.nextCursor("""nonsense; rel="next""""))
        assertNull(MastodonApi.nextCursor("""<https://m.example/x?min_id=1>; rel="prev""""))
    }

    @Test fun statusesAreReadPostedEditedAndMarked() = runBlocking<Unit> {
        web.answer("/api/v1/accounts/lookup", """{"id":"3"}""")
        assertEquals("3", api.lookupAccount("ann", "m.example", null)["id"].text)
        web.answer("/api/v1/statuses/9", """{"id":"9"}""")
        web.answer("/context", """{"ancestors":[{"id":"1"}],"descendants":[]}""")
        assertEquals("9", api.status("9", "m.example", "t")["id"].text)
        assertEquals(1, api.context("9", "m.example", "t").first.size)
        web.answer("/api/v1/instance", """{"title":" Mas ","thumbnail":{"url":"https://m.example/t.png"}}""")
        assertEquals(MastodonApi.InstanceInfo("https://m.example/t.png", "Mas"), api.instanceInfo("m.example"))

        web.answer("/api/v1/statuses", """{"id":"10"}""")
        api.post("m.example", "t", "hello world", inReplyTo = "9", visibility = "unlisted")
        assertEquals("status=hello%20world&visibility=unlisted&in_reply_to_id=9", web.requests.last().bodyText())

        web.answer("/source", """{"text":"typed"}""")
        assertEquals("typed", api.statusSource("9", "m.example", "t"))
        web.answer("/source", "{}")
        assertFailsWith<MastodonException> { api.statusSource("9", "m.example", "t") }

        api.editStatus("9", "new", "cw", true, listOf("a", "b"), "m.example", "t")
        assertEquals("PUT", web.requests.last().method)
        assertEquals("status=new&spoiler_text=cw&sensitive=true&media_ids%5B%5D=a&media_ids%5B%5D=b", web.requests.last().bodyText())

        api.setFavourite(true, "9", "m.example", "t")
        api.setFavourite(false, "9", "m.example", "t")
        api.setBookmark(true, "9", "m.example", "t")
        api.setBookmark(false, "9", "m.example", "t")
        assertEquals(listOf("favourite", "unfavourite", "bookmark", "unbookmark"), web.urls.takeLast(4).map { it.substringAfterLast('/') })

        web.answer("/api/v2/search", """{"statuses":[{"id":"44"}]}""")
        assertEquals("44", api.resolveStatusId("https://o.example/@a/1", "m.example", "t"))
        web.answer("/api/v2/search", """{"statuses":[]}""")
        assertNull(api.resolveStatusId("x", "m.example", "t"))
        assertNull(MastodonApi.authorizeUrl("not a host", "id", "r", "c", "s"))
        assertTrue(MastodonApi.authorizeUrl("M.example", "id", "rellm://cb", "ch", "st")!!.startsWith("https://m.example/oauth/authorize?client_id=id&redirect_uri=rellm%3A%2F%2Fcb"))
    }
}

class BlueskyApiTests {
    private val web = FakeWeb()
    private val api = BlueskyApi(web)
    private fun kind(block: suspend () -> Unit) = assertFailsWith<BlueskyException> { runBlocking { block() } }.kind

    @Test fun aHandleIsResolvedToItsPds() = runBlocking<Unit> {
        web.answer("resolveHandle", """{"did":"did:plc:abc"}""")
        web.answer("plc.directory/did:plc:abc", """{"service":[{"id":"#other","serviceEndpoint":"https://x.bsky.network"},{"id":"#atproto_pds","serviceEndpoint":"http://plain.bsky.network"},{"id":"#atproto_pds","serviceEndpoint":"https://pds.bsky.network"}]}""")
        assertEquals("pds.bsky.network", api.resolvePds("@Jon.bsky.social"))
        assertTrue(web.urls.first().endsWith("resolveHandle?handle=jon.bsky.social"))
        web.answer("well-known/did.json", """{"service":[{"id":"#atproto_pds","serviceEndpoint":"https://pds.site.org"}]}""")
        assertEquals("pds.site.org", api.pds("did:web:site.org"))
    }

    @Test fun aPdsThatIsNotPublicOrCannotBeFoundIsRefused() {
        assertEquals(BlueskyException.Kind.INVALID_HANDLE, kind { api.resolvePds("nodot") })
        web.answer("resolveHandle", "{}")
        assertEquals(BlueskyException.Kind.COULD_NOT_FIND_ACCOUNT, kind { api.resolvePds("a.bsky.social") })
        assertEquals(BlueskyException.Kind.COULD_NOT_FIND_ACCOUNT, kind { api.pds("did:key:x") })
        assertEquals(BlueskyException.Kind.UNSAFE_PDS, kind { api.pds("did:web:localhost") })
        assertEquals(BlueskyException.Kind.COULD_NOT_FIND_ACCOUNT, kind { api.pds("did:plc:missing") })
        web.answer("plc.directory", """{"service":[{"id":"#atproto_pds","serviceEndpoint":"https://10.0.0.1"}]}""")
        assertEquals(BlueskyException.Kind.UNSAFE_PDS, kind { api.pds("did:plc:x") })
        // A password is never sent to such a host.
        val before = web.requests.size
        assertEquals(BlueskyException.Kind.UNSAFE_PDS, kind { api.createSession("10.0.0.1", "a", "pw") })
        assertEquals(BlueskyException.Kind.UNSAFE_PDS, kind { api.refreshSession("box.local", "r") })
        assertEquals(before, web.requests.size)
        listOf("a..b", ".a.b", "a.b.", "1.2.3.4", "x.lan", "bücher.example", "localhost").forEach { assertTrue(!BlueskyApi.isSafePdsHost(it), it) }
        assertNull(BlueskyApi.normalizeHandle("bad handle.com"))
        assertEquals("a.b", BlueskyApi.normalizeHandle("at://A.B"))
    }

    @Test fun sessionsAreMadeAndRenewedAndEndWhenRefused() = runBlocking<Unit> {
        web.answer("createSession", """{"did":"did:plc:a","accessJwt":"aj","refreshJwt":"rj"}""")
        assertEquals(BlueskyApi.Session("did:plc:a", "did:plc:a", "aj", "rj"), api.createSession("pds.bsky.network", "a", "pw"))
        assertTrue(web.requests.last().bodyText().contains("\"password\":\"pw\""))
        web.answer("refreshSession", """{"did":"d","handle":"h","accessJwt":"a2","refreshJwt":"r2"}""")
        assertEquals("h", api.refreshSession("pds.bsky.network", "rj").handle)
        assertEquals("Bearer rj", web.requests.last().headers["Authorization"])
        web.answer("refreshSession", """{"error":"ExpiredToken"}""", status = 400)
        assertEquals(BlueskyException.Kind.SESSION_ENDED, kind { api.refreshSession("pds.bsky.network", "rj") })
        web.answer("refreshSession", "{}", status = 500)
        assertEquals(BlueskyException.Kind.HTTP, kind { api.refreshSession("pds.bsky.network", "rj") })
        web.answer("createSession", "{}", status = 401)
        assertEquals(BlueskyException.Kind.INVALID_CREDENTIALS, kind { api.createSession("pds.bsky.network", "a", "pw") })
        web.answer("createSession", """{"error":"AuthFactorTokenRequired"}""", status = 400)
        assertEquals(BlueskyException.Kind.INVALID_CREDENTIALS, kind { api.createSession("pds.bsky.network", "a", "pw") })
        web.answer("createSession", "{}", status = 429)
        assertEquals(BlueskyException.Kind.RATE_LIMITED, kind { api.createSession("pds.bsky.network", "a", "pw") })
        web.answer("createSession", """{"did":"d"}""")
        assertEquals(BlueskyException.Kind.MALFORMED, kind { api.createSession("pds.bsky.network", "a", "pw") })
        web.answer("createSession", "<html>")
        assertEquals(BlueskyException.Kind.MALFORMED, kind { api.createSession("pds.bsky.network", "a", "pw") })
    }

    @Test fun anonymousReadsGoToThePublicOrRecommendedAppViewAndSignedInOnesToThePds() = runBlocking<Unit> {
        web.answer("/xrpc/", """{"feed":[{}],"posts":[{}],"bookmarks":[{}],"cursor":"c2"}""")
        api.feed(BlueskyApi.Feed.WhatsHot, null, null)
        assertTrue(web.urls.last().startsWith("https://public.api.bsky.app/xrpc/app.bsky.feed.getFeed?"))
        api.feed(BlueskyApi.Feed.Author("jon"), "pds.bsky.network", null, cursor = "c1", appView = "view.bsky.network")
        assertTrue(web.urls.last().startsWith("https://view.bsky.network/xrpc/app.bsky.feed.getAuthorFeed?"))
        assertTrue(web.urls.last().endsWith("actor=jon&filter=posts_no_replies&cursor=c1"))
        assertEquals("c2", api.feed(BlueskyApi.Feed.Timeline, "pds.bsky.network", "jwt").cursor)
        assertTrue(web.urls.last().startsWith("https://pds.bsky.network/xrpc/app.bsky.feed.getTimeline?"))
        api.feed(BlueskyApi.Feed.Timeline, null, "jwt")
        assertTrue(web.urls.last().startsWith("https://bsky.social/"))

        api.searchPosts("cats", latest = true, until = Instant.ofEpochSecond(0), host = null, accessJwt = null, cursor = "c")
        assertTrue(web.urls.last().startsWith("https://api.bsky.app/xrpc/app.bsky.feed.searchPosts?q=cats&sort=latest&limit=20&until=1970-01-01T00%3A00%3A00Z&cursor=c"))
        api.searchPosts("cats", latest = false, until = null, host = "pds.bsky.network", accessJwt = "jwt")
        assertTrue(web.urls.last().startsWith("https://pds.bsky.network/"))

        api.likes("did", null, "jwt", "c")
        assertTrue(web.urls.last().startsWith("https://bsky.social/xrpc/app.bsky.feed.getActorLikes?actor=did&limit=30&cursor=c"))
        api.bookmarks("pds.bsky.network", "jwt", "c")
        assertTrue(web.urls.last().endsWith("getBookmarks?limit=30&cursor=c"))
        api.postThread("at://x", null, null, conversation = false)
        assertTrue(web.urls.last().endsWith("depth=0&parentHeight=0"))
        api.postThread("at://x", null, "jwt")
        assertTrue(web.urls.last().startsWith("https://bsky.social/") && web.urls.last().endsWith("depth=6&parentHeight=20"))
        api.profile("jon", null, null)
        assertTrue(web.urls.last().startsWith("https://public.api.bsky.app/xrpc/app.bsky.actor.getProfile?actor=jon"))
        api.profile("jon", "pds.bsky.network", "jwt")
        assertTrue(web.urls.last().startsWith("https://pds.bsky.network/"))
    }

    @Test fun postsAreCreatedAndReadBack() = runBlocking<Unit> {
        web.answer("createRecord", """{"uri":"at://did/app.bsky.feed.post/1"}""")
        val root = BlueskyApi.StrongRef("at://root", "c1")
        val facet = jsonObject("k" to jsonString("v"))
        assertEquals("at://did/app.bsky.feed.post/1", api.createPost("pds.bsky.network", "jwt", "did", "hi", listOf(facet), root to root))
        val body = web.requests.last().bodyText()
        assertTrue(body.contains("\"reply\"") && body.contains("\"facets\"") && body.contains("\"repo\":\"did\""))
        web.answer("createRecord", "{}")
        assertEquals(BlueskyException.Kind.MALFORMED, kind { api.createPost("pds.bsky.network", "jwt", "did", "hi") })
        web.answer("getPosts", """{"posts":[]}""")
        assertEquals(BlueskyException.Kind.RECORD_NOT_FOUND, kind { api.postView("at://x", "pds.bsky.network", "jwt") })
        web.answer("getPosts", """{"posts":[{"cid":"c9","viewer":{"like":"at://like"}}]}""")
        assertEquals(BlueskyApi.LikeTarget("c9", "at://like"), api.likeTarget("at://x", "pds.bsky.network", "jwt"))
        web.answer("deleteBookmark", "")
        api.setBookmark(false, "at://x", "pds.bsky.network", "jwt")
        assertEquals("""{"uri":"at://x"}""", web.requests.last().bodyText())
        web.answer("createBookmark", "")
        api.setBookmark(true, "at://x", "pds.bsky.network", "jwt")
        assertEquals("""{"uri":"at://x","cid":"c9"}""", web.requests.last().bodyText())
    }
}

class BlueskyAdapterTests {
    private fun json(text: String) = parseJson(text.toByteArray())
    private val author = """"author":{"did":"did:plc:a","handle":"ann.bsky.social","displayName":"Ann"}"""

    @Test fun aRepostWithAQuoteAndMediaBecomesOnePost() {
        val item = json(
            """{"post":{"uri":"at://did:plc:a/app.bsky.feed.post/r1",$author,"record":{"text":"hi","createdAt":"2026-01-02T03:04:05Z"},
            "labels":[{"val":"nudity"}],"replyCount":1,"likeCount":2,"repostCount":3,
            "embed":{"${'$'}type":"app.bsky.embed.recordWithMedia#view",
              "media":{"${'$'}type":"app.bsky.embed.images#view","images":[{"fullsize":"https://c.example/f.jpg","thumb":"https://c.example/t.jpg","alt":"a","aspectRatio":{"width":4,"height":2}},{"alt":"no url"}]},
              "record":{"record":{"${'$'}type":"app.bsky.embed.record#viewRecord","uri":"at://did:plc:a/app.bsky.feed.post/q1",$author,"value":{"text":"quoted"},"indexedAt":"2026-01-01T00:00:00Z",
                 "embeds":[{"${'$'}type":"app.bsky.embed.video#view","playlist":"https://v.example/p.m3u8","thumbnail":"https://v.example/t.jpg"}]}}}},
            "reason":{"${'$'}type":"app.bsky.feed.defs#reasonRepost","by":{"handle":"bo.bsky.social"},"indexedAt":"2026-02-01T00:00:00Z"}}""",
        )
        val post = BlueskyAdapter("viewer").post(item)!!
        assertEquals("https://bsky.app/profile/ann.bsky.social/post/r1", post.permalink)
        assertTrue(post.sensitive)
        assertEquals("bsky.social", post.boostedBy!!.handle.substringAfter('.'))
        assertEquals(Instant.parse("2026-02-01T00:00:00Z"), post.listedAt)
        assertEquals(FeedMediaKind.IMAGE, post.media.single().kind)
        assertEquals(2.0, post.media.single().aspectRatio)
        val quoted = post.quoted.single()
        assertEquals("quoted", quoted.content.single().plainText)
        assertEquals(FeedMediaKind.VIDEO, quoted.media.single().kind)
        assertNull(quoted.media.single().aspectRatio)
        assertNull(post.viewerStar)
        assertEquals(3, post.shareCount)
    }

    @Test fun anExternalLinkBecomesACardAndJunkBecomesNothing() {
        val embed = json("""{"${'$'}type":"app.bsky.embed.external#view","external":{"uri":"https://x.example/a","description":"d"}}""")
        val card = BlueskyAdapter.card(embed)!!
        assertEquals("https://x.example/a", card.title)
        assertNull(BlueskyAdapter.card(json("""{"${'$'}type":"app.bsky.embed.external#view","external":{"uri":"javascript:1"}}""")))
        assertNull(BlueskyAdapter.card(json("""{"${'$'}type":"app.bsky.embed.external#view"}""")))
        assertEquals(emptyList(), BlueskyAdapter.media(json("""{"${'$'}type":"app.bsky.embed.video#view"}""")))
        assertEquals(emptyList(), BlueskyAdapter.media(json("""{"${'$'}type":"unknown"}""")))
        assertNull(BlueskyAdapter.quotedRecord(json("""{"${'$'}type":"app.bsky.embed.record#view","record":{"${'$'}type":"app.bsky.embed.record#viewNotFound"}}""")))
        assertNull(BlueskyAdapter().post(json("""{"uri":"at://x"}""")))
        assertNull(BlueskyAdapter().post(json("{}")))
        assertNull(BlueskyAdapter().thread(json("{}")))
        assertNull(BlueskyAdapter().thread(json("""{"thread":{"blocked":true}}""")))
    }

    @Test fun aThreadKeepsItsAncestorsAndReplies() {
        fun view(id: String) = """"post":{"uri":"at://d/app.bsky.feed.post/$id",$author,"record":{"text":"$id"}}"""
        val thread = BlueskyAdapter().thread(
            json("""{"thread":{${view("main")},"parent":{${view("p1")},"parent":{${view("p0")}}},"replies":[{${view("r1")},"replies":[{${view("r2")}}]},{"notFound":true}]}}"""),
        )!!
        assertEquals(listOf("p0", "p1"), thread.ancestors.map { it.content.single().plainText })
        assertEquals("r1", thread.replies.single().post.content.single().plainText)
        assertEquals("r2", thread.replies.single().replies.single().post.content.single().plainText)
    }

    @Test fun facetsBecomeLinksMentionsAndTagsByUtf8ByteRange() {
        val text = "\u00e9 @ann #tag link\nmore"
        fun facet(start: Int, end: Int, feature: String) = json("""{"index":{"byteStart":$start,"byteEnd":$end},"features":[$feature]}""")
        val blocks = BlueskyAdapter.content(
            text,
            listOf(
                facet(3, 7, """{"${'$'}type":"app.bsky.richtext.facet#mention","did":"did:plc:a"}"""),
                facet(8, 12, """{"${'$'}type":"app.bsky.richtext.facet#tag","tag":"tag"}"""),
                facet(13, 17, """{"${'$'}type":"unknown"},{"${'$'}type":"app.bsky.richtext.facet#link","uri":"https://x.example"}"""),
                facet(1, 2, """{"${'$'}type":"app.bsky.richtext.facet#tag","tag":"split"}"""),
                facet(4, 400, """{"${'$'}type":"app.bsky.richtext.facet#tag","tag":"out"}"""),
                facet(3, 5, """{"${'$'}type":"app.bsky.richtext.facet#link","uri":"javascript:1"}"""),
            ),
        )
        val inlines = (blocks.single() as RichBlock.Paragraph).inlines
        assertEquals(ProfileRef.Bluesky("did:plc:a"), inlines.filterIsInstance<RichInline.Mention>().single().profile)
        assertEquals("tag", inlines.filterIsInstance<RichInline.Hashtag>().single().tag)
        assertEquals("https://x.example", inlines.filterIsInstance<RichInline.Link>().single().url)
        assertEquals(1, inlines.count { it is RichInline.LineBreak })
        assertEquals(emptyList(), BlueskyAdapter.content("", emptyList()))
    }
}

class MastodonAdapterTests {
    private fun json(text: String) = parseJson(text.toByteArray())
    private val account = """"account":{"id":"1","username":"ann","acct":"ann@Other.example","emojis":[{"shortcode":"c","url":"https://m.example/c.png"},{"shortcode":"bad","url":"data:x"}]}"""

    @Test fun aBoostShowsTheOriginalAndSaysWhoBoostedIt() {
        val post = MastodonAdapter("m.example", "me").post(
            json(
                """{"id":"2","created_at":"2026-02-01T00:00:00Z","account":{"username":"bo"},"reblog":{"id":"1",$account,"content":"<p>hi</p>","favourited":true,"bookmarked":true,
                "media_attachments":[{"type":"video","url":"https://m.example/v.mp4","meta":{"original":{"width":16,"height":9}}},{"type":"gifv","url":"https://m.example/g.mp4","meta":{"small":{"aspect":1.5}}},{"type":"audio","url":"https://m.example/a.mp3"},{"type":"unknown","url":"https://m.example/u"},{"type":"image"}],
                "card":{"url":"https://x.example","title":"T","image":"https://x.example/i.png"}}}""",
            ),
        )!!
        assertEquals("@bo@m.example", post.boostedBy!!.handle)
        assertEquals("@ann@Other.example", post.author.handle)
        assertEquals(ProfileRef.Mastodon("ann", "other.example"), post.author.profile)
        assertEquals(mapOf("c" to "https://m.example/c.png"), MastodonAdapter.emoji(json("""[{"shortcode":"c","url":"https://m.example/c.png"},{"shortcode":"b","url":"data:x"},{"url":"https://m.example/d.png"}]""")))
        assertEquals(listOf(FeedMediaKind.VIDEO, FeedMediaKind.VIDEO, FeedMediaKind.AUDIO, FeedMediaKind.OTHER), post.media.map { it.kind })
        assertEquals(16.0 / 9.0, post.media[0].aspectRatio!!, 1e-9)
        assertEquals(1.5, post.media[1].aspectRatio)
        assertTrue(post.media[1].isLooping)
        assertEquals("T", post.card!!.title)
        assertTrue(post.viewerStar!!.starred)
        assertNull(MastodonAdapter("m.example").post(json("""{"id":"2","reblog":{}}""")))
        assertNull(MastodonAdapter("m.example").post(null))
        assertNull(MastodonAdapter("m.example").post(json("""{"id":"2"}""")))
        assertNull(MastodonAdapter.card(json("""{"url":"https://x.example"}""")))
        assertNull(MastodonAdapter.card(json("""{"url":"javascript:1","title":"t"}""")))
    }

    @Test fun aThreadIsBuiltByWhatAnswersWhatAndKeptBounded() {
        fun status(id: String, parent: String? = null) = json("""{"id":"$id",$account,"content":"$id"${parent?.let { ""","in_reply_to_id":"$it"""" } ?: ""}}""")
        val adapter = MastodonAdapter("m.example")
        val small = adapter.thread(status("main"), listOf(status("p")), listOf(status("a", "main"), status("b", "a"), status("a", "main"), status("x", "elsewhere")))!!
        assertEquals(1, small.ancestors.size)
        assertEquals(1, small.replies.size)
        assertEquals(1, small.replies.single().replies.size)
        assertEquals(false, small.repliesTruncated)
        val deep = adapter.thread(status("main"), emptyList(), (1..40).map { status("r$it", if (it == 1) "main" else "r${it - 1}") })!!
        assertTrue(deep.repliesTruncated)
        val wide = adapter.thread(status("main"), emptyList(), (1..450).map { status("w$it", "main") })!!
        assertEquals(MastodonAdapter.MAX_REPLY_NODES, wide.replies.size)
        assertTrue(wide.repliesTruncated)
        assertNull(adapter.thread(json("{}"), emptyList(), emptyList()))
    }
}
