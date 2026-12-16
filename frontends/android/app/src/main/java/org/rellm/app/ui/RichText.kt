package org.rellm.app.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import org.rellm.core.content.ProfileRef
import org.rellm.core.content.RichBlock
import org.rellm.core.content.RichInline
import org.rellm.core.content.RichStyle
import org.rellm.core.content.RichTableCell

/** What a tap on rich content does: open a link, a person, a hashtag. The app wires these to its navigation. */
class RichActions(
    val openLink: (String) -> Unit,
    val openProfile: (ProfileRef) -> Unit,
    val openHashtag: (String) -> Unit,
)

/** Renders [RichBlock]s: Markdown, Mastodon's HTML and Bluesky's facets all arrive here as the same blocks. */
@Composable
fun RichText(blocks: List<RichBlock>, actions: RichActions, modifier: Modifier = Modifier, maxBlocks: Int = Int.MAX_VALUE, textStyle: TextStyle = MaterialTheme.typography.bodyLarge) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (block in blocks.take(maxBlocks)) Block(block, actions, textStyle)
    }
}

@Composable
private fun Block(block: RichBlock, actions: RichActions, style: TextStyle) {
    val theme = LocalAppTheme.current
    when (block) {
        is RichBlock.Paragraph -> InlineText(block.inlines, actions, style)
        is RichBlock.Heading -> InlineText(
            block.inlines, actions,
            style.copy(fontSize = when (block.level) { 1 -> 24.sp; 2 -> 21.sp; 3 -> 19.sp; else -> 17.sp }, lineHeight = 28.sp, fontWeight = FontWeight.SemiBold),
        )
        is RichBlock.Quote -> Row(Modifier.height(IntrinsicSize.Min)) {
            Box(Modifier.width(3.dp).fillMaxWidth(0f).background(theme.tint.copy(alpha = 0.5f)).height(IntrinsicSize.Max))
            Column(Modifier.padding(start = 10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) { block.blocks.forEach { Block(it, actions, style.copy(color = theme.muted)) } }
        }
        is RichBlock.ListBlock -> Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            block.items.forEachIndexed { index, item ->
                Row {
                    Text(if (block.ordered) "${block.start + index}." else "•", style = style, modifier = Modifier.width(if (block.ordered) 28.dp else 18.dp))
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) { item.forEach { Block(it, actions, style) } }
                }
            }
        }
        is RichBlock.Code -> Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp)).background(theme.surfaceVariant).horizontalScroll(rememberScrollState()).padding(10.dp)) {
            Text(block.text, style = style.copy(fontFamily = FontFamily.Monospace, fontSize = 13.sp, lineHeight = 18.sp), softWrap = false)
        }
        RichBlock.Rule -> HorizontalDivider(Modifier.padding(vertical = 4.dp))
        is RichBlock.Image -> AsyncImage(
            model = block.url, contentDescription = block.alt.ifEmpty { null }, contentScale = ContentScale.Fit,
            modifier = Modifier.widthIn(max = 520.dp).clip(RoundedCornerShape(8.dp)),
        )
        is RichBlock.Table -> TableBlock(block, actions, style)
    }
}

