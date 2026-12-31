package org.rellm.app.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.foundation.shape.CircleShape
import kotlinx.coroutines.launch
import androidx.compose.material.icons.filled.Close
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.ui.draw.alpha
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.tween
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gridItems
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.ViewList
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.FilterList
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.ViewDay
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconToggleButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import org.rellm.core.CalendarSpan
import org.rellm.core.feed.EventLayout
import org.rellm.core.feed.FeedEvent
import org.rellm.core.feed.FeedMediaKind
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.TimeGridDay
import org.rellm.core.feed.ALL_DAY_LIMIT
import org.rellm.core.feed.maxLanesFor
import org.rellm.core.feed.timeGridDay
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.util.Locale

fun routeOf(event: FeedEvent): Route = Route.Event(event.source.host, event.eventId)

/** The Events tab. */
@Composable
fun EventsPage(key: String) {
    val model = LocalModel.current
    val events = remember(key) { model.pageModel("events:$key") { EventsModel(model) } }
    EventsView(events)
}

@Composable
fun EventsView(events: EventsModel, showSearch: Boolean = true) {
    val model = LocalModel.current
    val book by model.accounts.bookFlow.collectAsState()
    LaunchedEffect(book, model.contentRevision) { events.ensure() }
    LaunchedEffect(events.search) { delay(311); events.commitSearch() }
    Column(Modifier.fillMaxSize()) {
        if (events.loading) LinearProgressIndicator(Modifier.fillMaxWidth().height(2.dp))
        if (showSearch) PageSearchField(events.search, events::updateSearch, "Search events", onSubmit = events::commitSearch)
        EventControls(events)
        TopBarAccessory { CountabilibarView(events.chips, events::toggle, events::toggle) }
        for (host in events.failedHosts) ErrorLine(events.failureLine(host), onRetry = events::reload)
        EventsBody(events, Modifier.weight(1f))
    }
}

/** The events in the layout the model is in (a calendar opens its events in a preview). */
@Composable
fun EventsBody(events: EventsModel, modifier: Modifier = Modifier) {
    // The preview outlives a trip to a page opened from one of its cards (the page under it leaves the composition meanwhile), so it is
    // kept in `Nav`; `page` is this one, so it is not drawn while this page is on its way out.
    val nav = LocalNav.current
    val page = remember { nav.page() }
    fun open(request: PreviewRequest) {
        val group = request.group
        val opened = if (group == null) events.calendar.previewWindow(events.shown, request.selectedId)
        else group.sortedWith(compareBy<FeedEvent> { it.startsAt }.thenBy { it.id }) // the order a block lists its events in
        nav.setOverlay(page, PreviewState(request, opened))
    }
    Box(modifier) {
        when (events.layout) {
            EventLayout.CALENDAR -> CalendarView(events, onOpen = { open(PreviewRequest(it.id)) }, onOpenGroup = { group, selected -> open(PreviewRequest(selected?.id ?: group.first().id, group, startsAtLeading = true)) })
            EventLayout.LIST -> EventList(events)
            EventLayout.GRID -> EventGrid(events)
            EventLayout.ROW -> EventRow(events)
        }
    }
    val preview = nav.overlay(page) as? PreviewState
    if (preview != null && nav.isOnScreen(page)) {
        EventPreview(events.shown, preview, events.calendar) { if (nav.overlay(page) === preview) nav.setOverlay(page, null) }
    }
}

/**
 * What opens the calendar's preview: the tapped event among its time-order neighbors, or -- for a "N events" block or an all-day strip's
 * "+N more" -- exactly the [group]'s events, with [selectedId] (the group's first unless the strip names one) at the left edge.
 */
private data class PreviewRequest(val selectedId: String, val group: List<FeedEvent>? = null, val startsAtLeading: Boolean = false)

/**
 * An open preview, with where the reader is in it: the card in the row and how far each card is scrolled. [opened] is the neighbors as
 * they were when it opened (a reload or search rebuilding them would move every page under the pager).
 */
private class PreviewState(val request: PreviewRequest, val opened: List<FeedEvent>) {
    var card = opened.indexOfFirst { it.id == request.selectedId }.coerceAtLeast(0)
    private val scrolls = HashMap<String, androidx.compose.foundation.ScrollState>()
    fun scroll(id: String) = scrolls.getOrPut(id) { androidx.compose.foundation.ScrollState(0) }
}

