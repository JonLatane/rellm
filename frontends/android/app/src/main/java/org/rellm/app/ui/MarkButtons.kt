package org.rellm.app.ui

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material.icons.outlined.StarBorder
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.Mark
import org.rellm.core.feed.Markable
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.markable
import org.rellm.core.feed.marked
import org.rellm.core.feed.MediaItem as RellmMedia

// The star and save buttons on everything that can be starred or saved: posts, event dates and media, of any network (the iOS app's
// `MarkButtons.swift`).

@Composable
fun MarkButtons(post: FeedPost, modifier: Modifier = Modifier) = MarkButtons(post.markable, modifier, post.takeIf { it.source.kind != SourceKind.RELLM })

/** [media]'s buttons, on something dark (a photo's tile) with [onDark]; nothing for what can't be marked. */
@Composable
fun MarkButtons(media: RellmMedia, modifier: Modifier = Modifier, onDark: Boolean = false, reportsErrors: Boolean = true) {
    media.marked?.let { (item, post) -> MarkButtons(item, modifier, post, onDark, reportsErrors) }
}

/**
 * The star, with the count from every server that is switched on, and the bookmark beside it. [post]: the post itself, when it is one of Mastodon or
 * Bluesky (which are asked about it by more than its ID). Not [reportsErrors]: something that stays when these buttons go shows [MarkErrors].
 */
@Composable
fun MarkButtons(item: Markable, modifier: Modifier = Modifier, post: FeedPost? = null, onDark: Boolean = false, reportsErrors: Boolean = true) {
    val model = LocalModel.current.starredModel
    val starred = model.isMarked(Mark.STAR, item, post)
    val saved = model.isMarked(Mark.SAVE, item, post)
    val count = model.starCount(item, post)
    val canStar = starred || model.canMark(Mark.STAR, item)
    LaunchedEffect(item.id) { model.shown(item) }
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        // (Media can only be starred with an account: without one its stars are just a number, if it has any.)
        val stars = if (count == 1) "1 star" else "$count stars"
        if (canStar) MarkButton(starred, onDark, "${if (starred) "Starred" else "Star"}, $stars", { model.toggle(Mark.STAR, item, post) }) { StarCount(count, starred, it) }
        else if (count > 0) Row(
            Modifier.padding(horizontal = 8.dp, vertical = 8.dp).clearAndSetSemantics { contentDescription = stars },
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) { StarCount(count, false, if (onDark) Color.White else LocalAppTheme.current.muted) }
        if (saved || model.canMark(Mark.SAVE, item)) MarkButton(saved, onDark, if (saved) "Saved" else "Save", { model.toggle(Mark.SAVE, item, post) }) { tint ->
            Icon(if (saved) Icons.Filled.Bookmark else Icons.Outlined.BookmarkBorder, null, Modifier.size(20.dp), tint = tint)
        }
    }
    if (reportsErrors) MarkErrors(item)
}

/** Why the last mark on [item] couldn't be made, in the page's error card. */
@Composable
fun MarkErrors(item: Markable) {
    val model = LocalModel.current.starredModel
    val failure = model.failure?.takeIf { it.itemId == item.id }
    ReportError(failure?.message, failure?.retry) { model.failure = null }
}

@Composable
private fun StarCount(count: Int, starred: Boolean, tint: Color) {
    Icon(if (starred) Icons.Filled.Star else Icons.Outlined.StarBorder, null, Modifier.size(20.dp), tint = tint)
    Text("$count", color = tint, fontSize = 13.sp, maxLines = 1, softWrap = false)
}

@Composable
private fun MarkButton(on: Boolean, onDark: Boolean, description: String, onClick: () -> Unit, content: @Composable (Color) -> Unit) {
    val theme = LocalAppTheme.current
    Row(
        Modifier.clip(RoundedCornerShape(8.dp)).clickable(role = Role.Button, onClick = onClick).padding(horizontal = 8.dp, vertical = 8.dp)
            .semantics(mergeDescendants = true) { contentDescription = description },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) { content(if (onDark) Color.White else if (on) theme.tint else theme.muted) }
}

/** "Star" and "Save" (or their opposites) in a media item's menu. */
@Composable
fun MarkMenuItems(media: RellmMedia, onDone: () -> Unit) {
    val model = LocalModel.current.starredModel
    val (item, post) = media.marked ?: return
    for (mark in Mark.entries) {
        val on = model.isMarked(mark, item, post)
        if (!on && !model.canMark(mark, item)) continue
        DropdownMenuItem(
            text = { Text(if (mark == Mark.STAR) (if (on) "Unstar" else "Star") else (if (on) "Remove from Saved" else "Save")) },
            leadingIcon = {
                Icon(if (mark == Mark.STAR) (if (on) Icons.Filled.Star else Icons.Outlined.StarBorder) else (if (on) Icons.Filled.Bookmark else Icons.Outlined.BookmarkBorder), null)
            },
            colors = menuItemColors(), onClick = { onDone(); model.toggle(mark, item, post) },
        )
    }
}

/** On a post's own page: who starred it, server by server, once it is unfolded. */
@Composable
fun StarredByList(item: Markable, modifier: Modifier = Modifier) {
    val model = LocalModel.current.starredModel
    val open = model.starredBy[item.id]
    if (open == null && model.starsByAccounts(item) == 0) return
    val turn by animateFloatAsState(if (open == null) -90f else 0f, label = "starred-by-arrow")
    Column(modifier.fillMaxWidth().animateContentSize(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            Modifier.clip(RoundedCornerShape(8.dp)).clickable(role = Role.Button) { model.toggleStarredBy(item) }.padding(vertical = 6.dp)
                .semantics { stateDescription = if (open == null) "Collapsed" else "Expanded" },
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text("Starred by", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
            Icon(Icons.Filled.ExpandMore, null, Modifier.size(18.dp).rotate(turn))
        }
        if (open != null) {
            val shown = open.filter { it.loading || it.failed || it.people.isNotEmpty() }
            if (shown.isEmpty()) Text("Nobody whose profile you can see.", fontSize = 13.sp, color = LocalAppTheme.current.muted)
            for (server in shown) StarredByServer(item, server)
        }
    }
}

@Composable
private fun StarredByServer(item: Markable, server: StarredModel.StarredByServer) {
    val model = LocalModel.current.starredModel
    val nav = LocalNav.current
    SourceThemed(FeedSource(SourceKind.RELLM, server.host)) {
        val theme = LocalAppTheme.current
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(theme.branding.name?.takeIf(String::isNotEmpty) ?: server.host, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = theme.anchor)
            for (starred in server.people) Row(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp)).clickable { starred.person.profile?.let { nav.push(Route.Profile(it)) } }.padding(vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Avatar(starred.person, 26.dp)
                Text(starred.person.name, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                Text(starred.person.handle, fontSize = 12.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (server.loading) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
            else if (server.failed || server.hasMore) TextButton({ model.moreStarredBy(item, server.host) }) { Text(if (server.failed) "Couldn't load. Try Again" else "More", fontSize = 13.sp) }
        }
    }
}
