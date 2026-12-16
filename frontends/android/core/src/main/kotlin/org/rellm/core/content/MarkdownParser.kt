package org.rellm.core.content

import org.commonmark.ext.gfm.strikethrough.Strikethrough
import org.commonmark.ext.gfm.strikethrough.StrikethroughExtension
import org.commonmark.ext.gfm.tables.TableBlock
import org.commonmark.ext.gfm.tables.TableBody
import org.commonmark.ext.gfm.tables.TableCell
import org.commonmark.ext.gfm.tables.TableHead
import org.commonmark.ext.gfm.tables.TableRow
import org.commonmark.ext.gfm.tables.TablesExtension
import org.commonmark.node.BlockQuote
import org.commonmark.node.BulletList
import org.commonmark.node.Code
import org.commonmark.node.Emphasis
import org.commonmark.node.FencedCodeBlock
import org.commonmark.node.HardLineBreak
import org.commonmark.node.Heading
import org.commonmark.node.HtmlBlock
import org.commonmark.node.HtmlInline
import org.commonmark.node.Image
import org.commonmark.node.IndentedCodeBlock
import org.commonmark.node.Link
import org.commonmark.node.ListBlock
import org.commonmark.node.ListItem
import org.commonmark.node.Node
import org.commonmark.node.OrderedList
import org.commonmark.node.Paragraph
import org.commonmark.node.SoftLineBreak
import org.commonmark.node.StrongEmphasis
import org.commonmark.node.Text
import org.commonmark.node.ThematicBreak
import org.commonmark.parser.Parser

/**
 * Markdown for post content, matching the web app, which renders with `marked` in `gfm` + `breaks` mode: a single newline is a line
 * break. Like the web app a small safe subset of raw HTML is read (through [HtmlContentParser]); only http(s)/mailto links survive,
 * so nothing a stranger writes can do more than show text, links and images.
 *
 * [base] is where relative links and images (`/media/<id>`) resolve to: the server the content is from.
 */
class MarkdownParser(private val base: String? = null, private val emoji: Map<String, String> = emptyMap()) {
    private val html = HtmlContentParser(emoji, base)

    fun parse(markdown: String): List<RichBlock> {
        if (markdown.isBlank()) return emptyList()
        val document = parser.parse(markdown.take(MAX_LENGTH))
        return blocks(document)
    }

    private fun blocks(parent: Node): List<RichBlock> {
        val result = mutableListOf<RichBlock>()
        var node = parent.firstChild
        while (node != null) {
            block(node, result)
            node = node.next
        }
        return result
    }

    private fun block(node: Node, out: MutableList<RichBlock>) {
        when (node) {
            is Paragraph -> {
                val inlines = InlineWalker().walk(node)
                // A paragraph of nothing but one image is a block of its own.
                val only = inlines.singleOrNull()
                if (only is RichInline.Image) out += RichBlock.Image(only.url, only.alt)
                else if (inlines.isNotEmpty()) out += RichBlock.Paragraph(inlines)
            }
            is Heading -> out += RichBlock.Heading(node.level, InlineWalker().walk(node))
            is BlockQuote -> out += RichBlock.Quote(blocks(node))
            is BulletList, is OrderedList -> {
                val items = mutableListOf<List<RichBlock>>()
                var item = node.firstChild
                while (item != null) {
                    if (item is ListItem) items += blocks(item)
                    item = item.next
                }
                out += RichBlock.ListBlock(node is OrderedList, (node as? OrderedList)?.markerStartNumber ?: 1, items)
            }
            is FencedCodeBlock -> out += RichBlock.Code(node.info?.trim()?.takeIf { it.isNotEmpty() }, node.literal.trimEnd('\n'))
            is IndentedCodeBlock -> out += RichBlock.Code(null, node.literal.trimEnd('\n'))
            is ThematicBreak -> out += RichBlock.Rule
            is HtmlBlock -> out += html.parse(node.literal)
            is TableBlock -> table(node)?.let { out += it }
            else -> {}
        }
    }

    private fun table(node: TableBlock): RichBlock? {
        val rows = mutableListOf<List<RichTableCell>>()
        var section = node.firstChild
        while (section != null) {
            if (section is TableHead || section is TableBody) {
                var row = section.firstChild
                while (row is TableRow && rows.size < RichTableLimits.MAX_ROWS) {
                    val cells = mutableListOf<RichTableCell>()
                    var cell = row.firstChild
                    while (cell is TableCell && cells.size < RichTableLimits.MAX_COLUMNS) {
                        cells += RichTableCell(
                            InlineWalker().walk(cell), cell.isHeader,
                            when (cell.alignment) {
                                TableCell.Alignment.CENTER -> RichTableCell.Alignment.CENTER
                                TableCell.Alignment.RIGHT -> RichTableCell.Alignment.TRAILING
                                else -> RichTableCell.Alignment.LEADING
                            },
                        )
                        cell = cell.next
                    }
                    rows += cells
                    row = row.next
                }
            }
            section = section.next
        }
        return if (rows.isEmpty()) null else RichBlock.Table(rows)
    }

