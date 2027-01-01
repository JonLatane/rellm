package org.rellm.core.content

import org.rellm.core.accounts.RellmAccount
import java.net.URI

/** A block of rich content -- what Markdown (Rellm), Mastodon's HTML and Bluesky's facets all become before they reach a view. */
sealed interface RichBlock {
    data class Paragraph(val inlines: List<RichInline>) : RichBlock
    data class Heading(val level: Int, val inlines: List<RichInline>) : RichBlock
    data class Quote(val blocks: List<RichBlock>) : RichBlock
    data class ListBlock(val ordered: Boolean, val start: Int, val items: List<List<RichBlock>>) : RichBlock
    data class Code(val language: String?, val text: String) : RichBlock
    data object Rule : RichBlock
    data class Image(val url: String, val alt: String) : RichBlock
    data class Table(val rows: List<List<RichTableCell>>) : RichBlock

    val plainText: String
        get() = when (this) {
            is Paragraph -> RichInline.plainText(inlines)
            is Heading -> RichInline.plainText(inlines)
            is Quote -> blocks.joinToString("\n") { it.plainText }
            is ListBlock -> items.joinToString("\n") { item -> item.joinToString("\n") { it.plainText } }
            is Code -> text
            Rule -> ""
            is Image -> alt
            is Table -> rows.joinToString("\n") { row -> row.joinToString("\t") { RichInline.plainText(it.content) } }
        }

    fun resolvingLocalHost(host: String): RichBlock = when (this) {
        is Paragraph -> Paragraph(inlines.map { it.resolvingLocalHost(host) })
        is Heading -> Heading(level, inlines.map { it.resolvingLocalHost(host) })
        is Quote -> Quote(blocks.map { it.resolvingLocalHost(host) })
        is ListBlock -> ListBlock(ordered, start, items.map { item -> item.map { it.resolvingLocalHost(host) } })
        is Table -> Table(rows.map { row -> row.map { it.copy(content = it.content.map { i -> i.resolvingLocalHost(host) }) } })
        else -> this
    }
}

/**
 * The blocks with every image (and custom emoji) replaced by its alt text: for text a server wrote about itself, shown to someone who may not
 * have signed in or approved it, where fetching an image would tell a host the server chose that they looked. (The iOS twin is `withoutImages`.)
 */
fun List<RichBlock>.withoutImages(): List<RichBlock> = mapNotNull { block ->
    when (block) {
        is RichBlock.Image -> if (block.alt.isEmpty()) null else RichBlock.Paragraph(listOf(RichInline.Text(block.alt)))
        is RichBlock.Paragraph -> RichBlock.Paragraph(RichInline.withoutImages(block.inlines))
        is RichBlock.Heading -> RichBlock.Heading(block.level, RichInline.withoutImages(block.inlines))
        is RichBlock.Quote -> RichBlock.Quote(block.blocks.withoutImages())
        is RichBlock.ListBlock -> RichBlock.ListBlock(block.ordered, block.start, block.items.map { it.withoutImages() })
        is RichBlock.Table -> RichBlock.Table(block.rows.map { row -> row.map { it.copy(content = RichInline.withoutImages(it.content)) } })
        is RichBlock.Code, RichBlock.Rule -> block
    }
}

object RichTableLimits {
    const val MAX_COLUMNS = 20
    const val MAX_ROWS = 200
}

data class RichTableCell(val content: List<RichInline>, val isHeader: Boolean = false, val alignment: Alignment = Alignment.LEADING) {
    enum class Alignment { LEADING, CENTER, TRAILING }
}

/** Inline styles, as bit flags. */
object RichStyle {
    const val NONE = 0
    const val BOLD = 1
    const val ITALIC = 2
    const val STRIKETHROUGH = 4
    const val CODE = 8
}

/** A person, on any of the three networks. */
sealed interface ProfileRef {
    /**
     * A Rellm person by name -- and, when it is known, by their id ([userId]: a name can change, or be given to someone else, so the id is what
     * finds them) -- as read by the signed-in account [accountId] (a profile limited to followers shows to a follower).
     */
    data class Rellm(val username: String, val host: String?, val userId: String? = null, val accountId: String? = null) : ProfileRef
    data class Mastodon(val username: String, val instance: String) : ProfileRef
    data class Bluesky(val handle: String) : ProfileRef

    /** Whether this names [account]'s own user: by id when it is known, else by name. ([mainHost]: the server a name with no host is on.) */
    fun isProfileOf(account: RellmAccount, mainHost: String): Boolean =
        this is Rellm && (host ?: mainHost).equals(account.host, ignoreCase = true) &&
            (userId?.let { it == account.userId } ?: username.equals(account.username, ignoreCase = true))
}

