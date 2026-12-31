package org.rellm.app.ui

import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckBox
import androidx.compose.material.icons.filled.CheckBoxOutlineBlank
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import org.rellm.core.feed.Countabilibar
import org.rellm.core.feed.FeedAuthor
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.temporal.ChronoUnit

/** An avatar: the picture, or the web app's gray disc with the name's initial. */
@Composable
fun Avatar(author: FeedAuthor, size: Dp = 40.dp, modifier: Modifier = Modifier) = Avatar(author.avatarUrl, author.name, size, modifier)

@Composable
fun Avatar(url: String?, name: String, size: Dp = 40.dp, modifier: Modifier = Modifier) {
    val theme = LocalAppTheme.current
    if (url != null) {
        AsyncImage(url, null, modifier.size(size).clip(CircleShape).background(theme.surfaceVariant), contentScale = androidx.compose.ui.layout.ContentScale.Crop)
    } else {
        Box(modifier.size(size).clip(CircleShape).background(Color(0xFF8A8D93)), contentAlignment = Alignment.Center) {
            Text(initialOf(name), color = Color.White, fontSize = (size.value * 0.44f).sp, fontWeight = FontWeight.Medium)
        }
    }
}

fun initialOf(name: String): String {
    val first = name.trim().trimStart('@').firstOrNull { it.isLetterOrDigit() } ?: return "?"
    return first.uppercase()
}

@Composable
fun Loading(modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(28.dp), strokeWidth = 3.dp) }
}

/**
 * An error that belongs where it is: a list or page that couldn't be loaded (with its Retry), or what is wrong with a field. What a server refused is
 * shown in the page's error card instead ([ReportError]).
 */
@Composable
fun ErrorLine(message: String, modifier: Modifier = Modifier, onRetry: (() -> Unit)? = null) {
    Row(modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Filled.Warning, null, tint = MaterialTheme.colorScheme.error, modifier = Modifier.size(18.dp))
        Text(message, color = MaterialTheme.colorScheme.error, fontSize = 14.sp, modifier = Modifier.weight(1f))
        if (onRetry != null) TextButton(onClick = onRetry) { Text("Retry") }
    }
}

@Composable
fun EmptyState(title: String, detail: String? = null, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, style = MaterialTheme.typography.titleMedium, color = LocalAppTheme.current.muted)
        if (detail != null) Text(detail, color = LocalAppTheme.current.muted, fontSize = 14.sp)
    }
}

/** The in-page search box every list page has (a tab's first page has no app bar to hold one). */
@Composable
fun PageSearchField(value: String, onValueChange: (String) -> Unit, placeholder: String, modifier: Modifier = Modifier, onSubmit: () -> Unit = {}) {
    OutlinedTextField(
        value, onValueChange, modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp), singleLine = true,
        placeholder = { Text(placeholder) }, leadingIcon = { Icon(Icons.Filled.Search, null) },
        trailingIcon = { if (value.isNotEmpty()) IconButton(onClick = { onValueChange("") }) { Icon(Icons.Filled.Clear, "Clear") } },
        shape = RoundedCornerShape(28.dp), keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { onSubmit() }),
    )
}

/** "Posts Before" / "Events After": a date the list is cut at. */
@Composable
fun CutoffRow(label: String, date: Instant?, onChange: (Instant?) -> Unit, modifier: Modifier = Modifier) {
    var picking by remember { mutableStateOf(false) }
    Row(modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        TextButton(onClick = { picking = true }, contentPadding = PaddingValues(horizontal = 8.dp)) {
            Text(if (date == null) label else "$label: ${DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withZone(ZoneId.systemDefault()).format(date)}")
        }
        if (date != null) IconButton(onClick = { onChange(null) }) { Icon(Icons.Filled.Clear, "Clear $label") }
    }
    if (picking) {
        val state = rememberDatePickerState(initialSelectedDateMillis = (date ?: Instant.now()).toEpochMilli())
        DatePickerDialog(
            onDismissRequest = { picking = false },
            confirmButton = {
                TextButton(onClick = {
                    picking = false
                    // The picker answers UTC midnight of the chosen day; the cutoff is the start of that day *here*.
                    state.selectedDateMillis?.let { ms -> onChange(Instant.ofEpochMilli(ms).atOffset(ZoneOffset.UTC).toLocalDate().atStartOfDay(ZoneId.systemDefault()).toInstant()) }
                }) { Text("Set") }
            },
            dismissButton = { TextButton(onClick = { picking = false }) { Text("Cancel") } },
        ) { DatePicker(state) }
    }
}