@Composable
private fun TableBlock(table: RichBlock.Table, actions: RichActions, style: TextStyle) {
    val theme = LocalAppTheme.current
    val columns = table.rows.maxOfOrNull { it.size } ?: return
    Box(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).border(BorderStroke(1.dp, theme.outline), RoundedCornerShape(6.dp))) {
        Column {
            table.rows.forEachIndexed { r, row ->
                Row(Modifier.background(if (row.firstOrNull()?.isHeader == true) theme.surfaceVariant else androidx.compose.ui.graphics.Color.Transparent)) {
                    for (c in 0 until columns) {
                        val cell: RichTableCell? = row.getOrNull(c)
                        Box(Modifier.widthIn(min = 90.dp, max = 260.dp).padding(horizontal = 10.dp, vertical = 6.dp)) {
                            if (cell != null) InlineText(
                                cell.content, actions,
                                style.copy(
                                    fontSize = 14.sp, lineHeight = 19.sp, fontWeight = if (cell.isHeader) FontWeight.SemiBold else FontWeight.Normal,
                                    textAlign = when (cell.alignment) { RichTableCell.Alignment.CENTER -> TextAlign.Center; RichTableCell.Alignment.TRAILING -> TextAlign.End; else -> TextAlign.Start },
                                ),
                            )
                        }
                    }
                }
                if (r < table.rows.lastIndex) HorizontalDivider(color = theme.outline)
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun InlineText(inlines: List<RichInline>, actions: RichActions, style: TextStyle, modifier: Modifier = Modifier, maxLines: Int = Int.MAX_VALUE) {
    val theme = LocalAppTheme.current
    val links = TextLinkStyles(SpanStyle(color = theme.tint, textDecoration = TextDecoration.Underline))
    val annotated = remember(inlines, theme) { buildInline(inlines, actions, links, theme) }
    // A run of nothing but pictures (a README's badges): side by side, wrapping -- one row per source line, since a line break between badges
    // starts a new row on the web. Otherwise the pictures sit under the text.
    val badgeRows = remember(inlines) {
        val rows = RichInline.lines(inlines).filter { line -> line.isNotEmpty() && !(line.all { it is RichInline.Text && it.text.isBlank() }) }
        rows.takeIf { r -> r.isNotEmpty() && r.all { line -> line.all { it.isPicture() || (it is RichInline.Text && it.text.isBlank()) } } }
            ?.map { line -> line.flatMap { pictures(it, null) } }
    }
    // Pictures in a paragraph are drawn under its text, a linked one (a badge wrapped in its link) included.
    val standaloneImages = remember(inlines) { inlines.flatMap { pictures(it, null) } }
    if (badgeRows != null) {
        Column(modifier, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            for (row in badgeRows) FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                for (badge in row) AsyncImage(
                    model = badge.image.url, contentDescription = badge.accessibleName(),
                    modifier = Modifier.widthIn(max = 520.dp).clip(RoundedCornerShape(4.dp)).let { m -> badge.link?.let { url -> m.clickable(onClickLabel = badge.accessibleName(), role = Role.Button) { actions.openLink(url) } } ?: m },
                )
            }
        }
        return
    }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        if (annotated.isNotEmpty()) Text(annotated, style = style, maxLines = maxLines, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        for (badge in standaloneImages) {
            AsyncImage(
                model = badge.image.url, contentDescription = badge.accessibleName(),
                modifier = Modifier.widthIn(max = 520.dp).clip(RoundedCornerShape(6.dp)).let { m -> badge.link?.let { url -> m.clickable(onClickLabel = badge.accessibleName(), role = Role.Button) { actions.openLink(url) } } ?: m },
            )
        }
    }
}

/** A picture and the address it links to, when it sits inside a link (`[![build](badge.svg)](https://ci)`). */
private data class Picture(val image: RichInline.Image, val link: String?) {
    /** What a screen reader says: the alt text; for a picture that is a link and has none (most badges), the link's host, never nothing; plain decoration stays silent. */
    fun accessibleName(): String? = image.alt.ifBlank { null }
        ?: link?.let { url -> "Link to " + (runCatching { java.net.URI(url).host }.getOrNull()?.takeIf { it.isNotBlank() } ?: url) }
}

/** A bare picture, or a link made of nothing but pictures. */
private fun RichInline.isPicture(): Boolean = this is RichInline.Image || (this is RichInline.Link && children.isNotEmpty() && children.all { it.isPicture() })

private fun pictures(inline: RichInline, link: String?): List<Picture> = when (inline) {
    is RichInline.Image -> listOf(Picture(inline, link))
    is RichInline.Link -> inline.children.flatMap { pictures(it, link ?: inline.url) }
    else -> emptyList()
}

private fun buildInline(inlines: List<RichInline>, actions: RichActions, links: TextLinkStyles, theme: AppTheme): AnnotatedString = buildAnnotatedString {
    val mentionStyle = TextLinkStyles(SpanStyle(color = theme.tint, fontWeight = FontWeight.Medium))
    val tagStyle = TextLinkStyles(SpanStyle(color = theme.tint))

    fun AnnotatedString.Builder.walk(items: List<RichInline>) {
        for (inline in items) when (inline) {
            is RichInline.Text -> withStyle(styleOf(inline.style, theme)) { append(inline.text) }
            RichInline.LineBreak -> append("\n")
            is RichInline.Link -> withLink(LinkAnnotation.Clickable("link", links) { actions.openLink(inline.url) }) { walk(inline.children) }
            is RichInline.Mention -> withLink(LinkAnnotation.Clickable("mention", mentionStyle) { actions.openProfile(inline.profile) }) { append(inline.label) }
            is RichInline.Hashtag -> withLink(LinkAnnotation.Clickable("tag", tagStyle) { actions.openHashtag(inline.tag) }) { append("#${inline.tag}") }
            is RichInline.Emoji -> append(":${inline.shortcode}:")
            // Images inside a paragraph are drawn under it (see InlineText), not inline in the text flow.
            is RichInline.Image -> {}
        }
    }
    walk(inlines)
}

private fun styleOf(flags: Int, theme: AppTheme): SpanStyle {
    var style = SpanStyle()
    if (flags and RichStyle.BOLD != 0) style = style.merge(SpanStyle(fontWeight = FontWeight.Bold))
    if (flags and RichStyle.ITALIC != 0) style = style.merge(SpanStyle(fontStyle = FontStyle.Italic))
    if (flags and RichStyle.STRIKETHROUGH != 0) style = style.merge(SpanStyle(textDecoration = TextDecoration.LineThrough))
    if (flags and RichStyle.CODE != 0) style = style.merge(SpanStyle(fontFamily = FontFamily.Monospace, background = theme.surfaceVariant, fontSize = 14.sp))
    return style
}