/** The layout buttons of an events list. */
@Composable
fun EventLayoutButtons(events: EventsModel) {
    for (layout in EventLayout.allowed(events.embedded)) {
        IconToggleButton(checked = events.layout == layout, onCheckedChange = { events.chooseLayout(layout) }) {
            Icon(
                when (layout) { EventLayout.LIST -> Icons.AutoMirrored.Filled.ViewList; EventLayout.GRID -> Icons.Filled.GridView; EventLayout.ROW -> Icons.Filled.ViewDay; EventLayout.CALENDAR -> Icons.Filled.CalendarMonth },
                layout.label, tint = if (events.layout == layout) LocalAppTheme.current.tint else LocalAppTheme.current.muted,
            )
        }
    }
}

/**
 * The "▽" filter button, there while something loaded could be hidden, and to its right the calendar's "Group Crowded Events"
 * button, there in the calendar layout.
 */
@Composable
fun EventFilterButtons(events: EventsModel) {
    val theme = LocalAppTheme.current
    if (events.canFilter) {
        IconToggleButton(checked = events.hidesStartedOrLong, onCheckedChange = { events.toggleFilter() }) {
            Icon(Icons.Filled.FilterList, if (events.layout == EventLayout.CALENDAR) "Hide events over 24 hours" else "Hide events already under way", tint = if (events.hidesStartedOrLong) theme.tint else theme.muted)
        }
    }
    if (events.layout == EventLayout.CALENDAR) {
        val prefs = LocalModel.current.prefs
        IconToggleButton(checked = prefs.groupsCrowdedEvents, onCheckedChange = { prefs.chooseGroupsCrowdedEvents(it) }) {
            Icon(Icons.Filled.Layers, "Group crowded events", tint = if (prefs.groupsCrowdedEvents) theme.tint else theme.muted)
        }
    }
}

@Composable
private fun EventControls(events: EventsModel) {
    Row(Modifier.fillMaxWidth().fadingHorizontalScroll().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        EventLayoutButtons(events)
        EventFilterButtons(events)
        if (!events.embedded) CutoffRow("Events After", events.endsAfter, events::updateEndsAfter)
        val target = org.rellm.core.feed.FeedExportTarget.of(false, null, null, model().endpoint.host)
        ExportButton(target)
    }
}

@Composable private fun model() = LocalModel.current

@Composable
fun ExportButton(target: org.rellm.core.feed.FeedExportTarget?) {
    target ?: return
    var open by remember { mutableStateOf(false) }
    val context = androidx.compose.ui.platform.LocalContext.current
    androidx.compose.foundation.layout.Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Filled.CalendarMonth, "Subscribe to calendar") }
        androidx.compose.material3.DropdownMenu(open, { open = false }) {
            org.rellm.core.feed.ExportLinks.calendar(target.host, target.userId)?.let { link ->
                androidx.compose.material3.DropdownMenuItem(text = { Text("Copy calendar link (.ics)") }, onClick = { open = false; copyAndToast(context, link) })
            }
        }
    }
}

// Layouts that list events

@Composable
private fun EventList(events: EventsModel) {
    val agenda = events.agenda
    val arrivals = rememberArrivals(agenda.flatMap { (day, list) -> listOf("day:$day") + list.map { "$day:${it.id}" } })
    if (agenda.isEmpty()) { EmptyState(if (events.loading) "Loading events…" else "No upcoming events"); return }
    val format = DateTimeFormatter.ofPattern("EEEE, MMMM d")
    LazyColumn(Modifier.fillMaxSize()) {
        for ((day, list) in agenda) {
            item("day:$day") { Text(format.format(day), Modifier.animateItem(null, arrivals.slide(), ArrivalState.fadeOut).arriving(arrivals, "day:$day").padding(horizontal = 16.dp, vertical = 8.dp), fontWeight = FontWeight.SemiBold, color = LocalAppTheme.current.muted) }
            items(list, key = { "$day:${it.id}" }) {
                // (An event of several days is here once for each, and each has a player of its own.)
                CompositionLocalProvider(LocalMediaScope provides "${LocalMediaScope.current}/$day") {
                    Box(Modifier.animateItem(null, arrivals.slide(), ArrivalState.fadeOut).arriving(arrivals, "$day:${it.id}")) { EventCard(it, events.calendar) }
                }
            }
        }
        item("end") { Box(Modifier.padding(32.dp)) }
    }
}

