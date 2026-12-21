package org.rellm.core

import java.net.URI

/**
 * Where a link to one of a server's top-level pages leads in the app's tabs (`https://bullcity.social/audio`, `/videos`, `/events`, ...).
 *
 * A link to a page the server's navigation has no tab for -- `/audio` on a site with no Audio tab -- gets a *dynamic* tab of its own,
 * named after the address (`/audio` is "Audio", `/videos` is "Videos"), that stays for the session. The iOS app does the same
 * (`TabLink` in `RellmCore`), and the web app shows such a page in its nav while it is open (`UI.CustomNav.dynamicTabFor`).
 */
object TabLinks {
    /** How many dynamic tabs the bar holds: opening another drops the oldest, so a reader who follows many links isn't left with a crowded bar. */
    const val MAX_DYNAMIC_TABS = 3

    sealed interface Resolution {
        /** The Home tab (`/`). */
        data object Home : Resolution

        /** A tab the server already has: by the page it shows or by its own address (a custom path, a pinned post, a profile). */
        data class Existing(val tab: NavigationTab) : Resolution

        /** No tab of the server's leads there: [tab] is the one to add. */
        data class Dynamic(val tab: NavigationTab) : Resolution
    }

    /** The addresses of the pages the app has a screen for (the web app's reserved paths); `/videos` is `/video`'s alias, as on the web. */
    private val pages: Map<String, PredefinedPage> = mapOf(
        "home" to PredefinedPage.HOME,
        "events" to PredefinedPage.EVENTS,
        "posts" to PredefinedPage.POSTS,
        "people" to PredefinedPage.PEOPLE,
        "about" to PredefinedPage.ABOUT,
        "market" to PredefinedPage.MARKET,
        "media" to PredefinedPage.MEDIA,
        "video" to PredefinedPage.VIDEO,
        "videos" to PredefinedPage.VIDEO,
        "audio" to PredefinedPage.AUDIO,
        "images" to PredefinedPage.IMAGES,
    )

    /**
     * What [raw] leads to, when it is a single-segment address (or the root) on one of [knownHosts] -- a link to any other host, a deeper
     * path (`/post/<id>`) or an address that is neither one of the server's tabs nor one of the app's pages is not ours (`null`). So is one
     * with a query or fragment (`/events?display=calendar`, `/posts?search_text=...`): that selects something in the page which a tab
     * can't restore, so the link keeps going to the browser, which can show it.
     *
     * The caller passes the hosts whose navigation [tabs] *is* -- the app's own server: the tabs are that server's, so a link to another
     * server's `/events` must not select them (it would show this server's events under another server's address).
     */
    fun resolve(raw: String, mainHost: String, knownHosts: Set<String>, tabs: NavigationTabs): Resolution? {
        val text = raw.trim()
        val uri = runCatching { URI(text) }.getOrNull() ?: return null
        if (uri.scheme != null && uri.scheme != "https" && uri.scheme != "http") return null
        if (!uri.rawQuery.isNullOrEmpty() || !uri.rawFragment.isNullOrEmpty()) return null
        val host = (uri.host ?: if (text.startsWith("/")) mainHost else return null).lowercase().removePrefix("www.")
        if (host !in knownHosts.map { it.lowercase().removePrefix("www.") }) return null
        val segments = (uri.path ?: "").split("/").filter { it.isNotEmpty() }
        if (segments.size > 1) return null
        val segment = segments.firstOrNull()?.lowercase() ?: return Resolution.Home

        // The server's own tab at that address comes first: a custom path (`/gigs` for Events), a pinned post's, a profile's.
        tabs.effectiveTabs.firstOrNull { it.webPath.lowercase() == "/$segment" }?.let { return Resolution.Existing(it) }
        val page = pages[segment] ?: return null
        if (page == PredefinedPage.HOME) return Resolution.Home
        tabs.effectiveTabs.firstOrNull { (it.target as? NavigationTab.Target.Page)?.page == page }?.let { return Resolution.Existing(it) }
        return Resolution.Dynamic(NavigationTab(NavigationTab.Target.Page(page), segment, title = title(segment)))
    }

    /** A tab's name from its address: the last segment, `-` and `_` as spaces, each word capitalized (`audio` is "Audio", `live-music` is "Live Music"). */
    fun title(path: String): String {
        val words = path.split("/").lastOrNull { it.isNotEmpty() }.orEmpty()
            .split('-', '_').filter { it.isNotEmpty() }
        if (words.isEmpty()) return "Page"
        return words.joinToString(" ") { word -> word.replaceFirstChar { it.uppercase() } }
    }

    /**
     * [existing] with [tab] added last (moved there if it already was, or if another address of the same page was -- `/video` and `/videos`
     * are one page, so one tab, named after the address asked for last), at most [limit] of them: the oldest go first.
     */
    fun adding(tab: NavigationTab, to: List<NavigationTab>, limit: Int = MAX_DYNAMIC_TABS): List<NavigationTab> =
        (to.filter { it.id != tab.id && !(tab.target is NavigationTab.Target.Page && it.target == tab.target) } + tab).takeLast(limit)

    /**
     * Where each tab of the bar [old] (by id) is in the bar [new], or -1 if it is gone: what keeps a tab's pushed pages and the selection with
     * the tab when a dynamic one is added, moved or dropped, or the server's own navigation changes -- both are kept by position.
     */
    fun carryOver(old: List<String>, new: List<String>): List<Int> = old.map { new.indexOf(it) }

    /** The dynamic tabs [tabs] doesn't now cover: once the server adds a tab for a page, the server's own takes over. */
    fun stillNeeded(dynamic: List<NavigationTab>, tabs: NavigationTabs): List<NavigationTab> {
        val own = tabs.effectiveTabs
        return dynamic.filter { tab ->
            val page = (tab.target as? NavigationTab.Target.Page)?.page
            own.none { it.id == tab.id || (page != null && (it.target as? NavigationTab.Target.Page)?.page == page) }
        }
    }
}
