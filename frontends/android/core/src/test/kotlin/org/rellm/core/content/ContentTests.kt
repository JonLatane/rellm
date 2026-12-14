package org.rellm.core.content

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class SocialEmbedTests {
    @Test fun youtubeLinksEmbedWithStartTime() {
        val embed = SocialEmbed.from("https://youtu.be/dQw4w9WgXcQ?t=1m30s")
        assertEquals(EmbedNetwork.YOUTUBE, embed?.network)
        assertEquals("https://www.youtube.com/embed/dQw4w9WgXcQ?start=90", embed?.src)
        assertNull(SocialEmbed.from("https://youtu.be/short"))
    }

    @Test fun otherNetworks() {
        assertEquals(EmbedNetwork.X, SocialEmbed.from("https://x.com/jack/status/20")?.network)
        assertEquals(EmbedNetwork.INSTAGRAM, SocialEmbed.from("https://www.instagram.com/p/Cabc123/")?.network)
        assertEquals(EmbedNetwork.TIKTOK, SocialEmbed.from("https://www.tiktok.com/@u/video/123")?.network)
        assertEquals(EmbedNetwork.PINTEREST, SocialEmbed.from("https://www.pinterest.co.uk/pin/123/")?.network)
        assertEquals(EmbedNetwork.LINKEDIN, SocialEmbed.from("https://www.linkedin.com/feed/update/urn:li:share:123")?.network)
        assertEquals(EmbedNetwork.FACEBOOK, SocialEmbed.from("https://www.facebook.com/someone/posts/123")?.network)
    }

    @Test fun lookalikeHostsDoNotEmbed() {
        assertNull(SocialEmbed.from("https://evil-youtube.com/watch?v=dQw4w9WgXcQ"))
        assertNull(SocialEmbed.from("https://notpinterest.com/pin/1/"))
        assertNull(SocialEmbed.from("/relative/path"))
        assertNull(SocialEmbed.from("https://example.com"))
    }

    @Test fun disabledNetworksAreSkipped() {
        val links = listOf("https://youtu.be/dQw4w9WgXcQ", "https://x.com/a/status/1")
        assertEquals(EmbedNetwork.X, SocialEmbed.first(links, setOf(EmbedNetwork.YOUTUBE))?.network)
    }
}

class MarkdownTests {
    @Test fun parsesHeadingsListsAndLinks() {
        val blocks = MarkdownParser().parse("# Title\n\n- one\n- two\n\nSee [site](https://example.com) now")
        assertTrue(blocks[0] is RichBlock.Heading)
        assertTrue(blocks[1] is RichBlock.ListBlock)
        val paragraph = blocks[2] as RichBlock.Paragraph
        assertNotNull(paragraph.inlines.filterIsInstance<RichInline.Link>().singleOrNull())
        assertEquals(listOf("https://example.com"), blocks[2].linkUrls)
    }

    @Test fun parsesTables() {
        val blocks = MarkdownParser().parse("| a | b |\n|---|---|\n| 1 | 2 |")
        val table = blocks.single() as RichBlock.Table
        assertEquals(2, table.rows.size)
        assertTrue(table.rows[0].all { it.isHeader })
    }

    /** A shields.io badge written `🙏%20BUY%20ME` keeps its escapes next to non-ASCII characters (the iOS app's same-named test). */
    @Test fun imageUrlsKeepTheirEscapesNextToNonAsciiCharacters() {
        val badge = "https://img.shields.io/badge/\uD83D\uDE4F%20BUY%20ME%20A%20COFFEE%20\u2615-VENMO-blue?style=for-the-badge"
        val expected = "https://img.shields.io/badge/%F0%9F%99%8F%20BUY%20ME%20A%20COFFEE%20%E2%98%95-VENMO-blue?style=for-the-badge"
        // (A paragraph of nothing but one image is an image block; with text around it, an inline image.)
        assertEquals(listOf<RichBlock>(RichBlock.Image(expected, "x")), MarkdownParser().parse("![x]($badge)"))
        val inline = MarkdownParser().parse("see ![x]($badge) here").single() as RichBlock.Paragraph
        assertEquals(RichInline.Image(expected, "x"), inline.inlines.filterIsInstance<RichInline.Image>().single())
        assertEquals(expected, LinkSafety.safeUrl(badge))
        // Plain addresses are untouched, and a raw space or non-ASCII character is escaped once.
        assertEquals("https://x.example/a%20b?q=%E2%98%95", LinkSafety.safeUrl("https://x.example/a%20b?q=%E2%98%95"))
        assertEquals("https://x.example/%C3%A9", LinkSafety.safeUrl("https://x.example/\u00e9"))
        assertEquals("https://x.example/a%20b", LinkSafety.safeUrl("https://x.example/a b"))
    }

    /** Badges written one to a line parse as images separated by a line break; the view lays each line out as its own row. */
    @Test fun linesSplitAtLineBreaks() {
        val paragraph = MarkdownParser().parse("![a](https://x.example/a.svg)\n![b](https://x.example/b.svg)").first() as RichBlock.Paragraph
        assertEquals(
            listOf(listOf<RichInline>(RichInline.Image("https://x.example/a.svg", "a")), listOf<RichInline>(RichInline.Image("https://x.example/b.svg", "b"))),
            RichInline.lines(paragraph.inlines),
        )
        assertEquals(1, RichInline.lines(listOf(RichInline.Text("x"), RichInline.Image("https://x.example/a.svg", ""))).size)
    }
}
