package org.rellm.app.ui

import androidx.compose.runtime.Stable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateList
import androidx.compose.runtime.toMutableStateList
import org.rellm.core.accounts.NotificationTarget
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.content.MediaLink
import org.rellm.core.content.ProfileRef
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import java.net.URI

/** A page pushed over a tab. */
sealed interface Route {
    /** A Rellm post (by its id on `host`'s server). */
    data class Post(val host: String, val id: String) : Route
    /** A Mastodon status or Bluesky post, read from its network. */
    data class Federated(val source: FeedSource, val id: String) : Route
    data class Event(val host: String, val id: String) : Route
    data class Profile(val ref: ProfileRef) : Route
    /** One item of a Rellm server's media library ([MediaLink]). */
    data class Media(val host: String, val id: String) : Route
    data class UserList(val host: String, val userId: String, val kind: UserListKind) : Route
    /** A hashtag or text search over the posts feeds. */
    data class Search(val text: String) : Route
    data object MyMedia : Route
    data object Sessions : Route
    data class EditProfile(val accountId: String) : Route
    /** An admin's editor for one server's configuration. */
    data class ServerSettings(val host: String, val accountId: String) : Route
    /** What anyone may read about a server: the web Server Information page's About, Theme, Settings, Federation and CDN tabs. */
    data class ServerInfo(val host: String) : Route
    data object Settings : Route
}

/** Whether this page is about [account]'s own user (their profile, its editor, their lists of people). */
private fun Route.isPageOf(account: RellmAccount, mainHost: String): Boolean = when (this) {
    is Route.Profile -> ref.isProfileOf(account, mainHost)
    is Route.EditProfile -> accountId == account.id
    is Route.UserList -> userId == account.userId && host.equals(account.host, ignoreCase = true)
    else -> false
}

enum class UserListKind(val title: String) { FOLLOWERS("Followers"), FOLLOWING("Following"), FRIENDS("Friends"), REQUESTS("Follow Requests") }

/** The sheets over the app. */
enum class Panel { ACCOUNTS, MESSAGES, STARRED, CREATE }

/** What each tab, panel and pushed page can ask of the app. Provided once at the root. */
@Stable
class Nav(val tabCount: () -> Int) {
    var selectedTab by mutableIntStateOf(0)
    private val stacks = HashMap<Int, SnapshotStateList<Route>>()
    private var shownPanel by mutableStateOf<Panel?>(null)
    var panel: Panel?
        get() = shownPanel
        // Leaving Messages gives up on a tapped notification still waiting there, so it can't take over a later visit.
        set(value) { if (value != Panel.MESSAGES) messagesTarget = null; shownPanel = value }
    /** What the create sheet opens for (read once by the sheet). */
    var composer by mutableStateOf<ComposerRequest?>(null)
    /** Set to open a link outside the app (the root turns it into a Custom Tab). */
    var externalLink by mutableStateOf<String?>(null)

    /** A page to open in the reader's own browser app (never a Custom Tab): where a password is typed, the address bar and the password manager are theirs. */
    var browserLink by mutableStateOf<String?>(null)
    /** Takes a web address into the in-app browser (the shell sets it; `false` while the browser is off). */
    var browse: ((String) -> Boolean)? = null

    /** A web address out of a post or profile: the in-app browser when it is on, else the reader's own. ("Open in Browser" buttons set [externalLink].) */
    fun openWeb(url: String) { if (browse?.invoke(url) != true) externalLink = url }

