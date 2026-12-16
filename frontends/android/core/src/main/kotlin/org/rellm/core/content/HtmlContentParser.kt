package org.rellm.core.content

import org.jsoup.Jsoup
import org.jsoup.nodes.Element
import org.jsoup.nodes.Node
import org.jsoup.nodes.TextNode
import java.net.URI

/**
 * Reads the safe subset of HTML social content uses -- Mastodon's sanitized `content`, and the raw HTML a Markdown post may
 * carry -- into [RichBlock]s. Scripts, styles and unknown tags are dropped (unknown tags keep their text); only http(s)/mailto
 * links survive; Mastodon's `invisible`/`ellipsis` URL spans, mentions and hashtags are understood.
 */
class HtmlContentParser(private val emoji: Map<String, String> = emptyMap(), private val base: String? = null) {
    fun parse(html: String): List<RichBlock> {
        val body = Jsoup.parseBodyFragment(html.take(MAX_LENGTH)).body()
        val builder = Builder()
        builder.consume(body, 0)
        return builder.finish()
    }

    private inner class Builder {
        val blocks = mutableListOf<RichBlock>()
        var inlines = mutableListOf<RichInline>()
        var style = 0
        var hiddenDepth = 0
        var linkDepth = 0

        fun finish(): List<RichBlock> { flushInlines(); return blocks }

        fun flushInlines() {
            val trimmed = inlines.toMutableList()
            while (trimmed.lastOrNull().let { it is RichInline.Text && it.text.isBlank() }) trimmed.removeAt(trimmed.lastIndex)
            while (trimmed.lastOrNull() == RichInline.LineBreak) trimmed.removeAt(trimmed.lastIndex)
            while (trimmed.firstOrNull().let { it is RichInline.Text && it.text.isBlank() }) trimmed.removeAt(0)
            inlines = mutableListOf()
            if (trimmed.isNotEmpty()) blocks += RichBlock.Paragraph(trimmed)
        }

        fun consume(parent: Element, depth: Int) {
            for (child in parent.childNodes()) visit(child, depth)
        }

        private fun visit(node: Node, depth: Int) {
            when (node) {
                is TextNode -> if (hiddenDepth == 0) appendText(node.wholeText)
                is Element -> element(node, depth + 1)
                else -> {}
            }
        }

        private fun appendText(text: String) {
            // HTML collapses whitespace runs (newlines inside a paragraph are spaces).
            val collapsed = StringBuilder()
            var lastWasSpace = false
            for (c in text) {
                if (c.isWhitespace() && c != ' ') {
                    if (!lastWasSpace) collapsed.append(' ')
                    lastWasSpace = true
                } else {
                    collapsed.append(c); lastWasSpace = false
                }
            }
            if (collapsed.toString() == " " && inlines.isEmpty()) return
            if (linkDepth > 0) inlines += RichInline.Text(collapsed.toString(), style)
            else inlines += Linkifier.apply(collapsed.toString(), style, emoji, detectMentions = false)
        }

        private fun element(el: Element, depth: Int) {
            if (depth >= MAX_DEPTH && el.normalName() !in setOf("br", "hr", "img")) return
            when (val name = el.normalName()) {
                "br" -> if (hiddenDepth == 0) inlines += RichInline.LineBreak
                "p", "div" -> { flushInlines(); consume(el, depth); flushInlines() }
                "h1", "h2", "h3", "h4", "h5", "h6" -> {
                    flushInlines(); consume(el, depth)
                    val content = takeInlines()
                    if (content.isNotEmpty()) blocks += RichBlock.Heading(name.substring(1).toInt(), content)
                }
                "blockquote" -> {
                    flushInlines()
                    val inner = Builder().also { it.consume(el, depth) }.finish()
                    if (inner.isNotEmpty()) blocks += RichBlock.Quote(inner)
                }
                "pre" -> {
                    flushInlines()
                    val text = el.wholeText().trim('\n')
                    blocks += RichBlock.Code(null, text)
                }
                "ul", "ol" -> {
                    flushInlines()
                    val items = el.children().filter { it.normalName() == "li" }.map { li -> Builder().also { it.consume(li, depth) }.finish() }.filter { it.isNotEmpty() }
                    if (items.isNotEmpty()) blocks += RichBlock.ListBlock(name == "ol", el.attr("start").toIntOrNull() ?: 1, items)
                }
                "li" -> { flushInlines(); consume(el, depth); flushInlines() }
                "hr" -> { flushInlines(); blocks += RichBlock.Rule }
                "table" -> { flushInlines(); table(el, depth)?.let { blocks += it } }
                "strong", "b", "em", "i", "del", "s", "strike", "code", "u" -> {
                    val added = when (name) { "strong", "b" -> RichStyle.BOLD; "em", "i" -> RichStyle.ITALIC; "code" -> RichStyle.CODE; "u" -> 0; else -> RichStyle.STRIKETHROUGH }
                    val saved = style
                    style = style or added
                    consume(el, depth)
                    style = saved
                }
                "a" -> link(el, depth)
                "span" -> {
                    val classes = el.classNames()
                    if ("invisible" in classes) {
                        hiddenDepth++; consume(el, depth); hiddenDepth--
                    } else {
                        consume(el, depth)
                        if ("ellipsis" in classes && hiddenDepth == 0) appendText("…")
                    }
                }
                "img" -> {
                    val safe = LinkSafety.safeUrl(el.attr("src"), base)
                    if (safe != null && hiddenDepth == 0) inlines += RichInline.Image(safe, el.attr("alt"))
                }
                "script", "style", "head", "title" -> {}
                else -> consume(el, depth) // unknown tags: keep their content
            }
        }

        private fun takeInlines(): List<RichInline> {
            val taken = inlines.toMutableList()
            inlines = mutableListOf()
            while (taken.lastOrNull() == RichInline.LineBreak) taken.removeAt(taken.lastIndex)
            return taken
        }

        private fun link(el: Element, depth: Int) {
            val classes = el.classNames()
            val href = el.attr("href")
            val outer = inlines
            inlines = mutableListOf()
            linkDepth++
            consume(el, depth)
            linkDepth--
            val children = inlines
            inlines = outer
            val label = RichInline.plainText(children)
            if ("hashtag" in classes || ("mention" in classes && label.startsWith("#"))) {
                val tag = label.trimStart('#')
                if (tag.isNotEmpty()) { inlines += RichInline.Hashtag(tag); return }
            }
            if ("mention" in classes) {
                mastodonProfile(href)?.let { inlines += RichInline.Mention(if (label.startsWith("@")) label else "@$label", it); return }
            }
            val safe = LinkSafety.safeUrl(href, base)
            if (safe != null && children.isNotEmpty()) inlines += RichInline.Link(children, safe) else inlines += children
        }

        private fun table(el: Element, depth: Int): RichBlock? {
            val rows = mutableListOf<List<RichTableCell>>()
            for (tr in el.select("tr")) {
                if (rows.size >= RichTableLimits.MAX_ROWS) break
                val cells = mutableListOf<RichTableCell>()
                for (cell in tr.children()) {
                    if (cell.normalName() != "td" && cell.normalName() != "th") continue
                    if (cells.size >= RichTableLimits.MAX_COLUMNS) break
                    val inner = Builder().also { it.consume(cell, depth) }.finish()
                    val alignment = when (cell.attr("align").lowercase()) {
                        "center" -> RichTableCell.Alignment.CENTER
                        "right", "end" -> RichTableCell.Alignment.TRAILING
                        else -> RichTableCell.Alignment.LEADING
                    }
                    cells += RichTableCell(flatten(inner), cell.normalName() == "th", alignment)
                }
                if (cells.isNotEmpty()) rows += cells
            }
            return if (rows.isEmpty()) null else RichBlock.Table(rows)
        }

        private fun flatten(blocks: List<RichBlock>): List<RichInline> {
            val result = mutableListOf<RichInline>()
            for (block in blocks) {
                val piece: List<RichInline> = when (block) {
                    is RichBlock.Paragraph -> block.inlines
                    is RichBlock.Heading -> block.inlines.map { if (it is RichInline.Text) it.copy(style = it.style or RichStyle.BOLD) else it }
                    is RichBlock.Image -> listOf(RichInline.Image(block.url, block.alt))
                    RichBlock.Rule -> emptyList()
                    else -> block.plainText.takeIf { it.isNotEmpty() }?.let { listOf(RichInline.Text(it)) } ?: emptyList()
                }
                if (piece.isEmpty()) continue
                if (result.isNotEmpty()) result += RichInline.LineBreak
                result += piece
            }
            return result
        }
    }

    companion object {
        const val MAX_DEPTH = 48
        const val MAX_LENGTH = 500_000

        fun mastodonProfile(href: String): ProfileRef? {
            val uri = runCatching { URI(href) }.getOrNull() ?: return null
            if (uri.scheme != "https" && uri.scheme != "http") return null
            val host = uri.host ?: return null
            val parts = (uri.path ?: "").split('/').filter { it.isNotEmpty() }
            if (parts.size == 1 && parts[0].startsWith("@")) return ProfileRef.Mastodon(parts[0].drop(1), host.lowercase())
            if (parts.size == 2 && parts[0] == "users") return ProfileRef.Mastodon(parts[1], host.lowercase())
            return null
        }
    }
}
