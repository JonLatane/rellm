package org.rellm.core.content

import org.rellm.core.accounts.RellmAccount
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun text(value: String, style: Int = RichStyle.NONE) = RichInline.Text(value, style)
private fun paragraph(vararg inlines: RichInline) = RichBlock.Paragraph(inlines.toList())

/** The iOS app's `HTMLContentTests`, for the Android port. */
class HtmlContentTests {
    private fun parse(html: String, emoji: Map<String, String> = emptyMap()) = HtmlContentParser(emoji, "https://mastodon.example").parse(html)
    private fun plain(html: String) = parse(html).first().plainText

    @Test fun paragraphsAndBreaks() {
        assertEquals(
            listOf<RichBlock>(paragraph(text("One")), paragraph(text("Two"), RichInline.LineBreak, text("lines"), RichInline.LineBreak, text("here"))),
            parse("<p>One</p><p>Two<br>lines<br />here</p>"),
        )
        // Breaks and blank text at the ends of a paragraph are dropped.
        assertEquals(listOf<RichBlock>(paragraph(text("a"))), parse("<div><span> </span>a<br></div>"))
    }

    @Test fun entitiesAreDecodedOnce() {
        assertEquals("Tom & Jerry <3 &lt; x", plain("<p>Tom &amp; Jerry &lt;3 &amp;lt; x</p>"))
    }

    @Test fun emphasisAndCode() {
        assertEquals(
            listOf<RichBlock>(
                paragraph(
                    text("b", RichStyle.BOLD), text(" "), text("i", RichStyle.ITALIC), text(" "), text("s", RichStyle.STRIKETHROUGH), text(" "),
                    text("c", RichStyle.CODE), text(" "), text("u"),
                ),
            ),
            parse("<p><strong>b</strong> <em>i</em> <del>s</del> <code>c</code> <u>u</u></p>"),
        )
    }

    @Test fun mastodonLinkHidesTheInvisibleParts() {
        val html = """<p><a href="https://example.com/a/very/long/path"><span class="invisible">https://</span><span class="ellipsis">example.com/a/very</span><span class="invisible">/long/path<br><img src="https://x.example/a.png"></span></a></p>"""
        assertEquals(
            listOf<RichBlock>(paragraph(RichInline.Link(listOf(text("example.com/a/very"), text("\u2026")), "https://example.com/a/very/long/path"))),
            parse(html),
        )
    }

    @Test fun mentionsAndHashtagsBecomeInAppLinks() {
        val html = """<p><span class="h-card"><a href="https://mastodon.social/@jon" class="u-url mention">@<span>jon</span></a></span> hi <a href="https://mastodon.example/tags/rellm" class="mention hashtag">#<span>rellm</span></a></p>"""
        assertEquals(
            listOf<RichBlock>(paragraph(RichInline.Mention("@jon", ProfileRef.Mastodon("jon", "mastodon.social")), text(" hi "), RichInline.Hashtag("rellm"))),
            parse(html),
        )
        assertEquals(
            listOf<RichBlock>(paragraph(RichInline.Mention("@ann", ProfileRef.Mastodon("ann", "pixelfed.example")))),
            parse("""<p><a class="mention" href="https://PIXELFED.example/users/ann">ann</a></p>"""),
        )
        // A "mention" that names no profile is an ordinary link.
        assertEquals(
            listOf<RichBlock>(paragraph(RichInline.Link(listOf(text("@x")), "https://a.example/other"))),
            parse("""<p><a class="mention" href="https://a.example/other">@x</a></p>"""),
        )
        assertNull(HtmlContentParser.mastodonProfile("ftp://a.example/@x"))
        assertNull(HtmlContentParser.mastodonProfile("/@x"))
        assertNull(HtmlContentParser.mastodonProfile("https://a b/@x"))
    }

    @Test fun customEmojiAndPlainMentions() {
        assertEquals(
            listOf<RichBlock>(paragraph(text("hi "), RichInline.Emoji("blobcat", "https://m/e/blobcat.png"), text(" and :nope: @nobody"))),
            parse("<p>hi :blobcat: and :nope: @nobody</p>", mapOf("blobcat" to "https://m/e/blobcat.png")),
        )
    }

    @Test fun headingsQuotesListsCodeAndRules() {
        assertEquals(
            listOf<RichBlock>(
                RichBlock.Heading(2, listOf(text("Title"))),
                RichBlock.Quote(listOf(paragraph(text("q")))),
                RichBlock.ListBlock(false, 1, listOf(listOf(paragraph(text("a"))), listOf(paragraph(text("b")), RichBlock.ListBlock(false, 1, listOf(listOf(paragraph(text("c")))))))),
                RichBlock.ListBlock(true, 3, listOf(listOf(paragraph(text("x"))))),
                RichBlock.Rule,
                RichBlock.Code(null, "line 1\nline 2 <tag>"),
                paragraph(text("loose item")),
            ),
            parse("<h2>Title<br></h2><h3></h3><blockquote><p>q</p></blockquote><blockquote></blockquote><ul><li>a</li><li>b<ul><li>c</li></ul></li></ul><ol start=\"3\"><li>x</li><li></li></ol><ul></ul><hr><pre><code>\nline 1\nline 2 &lt;tag&gt;\n</code></pre><li>loose item</li>"),
        )
    }