    var mainHost: String = ""
    /** Hosts of the reader's own Rellm accounts: a link to Messages is only taken from the main server or one of these. */
    var accountHosts: Set<String> = emptySet()
    /** Every Rellm server the reader has: a link to a media item is only taken for one of these. */
    var serverHosts: Set<String> = emptySet()
    /** What the page under the app bar pins beneath it (the Countabilibar); see [TopBarAccessory]. */
    var accessory by mutableStateOf<Pair<Any, @Composable () -> Unit>?>(null)
        private set
    /** How far the page under the bar has been scrolled (the bar eases its color once it has), and where the bar ends, for the panels that drop from it. */
    var scrolledPx by mutableFloatStateOf(0f)
    var barBottomPx by mutableIntStateOf(0)
    var onSearchRequested: ((String) -> Unit)? = null
    /** Takes a link to one of the server's top-level pages as a tab (the shell sets it; `true` when it was one, see `TabLinks`). */
    var tabLink: ((String) -> Boolean)? = null

    fun claimAccessory(token: Any, content: @Composable () -> Unit) { accessory = token to content }
    fun releaseAccessory(token: Any) { if (accessory?.first === token) accessory = null }

    fun stack(tab: Int): SnapshotStateList<Route> = stacks.getOrPut(tab) { emptyList<Route>().toMutableStateList() }

    val current: SnapshotStateList<Route> get() = stack(selectedTab)

    /** A page in a tab's stack: the stack itself (which moves with its tab, see [tabsChanged]) and how many pages deep. */
    class Page(val stack: SnapshotStateList<Route>, val depth: Int)

    private class Overlay(val page: Page, val state: Any)

    /**
     * What a page has laid over itself and wants back when the reader returns to it (the calendar's event preview, what a linked media
     * item's page has read): a page leaves the
     * composition while another is pushed over it, so this is kept here, and goes when its page is popped.
     */
    private val overlays = mutableStateListOf<Overlay>()

    /** The page on screen. */
    fun page(): Page = current.let { Page(it, it.size) }

    fun isOnScreen(page: Page): Boolean = page.stack === current && page.depth == current.size

    fun overlay(page: Page): Any? = overlays.firstOrNull { it.page.stack === page.stack && it.page.depth == page.depth }?.state

    fun setOverlay(page: Page, state: Any?) {
        overlays.removeAll { it.page.stack === page.stack && it.page.depth == page.depth }
        if (state != null) overlays.add(Overlay(page, state))
    }

    /** The pages deeper than [depth] in [stack] are closed, and what was laid over them with them. */
    private fun dropOverlays(stack: SnapshotStateList<Route>, depth: Int) { overlays.removeAll { it.page.stack === stack && it.page.depth > depth } }

    fun push(route: Route) {
        panel = null
        val stack = current
        // A page that is already on top isn't pushed again (a link to the post being read).
        if (stack.lastOrNull() != route) stack.add(route)
    }

    /** Told of each page that leaves the stack (the root ends a video that was playing inline in it). */
    var onPageClosed: ((Route) -> Unit)? = null

    fun pop(): Boolean {
        if (current.isEmpty()) return false
        val closed = current.removeAt(current.lastIndex)
        dropOverlays(current, current.size)
        onPageClosed?.invoke(closed)
        return true
    }

    /**
     * The tab bar changed (a dynamic tab was added, moved or dropped, or the server's own navigation changed): the pushed pages and the
     * selection are kept by position, so they follow their tab by id ([org.rellm.core.TabLinks.carryOver]) -- else a tab would show
     * another's pages. A dropped tab's pages are closed, and if the selected tab went the selection falls back to Home.
     */
    fun tabsChanged(old: List<String>, new: List<String>) {
        if (old == new) return
        val carried = org.rellm.core.TabLinks.carryOver(old, new)
        val kept = HashMap<Int, SnapshotStateList<Route>>()
        stacks.forEach { (index, stack) ->
            val target = carried.getOrNull(index) ?: -1
            if (target >= 0) {
                kept[target] = stack
            } else {
                overlays.removeAll { it.page.stack === stack }
                stack.toList().forEach { onPageClosed?.invoke(it) }
            }
        }
        stacks.clear()
        stacks.putAll(kept)
        selectedTab = carried.getOrNull(selectedTab)?.takeIf { it >= 0 } ?: 0
    }

