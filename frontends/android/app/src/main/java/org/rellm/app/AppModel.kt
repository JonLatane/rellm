package org.rellm.app

import android.content.Context
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.protobuf.Empty
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.Json
import org.rellm.core.RellmRpc
import org.rellm.core.RellmServerClient
import org.rellm.core.DestinationPolicy
import org.rellm.core.DestinationTrust
import org.rellm.core.NavigationTab
import org.rellm.core.ServerBranding
import org.rellm.core.TabLinks
import org.rellm.core.ServerEndpoint
import org.rellm.core.HttpTransport
import org.rellm.core.OkHttpTransport
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.accounts.SecretStore
import org.rellm.core.federation.BlueskyApi
import org.rellm.core.federation.MastodonApi
import org.rellm.core.feed.FeedLoader
import org.rellm.core.feed.MediaItem
import org.rellm.core.feed.MediaTokens
import org.rellm.core.feed.RellmDataSource
import java.io.File

/**
 * The app's one shared model: which server this build is for, that server's branding (read at launch, cached), the account book,
 * and what other servers look like (for cards themed by the server their item is from).
 */
class AppModel(
    context: Context, private val transport: HttpTransport = OkHttpTransport(),
    /** Where the accounts are kept (null: the Keystore, or memory for the made-up ones). The UI tests bring their own. */
    store: SecretStore? = null,
) {
    val appContext: Context = context.applicationContext
    val endpoint: ServerEndpoint = ServerEndpoint(BuildConfig.SERVER_HOST) ?: ServerEndpoint("rellm.org")!!
    val appName: String = BuildConfig.APP_NAME
    val prefs = Prefs(appContext)
    val browser by lazy { org.rellm.app.ui.BrowserModel(prefs) }
    val stars = Stars(appContext)
    val starredModel: org.rellm.app.ui.StarredModel by lazy { org.rellm.app.ui.StarredModel(this) }

    /** What media is uploaded and fetched for sharing with (null: a client of their own; the UI tests bring theirs). */
    var fileClient: okhttp3.OkHttpClient? = null
    val rpc = RellmRpc(transport)
    val serverClient = RellmServerClient(transport)
    /** The made-up accounts are in use (the Play Store images job's, or the Debug tab's, see [DemoMode]): nothing is sent for them, the panel says so. */
    val demo: Boolean = DemoMode.requested(appContext, prefs)
    /** This run is on them because of the Debug tab's setting: the tab stays, since the made-up accounts are nobody's admin and it turns them off. */
    val demoFromSetting: Boolean = prefs.demoAccounts
    val accounts =
        if (demo) AccountService(org.rellm.core.accounts.DemoAccounts.store(endpoint.host), rpc, deviceName = null, isDemo = true)
        else AccountService(store ?: KeystoreSecretStore(appContext), rpc, MastodonApi(transport), BlueskyApi(transport), deviceName = null, pendingStore = KeystoreSecretStore(appContext, "mastodon_pending"), browserPendingStore = KeystoreSecretStore(appContext, "browser_signin_pending"))
    val loader = FeedLoader(accounts, rpc, endpoint.host)
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    /** Push notifications (Firebase): this device's registration with the servers of the accounts that are on. */
    val push = org.rellm.app.push.PushCenter(appContext, accounts, prefs, scope)
    /** The one open video: in a post, the viewer, the mini player or the system's Picture in Picture window. */
    val video = org.rellm.app.media.VideoCenter(appContext, prefs, scope)
    /** The one queue, audio and video, and what plays it. */
    val playback = org.rellm.app.media.PlaybackCenter(appContext, prefs, video)

    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val cacheDir = File(appContext.filesDir, "branding").also { it.mkdirs() }

    enum class Phase { SPLASH, READY }

    var phase by mutableStateOf(Phase.SPLASH)
        private set
    /** Bumped when something is created, edited or deleted here, so lists that cache what they read ask again. */
    var contentRevision by mutableStateOf(0)
        private set

    fun contentChanged() { contentRevision += 1 }

    private val _branding = MutableStateFlow(loadCached(endpoint.host) ?: ServerBranding.FALLBACK)
    val branding: StateFlow<ServerBranding> = _branding.asStateFlow()
    private val hadCachedBranding = loadCached(endpoint.host) != null

    /** Branding of every other server the app has met (a Rellm server's items wear its own colors). */
    private val _others = MutableStateFlow<Map<String, ServerBranding>>(emptyMap())
    val otherBrandings: StateFlow<Map<String, ServerBranding>> = _others.asStateFlow()
    private val asked = HashSet<String>()
    private val askedLock = Mutex()

    /** Page state (loaded feeds, scroll positions) that outlives the screen leaving composition, by key. */
    private val pageState = HashMap<String, Any>()

    @Suppress("UNCHECKED_CAST")
    fun <T : Any> pageModel(key: String, create: () -> T): T = synchronized(pageState) { pageState.getOrPut(key, create) as T }

    fun dropPageModels(prefix: String) = synchronized(pageState) { pageState.keys.removeAll { it.startsWith(prefix) } }

    /** The four counts on the top bar: unread messages, tags to answer, unread notes on the reader's subscriptions, and (admins) on any. */
    data class Badges(val messages: Int = 0, val tags: Int = 0, val notes: Int = 0, val adminNotes: Int = 0, val starsHere: Int = 0, val starsServer: Int = 0, val starsServerMore: Boolean = false, val starsLoading: Boolean = false)
    val badges = MutableStateFlow(Badges())
    /** Whether the inbox has been read at least once (until then the Messages button shows a spinner). */
    val inboxLoadedFlow = MutableStateFlow(false)

    private var started = false
    private var startupRefresh: kotlinx.coroutines.Job? = null
    private var refreshing = false
    private var lastRefresh = 0L

    fun brandingOf(host: String): ServerBranding? = if (host == endpoint.host) _branding.value else _others.value[host]

    // Media tokens: a Rellm server's private media is fetched with the reader's access token in the URL.
    private var mediaTokens by mutableStateOf(MediaTokens())

    /** Set when audio starts: the media notification (and its lock-screen controls) needs the notification permission on Android 13+, which the activity asks for. */
    val wantsNotificationPermission = MutableStateFlow(false)

    fun authorize(url: String): String = mediaTokens.shared.authorize(url)

    /** One of [item]'s own addresses, as the account it was listed with. */
    fun authorize(item: MediaItem, url: String): String = mediaTokens.authorize(url, item.accountId)

    init {
        // One thing plays at a time; both players ask for the tokens as they open (and again when a token has run out).
        playback.willStartAudio = { wantsNotificationPermission.value = true }
        video.authorizer = ::authorize
        video.streamsVideo = { host -> (if (host == endpoint.host) _branding.value else _others.value[host])?.streamsVideo == true }
        playback.authorizer = ::authorize
    }

    /** The accounts media is opened as: those that are on, and any whose files are queued (switched off since, but still signed in). */
    private fun mediaAccounts(): List<org.rellm.core.accounts.RellmAccount> {
        val queued = playback.queue.accountIds
        return accounts.book.rellm.filter { !it.needsPassword && (it.enabled || it.id in queued) }
    }

    private var mediaGeneration = 0

    /** What [mediaTokens] was made of. */
    private var publishedTokens = emptyList<MediaTokens.Token>()

    private fun refreshMediaTokens(): kotlinx.coroutines.Job {
        // Each call supersedes the ones before it: a slow older refresh that finishes after a sign-out or an account switch must not
        // put the old credentials back (media URLs carry the token), so only the newest result is published, and only for accounts
        // that are still signed in, and as on or off as they were, when it lands.
        val generation = ++mediaGeneration
        return scope.launch {
            val tokens = ArrayList<MediaTokens.Token>()
            for (account in mediaAccounts()) {
                if (generation != mediaGeneration) return@launch
                // A refresh that fails for a reason that may pass keeps the token there is until it runs out: what is queued was given it.
                // (A session that is over has none in the book, and is left out below.)
                val token = runCatching { accounts.accessToken(account.id) }.getOrNull() ?: accounts.book.rellm.firstOrNull { it.id == account.id }
                    ?.takeIf { (it.accessTokenExpiresAt ?: 0L) > System.currentTimeMillis() }?.accessToken
                token?.let { tokens += MediaTokens.Token(account.id, account.host, it, account.enabled) }
            }
            if (generation != mediaGeneration) return@launch
            val live = mediaAccounts().associate { it.id to it.enabled }
            val current = tokens.filter { live[it.accountId] == it.active }
            if (current == publishedTokens) return@launch
            publishedTokens = current
            mediaTokens = MediaTokens.of(current)
            playback.tokensChanged()
        }
    }

    // Launch

    fun start() {
        if (started) return
        started = true
        scope.launch {
            val minimum = launch { delay(MINIMUM_SPLASH_MS) }
            val first = launch { refresh() }
            startupRefresh = first
            if (!hadCachedBranding) {
                // First launch on this device: give the server a moment, so even the first screen is branded.
                kotlinx.coroutines.withTimeoutOrNull(FIRST_LAUNCH_PATIENCE_MS) { first.join() }
            }
            minimum.join()
            phase = Phase.READY
        }
    }

    /** Reads the server's branding again now (after an admin saved its settings). */
    fun refreshNow() {
        if (phase == Phase.READY) scope.launch { refresh() }
    }

    /**
     * Renews sessions that have gone unused (`AccountService.keepSessionsAlive`). In the model's own scope: leaving the app mustn't cancel a
     * refresh whose rotated token is on its way back.
     */
    fun keepSessionsAlive() {
        scope.launch { accounts.keepSessionsAlive() }
    }

    fun refreshIfStale() {
        if (phase != Phase.READY || System.currentTimeMillis() - lastRefresh < STALE_MS) return
        scope.launch { refresh() }
    }

    private suspend fun refresh() {
        if (refreshing) return
        refreshing = true
        try {
            val fresh = fetchBranding(endpoint)
            lastRefresh = System.currentTimeMillis()
            save(endpoint.host, fresh)
            _branding.value = fresh
            importFederation(fresh)
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            // Offline or the server is having a moment: keep what we have (cache or defaults) and try again when the app is foregrounded.
            // Only the kind of failure is logged: a message can carry the failing URL.
            Log.w(TAG, "branding refresh failed: ${e.javaClass.simpleName}")
            importFederation(_branding.value)
        } finally {
            refreshing = false
        }
    }

    private suspend fun fetchBranding(on: ServerEndpoint): ServerBranding =
        rpc.call("GetServerConfiguration", Empty.getDefaultInstance(), on, null) { ServerBranding.decode(it) }

    private fun importFederation(branding: ServerBranding) {
        if (demo) return // (the demo book is complete as it is)
        accounts.update { it.applying(branding.federation, endpoint.host) }
    }

    /** Learns what another server looks like (its colors and name), once per host. */
    fun learn(host: String) {
        // A server that is only *named* (a profile's link) and isn't a public address or one the reader approved is never asked.
        if (host == endpoint.host || !mayContact(host)) return
        scope.launch {
            askedLock.withLock { if (!asked.add(host)) return@launch }
            val on = ServerEndpoint(host) ?: return@launch
            val cached = loadCached(host)
            if (cached != null) _others.update { it + (host to cached) }
            try {
                val fresh = fetchBranding(on)
                save(host, fresh)
                _others.update { it + (host to fresh) }
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                askedLock.withLock { asked.remove(host) }
            }
        }
    }

    /** Servers that didn't answer the last time they were asked (their chip says "Disconnected"). */
    val unreachable = MutableStateFlow<Set<String>>(emptySet())
    private val brandingAskedAt = HashMap<String, Long>()
    private val brandingRequests = HashMap<String, kotlinx.coroutines.Job>()

    /**
     * Asks the servers that haven't been asked lately (`force`: all of them now -- a "Reconnect") and waits for their answers. The
     * requests belong to the model, not the caller: a caller that is cancelled doesn't stop them, and the next one joins them. For
     * the app's own server it waits for the launch's refresh.
     */
    suspend fun refreshBrandings(hosts: List<String>, force: Boolean = false) {
        hosts.distinct().mapNotNull { host -> brandingRequest(host, force) }.forEach { it.join() }
    }

    /** The request that will say what `host` is, or null when there is nothing to wait for. */
    private fun brandingRequest(host: String, force: Boolean): kotlinx.coroutines.Job? {
        if (host == endpoint.host) return startupRefresh
        brandingRequests[host]?.takeIf { it.isActive }?.let { return it }
        val last = brandingAskedAt[host]
        if (!force && last != null && System.currentTimeMillis() - last < STALE_MS) return null
        val on = ServerEndpoint(host) ?: return null
        brandingAskedAt[host] = System.currentTimeMillis()
        return scope.launch {
            try {
                val fresh = fetchBranding(on)
                save(host, fresh)
                _others.update { it + (host to fresh) }
                unreachable.update { it - host }
            } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) {
                unreachable.update { it + host }
                loadCached(host)?.let { c -> _others.update { m -> if (host in m) m else m + (host to c) } }
            }
        }.also { brandingRequests[host] = it }
    }

    /** Mastodon instances' logos (their chips and account rows show them once known). */
    val mastodonLogos = MutableStateFlow<Map<String, String>>(emptyMap())
    private val logoAsked = HashSet<String>()

    fun refreshMastodonLogos(hosts: List<String>) {
        for (host in hosts.distinct()) {
            if (!logoAsked.add(host)) continue
            scope.launch {
                try {
                    accounts.mastodonApi.instanceInfo(host).logoUrl?.let { url -> mastodonLogos.update { it + (host to url) } }
                } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) { logoAsked.remove(host) }
            }
        }
    }

    /** Hosts where an enabled, signed-in account is an admin (the Debug tab is for them). */
    val adminHosts = MutableStateFlow<Set<String>>(emptySet())
    /** The ids of the accounts that are admins (a host can have several accounts, only some of them admins). */
    val adminAccountIds = MutableStateFlow<Set<String>>(emptySet())
    private var adminGeneration = 0

    fun refreshAdminState() {
        val generation = ++adminGeneration
        scope.launch {
            val found = HashSet<String>()
            val ids = HashSet<String>()
            for (a in accounts.book.rellm.filter { it.enabled && !it.needsPassword }) {
                try { if (dataSource(a.host, a.id).viewer().isAdmin) { found += a.host; ids += a.id } } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) { }
            }
            if (generation == adminGeneration) { adminHosts.value = found; adminAccountIds.value = ids }
        }
    }
    val hasAdminAccount: Boolean get() = adminHosts.value.isNotEmpty()

    /** The server said this account is no longer an admin: forget what was learned and ask again, so the Admin tab goes (or moves to another admin account). */
    fun forgetAdminStatus(account: RellmAccount) {
        adminAccountIds.value = adminAccountIds.value - account.id
        refreshAdminState()
    }

    private fun fileFor(host: String) = File(cacheDir, host.replace(Regex("[^A-Za-z0-9.-]"), "_") + ".json")

    private fun loadCached(host: String): ServerBranding? = runCatching {
        fileFor(host).takeIf { it.isFile }?.readText()?.let { json.decodeFromString(ServerBranding.serializer(), it) }
    }.getOrNull()

    private fun save(host: String, branding: ServerBranding) {
        runCatching { fileFor(host).writeText(json.encodeToString(ServerBranding.serializer(), branding)) }
    }

    /** Recounts the star badges on the top bar (after a star is added or removed here). */
    fun refreshStarBadges() { badges.update { it.copy(starsHere = stars.items.size) } }

    // Mastodon sign-in: the browser hands the result back through the activity.
    private val _mastodonCallback = MutableStateFlow<android.net.Uri?>(null)
    val mastodonCallback: StateFlow<android.net.Uri?> = _mastodonCallback.asStateFlow()
    fun mastodonCallback(uri: android.net.Uri) { _mastodonCallback.value = uri }
    fun consumeMastodonCallback() { _mastodonCallback.value = null }

    // Sign-in through the server's own web page (`AccountService.beginBrowserSignIn`): the page's last link, `https://<this server>/auth/app/<payload>`,
    // reaches the app as a link; the Accounts panel finishes it.
    private val _browserSignInLink = MutableStateFlow<String?>(null)
    val browserSignInLink: StateFlow<String?> = _browserSignInLink.asStateFlow()
    fun browserSignInLink(payload: String) { _browserSignInLink.value = payload }
    fun consumeBrowserSignInLink() { _browserSignInLink.value = null }

    /** Set while a sign-in is under way in the Accounts panel's web tab (the "Sign in Via Webview" debug option): what that tab loads. */
    val webSignIn = MutableStateFlow<AccountService.BrowserSignInRequest?>(null)

    /** A link to this server's post or event that the system handed to the app (read once by the shell). */
    /** A keyboard shortcut (Ctrl+1...Ctrl+9: a tab, by position; [SHORTCUT_SIDEBAR]: open or fold the wide layout's sidebar). */
    val shortcuts = kotlinx.coroutines.flow.MutableSharedFlow<Int>(extraBufferCapacity = 4)

    private val _incomingLink = MutableStateFlow<String?>(null)
    val incomingLink: StateFlow<String?> = _incomingLink.asStateFlow()
    fun openIncomingLink(url: String) { _incomingLink.value = url }
    fun consumeIncomingLink() { _incomingLink.value = null }

    // A tapped notification's link, for the shell to open its conversation.
    private val _incomingNotification = MutableStateFlow<String?>(null)
    val incomingNotification: StateFlow<String?> = _incomingNotification.asStateFlow()
    fun openNotification(url: String) { _incomingNotification.value = url }
    fun consumeIncomingNotification() { _incomingNotification.value = null }

    // Tabs for pages the server's navigation has none for (a link to /audio on a site with no Audio tab): kept for the session, at most
    // `TabLinks.MAX_DYNAMIC_TABS`, and dropped once the server has a tab of its own for the page (see `TabLinks`).
    private val _dynamicTabs = MutableStateFlow<List<NavigationTab>>(emptyList())
    val dynamicTabs: StateFlow<List<NavigationTab>> = _dynamicTabs.asStateFlow()
    private val _requestedTab = MutableStateFlow<String?>(null)
    /** The id of the tab a link asked to show (read once by the shell, which knows the tab bar's order). */
    val requestedTab: StateFlow<String?> = _requestedTab.asStateFlow()
    fun consumeRequestedTab() { _requestedTab.value = null }

    /**
     * Takes a link to one of the server's pages as a tab (selecting it, adding a dynamic one when the server has none); `false` when it isn't one.
     * Only the app's own server's links: the tabs are its navigation, so another server's `/events` is not one of them (it opens in the browser).
     */
    fun openTabLink(url: String, knownHosts: Set<String>): Boolean {
        val resolution = TabLinks.resolve(url, endpoint.host, knownHosts + endpoint.host, branding.value.tabs) ?: return false
        _requestedTab.value = when (resolution) {
            TabLinks.Resolution.Home -> "home"
            is TabLinks.Resolution.Existing -> resolution.tab.id
            is TabLinks.Resolution.Dynamic -> {
                _dynamicTabs.update { TabLinks.adding(resolution.tab, it) }
                resolution.tab.id
            }
        }
        return true
    }

    /** What another app shared to this one: text or a link, and/or files to upload. */
    data class SharedContent(val text: String?, val files: List<android.net.Uri>)
    private val _incomingShare = MutableStateFlow<SharedContent?>(null)
    val incomingShare: StateFlow<SharedContent?> = _incomingShare.asStateFlow()
    fun shareIn(content: SharedContent) { _incomingShare.value = content }
    fun consumeIncomingShare() { _incomingShare.value = null }

    // Data sources

    fun dataSource(host: String = endpoint.host, accountId: String? = null, anonymous: Boolean = false, includesSwitchedOff: Boolean = false): RellmDataSource =
        RellmDataSource(ServerEndpoint(host) ?: endpoint, rpc, accounts, accountId, anonymous, includesSwitchedOff)

    /**
     * Whether the app may contact [host] on its own account (`DestinationPolicy`): a public name, or one of the servers the reader has approved --
     * the app's own and those they added or signed in to that are on, at that port; a server only the recommendations added doesn't count.
     */
    fun mayContact(host: String): Boolean = DestinationPolicy.allows(host, accounts.book.approvedRellmServers(endpoint.host))

    /**
     * A data source for exactly this host, for a host that came from someone else's data: null when it isn't a server address (never the app's own
     * server in its place), and null for a private or local address the reader hasn't configured themselves, so a profile can't make the app call a
     * service on the reader's network.
     */
    fun strictDataSource(host: String): RellmDataSource? =
        ServerEndpoint(host)?.takeIf { mayContact(it.host) }?.let { RellmDataSource(it, rpc, accounts, null, false) }

    val mainData: RellmDataSource get() = dataSource()

    // Starting up is the LAST thing the constructor does. Kotlin runs property initializers and `init` blocks in source order, and this block starts a
    // coroutine on `Dispatchers.Main.immediate` that runs inline until it first suspends: with no account signed in (every fresh install) nothing in
    // `refreshAdminState()` suspends, so it used to assign `adminHosts` before that property existed and the app crashed on its first launch
    // (NullPointerException, AppModel.kt:281, seen on the Play Store images CI emulator). Keep this block below every property it can reach.
    init {
        // What the app may contact by itself at a private address (DestinationPolicy): its own server, and those the reader added or signed in to.
        DestinationTrust.shared.set(listOf(endpoint.host))
        accounts.onChange = { book ->
            DestinationTrust.shared.set(book.approvedRellmServers(endpoint.host))
            // The reader's own Mastodon instances and Bluesky PDS may sit on their network too (PrivateAddressGuard).
            DestinationTrust.shared.setNetworkHosts(book.approvedNetworkHosts)
        }
        accounts.load()
        // Also when the process was started only to show a push (no activity): Firebase must be set up for its service to run.
        // (Not for demo accounts: no permission prompt, no token handed to any server.)
        if (!demo) push.start()
        refreshStarBadges()
        scope.launch {
            // Keep the tokens fresh (they last 15 minutes) and follow sign-ins, sign-outs and switches.
            // (Demo accounts have no sessions: nothing is asked of any server for them.)
            if (demo) return@launch
            launch { accounts.bookFlow.collect { refreshMediaTokens(); refreshAdminState(); starredModel.accountsChanged() } }
            while (true) { delay(MEDIA_TOKEN_REFRESH_MS); refreshMediaTokens().join() }
        }
    }

    companion object {
        private const val TAG = "Rellm"
        private const val MINIMUM_SPLASH_MS = 900L
        private const val FIRST_LAUNCH_PATIENCE_MS = 4000L
        // Often, as on iOS: a token is only renewed in its last minute (a look that renews nothing asks nothing), and a renewal that failed is tried again.
        private const val MEDIA_TOKEN_REFRESH_MS = 30 * 1000L
        private const val STALE_MS = 15 * 60 * 1000L
    }
}

/** [AppModel.shortcuts]: Ctrl+Shift+S, show or hide the sidebar. */
const val SHORTCUT_SIDEBAR = -1