    @Test fun tablesKeepHeadersAlignmentAndFlattenTheirBlocks() {
        val table = parse(
            """<table><tr><th align="center"><h4>Head</h4></th><th align="right">R</th></tr>
               <tr><td><p>one</p><p>two</p><hr><img src="/a.png" alt="a"></td><td align="end"><ul><li>li</li></ul></td></tr><tr></tr></table>""",
        ).single() as RichBlock.Table
        assertEquals(listOf(RichTableCell.Alignment.CENTER, RichTableCell.Alignment.TRAILING), table.rows[0].map { it.alignment })
        assertTrue(table.rows[0].all { it.isHeader })
        assertEquals(listOf<RichInline>(text("Head", RichStyle.BOLD)), table.rows[0][0].content)
        assertEquals(
            listOf(text("one"), RichInline.LineBreak, text("two"), RichInline.LineBreak, RichInline.Image("https://mastodon.example/a.png", "a")),
            table.rows[1][0].content,
        )
        assertEquals(listOf<RichInline>(text("li")), table.rows[1][1].content)
        assertEquals(2, table.rows.size)
        assertEquals(emptyList(), parse("<table></table>"))
        val wide = parse("<table>" + "<tr>" + "<td>c</td>".repeat(30) + "</tr>".repeat(1) + "<tr><td>c</td></tr>".repeat(250) + "</table>").single() as RichBlock.Table
        assertEquals(RichTableLimits.MAX_ROWS, wide.rows.size)
        assertEquals(RichTableLimits.MAX_COLUMNS, wide.rows[0].size)
    }

    @Test fun scriptsStylesAndUnsafeLinksAreDropped() {
        assertEquals("abc", plain("<p>a<script>alert('x')</script>b<style>p{}</style>c</p>"))
        assertEquals(
            listOf<RichBlock>(paragraph(text("x "), text("bad"), text(" "), RichInline.Link(listOf(text("ok")), "https://ok.example"))),
            parse("""<p onclick="evil()">x <a href="javascript:alert(1)">bad</a> <a href="https://ok.example">ok</a><a href="https://empty.example"></a><img src="data:x"></p>"""),
        )
    }

    @Test fun malformedAndDeeplyNestedMarkupTerminates() {
        assertEquals("unclosed bold", plain("<p>unclosed <b>bold"))
        assertEquals("1 < 2 and 3 > 2", plain("1 < 2 and 3 > 2"))
        assertEquals(emptyList(), parse(""))
        parse("<blockquote>".repeat(2000) + "x")
        parse("<ul><li>".repeat(2000) + "x")
        parse("<span>".repeat(20000) + "x")
    }
}

class RichTextTests {
    private val image = RichInline.Image("https://x.example/a.png", "pic")
    private val link = RichInline.Link(listOf(text("l"), image), "https://x.example")
    private val emoji = RichInline.Emoji("cat", "https://x.example/c.png")
    private val mention = RichInline.Mention("@jon", ProfileRef.Rellm("jon", null))
    private val inlines = listOf(text("a "), link, mention, RichInline.Hashtag("t"), emoji, image, RichInline.LineBreak)

    private val blocks = listOf(
        RichBlock.Paragraph(inlines),
        RichBlock.Heading(1, inlines),
        RichBlock.Quote(listOf(paragraph(mention))),
        RichBlock.ListBlock(true, 2, listOf(listOf(paragraph(mention), paragraph(text("m"))))),
        RichBlock.Code("kt", "code"),
        RichBlock.Rule,
        RichBlock.Image("https://x.example/b.png", "block"),
        RichBlock.Table(listOf(listOf(RichTableCell(listOf(mention, image)), RichTableCell(listOf(link))))),
    )

    @Test fun everyBlockReadsAsPlainText() {
        assertEquals(
            listOf("a lpic@jon#t:cat:pic\n", "a lpic@jon#t:cat:pic\n", "@jon", "@jon\nm", "code", "", "block", "@jonpic\tlpic"),
            blocks.map { it.plainText },
        )
    }

    @Test fun aMentionWithNoHostIsOnTheServerTheTextCameFromWhereverItSits() {
        val resolved = blocks.map { it.resolvingLocalHost("h.example") }
        val mentions = resolved.flatMap { mentionsOf(it) }
        assertEquals(5, mentions.size)
        assertTrue(mentions.all { (it.profile as ProfileRef.Rellm).host == "h.example" })
        val inLink = RichInline.Link(listOf(mention), "https://x.example").resolvingLocalHost("h.example") as RichInline.Link
        assertEquals("h.example", ((inLink.children.single() as RichInline.Mention).profile as ProfileRef.Rellm).host)
        val elsewhere = RichInline.Mention("@a@b.example", ProfileRef.Rellm("a", "b.example"))
        assertEquals(elsewhere, elsewhere.resolvingLocalHost("h.example"))
        assertEquals(RichInline.Mention("@x", ProfileRef.Bluesky("x.bsky")), RichInline.Mention("@x", ProfileRef.Bluesky("x.bsky")).resolvingLocalHost("h"))
    }