    /**
     * [account]'s user was deleted: in every tab, the first page that is theirs is closed with every page opened from it, so the reader is where
     * they would have gone back to from the profile -- or on Home, when the selected tab is itself the profile ([isTheirTab]).
     */
    fun leavePagesOfDeleted(account: RellmAccount, isTheirTab: (Int) -> Boolean) {
        for ((tab, stack) in stacks.toList()) {
            // (A tab that is their profile is itself the first page that is theirs: everything over it goes.)
            val first = if (isTheirTab(tab)) 0 else stack.indexOfFirst { it.isPageOf(account, mainHost) }
            if (first < 0) continue
            val closed = stack.drop(first).reversed()
            stack.removeRange(first, stack.size)
            dropOverlays(stack, first)
            closed.forEach { onPageClosed?.invoke(it) }
        }
        if (isTheirTab(selectedTab)) selectedTab = 0
    }

    /** Closes every page pushed over [tab]'s first one. */
    fun clearStack(tab: Int) { val closed = stack(tab).toList(); stack(tab).clear(); dropOverlays(stack(tab), 0); closed.forEach { onPageClosed?.invoke(it) } }

    fun select(tab: Int) {
        if (tab == selectedTab) clearStack(tab) else selectedTab = tab
        panel = null
    }

    fun open(panel: Panel) { this.panel = panel }

    /**
     * Opens the create sheet for a post, an event, or a message to someone. If the sheet is open with a draft in it (a share arriving while someone
     * writes), the request waits in [waitingCompose] for them to replace the draft or keep it.
     */
    fun compose(request: ComposerRequest) {
        if (panel == Panel.CREATE && composerDirty) { waitingCompose = request; return }
        startComposing(request)
    }

    private fun startComposing(request: ComposerRequest) { waitingCompose = null; composerDirty = false; composer = request; composeCount++; panel = Panel.CREATE }

    /** How many times the sheet was started: it starts afresh for each request, even one that arrives while it is already open (a share). */
    var composeCount by mutableIntStateOf(0)
        private set

    /** Whether the open create sheet holds something the reader wrote or picked (it says so as they edit). */
    var composerDirty by mutableStateOf(false)

    /** A request that arrived while the sheet held a draft: [replaceDraft] starts it, [keepDraft] drops it. */
    var waitingCompose by mutableStateOf<ComposerRequest?>(null)
        private set
    fun replaceDraft() { waitingCompose?.let(::startComposing) }
    fun keepDraft() { waitingCompose = null }
    fun closePanel() { panel = null }

    /** Opens a link: a Rellm page, post, event, media item or profile in the app, anything else in the browser. */
    fun openLink(url: String) {
        // A page the app has a tab for (or can add one for) comes first: a server's own tab path (`/gigs`) is a page, never a profile.
        if (tabLink?.invoke(url) == true) return
        val route = MediaLink.parse(url, serverHosts + mainHost)?.let { Route.Media(it.host, it.id) } ?: AppRoutes.parse(url, mainHost)
        when {
            route != null -> push(route)
            // A link to Messages (a push notification's tap): the Messages panel, which shows every account's conversations.
            AppRoutes.isMessagesLink(url, setOf(mainHost) + accountHosts) -> open(Panel.MESSAGES)
            else -> openWeb(url)
        }
    }

    /** The conversation a tapped notification asked for, until the Messages panel has taken it. */
    var messagesTarget by mutableStateOf<NotificationTarget?>(null)

    /** Whether that conversation opens the panel over the page the reader was on (back then returns there), rather than in a panel already open. */
    var messagesTargetOpensPanel = false
        private set

    /** A tapped notification's link: the Messages panel on the conversation it names, else the link as any other. */
    fun openNotification(url: String) {
        val target = NotificationTarget.parse(url) ?: return openLink(url)
        messagesTargetOpensPanel = panel != Panel.MESSAGES || (messagesTarget != null && messagesTargetOpensPanel)
        messagesTarget = target
        open(Panel.MESSAGES)
    }