@Composable
private fun EventGrid(events: EventsModel) {
    val list = events.upcoming
    val arrivals = rememberArrivals(list.map { it.id })
    if (list.isEmpty()) { EmptyState(if (events.loading) "Loading events…" else "No upcoming events"); return }
    LazyVerticalGrid(GridCells.Adaptive(300.dp), Modifier.fillMaxSize()) {
        gridItems(list, key = { it.id }) {
            Box(Modifier.animateItem(null, arrivals.slide(), ArrivalState.fadeOut).arriving(arrivals, it.id)) { EventCard(it, events.calendar) }
        }
    }
}

@Composable
private fun EventRow(events: EventsModel) {
    val list = events.upcoming
    val arrivals = rememberArrivals(list.map { it.id })
    if (list.isEmpty()) { EmptyState(if (events.loading) "Loading events…" else "No upcoming events"); return }
    LazyRow(Modifier.fillMaxWidth(), contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 6.dp)) {
        items(list, key = { it.id }) {
            Box(Modifier.animateItem(null, arrivals.slide(), ArrivalState.fadeOut).arriving(arrivals, it.id, Orientation.Horizontal).width(300.dp)) {
                EventCard(it, events.calendar, compact = true)
            }
        }
    }
}

@Composable
fun EventCard(event: FeedEvent, calendar: org.rellm.core.feed.EventCalendar = org.rellm.core.feed.EventCalendar(), onClick: (() -> Unit)? = null,
    /** In a row of cards, where height is short: only the first photo or video, and not a tall one. */
    compact: Boolean = false,
) {
    val nav = LocalNav.current
    val actions = rememberRichActions()
    SourceCard(event.source, onClick = onClick ?: { nav.push(routeOf(event)) }) { theme ->
        Box {
        UnverifiedWarning(event.author, Modifier.align(Alignment.TopEnd))
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(event.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text("${DateTimeFormatter.ofPattern("EEE, MMM d").format(calendar.dayOf(event.startsAt))} · ${calendar.timeRange(event)}", color = theme.tint, fontSize = 14.sp)
            event.location?.takeIf { it.isNotBlank() }?.let { Text("📍︎ $it", fontSize = 13.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis) }
            if (event.content.isNotEmpty()) RichText(event.content, actions, maxBlocks = 2, textStyle = MaterialTheme.typography.bodyMedium)
            val media = if (compact) event.media.filter { it.kind == FeedMediaKind.IMAGE || it.kind == FeedMediaKind.VIDEO }.take(1) else event.media
            if (media.isNotEmpty()) MediaGrid("event:${event.id}", media, event.source, event.author.name, minAspect = if (compact) 16f / 9f else 0.5f)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Avatar(event.author, 20.dp)
                Text(event.author.name, fontSize = 12.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                if (event.goingCount > 0) Text("${event.goingCount} going", fontSize = 12.sp, color = theme.muted)
                event.markable?.let { MarkButtons(it) }
            }
        }
        }
    }
}

/**
 * What a tap on a calendar event opens, as the web app's `calendarPreviewModalView`: the event's card in the middle of a row of its neighbors'
 * cards (the events before it to the left, after it to the right), with previous / next buttons and a slider along the top to move through
 * them, and a close button. Tapping outside the cards (beside or between them, below a short one) closes it.
 */