    private fun mentionsOf(block: RichBlock): List<RichInline.Mention> = when (block) {
        is RichBlock.Paragraph -> block.inlines.filterIsInstance<RichInline.Mention>()
        is RichBlock.Heading -> block.inlines.filterIsInstance<RichInline.Mention>()
        is RichBlock.Quote -> block.blocks.flatMap { mentionsOf(it) }
        is RichBlock.ListBlock -> block.items.flatMap { item -> item.flatMap { mentionsOf(it) } }
        is RichBlock.Table -> block.rows.flatMap { row -> row.flatMap { it.content.filterIsInstance<RichInline.Mention>() } }
        else -> emptyList()
    }

    @Test fun withoutImagesLeavesOnlyTheAltTextSoNothingIsFetched() {
        val bare = blocks.withoutImages() + listOf(RichBlock.Image("https://x.example/n.png", "")).withoutImages()
        assertEquals(blocks.size, bare.size, "an image with no alt text is left out")
        val text = bare.joinToString("") { it.toString() }
        assertFalse(text.contains("a.png") || text.contains("b.png") || text.contains("c.png"))
        assertEquals("block", bare[6].plainText)
        assertTrue(bare[0].plainText.contains(":cat:"))
        assertEquals(RichBlock.Code("kt", "code"), bare[4])
    }

    @Test fun profilesNameAnAccountByIdElseByName() {
        val account = RellmAccount(host = "Rellm.org", userId = "u1", username = "Jon", refreshToken = "r")
        assertTrue(ProfileRef.Rellm("jon", null).isProfileOf(account, "rellm.org"))
        assertFalse(ProfileRef.Rellm("jon", "other.org").isProfileOf(account, "rellm.org"))
        assertTrue(ProfileRef.Rellm("renamed", "rellm.org", userId = "u1").isProfileOf(account, "x"))
        assertFalse(ProfileRef.Rellm("jon", "rellm.org", userId = "u2").isProfileOf(account, "x"))
        assertFalse(ProfileRef.Bluesky("jon").isProfileOf(account, "rellm.org"))
    }

    @Test fun mentionsInPlainTextAreReadByShape() {
        assertEquals(ProfileRef.Rellm("jon", "rellm.org"), MentionParser.profile("jon@Rellm.org"))
        assertEquals(ProfileRef.Rellm("jon", "rellm.org"), MentionParser.profile("Rellm.org/jon"))
        assertEquals(ProfileRef.Bluesky("jon.bsky.social"), MentionParser.profile("Jon.bsky.social"))
        assertEquals(ProfileRef.Rellm("jon", null), MentionParser.profile("jon"))
        assertNull(MentionParser.profile("jon@nohost"))
        assertNull(MentionParser.profile("nohost/jon"))
        assertNull(MentionParser.profile("a.b/c/d"))
        assertNull(MentionParser.profile("a~b"))
        assertEquals(listOf("@jon"), MentionParser.matches("hi @jon... and me@example.com").map { it.label })
        assertEquals(emptyList(), MentionParser.matches("no mentions"))
    }

    @Test fun bareLinksLoseTrailingPunctuationButKeepBalancedParentheses() {
        assertEquals("https://x.example/a_(b)", Linkifier.trimTrailingPunctuation("https://x.example/a_(b))."))
        assertEquals("https://x.example", Linkifier.trimTrailingPunctuation("https://x.example!?\"'*~"))
        val pieces = Linkifier.apply("see https://x.example/@jon, @ann :no: :cat:", 0, mapOf("cat" to "u"))
        assertEquals(1, pieces.filterIsInstance<RichInline.Link>().size)
        assertEquals(listOf("@ann"), pieces.filterIsInstance<RichInline.Mention>().map { it.label })
        assertEquals(1, pieces.filterIsInstance<RichInline.Emoji>().size)
        assertEquals(listOf<RichInline>(text("https://x.example", RichStyle.CODE)), Linkifier.apply("https://x.example", RichStyle.CODE))
    }

    @Test fun onlyWebAndMailAddressesAreSafe() {
        assertNull(LinkSafety.safeUrl("javascript:alert(1)"))
        assertNull(LinkSafety.safeUrl("  "))
        assertNull(LinkSafety.safeUrl("//evil.example/x", "https://base.example"))
        assertNull(LinkSafety.safeUrl("/path"))
        assertNull(LinkSafety.safeUrl("https:///nohost"))
        assertEquals("https://base.example/path", LinkSafety.safeUrl("/path", "https://base.example/"))
        assertEquals("mailto:a@b.example", LinkSafety.safeUrl("mailto:a@b.example"))
        assertEquals("https://b\u00fccher.example/%C3%A9", LinkSafety.safeUrl("https://b\u00fccher.example/\u00e9"))
    }
}