sealed interface RichInline {
    data class Text(val text: String, val style: Int = RichStyle.NONE) : RichInline
    data class Link(val children: List<RichInline>, val url: String) : RichInline
    data class Mention(val label: String, val profile: ProfileRef) : RichInline
    data class Hashtag(val tag: String) : RichInline
    data class Emoji(val shortcode: String, val url: String) : RichInline
    data class Image(val url: String, val alt: String) : RichInline
    data object LineBreak : RichInline

    fun resolvingLocalHost(host: String): RichInline = when (this) {
        is Mention -> if (profile is ProfileRef.Rellm && profile.host == null) copy(profile = profile.copy(host = host)) else this
        is Link -> Link(children.map { it.resolvingLocalHost(host) }, url)
        else -> this
    }

    companion object {
        fun withoutImages(inlines: List<RichInline>): List<RichInline> = inlines.map {
            when (it) {
                is Image -> Text(it.alt)
                is Emoji -> Text(":${it.shortcode}:")
                is Link -> Link(withoutImages(it.children), it.url)
                else -> it
            }
        }

        /** [inlines] cut at its top-level line breaks (a README's badges, one to a line): each line without the break itself. */
        fun lines(inlines: List<RichInline>): List<List<RichInline>> {
            val result = mutableListOf(mutableListOf<RichInline>())
            for (inline in inlines) if (inline is LineBreak) result += mutableListOf<RichInline>() else result.last() += inline
            return result
        }

        fun plainText(inlines: List<RichInline>): String = inlines.joinToString("") {
            when (it) {
                is Text -> it.text
                is Link -> plainText(it.children)
                is Mention -> it.label
                is Hashtag -> "#${it.tag}"
                is Emoji -> ":${it.shortcode}:"
                is Image -> it.alt
                LineBreak -> "\n"
            }
        }
    }
}

/** Only `http`, `https` and `mailto` ever become links: nothing a stranger writes can do more than show text, links and images. */
object LinkSafety {
    fun safeUrl(raw: String, base: String? = null): String? {
        val text = escapingNonAscii(raw.trim())
        if (text.isEmpty()) return null
        val scheme = Regex("^([A-Za-z][A-Za-z0-9+.-]*):").find(text)?.groupValues?.get(1)?.lowercase()
        if (scheme != null) {
            return when (scheme) {
                "http", "https" -> runCatching { URI(text) }.getOrNull()?.takeIf { !it.host.isNullOrEmpty() }?.toString() ?: hostOnly(text)
                "mailto" -> text
                else -> null
            }
        }
        // No scheme: a path on the server the content came from.
        if (text.startsWith("/") && !text.startsWith("//") && base != null) return base.trimEnd('/') + text
        return null
    }

    /**
     * Percent-encodes what a URL may not hold raw -- non-ASCII characters (a badge's emoji), spaces and control characters -- and leaves every
     * existing `%XX` alone, so `shields.io/badge/🙏%20BUY%20ME-...` asks for the label it was written with (a parser that has to encode may
     * re-encode the `%` of an escape already there: `%20` -> `%2520`). Scheme and host are left as typed (up to the first `/`, `?` or `#` after
     * `://`); only what follows is escaped, one UTF-8 byte at a time. The same rule as the iOS app's `LinkSafety.escapingNonASCII`.
     */
    fun escapingNonAscii(text: String): String {
        var head = ""
        var rest = text
        val authority = text.indexOf("://")
        if (authority >= 0) {
            var end = authority + 3
            while (end < text.length && text[end] !in "/?#") end++
            head = text.substring(0, end)
            rest = text.substring(end)
        }
        if (rest.none { it.code > 0x7E || it.code <= 0x20 }) return text
        val out = StringBuilder(head)
        var i = 0
        while (i < rest.length) {
            val cp = rest.codePointAt(i)
            val width = Character.charCount(cp)
            if (cp in 0x21..0x7E) out.append(cp.toChar())
            else for (b in String(Character.toChars(cp)).toByteArray(Charsets.UTF_8)) out.append('%').append("%02X".format(b.toInt() and 0xFF))
            i += width
        }
        return out.toString()
    }

    private fun hostOnly(text: String): String? = Regex("^https?://([^/?#\\s]+)").find(text)?.let { text }
}