@Composable
private fun EventPreview(events: List<FeedEvent>, state: PreviewState, calendar: org.rellm.core.feed.EventCalendar, onDismiss: () -> Unit) {
    val request = state.request
    // The neighbors it opened with, each kept up to date from the latest events by id.
    val opened = state.opened
    val window = remember(opened, events) { val current = events.associateBy { it.id }; opened.map { current[it.id] ?: it } }
    if (window.isEmpty()) { onDismiss(); return }
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val pager = androidx.compose.foundation.pager.rememberPagerState(initialPage = state.card) { window.size }
    LaunchedEffect(pager, state) { androidx.compose.runtime.snapshotFlow { pager.currentPage }.collect { state.card = it } }
    fun seek(page: Int) { scope.launch { pager.animateScrollToPage(page.coerceIn(0, window.lastIndex)) } }
    // A swipe down that starts on a card scrolled to its top pulls the whole preview away with the finger (the iOS overlay's pull-down): past a distance or a
    // flick it closes, else it springs back. The card's own scrolling gets the drag first; only what it can't use pulls.
    val density = androidx.compose.ui.platform.LocalDensity.current
    var pull by remember { androidx.compose.runtime.mutableFloatStateOf(0f) }
    var closing by remember { mutableStateOf(false) }
    val pullConnection = remember(density.density) {
        val closeDistance = 110f * density.density
        val fadeDistance = 400f * density.density
        // Whether this drag began with the card already at its top (null until its first movement says): only such a drag may pull the preview away, so
        // one that scrolled a long card back up to its top never carries on into closing it. Reset when the drag (and any fling) is over.
        var startedAtTop: Boolean? = null
        object : androidx.compose.ui.input.nestedscroll.NestedScrollConnection {
            override fun onPreScroll(available: androidx.compose.ui.geometry.Offset, source: androidx.compose.ui.input.nestedscroll.NestedScrollSource): androidx.compose.ui.geometry.Offset {
                // Once pulled, an upward drag first gives the pull back before the card scrolls.
                if (!closing && pull > 0f && available.y < 0f) {
                    val give = maxOf(available.y, -pull)
                    pull += give
                    return androidx.compose.ui.geometry.Offset(0f, give)
                }
                return androidx.compose.ui.geometry.Offset.Zero
            }
            override fun onPostScroll(consumed: androidx.compose.ui.geometry.Offset, available: androidx.compose.ui.geometry.Offset, source: androidx.compose.ui.input.nestedscroll.NestedScrollSource): androidx.compose.ui.geometry.Offset {
                if (source == androidx.compose.ui.input.nestedscroll.NestedScrollSource.UserInput && startedAtTop == null) {
                    // The card has had first call on this movement: a downward one it couldn't use at all means it began at the top; one it scrolled partly
                    // (or any upward one it scrolled) means it didn't. An upward one it couldn't use (a short card) says nothing yet.
                    if (consumed.y != 0f) startedAtTop = false
                    else if (available.y > 0f) startedAtTop = true
                }
                if (!closing && startedAtTop == true && source == androidx.compose.ui.input.nestedscroll.NestedScrollSource.UserInput && available.y > 0f) {
                    pull += available.y
                    return androidx.compose.ui.geometry.Offset(0f, available.y)
                }
                return androidx.compose.ui.geometry.Offset.Zero
            }
            override suspend fun onPreFling(available: androidx.compose.ui.unit.Velocity): androidx.compose.ui.unit.Velocity {
                startedAtTop = null
                if (closing || pull <= 0f) return androidx.compose.ui.unit.Velocity.Zero
                if (pull > closeDistance || available.y > 1500f * density.density) {
                    closing = true
                    androidx.compose.animation.core.animate(pull, fadeDistance * 1.5f, animationSpec = tween(180)) { v, _ -> pull = v }
                    onDismiss()
                } else {
                    androidx.compose.animation.core.animate(pull, 0f, animationSpec = androidx.compose.animation.core.spring(stiffness = androidx.compose.animation.core.Spring.StiffnessMedium)) { v, _ -> pull = v }
                }
                return available
            }
            override suspend fun onPostFling(consumed: androidx.compose.ui.unit.Velocity, available: androidx.compose.ui.unit.Velocity): androidx.compose.ui.unit.Velocity {
                // A drag that ended without a fling (the finger lifted still) never reaches onPreFling with a pull: settle whatever is left.
                if (!closing && pull > 0f) androidx.compose.animation.core.animate(pull, 0f, animationSpec = androidx.compose.animation.core.spring(stiffness = androidx.compose.animation.core.Spring.StiffnessMedium)) { v, _ -> pull = v }
                return androidx.compose.ui.unit.Velocity.Zero
            }
        }
    }
    val pullFade = 1f - (pull / (400f * density.density)).coerceIn(0f, 1f)
    androidx.compose.ui.window.Dialog(onDismissRequest = onDismiss, properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        androidx.compose.foundation.layout.BoxWithConstraints(
            Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.4f * pullFade)).nestedScroll(pullConnection)
                // (Tapping the dimming closes it even once the pull has faded it right out.)
                .clickable(interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, indication = null, onClick = onDismiss),
        ) {
            val screenWidth = maxWidth
            val cardWidth = minOf(screenWidth - 56.dp, 380.dp)
            Column(
                Modifier.fillMaxSize().graphicsLayer { translationY = pull; alpha = 1f - (1f - pullFade) * 0.7f }.systemBarsPadding().padding(vertical = 12.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Row(
                    Modifier.widthIn(max = 420.dp).fillMaxWidth().padding(horizontal = 16.dp).clip(CircleShape).background(theme.background.copy(alpha = 0.94f)).padding(horizontal = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton({ seek(pager.currentPage - 1) }, enabled = pager.currentPage > 0) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, "Previous event") }
                    androidx.compose.material3.Slider(
                        pager.currentPage.toFloat(), { seek(it.toInt().coerceIn(0, window.lastIndex)) }, Modifier.weight(1f),
                        valueRange = 0f..maxOf(1, window.lastIndex).toFloat(), steps = maxOf(0, window.lastIndex - 1), enabled = window.size > 1,
                    )
                    IconButton({ seek(pager.currentPage + 1) }, enabled = pager.currentPage < window.lastIndex) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, "Next event") }
                    IconButton(onDismiss) { Icon(Icons.Filled.Close, "Close") }
                }
                androidx.compose.foundation.pager.HorizontalPager(
                    pager, Modifier.weight(1f).fillMaxWidth(),
                    // A group's first card sits at the left edge (the rest follow to its right, the last one able to reach the edge too);
                    // an ordinary event is centered between its neighbors.
                    contentPadding = if (request.startsAtLeading) PaddingValues(start = 16.dp, end = maxOf(16.dp, screenWidth - cardWidth - 16.dp))
                    else PaddingValues(horizontal = (screenWidth - cardWidth) / 2),
                    pageSize = androidx.compose.foundation.pager.PageSize.Fixed(cardWidth), pageSpacing = 12.dp, verticalAlignment = Alignment.Top,
                ) { page ->
                    val event = window[page]
                    Column(
                        Modifier.width(cardWidth).alpha(if (page == pager.currentPage) 1f else 0.7f).clip(RoundedCornerShape(14.dp)).background(theme.background)
                            .clickable(interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, indication = null) {}
                            .verticalScroll(state.scroll(event.id)),
                    ) {
                        // The preview is its own window, over the app: it is not drawn while the event's page is over this one, and
                        // is back as it was when that page is left.
                        CompositionLocalProvider(LocalMediaScope provides "${LocalMediaScope.current}/event-preview") {
                            EventCard(event, calendar, onClick = { nav.push(routeOf(event)) })
                        }
                    }
                }
            }
        }
    }
}

