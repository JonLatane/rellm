package org.rellm.app.ui

import android.content.Intent
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.background
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Reply
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.Audiotrack
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.outlined.StarBorder
import androidx.compose.material.icons.filled.Pause
import androidx.compose.ui.draw.blur
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import org.rellm.core.content.ProfileRef

import org.rellm.core.content.socialEmbed
import org.rellm.core.feed.FeedMedia
import org.rellm.core.feed.FeedMediaKind
import org.rellm.app.media.GALLERY_HOST_PREFIX
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.MediaItem
import org.rellm.core.feed.RellmWebLinks
import org.rellm.core.feed.SourceKind

@Composable
fun rememberRichActions(): RichActions {
    val nav = LocalNav.current
    val model = LocalModel.current
    return remember(nav) {
        RichActions(
            openLink = { nav.openLink(it) },
            openProfile = { nav.openProfile(it, model.endpoint.host) },
            openHashtag = { nav.push(Route.Search("#$it")) },
        )
    }
}

fun routeOf(post: FeedPost): Route = if (post.source.kind == SourceKind.RELLM) Route.Post(post.source.host, post.sourceId) else Route.Federated(post.source, post.sourceId)

/** Where a post's page is on the Rellm site: Rellm posts on their own server; Mastodon/Bluesky on the app's server, which links on. */
fun webLink(post: FeedPost, mainHost: String): String? = when (post.source.kind) {
    SourceKind.RELLM -> "https://${post.source.host}/post/${post.sourceId}"
    else -> RellmWebLinks.postPath(post.source, post.sourceId)?.let { "https://$mainHost$it" } ?: post.permalink
}

/** One post in a feed or thread: author, text, media, embed, quoted posts, tags and actions, in its own server's colors. */
@Composable
fun PostCard(post: FeedPost, modifier: Modifier = Modifier, onOpen: (() -> Unit)? = null, compactBlocks: Int = 10, showActions: Boolean = true, topLevel: Boolean = true) {
    val nav = LocalNav.current
    SourceCard(post.source, modifier, onClick = onOpen ?: { nav.push(routeOf(post)) }) { _ ->
        Box {
            PostBody(post, compactBlocks, showActions)
            if (topLevel) UnverifiedWarning(post.author, Modifier.align(Alignment.TopEnd))
        }
    }
}

@Composable
fun PostBody(post: FeedPost, maxBlocks: Int, showActions: Boolean) {
    val theme = LocalAppTheme.current
    val nav = LocalNav.current
    val model = LocalModel.current
    val actions = rememberRichActions()
    var warned by remember(post.id) { mutableStateOf(post.contentWarning.isNullOrEmpty()) }
    Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        post.boostedBy?.let { Text("↻ ${it.name} boosted", fontSize = 12.sp, color = theme.muted) }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Avatar(post.author, 40.dp, Modifier.clickable { post.author.profile?.let { nav.openProfile(it, model.endpoint.host) } })
            Column(Modifier.weight(1f)) {
                Text(post.author.name, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(post.author.handle, fontSize = 12.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Column(horizontalAlignment = Alignment.End) {
                Text(timeAgo(post.createdAt), fontSize = 12.sp, color = theme.muted)
                networkLabel(post)?.let { Text(it, fontSize = 11.sp, color = theme.muted) }
            }
        }
        post.title?.takeIf { it.isNotBlank() }?.let { Text(it, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold) }
        if (!warned) {
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp)).background(theme.surfaceVariant).padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(post.contentWarning.orEmpty(), fontWeight = FontWeight.Medium)
                TextButton(onClick = { warned = true }) { Text("Show content") }
            }
        } else {
            if (post.content.isNotEmpty()) RichText(post.content, actions, maxBlocks = maxBlocks)
            if (post.content.size > maxBlocks) Text("Read more…", color = theme.tint, fontSize = 14.sp)
            if (post.media.isNotEmpty()) MediaGrid(post)
            val embed = remember(post, model.prefs.disabledEmbeds) { post.socialEmbed(model.prefs.disabledEmbeds) }
            if (embed != null) SocialEmbedView(embed)
            else post.card?.let { LinkCard(it.url, it.title, it.summary, it.imageUrl) }
        }
        for (quoted in post.quoted) QuotedPost(quoted)
        val tags = post.tags.filter { it.status == org.rellm.core.feed.FeedTag.Status.APPROVED }
        if (tags.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text("with", fontSize = 12.sp, color = theme.muted)
            for (tag in tags) Text(tag.user.name, fontSize = 12.sp, color = theme.tint, modifier = Modifier.clickable { tag.user.profile?.let { nav.openProfile(it, model.endpoint.host) } })
        }
        if (showActions) PostActions(post)
    }
}

