package org.rellm.core.content

import org.rellm.core.feed.FeedAuthor
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** What the other social links become, and what doesn't. */
class SocialEmbedMoreTests {
    private fun src(link: String) = SocialEmbed.from(link)?.src

    @Test fun youtubeAcceptsShortLinksShortsAndStartTimes() {
        val id = "dQw4w9WgXcQ"
        assertEquals("https://www.youtube.com/embed/$id", src("https://youtu.be/$id"))
        assertEquals("https://www.youtube.com/embed/$id?start=3723", src("youtube.com/shorts/$id?t=1h2m3s"))
        assertEquals("https://www.youtube.com/embed/$id?start=9", src("https://www.youtube-nocookie.com/embed/$id?start=9"))
        assertNull(src("https://youtube.com/watch?x=1"))
        assertNull(src("https://youtu.be/short"))
        assertNull(src("https://youtube.com/a/b/c"))
        assertNull(SocialEmbed.parseSeconds("5x"))
        assertNull(SocialEmbed.parseSeconds("h"))
        assertNull(SocialEmbed.parseSeconds("12345678s"))
        assertNull(SocialEmbed.parseSeconds("1m2"))
        assertNull(SocialEmbed.parseSeconds(""))
    }

    @Test fun xAndInstagramAndTikTok() {
        assertTrue(src("https://twitter.com/a/status/12")!!.endsWith("&id=12"))
        assertNull(src("https://x.com/a/status/abc"))
        assertEquals("https://www.instagram.com/reel/abc/embed/captioned/", src("https://instagram.com/reels/abc"))
        assertEquals("https://www.instagram.com/tv/abc/embed/captioned/", src("https://instagram.com/user/tv/abc"))
        assertNull(src("https://instagram.com/stories/abc"))
        assertNull(src("https://instagram.com/p"))
        assertNull(src("https://instagram.com/p/a.b"))
        assertEquals("https://www.tiktok.com/embed/v2/55", src("https://tiktok.com/@a/video/55"))
        assertEquals("https://www.tiktok.com/embed/v2/55", src("https://tiktok.com/embed/v2/55"))
        assertNull(src("https://tiktok.com/@a"))
    }

    @Test fun facebookKindsOfPost() {
        fun plugin(link: String) = src(link)?.substringAfter("/plugins/")?.substringBefore(".php")
        assertEquals("video", plugin("https://facebook.com/a/videos/1"))
        assertEquals("video", plugin("https://facebook.com/watch?v=1"))
        assertEquals("post", plugin("https://fb.com/a/posts/1"))
        assertEquals("video", plugin("https://facebook.com/share/r/abc"))
        assertEquals("post", plugin("https://facebook.com/share/p/abc"))
        assertEquals("post", plugin("https://facebook.com/story.php?story_fbid=1&id=2"))
        assertNull(plugin("https://facebook.com/watch"))
        assertNull(plugin("https://facebook.com/share/p"))
        assertNull(plugin("https://facebook.com/permalink.php"))
        assertNull(plugin("https://facebook.com/someone"))
    }

    @Test fun pinterestAndLinkedin() {
        assertEquals("https://assets.pinterest.com/ext/embed.html?id=9", src("https://www.pinterest.co.uk/pin/9"))
        assertNull(src("https://pinterest.evil.org/pin/9"))
        assertNull(src("https://pinterest.com/board/9"))
        val urn = "urn:li:share:123"
        assertEquals("https://www.linkedin.com/embed/feed/update/$urn", src("https://linkedin.com/feed/update/$urn"))
        assertEquals("https://www.linkedin.com/embed/feed/update/$urn", src("https://linkedin.com/embed/feed/update/$urn"))
        assertEquals("https://www.linkedin.com/embed/feed/update/urn:li:activity:77", src("https://linkedin.com/posts/ann_hi-activity-77-x"))
        assertNull(src("https://linkedin.com/feed/update/urn:li:nope:1"))
        assertNull(src("https://linkedin.com/posts/ann_hi"))
        assertNull(src("https://linkedin.com/in/ann"))
    }

    @Test fun onlyRealWebLinksAreRead() {
        assertNull(src(""))
        assertNull(src("two words"))
        assertNull(src("/relative"))
        assertNull(src("https://nodot/x"))
        assertNull(src("https://[bad"))
        assertEquals(1, SocialEmbed.fromMarkdown("[a](https://youtu.be/dQw4w9WgXcQ) [b](https://example.com)").size)
        assertNull(SocialEmbed.first(listOf("https://youtu.be/dQw4w9WgXcQ"), setOf(EmbedNetwork.YOUTUBE)))
    }

    @Test fun linksAreFoundInEveryKindOfBlock() {
        val link = RichInline.Link(listOf(RichInline.Link(listOf(RichInline.Text("in")), "https://b.example")), "https://a.example")
        val both = listOf("https://a.example", "https://b.example")
        val paragraph = RichBlock.Paragraph(listOf(link))
        assertEquals(both, paragraph.linkUrls)
        assertEquals(both, RichBlock.Heading(1, listOf(link)).linkUrls)
        assertEquals(both, RichBlock.Quote(listOf(paragraph)).linkUrls)
        assertEquals(both, RichBlock.ListBlock(false, 1, listOf(listOf(paragraph))).linkUrls)
        assertEquals(both, RichBlock.Table(listOf(listOf(RichTableCell(listOf(link))))).linkUrls)
        assertEquals(emptyList(), RichBlock.Rule.linkUrls)
    }

    @Test fun aPostEmbedsOnlyWhatItsNetworkAllows() {
        val youtube = "https://youtu.be/dQw4w9WgXcQ"
        fun post(kind: SourceKind, sensitive: Boolean = false, quoted: Boolean = false): FeedPost {
            val source = FeedSource(kind, "h.example")
            val base = FeedPost(
                id = "p", sourceId = "p", source = source, author = FeedAuthor("a", source, "a", "@a", null, null), createdAt = Instant.EPOCH,
                link = youtube, content = listOf(RichBlock.Paragraph(listOf(RichInline.Link(listOf(RichInline.Text("v")), youtube)))),
            )
            return base.copy(sensitive = sensitive, quoted = if (quoted) listOf(base) else emptyList())
        }
        assertEquals(EmbedNetwork.YOUTUBE, post(SourceKind.RELLM).socialEmbed(emptySet())?.network)
        assertEquals(EmbedNetwork.YOUTUBE, post(SourceKind.BLUESKY).socialEmbed(emptySet())?.network)
        assertNull(post(SourceKind.MASTODON).socialEmbed(emptySet()))
        assertNull(post(SourceKind.RELLM, sensitive = true).socialEmbed(emptySet()))
        assertNull(post(SourceKind.RELLM, quoted = true).socialEmbed(emptySet()))
    }
}