// The calendar: a month of day cells, or a week/day time grid

@Composable
private fun CalendarView(events: EventsModel, onOpen: (FeedEvent) -> Unit, onOpenGroup: (List<FeedEvent>, FeedEvent?) -> Unit) {
    val calendar = events.calendar
    val title = when (events.span) {
        CalendarSpan.MONTH -> DateTimeFormatter.ofPattern("MMMM yyyy").format(events.anchor)
        CalendarSpan.WEEK -> "${DateTimeFormatter.ofPattern("MMM d").format(events.anchor)} – ${DateTimeFormatter.ofPattern("MMM d, yyyy").format(events.anchor.plusDays(6))}"
        CalendarSpan.DAY -> DateTimeFormatter.ofPattern("EEEE, MMM d, yyyy").format(events.anchor)
    }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { events.move(-1) }) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, "Previous") }
            Text(title, Modifier.weight(1f), textAlign = TextAlign.Center, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (events.loading) androidx.compose.material3.CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
            IconButton(onClick = { events.move(1) }) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, "Next") }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            TextButton(onClick = events::today) { Text("Today") }
            Box(Modifier.weight(1f))
            for (span in CalendarSpan.entries.sortedBy { listOf(CalendarSpan.MONTH, CalendarSpan.WEEK, CalendarSpan.DAY).indexOf(it) }) {
                FilterChip(selected = events.span == span, onClick = { events.chooseSpan(span) }, label = { Text(span.name.lowercase().replaceFirstChar { it.uppercase() }) })
            }
        }
        var drag by remember { mutableStateOf(0f) }
        AnimatedContent(
            targetState = events.anchor to events.span,
            transitionSpec = {
                val forward = targetState.first > initialState.first
                (slideInHorizontally(tween(220)) { if (forward) it / 3 else -it / 3 } + fadeIn(tween(220))) togetherWith
                    (slideOutHorizontally(tween(220)) { if (forward) -it / 3 else it / 3 } + fadeOut(tween(150))) using SizeTransform(clip = false)
            },
            modifier = Modifier.fillMaxSize().pointerInput(events.span) {
                // A sideways swipe pages the calendar (a flick pages a whole span).
                detectHorizontalDragGestures(onDragStart = { drag = 0f }, onDragEnd = { if (drag > 120f) events.move(-1) else if (drag < -120f) events.move(1) }) { _, delta -> drag += delta }
            },
            label = "calendar",
        ) { (anchor, span) ->
            when (span) {
                CalendarSpan.MONTH -> MonthGrid(events, anchor, onOpen)
                else -> TimeGrid(events, anchor, span, onOpen, onOpenGroup)
            }
        }
    }
}