private fun networkLabel(post: FeedPost): String? = when (post.source.kind) {
    SourceKind.MASTODON -> "⇄ Mastodon"
    SourceKind.BLUESKY -> "⇄ Bluesky"
    SourceKind.RELLM -> null
}

@Composable
fun PostActions(post: FeedPost, onReply: (() -> Unit)? = null) {
    val theme = LocalAppTheme.current
    val model = LocalModel.current
    val nav = LocalNav.current
    val context = LocalContext.current
    val starred = model.stars.isStarred(post)
    val link = webLink(post, model.endpoint.host)
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        TextButton(onClick = onReply ?: { nav.push(routeOf(post)) }) {
            Icon(Icons.AutoMirrored.Filled.Reply, null, Modifier.size(18.dp)); Text(if (post.replyCount > 0) " ${post.replyCount}" else " Reply", fontSize = 13.sp)
        }
        if (post.shareCount > 0) Text("↻ ${post.shareCount}", fontSize = 13.sp, color = theme.muted, modifier = Modifier.padding(end = 8.dp))
        // A Mastodon/Bluesky post's heart is its star: it bookmarks the post on this device and, with an account of that network, also
        // favourites/likes it there. A Rellm post has the plain star.
        if (post.source.kind != SourceKind.RELLM) FederatedStarButton(post)
        Box(Modifier.weight(1f))
        if (post.source.kind == SourceKind.RELLM) IconButton(onClick = { model.stars.toggle(post); model.refreshStarBadges() }) {
            Icon(if (starred) Icons.Filled.Star else Icons.Outlined.StarBorder, if (starred) "Unstar" else "Star", tint = if (starred) Color(0xFFE5A100) else theme.muted)
        }
        if (link != null) {
            IconButton(onClick = {
                context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, link), null))
            }) { Icon(Icons.Filled.Share, "Share", tint = theme.muted) }
            IconButton(onClick = { nav.externalLink = link }) { Icon(Icons.AutoMirrored.Filled.OpenInNew, "Open in browser", tint = theme.muted) }
        }
    }
}

/**
 * The star of a Mastodon/Bluesky post: bookmarks it on this device and, with a connected account of that network, favourites/likes it there
 * too. With no such account the network's own count is left alone.
 */
@Composable
private fun FederatedStarButton(post: FeedPost) {
    val theme = LocalAppTheme.current
    val starred = LocalModel.current.starredModel
    val account = starred.serverStarAccount(post)
    val liked = starred.isFederatedStarred(post)
    val count = starred.serverStarCount(post, account)
    val noun = if (post.source.kind == SourceKind.BLUESKY) "likes" else "favourites"
    val hint = if (account != null) "Stars it on this device and ${if (post.source.kind == SourceKind.BLUESKY) "likes" else "favourites"} it from your account" else "Keeps it in your Starred posts on this device"
    TextButton(
        onClick = { starred.toggleFederatedStar(post) },
        modifier = Modifier.semantics {
            contentDescription = "${if (liked) "Starred" else "Star"}, $count $noun"
            stateDescription = hint
        },
    ) {
        Text(if (count > 0 || account != null) "${if (liked) "♥" else "♡"} $count" else if (liked) "♥" else "♡", fontSize = 13.sp, color = if (liked) theme.primary else theme.muted)
    }
    ReportError(
        starred.serverStarError?.takeIf { it.first == post.id }?.second,
        retry = if (starred.hasFailedStar(post)) ({ starred.retryFailedStar(post) }) else null,
    ) { starred.serverStarError = null }
}

