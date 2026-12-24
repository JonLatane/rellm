package org.rellm.app.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.core.CalendarSpan
import org.rellm.core.feed.Countabilibar
import org.rellm.core.feed.EventCache
import org.rellm.core.feed.TimeSpan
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
import java.time.Duration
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
    private val job = SupervisorJob()
    private val scope = CoroutineScope(job + Dispatchers.Main.immediate)

    private data class CacheKey(val source: FeedSource, val search: String)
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
    /** What the page draws from: the cached events in the range it shows ([recompute]). */
    private var events by mutableStateOf<List<FeedEvent>>(emptyList())
    /** What each server has sent, and how much of time that is all of ([EventCache]): only what isn't in hand is asked for. */
    private val caches = HashMap<CacheKey, EventCache>()
    /** The stretches being asked for now, so stepping back and forth quickly doesn't ask twice. */
    private val pending = HashMap<CacheKey, MutableList<TimeSpan>>()
    private var generation = 0
    /** How each server's cached events were read (`AccountBook.context`). */
    private var contexts: Map<FeedSource, List<String>> = emptyMap()
    /** Bumped when one server starts over, so an answer asked for as someone else is dropped. */
    private val epochs = HashMap<FeedSource, Int>()
    private var revision = 0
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
        caches.clear()
        if (started) reload()
    }

    /** The page is on screen (again): what is missing or has gone stale is asked for, and nothing else. */
    fun ensure() {
        // (`load` drops and asks again for any server now read differently, and only those.)
        if (started && revision != app.contentRevision) reload() else load()
    }

    /** Forgets what was read from each server that is now read differently (or no longer at all), and only that. */
    private fun syncContexts() {
        val now = app.accounts.book.contexts(sources)
        val changed = (contexts.keys + now.keys).filterTo(HashSet()) { contexts[it] != now[it] }
        contexts = now
        if (changed.isEmpty()) return
        for (source in changed) {
            epochs[source] = (epochs[source] ?: 0) + 1
            failedHosts = failedHosts - source.host
            failureReasons = failureReasons - source.host
        }
        caches.keys.removeAll { it.source in changed }
        pending.keys.removeAll { it.source in changed }
    }

    fun chooseLayout(new: EventLayout) {
        if (new == layout) return
        layout = new
        if (remembersLayout) app.prefs.choosePrefersCalendar(new == EventLayout.CALENDAR)
        load()
    }

    fun chooseSpan(new: CalendarSpan) { span = new; anchor = calendar.anchor(anchor, new); load() }
    fun move(by: Int) { anchor = calendar.shifted(anchor, span, by); load() }
    fun today() { anchor = calendar.anchor(LocalDate.now(), span); load() }
    fun show(day: LocalDate, span: CalendarSpan = CalendarSpan.DAY) { this.span = span; anchor = calendar.anchor(day, span); load() }

    fun updateSearch(text: String) { if (text != search) search = text }
    fun commitSearch() {
        val text = search.trim()
        if (text == committedSearch) return
        committedSearch = text
        caches.keys.retainAll { it.search.isEmpty() || it.search == text }
        failedHosts = emptyList()
        failureReasons = emptyMap()
        load()
    }
    fun updateEndsAfter(date: Instant?) { endsAfter = date; load() }
    fun toggleFilter() { hidesStartedOrLong = !hidesStartedOrLong; filterChosen = true }
    /** Checkboxes only change what is shown, at once; a server checked again is asked only for what isn't in hand. */
    fun toggle(source: FeedSource) { bar = bar.toggle(source); load() }
    fun toggle(author: FeedAuthor) { bar = bar.toggle(author) }
    fun setHidden(hidden: Boolean, source: FeedSource) { if (bar.isHidden(source) != hidden) toggle(source) }
    fun setHidden(hidden: Boolean, author: FeedAuthor) { if (bar.isHidden(author) != hidden) toggle(author) }
    fun showAll() { bar = bar.showAll(); load() }
    /** The server's start-up choice for the "started or long" filter, kept once the reader has picked. */
    fun applyFilterDefault(hides: Boolean) { if (!filterChosen) hidesStartedOrLong = hides }
    /** Whether the bar has anything unchecked (the "show all" affordance). */
    val hasHidden: Boolean get() = bar.hasHidden

    /** Something changed (a pull to refresh, an RSVP, something created or deleted): everything is asked for again, what is shown staying up. */
    fun reload() {
        generation++
        job.cancelChildren()
        pending.clear()
        syncContexts()
        caches.replaceAll { _, cache -> cache.expired() }
        revision = app.contentRevision
        failedHosts = emptyList()
        failureReasons = emptyMap()
        load()
    }

    /** What has to be in hand to draw the page: the calendar's page and the ones either side, or what is coming. */
    private fun neededRange(): TimeSpan = if (layout == EventLayout.CALENDAR) {
        TimeSpan(calendar.instants(calendar.shifted(anchor, span, -1), span).first, calendar.instants(calendar.shifted(anchor, span, 1), span).second)
    } else TimeSpan(reference.minusSeconds(86_400), reference.plusSeconds(86_400L * EventLayout.UPCOMING_DAYS))

    /** How much more than is drawn to ask for, so that the next steps need nothing. */
    private fun margin(): Duration = Duration.ofDays(
        if (layout != EventLayout.CALENDAR) 7L else when (span) {
            CalendarSpan.MONTH -> 62L
            CalendarSpan.WEEK -> 28L
            CalendarSpan.DAY -> 14L
        },
    )

    private fun recompute() {
        val range = neededRange()
        val cutoff = endsAfter
        events = sources.flatMap { caches[CacheKey(it, committedSearch)]?.events.orEmpty() }
            // ("Events After" leaves out what had ended by then.)
            .filter { (cutoff == null || it.endsAt > cutoff) && it.endsAt > range.from && it.startsAt < range.until }
            .distinctBy { it.id }
    }

    /** Asks each shown server for what the page needs and isn't in hand. */
    private fun load() {
        if (!started) revision = app.contentRevision
        started = true
        syncContexts()
        val g = generation
        val search = committedSearch
        val need = neededRange()
        val asked = Instant.now()
        // A hidden server isn't asked, but what it already sent stays (so turning it back on is instant).
        val asks = sources.filter { bar.shouldFetch(it) }.mapNotNull { source ->
            val key = CacheKey(source, search)
            val expected = (caches[key] ?: EventCache()).assuming(pending[key].orEmpty(), need, asked)
            val range = expected.rangeToFetch(need, margin(), asked) ?: return@mapNotNull null
            pending.getOrPut(key) { mutableListOf() }.add(range)
            failedHosts = failedHosts - source.host
            failureReasons = failureReasons - source.host
            source to range
        }
        recompute()
        loading = pending.isNotEmpty()
        for ((source, range) in asks) fetch(source, range, search, asked)
    }

    private fun fetch(source: FeedSource, range: TimeSpan, search: String, asked: Instant) {
        val g = generation
        val epoch = epochs[source]
        scope.launch {
            val key = CacheKey(source, search)
            val outcome = try {
                val request = RellmDataSource.EventsRequest(endsAfter = range.from, startsBefore = range.until, searchText = search.ifEmpty { null })
                Result.success(app.dataSource(source.host).eventsListing(request, filter?.rellmUserIds(source.host).orEmpty()))
            } catch (e: CancellationException) { throw e } catch (e: Exception) { Result.failure(e) }
            if (g != generation || epoch != epochs[source]) return@launch
            pending[key]?.remove(range)
            if (pending[key]?.isEmpty() == true) pending.remove(key)
            outcome.onSuccess { answer ->
                caches[key] = (caches[key] ?: EventCache()).merged(answer.events, range, answer.coveredUntil, asked)
                app.learn(source.host)
                // Cut short before what is on screen (which may have moved while this was out).
                val retry = EventCache.visibleRetry(range, answer.coveredUntil, neededRange())
                if (retry != null && retry !in pending[key].orEmpty()) {
                    pending.getOrPut(key) { mutableListOf() }.add(retry)
                    fetch(source, retry, search, Instant.now())
                }
            }.onFailure { e ->
                failedHosts = failedHosts - source.host + source.host
                failureReasons = failureReasons + (source.host to org.rellm.core.feed.FeedFailure.message(e as Exception))
            }
            recompute()
            loading = pending.isNotEmpty()
        }
    }

    fun close() { job.cancel() }
}