    /** Turns inline nodes into [RichInline]s, tracking the style and the raw-HTML tags that open and close across nodes. */
    private inner class InlineWalker {
        private val out = mutableListOf<RichInline>()
        private var style = 0
        private var inLink = 0
        private val htmlLinks = ArrayDeque<Pair<String, Int>>() // href + index in `out` where its children start
        private val htmlStyles = ArrayDeque<Int>()

        fun walk(parent: Node): List<RichInline> {
            children(parent)
            // An unclosed raw `<a>`: its text stays, as text.
            htmlLinks.clear()
            while (out.lastOrNull() == RichInline.LineBreak) out.removeAt(out.lastIndex)
            return out
        }

        private fun children(parent: Node) {
            var n = parent.firstChild
            while (n != null) {
                inline(n)
                n = n.next
            }
        }

        private fun inline(n: Node) {
            when (n) {
                is Text -> text(n.literal)
                is Code -> out += RichInline.Text(n.literal, style or RichStyle.CODE)
                is Emphasis -> styled(RichStyle.ITALIC, n)
                is StrongEmphasis -> styled(RichStyle.BOLD, n)
                is Strikethrough -> styled(RichStyle.STRIKETHROUGH, n)
                is SoftLineBreak, is HardLineBreak -> out += RichInline.LineBreak
                is Link -> link(n)
                is Image -> {
                    val alt = buildString { var c = n.firstChild; while (c != null) { if (c is Text) append(c.literal); c = c.next } }
                    LinkSafety.safeUrl(n.destination, base)?.let { out += RichInline.Image(it, alt) }
                }
                is HtmlInline -> rawHtml(n.literal)
                else -> children(n)
            }
        }

        private fun styled(flag: Int, n: Node) {
            val saved = style
            style = style or flag
            children(n)
            style = saved
        }

        private fun text(literal: String) {
            if (inLink > 0 || htmlLinks.isNotEmpty()) out += RichInline.Text(literal, style)
            else out += Linkifier.apply(literal, style, emoji)
        }

        private fun link(n: Link) {
            val saved = out.toList()
            out.clear()
            inLink++
            children(n)
            inLink--
            val kids = out.toList()
            out.clear()
            out += saved
            val safe = LinkSafety.safeUrl(n.destination, base)
            if (safe != null && kids.isNotEmpty()) out += RichInline.Link(kids, safe) else out += kids
        }

        /** Inline HTML: `<br>`, `<b>`, `<i>`, `<code>`, `<a href>` ... and their closers. Anything else is dropped (its text stays). */
        private fun rawHtml(literal: String) {
            val m = Regex("^<(/?)([a-zA-Z][a-zA-Z0-9]*)([^>]*)>$", RegexOption.DOT_MATCHES_ALL).find(literal.trim()) ?: return
            val closing = m.groupValues[1] == "/"
            val name = m.groupValues[2].lowercase()
            val attrs = m.groupValues[3]
            val flag = when (name) {
                "b", "strong" -> RichStyle.BOLD
                "i", "em" -> RichStyle.ITALIC
                "s", "del", "strike" -> RichStyle.STRIKETHROUGH
                "code" -> RichStyle.CODE
                else -> 0
            }
            when {
                name == "br" -> out += RichInline.LineBreak
                name == "img" && !closing -> {
                    val src = attr(attrs, "src")?.let { LinkSafety.safeUrl(it, base) }
                    if (src != null) out += RichInline.Image(src, attr(attrs, "alt") ?: "")
                }
                name == "a" && !closing -> htmlLinks.addLast((attr(attrs, "href") ?: "") to out.size)
                name == "a" && closing -> {
                    val (href, start) = htmlLinks.removeLastOrNull() ?: return
                    val kids = out.subList(start.coerceAtMost(out.size), out.size).toList()
                    while (out.size > start) out.removeAt(out.lastIndex)
                    val safe = LinkSafety.safeUrl(href, base)
                    if (safe != null && kids.isNotEmpty()) out += RichInline.Link(kids, safe) else out += kids
                }
                flag != 0 && !closing -> { htmlStyles.addLast(style); style = style or flag }
                flag != 0 && closing -> htmlStyles.removeLastOrNull()?.let { style = it }
            }
        }
    }

    private fun attr(attrs: String, name: String): String? =
        Regex("""\b$name\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]+))""", RegexOption.IGNORE_CASE).find(attrs)?.let {
            it.groupValues[2].ifEmpty { it.groupValues[3].ifEmpty { it.groupValues[4] } }
        }

    companion object {
        /** A post this long is cut; nothing the app shows is longer. */
        const val MAX_LENGTH = 200_000

        private val parser: Parser = Parser.builder()
            .extensions(listOf(TablesExtension.create(), StrikethroughExtension.create()))
            .build()
    }
}