@Composable
fun QuotedPost(post: FeedPost) {
    val theme = LocalAppTheme.current
    val nav = LocalNav.current
    val actions = rememberRichActions()
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).border(BorderStroke(1.dp, theme.outline), RoundedCornerShape(10.dp)).clickable { nav.push(routeOf(post)) }.padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Avatar(post.author, 24.dp)
            Text(post.author.name, fontWeight = FontWeight.Medium, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(post.author.handle, fontSize = 12.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        post.title?.takeIf { it.isNotBlank() }?.let { Text(it, fontWeight = FontWeight.SemiBold) }
        RichText(post.content, actions, maxBlocks = 3, textStyle = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
fun LinkCard(url: String, title: String, summary: String, imageUrl: String?) {
    val theme = LocalAppTheme.current
    val nav = LocalNav.current
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).border(BorderStroke(1.dp, theme.outline), RoundedCornerShape(10.dp)).clickable { nav.openLink(url) }) {
        imageUrl?.let { AsyncImage(it, null, Modifier.fillMaxWidth().aspectRatio(1.91f), contentScale = ContentScale.Crop) }
        Column(Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, fontWeight = FontWeight.Medium, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (summary.isNotBlank()) Text(summary, fontSize = 13.sp, color = theme.muted, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(runCatching { java.net.URI(url).host }.getOrNull() ?: url, fontSize = 12.sp, color = theme.muted)
        }
    }
}

/** What a post's gallery pages through: its photos and its (non-looping) videos, in the post's order, each file once. A GIF stays a looping tile. */
private fun galleryMedia(media: List<org.rellm.core.feed.FeedMedia>): List<org.rellm.core.feed.FeedMedia> =
    media.filter { it.kind == FeedMediaKind.IMAGE || (it.kind == FeedMediaKind.VIDEO && !it.isLooping) }.distinctBy { it.url }

/** A post's attachments: photos in a grid, videos that play in the post, GIFs that loop, audio that plays in the mini player -- photos and videos open one swipeable gallery. */
@Composable
fun MediaGrid(post: FeedPost) = MediaGrid(post.id, post.media, post.source, post.author.name, post.sensitive)

/** The same for whatever has attachments (an event's card): [id] names it, and a video or lone photo is at least [minAspect] wide for its height. */
@Composable
fun MediaGrid(id: String, attachments: List<org.rellm.core.feed.FeedMedia>, source: org.rellm.core.feed.FeedSource, authorName: String, sensitive: Boolean = false, minAspect: Float = 0.5f) {
    val model = LocalModel.current
    val center = model.video
    val scope = LocalMediaScope.current
    val images = attachments.filter { it.kind == FeedMediaKind.IMAGE }
    val pages = remember(attachments) { galleryMedia(attachments) }
    var gallery by remember { mutableStateOf<Int?>(null) }
    var revealed by remember(id) { mutableStateOf(!sensitive) }
    fun tileKey(media: org.rellm.core.feed.FeedMedia) = "$scope/$id/${attachments.indexOf(media)}"
    fun galleryKey(media: org.rellm.core.feed.FeedMedia) = "$GALLERY_HOST_PREFIX${tileKey(media)}"
    /** Opens the gallery on a page, handing a video that is playing in its tile over to the page (it carries on from the same moment). */
    fun openGallery(media: org.rellm.core.feed.FeedMedia) {
        val index = pages.indexOfFirst { it.url == media.url }.takeIf { it >= 0 } ?: return
        if (media.kind == FeedMediaKind.VIDEO && center.inlineHost == tileKey(media) && center.item?.id == MediaItem.ofAttachment(media, source).id) center.moveInline(galleryKey(media))
        gallery = index
    }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (images.isNotEmpty()) {
            Box {
                ImageTiles(images, blurred = !revealed, minAspect = minAspect) { openGallery(images[it]) }
                if (!revealed) Box(Modifier.matchParentSizeCompat().clickable { revealed = true }, Alignment.Center) {
                    Text("Sensitive media — tap to show", color = Color.White, modifier = Modifier.background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(8.dp)).padding(10.dp))
                }
            }
        }
        for (media in attachments) when (media.kind) {
            FeedMediaKind.VIDEO -> {
                val item = MediaItem.ofAttachment(media, source)
                if (revealed) {
                    val aspect = (media.aspectRatio ?: 16.0 / 9.0).toFloat().coerceIn(minAspect, 2.4f)
                    if (item.isLoopingClip) GifvPlayer(item, aspect = aspect, concealed = !revealed)
                    else InlineVideo(item, tileKey(media), aspect = aspect, onExpand = { openGallery(media) })
                }
            }
            FeedMediaKind.AUDIO -> {
                val item = MediaItem.ofAttachment(media, source).copy(authorName = authorName)
                val audio = attachments.filter { it.kind == FeedMediaKind.AUDIO }
                AudioTile(media, item, audio.map { MediaItem.ofAttachment(it, source).copy(authorName = authorName) }, single = attachments.size == 1)
            }
            FeedMediaKind.OTHER -> {
                val nav = LocalNav.current
                TextButton(onClick = { nav.externalLink = media.url }) { Text("Open attachment ↗︎") }
            }
            FeedMediaKind.IMAGE -> {}
        }
    }
    gallery?.let { i ->
        fun videoItems() = pages.filter { it.kind == FeedMediaKind.VIDEO }
        /** Closing hands a video that is open in the gallery back to its tile: it keeps playing there if the tile is in view, else the mini player carries it on. */
        suspend fun close() {
            val open = center.item?.id
            val inGallery = center.inlineHost?.startsWith(GALLERY_HOST_PREFIX) == true
            if (inGallery && open != null) videoItems().firstOrNull { MediaItem.ofAttachment(it, source).id == open }?.let { center.moveInline(tileKey(it)); center.awaitPicture() }
            gallery = null
        }
        ImageGallery(
            pages.map { it.url }, pages.map { if (it.kind == FeedMediaKind.IMAGE) it.alt else "" }, i,
            videoAt = { page -> pages.getOrNull(page)?.takeIf { it.kind == FeedMediaKind.VIDEO }?.let { MediaItem.ofAttachment(it, source) to galleryKey(it) } },
            actions = { page -> pages.getOrNull(page)?.let { GalleryEditButton(MediaItem.ofAttachment(it, source)) } },
            // (Out of its tile and back into it.)
            tileOf = { page -> pages.getOrNull(page)?.takeIf { it.kind == FeedMediaKind.VIDEO }?.let { center.hostBounds[tileKey(it)] } },
            onClose = ::close,
        )
    }
}