@Composable
private fun MonthGrid(events: EventsModel, anchor: LocalDate, onOpen: (FeedEvent) -> Unit) {
    val theme = LocalAppTheme.current
    val weeks = remember(anchor, events.shown) { events.calendar.weeks(anchor, events.shown, java.time.Instant.now()) }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth()) {
            for (label in events.calendar.weekdayLabels()) Text(label, Modifier.weight(1f), textAlign = TextAlign.Center, fontSize = 12.sp, color = theme.muted)
        }
        for (week in weeks) {
            Row(Modifier.fillMaxWidth().weight(1f)) {
                for (day in week) {
                    Column(
                        Modifier.weight(1f).fillMaxHeight().background(if (day.isToday) theme.tint.copy(alpha = 0.08f) else androidx.compose.ui.graphics.Color.Transparent)
                            .clickable { events.show(day.date) }.padding(2.dp),
                    ) {
                        Text(
                            "${day.date.dayOfMonth}", fontSize = 12.sp, fontWeight = if (day.isToday) FontWeight.Bold else FontWeight.Normal,
                            color = if (day.inMonth) (if (day.isToday) theme.tint else theme.text) else theme.muted.copy(alpha = 0.5f), modifier = Modifier.align(Alignment.CenterHorizontally),
                        )
                        for (event in day.events.take(3)) EventChip(event, onOpen)
                        if (day.events.size > 3) Text("+${day.events.size - 3}", fontSize = 10.sp, color = theme.muted, modifier = Modifier.padding(start = 3.dp))
                    }
                }
            }
        }
    }
}

/** An event's chip in the calendar, colored by the server it is from. */
@Composable
private fun EventChip(event: FeedEvent, onOpen: (FeedEvent) -> Unit) {
    val model = LocalModel.current
    val others by model.otherBrandings.collectAsState()
    val theme = themeFor(event.source.host.takeIf { event.source.kind == SourceKind.RELLM }, others)
    Text(
        event.title, fontSize = 10.sp, lineHeight = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, color = theme.onPrimary,
        modifier = Modifier.fillMaxWidth().padding(vertical = 1.dp).clip(RoundedCornerShape(3.dp)).background(theme.primary).clickable { onOpen(event) }.padding(horizontal = 3.dp, vertical = 1.dp),
    )
}

private val HOUR_HEIGHT = 52.dp