object MentionParser {
    private const val WORD = "\\p{L}\\p{N}\\p{M}_"
    private val regex = Regex("(^|[^$WORD@./:+-])@([$WORD.-]+(?:/[$WORD.-]+|@[A-Za-z0-9.-]+)?)")
    private val dottedHost = Regex("^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$")
    private val usernameChars = Regex("^[$WORD.-]+$")
    private val localUsernameChars = Regex("^[$WORD-]+$")

    data class Match(val range: IntRange, val label: String, val profile: ProfileRef)

    fun matches(text: String): List<Match> {
        if (!text.contains('@')) return emptyList()
        val found = mutableListOf<Match>()
        for (m in regex.findAll(text)) {
            val body = m.groups[2] ?: continue
            var mention = body.value
            while (mention.isNotEmpty() && (mention.last() == '.' || mention.last() == '-')) mention = mention.dropLast(1)
            val profile = profile(mention) ?: continue
            val start = body.range.first - 1 // the "@"
            found += Match(start until (start + 1 + mention.length), "@$mention", profile)
        }
        return found
    }

    fun profile(mention: String): ProfileRef? {
        val at = mention.lastIndexOf('@')
        if (at >= 0) {
            val user = mention.substring(0, at)
            val host = mention.substring(at + 1)
            return if (dottedHost.matches(host) && usernameChars.matches(user) && user.isNotEmpty()) ProfileRef.Rellm(user, host.lowercase()) else null
        }
        val slash = mention.indexOf('/')
        if (slash >= 0) {
            val host = mention.substring(0, slash)
            val user = mention.substring(slash + 1)
            return if (dottedHost.matches(host) && usernameChars.matches(user) && user.isNotEmpty()) ProfileRef.Rellm(user, host.lowercase()) else null
        }
        if (dottedHost.matches(mention)) return ProfileRef.Bluesky(mention.lowercase())
        if (localUsernameChars.matches(mention)) return ProfileRef.Rellm(mention, null)
        return null
    }
}

object Linkifier {
    private val url = Regex("https?://[^\\s<>\"]+")

    private data class Piece(val range: IntRange, val inline: RichInline)

    /** Splits plain text into text, bare links, mentions and (Mastodon) custom emoji. */
    fun apply(text: String, style: Int, emoji: Map<String, String> = emptyMap(), detectMentions: Boolean = true): List<RichInline> {
        if (style and RichStyle.CODE != 0 || text.isEmpty()) return listOf(RichInline.Text(text, style))
        val pieces = mutableListOf<Piece>()
        for (m in url.findAll(text)) {
            val trimmed = trimTrailingPunctuation(m.value)
            val safe = LinkSafety.safeUrl(trimmed) ?: continue
            pieces += Piece(m.range.first until (m.range.first + trimmed.length), RichInline.Link(listOf(RichInline.Text(trimmed, style)), safe))
        }
        if (emoji.isNotEmpty()) {
            var index = 0
            while (true) {
                val open = text.indexOf(':', index)
                if (open < 0 || open + 1 >= text.length) break
                val close = text.indexOf(':', open + 1)
                if (close < 0) break
                val name = text.substring(open + 1, close)
                val image = emoji[name]
                if (name.isNotEmpty() && name.all { it.isLetterOrDigit() || it == '_' || it == '-' } && image != null) {
                    pieces += Piece(open..close, RichInline.Emoji(name, image))
                    index = close + 1
                } else {
                    index = close // the closing colon may open the next shortcode
                }
            }
        }
        if (detectMentions) for (m in MentionParser.matches(text)) pieces += Piece(m.range, RichInline.Mention(m.label, m.profile))
        // Earliest first; drop any piece overlapping an earlier one (a URL containing `@`, say).
        pieces.sortBy { it.range.first }
        val result = mutableListOf<RichInline>()
        var cursor = 0
        for (piece in pieces) {
            if (piece.range.first < cursor) continue
            if (piece.range.first > cursor) result += RichInline.Text(text.substring(cursor, piece.range.first), style)
            result += piece.inline
            cursor = piece.range.last + 1
        }
        if (cursor < text.length) result += RichInline.Text(text.substring(cursor), style)
        return result
    }

    fun trimTrailingPunctuation(address: String): String {
        var text = address
        while (text.isNotEmpty()) {
            val last = text.last()
            if (".,;:!?'\"*_~".indexOf(last) >= 0) {
                text = text.dropLast(1)
            } else if (last == ')') {
                val opens = text.count { it == '(' }
                val closes = text.count { it == ')' }
                if (closes > opens) text = text.dropLast(1) else break
            } else break
        }
        return text
    }
}
