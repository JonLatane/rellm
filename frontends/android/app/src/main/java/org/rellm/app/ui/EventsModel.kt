package org.rellm.app.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.core.CalendarSpan
import org.rellm.core.feed.Countabilibar
import org.rellm.core.feed.EventCalendar
import org.rellm.core.feed.EventLayout
import org.rellm.core.feed.FeedAuthor
import org.rellm.core.feed.FederatedRellmAuthor
import org.rellm.core.feed.FeedAuthorFilter
import org.rellm.core.feed.FeedEvent
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.FeedLoader
import org.rellm.core.FeedMode
import org.rellm.core.feed.RellmDataSource
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.countable
import java.time.Instant
import java.time.LocalDate

/**
 * The Events tab (and Home's strip, and a profile's): every Rellm server's events for the range being looked at -- the calendar's
 * month/week/day with the pages either side, or what is coming -- with search, an "Events After" cutoff, the "started or long" filter
 * and the Countabilibar. The web app's `EventsPage`.
 */
class EventsModel(
    private val app: AppModel,
    filter: FeedAuthorFilter? = null,
    val embedded: Boolean = false,
    private val remembersLayout: Boolean = true,
    span: CalendarSpan? = null,
    layout: EventLayout? = null,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val calendar = EventCalendar()

    /** Whose events a profile shows: the person, and the linked Rellm profiles while the reader has them on ([setFederated]). */
    var filter by mutableStateOf(filter)
        private set

    var layout by mutableStateOf(layout ?: EventLayout.initial(embedded, app.prefs.prefersCalendar))
        private set
    var span by mutableStateOf(span ?: if (embedded) (app.branding.value.tabs.home?.stripCalendarSpan ?: CalendarSpan.WEEK) else (app.branding.value.calendarSpan ?: CalendarSpan.MONTH))
        private set
    var anchor by mutableStateOf(LocalDate.now())
        private set
    var search by mutableStateOf("")
        private set
    var endsAfter by mutableStateOf<Instant?>(null)
        private set
    var hidesStartedOrLong by mutableStateOf(app.branding.value.hidesStartedOrLongEventsByDefault)
        private set
    var bar by mutableStateOf(Countabilibar())
        private set
    var loading by mutableStateOf(false)
        private set
    var failedHosts by mutableStateOf<List<String>>(emptyList())
        private set
    /** Why each of [failedHosts] failed, short and PII-free (`FeedFailure`): a private address the reader hasn't added says so. */
    var failureReasons by mutableStateOf<Map<String, String>>(emptyMap())
        private set

    /** The line shown for a failed server. */
    fun failureLine(host: String): String = "$host: " + (failureReasons[host]?.let { if (it == "Couldn't load") "couldn't load events" else it } ?: "couldn't load events")
    private var events by mutableStateOf<List<FeedEvent>>(emptyList())
    private var generation = 0
    private var job: Job? = null
    private var started = false
    private var committedSearch = ""
    private var filterChosen = false

    init { anchor = calendar.anchor(LocalDate.now(), this.span) }

    val sources: List<FeedSource>
        get() {
            val book = app.accounts.book
            // A linked profile's server is read only if it is public or approved (DestinationPolicy), as for posts (FeedLoader.sources).
            filter?.let { f -> return FeedLoader.sources(book, app.endpoint.host, FeedMode.RECENT, f).filter { it.kind == SourceKind.RELLM } }
            return book.rellmServers(app.endpoint.host).map { FeedSource(SourceKind.RELLM, it) }.filter { it.host == app.endpoint.host || !book.isPaused(it) }
        }

    private val now: Instant get() = Instant.now()
    private val reference: Instant get() = endsAfter ?: now

    /** Whether the "▽" filter would hide anything loaded (its button only shows then). */
    val canFilter: Boolean get() = endsAfter == null && events.any { it.isHiddenByFilter(layout == EventLayout.CALENDAR, now) }

    /** Events as the layouts draw them: Countabilibar and filter applied. */
    val shown: List<FeedEvent>
        get() {
            var list = bar.filteredEvents(events)
            if (hidesStartedOrLong && endsAfter == null) list = list.filterNot { it.isHiddenByFilter(layout == EventLayout.CALENDAR, now) }
            return list
        }

    val upcoming: List<FeedEvent> get() = calendar.upcoming(shown, reference)
    val agenda: List<Pair<LocalDate, List<FeedEvent>>> get() = calendar.agenda(upcoming, reference)

    val chips: List<Countabilibar.SourceCount>
        get() = bar.counts(
            (if (layout == EventLayout.CALENDAR) events.filter { it.startsAt >= calendar.instants(anchor, span).first && it.startsAt < calendar.instants(anchor, span).second } else calendar.upcoming(events, reference)).map { it.countable() },
            sources,
        )

    fun setFederated(authors: List<FederatedRellmAuthor>) {
        val current = filter ?: return
        if (current.federated == authors) return
        filter = current.copy(federated = authors)
        if (started) reload()
    }

    fun start() { if (!started) reload() }

    fun chooseLayout(new: EventLayout) {
        if (new == layout) return
        layout = new
        if (remembersLayout) app.prefs.choosePrefersCalendar(new == EventLayout.CALENDAR)
        reload()
    }

    fun chooseSpan(new: CalendarSpan) { span = new; anchor = calendar.anchor(anchor, new); reload() }
    fun move(by: Int) { anchor = calendar.shifted(anchor, span, by); reload() }
    fun today() { anchor = calendar.anchor(LocalDate.now(), span); reload() }
    fun show(day: LocalDate, span: CalendarSpan = CalendarSpan.DAY) { this.span = span; anchor = calendar.anchor(day, span); reload() }

    fun updateSearch(text: String) { if (text != search) search = text }
    fun commitSearch() { if (search.trim() != committedSearch) reload() }
    fun updateEndsAfter(date: Instant?) { endsAfter = date; reload() }
    fun toggleFilter() { hidesStartedOrLong = !hidesStartedOrLong; filterChosen = true }
    fun toggle(source: FeedSource) { bar = bar.toggle(source) }
    fun toggle(author: FeedAuthor) { bar = bar.toggle(author); reload() }
    fun setHidden(hidden: Boolean, source: FeedSource) { if (bar.isHidden(source) != hidden) toggle(source) }
    fun setHidden(hidden: Boolean, author: FeedAuthor) { if (bar.isHidden(author) != hidden) toggle(author) }
    fun showAll() { bar = bar.showAll(); reload() }
    /** The server's start-up choice for the "started or long" filter, kept once the reader has picked. */
    fun applyFilterDefault(hides: Boolean) { if (!filterChosen) hidesStartedOrLong = hides }
    /** Whether the bar has anything unchecked (the "show all" affordance). */
    val hasHidden: Boolean get() = bar.hasHidden

    fun reload() {
        started = true
        generation++
        val g = generation
        job?.cancel()
        committedSearch = search.trim()
        loading = true
        failedHosts = emptyList()
        failureReasons = emptyMap()
        // The calendar is looked at in pages: the one on screen and the ones either side. Every other layout shows what is coming.
        val (from, to) = if (layout == EventLayout.CALENDAR) {
            calendar.instants(calendar.shifted(anchor, span, -1), span).first to calendar.instants(calendar.shifted(anchor, span, 1), span).second
        } else (reference.minusSeconds(86_400)) to reference.plusSeconds(86_400L * EventLayout.UPCOMING_DAYS)
        val wanted = sources.filter { bar.shouldFetch(it) }
        job = scope.launch {
            val failed = mutableListOf<String>()
            val reasons = mutableMapOf<String, String>()
            val results = coroutineScope {
                wanted.map { source ->
                    async {
                        try {
                            val request = RellmDataSource.EventsRequest(
                                endsAfter = maxOf(from, endsAfter ?: from), startsBefore = to, excludedAuthorUserIds = bar.excludedAuthorIds(source),
                                searchText = committedSearch.ifEmpty { null },
                            )
                            source to app.dataSource(source.host).eventsListing(request, filter?.rellmUserIds(source.host).orEmpty()).events
                        } catch (e: CancellationException) { throw e } catch (e: Exception) { failed += source.host; reasons[source.host] = org.rellm.core.feed.FeedFailure.message(e); source to null }
                    }
                }.awaitAll()
            }
            if (g != generation) return@launch
            val loaded = results.filter { it.second != null }.associate { it.first to it.second!! }
            // A server that failed keeps what it had; a hidden one keeps its events (so its count stays and turning it back on is instant).
            val keep = events.filter { it.source !in loaded.keys && it.source in sources }
            events = (keep + loaded.values.flatten()).distinctBy { it.id }
            failedHosts = failed
            failureReasons = reasons
            loading = false
            wanted.firstOrNull()?.let { app.learn(it.host) }
        }
    }

    fun close() { scope.coroutineContext[Job]?.cancel() }
}