@Composable
private fun TimeGrid(events: EventsModel, anchor: LocalDate, span: CalendarSpan, onOpen: (FeedEvent) -> Unit, onOpenGroup: (List<FeedEvent>, FeedEvent?) -> Unit) {
    val theme = LocalAppTheme.current
    val calendar = events.calendar
    // "Group Crowded Events": null when off (every event its own block, as before).
    val groupingAbove = if (LocalModel.current.prefs.groupsCrowdedEvents) maxLanesFor(span) else null
    val days = remember(anchor, span) { calendar.days(anchor, span, emptyList(), java.time.Instant.now()).map { it.date } }
    val grid = remember(days, events.shown, groupingAbove) { days.map { calendar.timeGridDay(it, events.shown, groupingAbove) } }
    // The hours open at the earliest event that starts in these days (7 AM with none), as on iOS -- not at the top of a column an event
    // from the day before only carries on into, which would hide the start of an event that runs from 7 PM to 7 PM the next day.
    val firstStart = TimeGridDay.firstStart(grid)
    val startHour = firstStart?.let { maxOf(0, it / 60 - 1) } ?: 7
    val density = androidx.compose.ui.platform.LocalDensity.current
    val scroll = rememberScrollState(with(density) { (HOUR_HEIGHT * startHour).roundToPx() })
    // Events that arrive after the grid opened bring it to the first of them -- once, so a later refresh doesn't pull the reader back.
    var openedAtEvents by remember { mutableStateOf(firstStart != null) }
    LaunchedEffect(firstStart != null) {
        if (firstStart != null && !openedAtEvents) {
            scroll.scrollTo(with(density) { (HOUR_HEIGHT * startHour).roundToPx() })
            openedAtEvents = true
        }
    }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(start = 44.dp)) {
            for (d in grid) Column(Modifier.weight(1f).clickable { if (span == CalendarSpan.WEEK) events.show(d.date) }, horizontalAlignment = Alignment.CenterHorizontally) {
                Text(d.date.dayOfWeek.getDisplayName(TextStyle.SHORT, Locale.getDefault()), fontSize = 11.sp, color = theme.muted)
                Text("${d.date.dayOfMonth}", fontWeight = if (d.date == LocalDate.now()) FontWeight.Bold else FontWeight.Normal, color = if (d.date == LocalDate.now()) theme.tint else theme.text)
                if (groupingAbove == null) {
                    for (event in d.allDay.take(2)) EventChip(event, onOpen)
                } else {
                    // Three chips, then "+N more" opening the rest (one more chip rather than a "+1 more").
                    val shown = if (d.allDay.size > ALL_DAY_LIMIT + 1) ALL_DAY_LIMIT else d.allDay.size
                    for (event in d.allDay.take(shown)) EventChip(event, onOpen)
                    if (shown < d.allDay.size) {
                        Text(
                            "+${d.allDay.size - shown} more", fontSize = 10.sp, color = theme.tint, maxLines = 1,
                            modifier = Modifier.fillMaxWidth().clickable { onOpenGroup(d.allDay, d.allDay[shown]) }.padding(horizontal = 3.dp, vertical = 2.dp),
                        )
                    }
                }
            }
        }
        Row(Modifier.fillMaxSize().verticalScroll(scroll)) {
            Column(Modifier.width(44.dp)) {
                for (hour in 0 until 24) Box(Modifier.height(HOUR_HEIGHT)) {
                    Text(java.time.LocalTime.of(hour, 0).format(DateTimeFormatter.ofPattern("h a")), fontSize = 10.sp, color = theme.muted, modifier = Modifier.padding(end = 4.dp).align(Alignment.TopEnd))
                }
            }
            for (d in grid) {
                BoxWithConstraints(Modifier.weight(1f).height(HOUR_HEIGHT * 24)) {
                    for (hour in 0 until 24) Box(Modifier.offset(y = HOUR_HEIGHT * hour).fillMaxWidth().height(1.dp).background(theme.outline.copy(alpha = 0.6f)))
                    val width = maxWidth
                    for (slot in d.slots) {
                        val w = width / slot.lanes
                        val model = LocalModel.current
                        val others by model.otherBrandings.collectAsState()
                        // A group wears its server's colors when all its events are from one, else the app's own.
                        val sources = slot.members.map { it.source }.distinct()
                        val look = if (slot.isStack && sources.size > 1) theme else themeFor(slot.event.source.host.takeIf { slot.event.source.kind == SourceKind.RELLM }, others)
                        val place = Modifier.offset(x = w * slot.lane, y = HOUR_HEIGHT * (slot.startMinute / 60f)).width(w).height(HOUR_HEIGHT * ((slot.endMinute - slot.startMinute) / 60f)).padding(1.dp)
                        if (slot.isStack) {
                            Text(
                                "${slot.members.size} events", fontSize = 11.sp, lineHeight = 13.sp, color = look.onPrimary, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis,
                                modifier = place.clip(RoundedCornerShape(4.dp)).background(look.primary).border(1.dp, look.onPrimary.copy(alpha = 0.7f), RoundedCornerShape(4.dp))
                                    .clickable { onOpenGroup(slot.members, null) }.padding(3.dp),
                            )
                        } else {
                            Text(
                                slot.event.title, fontSize = 11.sp, lineHeight = 13.sp, color = look.onPrimary, overflow = TextOverflow.Ellipsis,
                                modifier = place.clip(RoundedCornerShape(4.dp)).background(look.primary).clickable { onOpen(slot.event) }.padding(3.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}