/** An audio track in the grid: its waveform (stretched into a strip, not cropped -- it has no detail to lose) with a play button; a plain titled tile where the server made none. Tapping plays it in the app-wide audio player. */
@Composable
private fun AudioTile(media: org.rellm.core.feed.FeedMedia, item: MediaItem, queue: List<MediaItem>, single: Boolean) {
    val model = LocalModel.current
    val theme = LocalAppTheme.current
    val playing = model.playback.isCurrent(item.id) && model.playback.isPlaying
    val label = if (media.alt.isEmpty()) "Play audio" else "Play audio: ${media.alt}"
    QueueMenuBox(
        item,
        Modifier.fillMaxWidth().aspectRatio(if (single) 2.5f else 2f).clip(RoundedCornerShape(10.dp)).background(theme.surfaceVariant)
            .semantics { contentDescription = if (playing) "Pause audio" else label; stateDescription = "Opens it in the audio player" },
        onClick = { if (model.playback.isCurrent(item.id)) model.playback.toggle() else model.playback.play(queue, queue.indexOfFirst { it.id == item.id }.coerceAtLeast(0)) },
    ) {
        val preview = media.previewUrl
        if (preview != null) AsyncImage(model.authorize(preview), null, Modifier.fillMaxSize(), contentScale = if (media.previewIsWaveform) ContentScale.FillBounds else ContentScale.Crop)
        else Column(Modifier.fillMaxSize().padding(10.dp), verticalArrangement = Arrangement.Bottom) {
            Text(item.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Medium)
            item.byline?.let { Text(it, fontSize = 12.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis) }
        }
        Icon(
            if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow, null, tint = Color.White,
            modifier = Modifier.size(if (single) 48.dp else 36.dp).background(Color.Black.copy(alpha = 0.6f), CircleShape).padding(6.dp),
        )
    }
}

private fun Modifier.matchParentSizeCompat(): Modifier = this.then(Modifier.fillMaxSize())

@Composable
private fun ImageTiles(images: List<org.rellm.core.feed.FeedMedia>, blurred: Boolean, minAspect: Float, onOpen: (Int) -> Unit) {
    val theme = LocalAppTheme.current
    val model = LocalModel.current
    val blur = if (blurred) Modifier.then(Modifier.androidxBlur()) else Modifier
    fun tile(index: Int, modifier: Modifier) {}
    when (images.size) {
        1 -> {
            val m = images[0]
            val ratio = (m.aspectRatio ?: 1.5).toFloat().coerceIn(maxOf(0.6f, minAspect), 2.2f)
            AsyncImage(model.authorize(m.previewUrl ?: m.url), m.alt.ifEmpty { null }, Modifier.fillMaxWidth().aspectRatio(ratio).heightIn(max = 420.dp).clip(RoundedCornerShape(10.dp)).background(theme.surfaceVariant).then(blur).clickable { onOpen(0) }, contentScale = ContentScale.Crop)
        }
        else -> Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            images.chunked(2).forEachIndexed { row, pair ->
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    pair.forEachIndexed { col, m ->
                        AsyncImage(
                            model.authorize(m.previewUrl ?: m.url), m.alt.ifEmpty { null },
                            Modifier.weight(1f).aspectRatio(1.2f).clip(RoundedCornerShape(10.dp)).background(theme.surfaceVariant).then(blur).clickable { onOpen(row * 2 + col) }, contentScale = ContentScale.Crop,
                        )
                    }
                    if (pair.size == 1) Box(Modifier.weight(1f))
                }
            }
        }
    }
}

private fun Modifier.androidxBlur(): Modifier = this.then(Modifier.blur(24.dp))