/** A card wearing the theme of the server its content is from: border in its anchor color at 50%, over a wash of its primary. */
@Composable
fun SourceCard(source: FeedSource?, modifier: Modifier = Modifier, onClick: (() -> Unit)? = null, content: @Composable (AppTheme) -> Unit) {
    val model = LocalModel.current
    val others by model.otherBrandings.collectAsState()
    val host = source?.takeIf { it.kind == SourceKind.RELLM }?.host
    androidx.compose.runtime.LaunchedEffect(host) { host?.let(model::learn) }
    val theme = themeFor(host, others)
    val shape = RoundedCornerShape(14.dp)
    val base = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp)
    androidx.compose.runtime.CompositionLocalProvider(LocalAppTheme provides theme) {
        Box(
            modifier.then(base).clip(shape).background(LocalAppTheme.current.background).background(theme.cardWash).border(BorderStroke(1.dp, theme.cardBorder), shape)
                .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier),
        ) { content(theme) }
    }
}

/** The row of per-server and per-person chips: counts what is shown, and unchecks to hide. */
@Composable
fun CountabilibarView(
    chips: List<Countabilibar.SourceCount>, onToggleSource: (FeedSource) -> Unit, onToggleAuthor: ((FeedAuthor) -> Unit)?, modifier: Modifier = Modifier,
) {
    if (chips.isEmpty()) return
    val model = LocalModel.current
    var expanded by remember { mutableStateOf<String?>(null) }
    val others by model.otherBrandings.collectAsState()
    Column(modifier.fillMaxWidth()) {
        Row(Modifier.fadingHorizontalScroll().padding(horizontal = 12.dp, vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            for (chip in chips) {
                // (By source, so that a chip keeps its own fading colors when the counts put it somewhere else.)
                androidx.compose.runtime.key(chip.id) {
                    val host = chip.source.takeIf { it.kind == SourceKind.RELLM }?.host
                    androidx.compose.runtime.LaunchedEffect(host) { host?.let(model::learn) }
                    SourceChip(
                        chip, themeFor(host, others), isOpen = onToggleAuthor != null && expanded == chip.id, onToggle = { onToggleSource(chip.source) },
                        onOpen = if (onToggleAuthor != null) ({ expanded = if (expanded == chip.id) null else chip.id }) else null,
                    )
                }
            }
        }
        val open = chips.firstOrNull { it.id == expanded }
        if (open != null && onToggleAuthor != null) {
            // Their checkboxes are in the color of the server the people are on, not of the one being viewed.
            val server = themeFor(open.source.takeIf { it.kind == SourceKind.RELLM }?.host, others)
            Row(Modifier.fadingHorizontalScroll().padding(horizontal = 12.dp, vertical = 2.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (author in open.authors) {
                    androidx.compose.material3.FilterChip(
                        selected = !author.isHidden, onClick = { onToggleAuthor(author.author) }, modifier = Modifier.heightIn(min = 44.dp),
                        label = {
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                                Avatar(author.author, 18.dp)
                                Text("${author.author.name}  ${author.label}", maxLines = 1)
                            }
                        },
                        leadingIcon = { Icon(checkbox(!author.isHidden), null, Modifier.size(20.dp), tint = server.anchor) },
                    )
                }
            }
        }
    }
}

private fun checkbox(checked: Boolean) = if (checked) Icons.Filled.CheckBox else Icons.Filled.CheckBoxOutlineBlank

/**
 * One source's chip, as the iOS app's: a checkbox in its server's navigation color, then its logo, name and count, which open its people
 * ([onOpen]; without it the whole chip is the checkbox). While they are listed the chip is filled with the navigation color, its text in the
 * color that contrasts, and the checkbox is in the primary color; all three fade from the one to the other. Mastodon and Bluesky, which have no
 * theme of their own, wear the app's.
 */
@Composable
private fun SourceChip(chip: Countabilibar.SourceCount, server: AppTheme, isOpen: Boolean, onToggle: () -> Unit, onOpen: (() -> Unit)?) {
    val fade = androidx.compose.animation.core.tween<Color>(300)
    val fill by animateColorAsState(if (isOpen) server.nav else server.primary.copy(alpha = if (chip.isHidden) 0.06f else 0.16f), fade, label = "chip")
    val ink by animateColorAsState(if (isOpen) server.onNav else LocalAppTheme.current.text, fade, label = "chip text")
    val box by animateColorAsState(if (isOpen) server.anchor else server.navAnchor, fade, label = "chip checkbox")
    val logo = if (chip.source.kind == SourceKind.RELLM) server.branding.squareLogoMediaId(server.dark)?.let { ServerEndpointUrl.media(chip.source.host, it) } else null
    val toggles = Modifier.toggleable(!chip.isHidden, role = Role.Checkbox, onValueChange = { onToggle() })
    Row(
        Modifier.clip(CircleShape).background(fill).border(1.5.dp, server.cardBorder, CircleShape).then(if (onOpen == null) toggles else Modifier),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(44.dp).then(if (onOpen != null) toggles else Modifier), contentAlignment = Alignment.Center) {
            Icon(checkbox(!chip.isHidden), if (onOpen != null) chip.title else null, Modifier.size(22.dp), tint = box)
        }
        Row(
            Modifier.heightIn(min = 44.dp)
                .then(if (onOpen != null) Modifier.clickable(onClickLabel = if (isOpen) "Hide people" else "Show people", onClick = onOpen) else Modifier)
                .padding(end = 14.dp).alpha(if (chip.isHidden) 0.6f else 1f),
            horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically,
        ) {
            if (logo != null) AsyncImage(logo, null, Modifier.size(20.dp).clip(RoundedCornerShape(4.dp)))
            Text(chip.title, maxLines = 1, color = ink, fontSize = 14.sp)
            Text(chip.label, maxLines = 1, color = ink.copy(alpha = ink.alpha * 0.7f), fontSize = 14.sp)
        }
    }
}