    fun openProfile(ref: ProfileRef, mainHost: String) {
        push(Route.Profile(if (ref is ProfileRef.Rellm && ref.host == null) ref.copy(host = mainHost) else ref))
    }
}

val LocalNav = compositionLocalOf<Nav> { error("no Nav") }

/** Turns a link into a page inside the app, when it is a Rellm address (`/post/id`, `/event/id`, `/username`). */
object AppRoutes {
    private val reserved = setOf(
        "", "posts", "events", "people", "about", "market", "media", "video", "videos", "audio", "images", "sessions", "messages", "starred", "calendar.ics", "rss.xml", "atom.xml",
        "post", "event", "user", "group", "auth", "settings", "login", "create", "search", "docs",
    )

    /**
     * A plain `https://<host>/messages` on a server the reader has: the Messages panel needs no host -- it lists every account's
     * conversations -- but a link that selects something in it (`?messaging_group=...`, `#message-...`) is the browser's, since the
     * app can't show that selection (the iOS app's rule, and its app-site association's). A link from anywhere else is an ordinary
     * web address, not ours to take.
     */
    fun isMessagesLink(raw: String, knownHosts: Set<String>): Boolean {
        val uri = runCatching { URI(raw.trim()) }.getOrNull() ?: return false
        val host = uri.host?.lowercase()?.removePrefix("www.") ?: return false
        return uri.scheme == "https" && host in knownHosts.map { it.lowercase().removePrefix("www.") } &&
            (uri.path ?: "").trimEnd('/') == "/messages" && uri.rawQuery == null && uri.rawFragment == null
    }

    fun parse(raw: String, mainHost: String, knownHosts: Set<String> = setOf(mainHost)): Route? {
        val uri = runCatching { URI(raw.trim()) }.getOrNull() ?: return null
        val host = (uri.host ?: if (raw.startsWith("/")) mainHost else return null).lowercase().removePrefix("www.")
        if (host !in knownHosts) return null
        val segments = (uri.path ?: "").split("/").filter { it.isNotEmpty() }
        return when {
            segments.size == 2 && segments[0] == "post" -> postRoute(segments[1], host)
            segments.size == 2 && segments[0] == "event" -> Route.Event(host, segments[1])
            segments.size == 1 && segments[0] !in reserved && !segments[0].startsWith("~") && !segments[0].contains('@') && !segments[0].contains(':') ->
                Route.Profile(ProfileRef.Rellm(segments[0], host))
            else -> null
        }
    }

    /** `/post/<did>~<rkey>@bluesky` and `/post/<id>@mastodon:<instance>` address a federated post. */
    private fun postRoute(id: String, host: String): Route {
        if (id.endsWith("@bluesky") && '~' in id) {
            val body = id.removeSuffix("@bluesky")
            val did = body.substringBefore('~')
            val rkey = body.substringAfter('~')
            return Route.Federated(FeedSource.BLUESKY, "at://$did/app.bsky.feed.post/$rkey")
        }
        val m = Regex("^(\\d+)@mastodon:([A-Za-z0-9.-]+)$").find(id)
        if (m != null) return Route.Federated(FeedSource(SourceKind.MASTODON, m.groupValues[2].lowercase()), m.groupValues[1])
        return Route.Post(host, id)
    }
}

/**
 * Pins [content] under the app bar for as long as the calling page is on screen (the Countabilibar, which the iOS app keeps in its top bar so it
 * doesn't scroll away). The newest page to ask wins, and a page only ever clears its own.
 */
@Composable
fun TopBarAccessory(content: @Composable () -> Unit) {
    val nav = LocalNav.current
    val latest by rememberUpdatedState(content)
    DisposableEffect(nav) {
        val token = Any()
        nav.claimAccessory(token) { latest() }
        onDispose { nav.releaseAccessory(token) }
    }
}
