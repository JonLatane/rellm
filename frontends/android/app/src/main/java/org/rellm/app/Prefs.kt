package org.rellm.app

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.rellm.core.FeedMode
import org.rellm.core.content.EmbedNetwork

/** The reader's own settings on this device (the Accounts panel's Settings and Debug tabs, and the Events layout memory). */
class Prefs(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("settings", Context.MODE_PRIVATE)

    /** The Events tab and Home's strip open as the calendar unless the reader last switched *out* of it. */
    var prefersCalendar by mutableStateOf(prefs.getBoolean("prefersCalendar", true))
        private set

    /**
     * "Group Crowded Events" (starts on; the layers button beside the Events filter): the calendar's week and day views fold events at about the same time -- and, on a crowded day,
     * those starting in the same stretch -- into one "N events" block that opens all of them (`timeGridDay(groupingAbove = ...)`).
     */
    var groupsCrowdedEvents by mutableStateOf(prefs.getBoolean("groupsCrowdedEvents", true))
        private set

    /** The reader's own default for the Posts feed, over the server's (null: follow the server). */
    var defaultFeed by mutableStateOf(prefs.getString("defaultFeed", null)?.let { name -> FeedMode.entries.firstOrNull { it.name == name } })
        private set

    var disabledEmbeds by mutableStateOf(prefs.getStringSet("disabledEmbeds", emptySet())!!.mapNotNull { n -> EmbedNetwork.entries.firstOrNull { it.name == n } }.toSet())
        private set

    /** "Push Notifications": whether this device is registered with the servers of the accounts that are switched on (starts on; the system still asks permission). */
    var pushEnabled by mutableStateOf(prefs.getBoolean("pushEnabled", true))
        private set

    fun choosePushEnabled(value: Boolean) { pushEnabled = value; prefs.edit().putBoolean("pushEnabled", value).apply() }

    /**
     * Debug: "Sign in Via Webview" (starts off). On, the sign-in form also offers to sign in through the server's own web page inside the app
     * (a tab of the Accounts panel) -- which the app can then watch -- besides "Sign in from <server>", which uses the reader's own browser.
     * Kept on the device, like the other settings, since the Debug tab only shows once an admin account is signed in.
     */
    var signInViaWebView by mutableStateOf(prefs.getBoolean("signInViaWebView", false))
        private set

    fun chooseSignInViaWebView(value: Boolean) { signInViaWebView = value; prefs.edit().putBoolean("signInViaWebView", value).apply() }

    /**
     * Debug "Demo Accounts" (starts off): the next launch uses the made-up accounts of `DemoAccounts` in place of the Keystore's (`AppModel`
     * reads it when it is created, since the account book is chosen once per process -- so a change applies when the app is next started).
     * Kept on the device, unlike the other Debug switches.
     */
    var demoAccounts by mutableStateOf(prefs.getBoolean("demoAccounts", false))
        private set

    fun chooseDemoAccounts(value: Boolean) { demoAccounts = value; prefs.edit().putBoolean("demoAccounts", value).apply() }

    /** "In-App Browser" (starts off): links open in the app's own browser, a page after the last tab. */
    var inAppBrowser by mutableStateOf(prefs.getBoolean("inAppBrowser", false))
        private set

    fun chooseInAppBrowser(value: Boolean) { inAppBrowser = value; prefs.edit().putBoolean("inAppBrowser", value).apply() }

    /** "In-App Browser History of Closed Tabs" (starts off): kept, a closed tab's pages stay in the browser's History. */
    var keepsClosedTabHistory by mutableStateOf(prefs.getBoolean("closedTabHistory", false))
        private set

    fun chooseKeepsClosedTabHistory(value: Boolean) { keepsClosedTabHistory = value; prefs.edit().putBoolean("closedTabHistory", value).apply() }

    /** The browser's tabs and history (`BrowserSession`), as saved. */
    var browserSession: String?
        get() = prefs.getString("browserSession", null)
        set(value) { prefs.edit().putString("browserSession", value).apply() }

    // Debug switches last for the session only, as on the web.
    var showFeaturedPosts by mutableStateOf(false)
    var showSensitiveMedia by mutableStateOf(false)
    /** "Sign into other hosts with username/password": the add-account form offers a password or code for any server, not only the app's own. */
    var passwordSignInOnOtherHosts by mutableStateOf(false)

    /** Whether Home's pinned posts are folded away. */
    var homePinnedCollapsed by mutableStateOf(prefs.getBoolean("homePinnedCollapsed", false))
        private set

    /** Whether the wide layout's sidebar is open (names beside its icons) or folded to the icons; the choice is remembered, as on iOS. */
    var sidebarExpanded by mutableStateOf(prefs.getBoolean("sidebarExpanded", true))
        private set

    fun chooseSidebarExpanded(value: Boolean) { sidebarExpanded = value; prefs.edit().putBoolean("sidebarExpanded", value).apply() }

    fun chooseHomePinnedCollapsed(value: Boolean) { homePinnedCollapsed = value; prefs.edit().putBoolean("homePinnedCollapsed", value).apply() }

    fun chooseGroupsCrowdedEvents(value: Boolean) { groupsCrowdedEvents = value; prefs.edit().putBoolean("groupsCrowdedEvents", value).apply() }

    fun choosePrefersCalendar(value: Boolean) { prefersCalendar = value; prefs.edit().putBoolean("prefersCalendar", value).apply() }

    fun chooseDefaultFeed(mode: FeedMode?) {
        defaultFeed = mode
        prefs.edit().apply { if (mode == null) remove("defaultFeed") else putString("defaultFeed", mode.name) }.apply()
    }

    fun setEmbedEnabled(network: EmbedNetwork, enabled: Boolean) {
        disabledEmbeds = if (enabled) disabledEmbeds - network else disabledEmbeds + network
        prefs.edit().putStringSet("disabledEmbeds", disabledEmbeds.map { it.name }.toSet()).apply()
    }

    /** Where each video was left (nothing leaves the device): `VideoPositions` in the core, saved as one string. */
    private val positions = org.rellm.core.feed.VideoPositions.decode(prefs.getString("videoPositions", null))

    /** Where `id` was left, in milliseconds (0: from the start -- never watched, left in its first seconds, or watched to the end). */
    fun videoPosition(id: String): Long = positions.position(id) ?: 0L

    fun setVideoPosition(id: String, millis: Long, durationMs: Long? = null) {
        positions.set(id, millis, durationMs, System.currentTimeMillis())
        prefs.edit().putString("videoPositions", positions.encode()).apply()
    }
}
