package org.rellm.core.federation

import org.rellm.core.feed.ViewerStar
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class ViewerStarTests {
    private fun json(text: String) = parseJson(text.toByteArray())

    @Test fun aMastodonStatusReadAsAnAccountCarriesItsFavourite() {
        val status = json("""{"id":"1","created_at":"2025-01-01T00:00:00Z","content":"<p>hi</p>","favourited":true,
            "account":{"id":"9","username":"a","acct":"a"}}""")
        assertEquals(ViewerStar("acct-1", true), MastodonAdapter("example.social", "acct-1").post(status)?.viewerStar)
    }

    @Test fun anAnonymousMastodonReadSaysNothing() {
        val status = json("""{"id":"1","created_at":"2025-01-01T00:00:00Z","content":"","favourited":true,"account":{"id":"9","username":"a","acct":"a"}}""")
        assertNull(MastodonAdapter("example.social").post(status)?.viewerStar)
    }

    @Test fun aBlueskyLikeCarriesItsRecordAndNoLikeMeansNotStarred() {
        val liked = json("""{"post":{"uri":"at://did:plc:x/app.bsky.feed.post/3k","author":{"did":"did:plc:x","handle":"a.test"},
            "record":{"text":"hi","createdAt":"2025-01-01T00:00:00Z"},"viewer":{"like":"at://did:plc:me/app.bsky.feed.like/9"}}}""")
        assertEquals(ViewerStar("me", true, "at://did:plc:me/app.bsky.feed.like/9"), BlueskyAdapter("me").post(liked)?.viewerStar)
        val plain = json("""{"post":{"uri":"at://did:plc:x/app.bsky.feed.post/3k","author":{"did":"did:plc:x","handle":"a.test"},
            "record":{"text":"hi"},"viewer":{}}}""")
        assertEquals(ViewerStar("me", false, null), BlueskyAdapter("me").post(plain)?.viewerStar)
        assertNull(BlueskyAdapter().post(liked)?.viewerStar)
    }
}