object ServerEndpointUrl {
    fun media(host: String, id: String): String? = org.rellm.core.ServerEndpoint(host)?.mediaUrl(id, "small")
}

fun timeAgo(at: Instant, now: Instant = Instant.now()): String {
    val seconds = ChronoUnit.SECONDS.between(at, now)
    return when {
        seconds < 45 -> "now"
        seconds < 3600 -> "${maxOf(1, seconds / 60)}m"
        seconds < 86_400 -> "${seconds / 3600}h"
        seconds < 7 * 86_400 -> "${seconds / 86_400}d"
        else -> DateTimeFormatter.ofPattern(if (at.atZone(ZoneId.systemDefault()).year == now.atZone(ZoneId.systemDefault()).year) "MMM d" else "MMM d, yyyy").withZone(ZoneId.systemDefault()).format(at)
    }
}

fun formatDateTime(at: Instant): String =
    DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT).withZone(ZoneId.systemDefault()).format(at)

/** A small tonal button used in headers. */
@Composable
fun SmallButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    Button(onClick, modifier, enabled = enabled, contentPadding = PaddingValues(horizontal = 14.dp, vertical = 6.dp)) { Text(text, fontSize = 14.sp) }
}

@Composable
fun SectionHeader(title: String, modifier: Modifier = Modifier, wholeTitleOnly: Boolean = false, trailing: @Composable () -> Unit = {}) {
    Row(modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        if (wholeTitleOnly) WholeTitle(title, Modifier.weight(1f))
        else Text(title, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
        trailing()
    }
}

/**
 * A heading shown whole or not at all: where the controls beside it leave it too little room it is left transparent
 * rather than cut to a letter or two. Give it the row's leftover width (`weight(1f)`); screen readers still read it.
 */
@Composable
fun WholeTitle(title: String, modifier: Modifier = Modifier) {
    var fits by remember(title) { mutableStateOf(true) }
    Text(
        title, style = MaterialTheme.typography.titleMedium, maxLines = 1, softWrap = false, overflow = TextOverflow.Clip,
        onTextLayout = { fits = !it.hasVisualOverflow },
        // Read while drawing, which follows layout, so a title that doesn't fit is never painted for a frame.
        modifier = modifier.drawWithContent { if (fits) drawContent() },
    )
}

/** Installs the theme of the server a page's content is from, as the page's colors and the system tint (a profile on another server wears that server's look). */
@Composable
fun SourceThemed(source: FeedSource?, content: @Composable () -> Unit) {
    val model = LocalModel.current
    val others by model.otherBrandings.collectAsState()
    val host = source?.takeIf { it.kind == SourceKind.RELLM }?.host
    androidx.compose.runtime.LaunchedEffect(host) { host?.let(model::learn) }
    val theme = themeFor(host, others)
    androidx.compose.runtime.CompositionLocalProvider(LocalAppTheme provides theme) {
        Box(Modifier.fillMaxSize().background(theme.background)) { content() }
    }
}

/** A row that scrolls sideways, with edges that fade out where there is more to scroll to (the iOS chip rows' edge fades). */
@Composable
fun Modifier.fadingHorizontalScroll(fade: androidx.compose.ui.unit.Dp = 20.dp, scroll: androidx.compose.foundation.ScrollState = rememberScrollState()): Modifier {
    val px = with(androidx.compose.ui.platform.LocalDensity.current) { fade.toPx() }
    return this
        .graphicsLayer { compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen }
        .drawWithContent {
            drawContent()
            val left = if (scroll.value > 4) 0f else 1f
            val right = if (scroll.value < scroll.maxValue - 4) 0f else 1f
            drawRect(
                androidx.compose.ui.graphics.Brush.horizontalGradient(listOf(Color.Black.copy(alpha = left), Color.Black), startX = 0f, endX = px),
                size = androidx.compose.ui.geometry.Size(px, size.height), blendMode = androidx.compose.ui.graphics.BlendMode.DstIn,
            )
            drawRect(
                androidx.compose.ui.graphics.Brush.horizontalGradient(listOf(Color.Black, Color.Black.copy(alpha = right)), startX = size.width - px, endX = size.width),
                topLeft = androidx.compose.ui.geometry.Offset(size.width - px, 0f), size = androidx.compose.ui.geometry.Size(px, size.height), blendMode = androidx.compose.ui.graphics.BlendMode.DstIn,
            )
        }
        .horizontalScroll(scroll)
}
