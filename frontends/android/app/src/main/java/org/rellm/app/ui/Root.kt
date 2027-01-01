package org.rellm.app.ui

import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.clearAndSetSemantics
import kotlin.math.roundToInt
import org.rellm.core.feed.SidebarDrag
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.gestures.draggable
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.automirrored.filled.MenuOpen
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Audiotrack
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.People
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.ShoppingCart
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Article
import androidx.compose.material.icons.filled.VideoLibrary
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationRail
import androidx.compose.material3.NavigationRailItem
import androidx.compose.material3.NavigationRailItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.runtime.collectAsState
import coil3.compose.AsyncImage
import org.rellm.app.AppModel
import org.rellm.app.R
import org.rellm.core.NavigationTab
import org.rellm.core.PredefinedPage
import org.rellm.core.ServerBranding
import org.rellm.core.TabLinks
import org.rellm.core.content.ProfileRef

/** One entry of the tab bar: the always-first Home, then the server's own tabs. */
data class AppTab(val id: String, val title: String, val target: NavigationTab.Target?, val tab: NavigationTab?, val icon: ImageVector) {
    /**
     * What the tab *is*, whatever the server calls it: `home`, `events`, `posts`, `people`, ... for a predefined page, `post` for a pinned post,
     * `profile` for a profile. The iOS app finds its tabs the same way (by `target`, never by title). The tab bar and rail publish it as the
     * tab's resource ID (`tab-<key>`, see [tabTagFor]), which is how the Play Store screenshot script (`scripts/store/capture.py`) tells which
     * tab is which on a server that renamed them.
     */
    val pageKey: String
        get() = when (val t = target) {
            is NavigationTab.Target.Page -> t.page.name.lowercase()
            is NavigationTab.Target.Post -> "post"
            NavigationTab.Target.Profile -> "profile"
            null -> "other"
        }

    /** The person a profile tab shows (its path is their name), on the app's own server; null for any other tab. */
    fun profile(mainHost: String): ProfileRef? = if (target == NavigationTab.Target.Profile) ProfileRef.Rellm(tab?.path.orEmpty().trim('/'), mainHost) else null
}

/** The test tag of the Accounts button (the app bar's, or the sidebar's): how the Play Store images job (`scripts/store/capture.py`) finds it. */
const val ACCOUNTS_BUTTON_TAG = "accounts-button"

/** The test tag (published as an accessibility resource ID, see `Shell`) that names a tab by its page rather than its title. */
fun tabTagFor(tab: AppTab): String = "tab-${tab.pageKey}"

/** Home, the server's own tabs, then the dynamic ones a link asked for (appended, so the others keep their positions). */
fun tabsOf(branding: ServerBranding, dynamic: List<NavigationTab> = emptyList()): List<AppTab> {
    val home = AppTab("home", "Home", NavigationTab.Target.Page(PredefinedPage.HOME), null, Icons.Filled.Home)
    val extra = TabLinks.stillNeeded(dynamic, branding.tabs)
    return listOf(home) + (branding.tabs.effectiveTabs + extra).map { tab ->
        AppTab(tab.id, tab.resolvedTitle, tab.target, tab, iconFor(tab))
    }
}

private fun iconFor(tab: NavigationTab): ImageVector = when (val target = tab.target) {
    is NavigationTab.Target.Page -> when (target.page) {
        PredefinedPage.HOME -> Icons.Filled.Home
        PredefinedPage.EVENTS -> Icons.Filled.CalendarMonth
        PredefinedPage.POSTS -> Icons.Filled.Article
        PredefinedPage.PEOPLE -> Icons.Filled.People
        PredefinedPage.ABOUT -> Icons.Filled.Info
        PredefinedPage.MARKET -> Icons.Filled.ShoppingCart
        PredefinedPage.MEDIA -> Icons.Filled.PhotoLibrary
        PredefinedPage.VIDEO -> Icons.Filled.VideoLibrary
        PredefinedPage.AUDIO -> Icons.Filled.Audiotrack
        PredefinedPage.IMAGES -> Icons.Filled.Image
    }
    is NavigationTab.Target.Post -> Icons.Filled.Article
    NavigationTab.Target.Profile -> Icons.Filled.Person
}

/** Everything the app draws: the server-colored splash, then the shell. */
@Composable
fun AppRoot(model: AppModel) {
    val branding by model.branding.collectAsState()
    val dark = isDark()
    val theme = remember(branding, dark) { AppTheme(branding, dark) }
    RellmTheme(theme) {
        // In the system's Picture in Picture window the whole app is the video.
        if (LocalInPictureInPicture.current && (model.video.isOpen || model.playback.current != null)) { PictureInPictureSurface(); return@RellmTheme }
        Crossfade(model.phase, animationSpec = tween(400), label = "phase") { phase ->
            when (phase) {
                AppModel.Phase.SPLASH -> Splash(model, branding)
                AppModel.Phase.READY -> Shell(model, branding)
            }
        }
    }
}

/** The server's primary color with its logo (else the brand's icon) and name, while the app reads its branding. */
@Composable
fun Splash(model: AppModel, branding: ServerBranding) {
    val theme = LocalAppTheme.current
    val logo = branding.squareLogoMediaId(theme.dark)?.let { model.endpoint.mediaUrl(it, "large") }
    Box(Modifier.fillMaxSize().background(theme.primary), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp)) {
            if (logo != null) {
                AsyncImage(logo, null, Modifier.size(128.dp).clip(RoundedCornerShape(28.dp)), contentScale = ContentScale.Fit)
            } else {
                Image(painterResource(R.drawable.brand_logo), null, Modifier.size(128.dp).clip(RoundedCornerShape(28.dp)))
            }
            Text(branding.displayName(model.appName), color = theme.onPrimary, fontSize = 26.sp, fontWeight = FontWeight.Medium)
            androidx.compose.material3.CircularProgressIndicator(Modifier.size(22.dp), color = theme.onPrimary, strokeWidth = 2.dp)
        }
    }
}

@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
fun Shell(model: AppModel, branding: ServerBranding) {
    val theme = LocalAppTheme.current
    val dynamicTabs by model.dynamicTabs.collectAsState()
    val tabs = remember(branding, dynamicTabs) { tabsOf(branding, dynamicTabs) }
    val accountBook by model.accounts.bookFlow.collectAsState()
    // The pages side by side: the server's tabs, then the in-app browser while it is on.
    val browserOn = model.prefs.inAppBrowser
    val pages = if (browserOn) tabs + browserTab else tabs
    // The tab being read survives the system killing the app in the background (the pages' own state doesn't).
    val nav = androidx.compose.runtime.saveable.rememberSaveable(saver = androidx.compose.runtime.saveable.Saver<Nav, Int>(save = { it.selectedTab }, restore = { saved -> Nav { pages.size }.also { it.selectedTab = saved } })) { Nav { pages.size } }
        .also { it.mainHost = model.endpoint.host; it.accountHosts = accountBook.rellm.map { account -> account.host }.toSet(); it.serverHosts = accountBook.rellmServers(model.endpoint.host).toSet(); it.onPageClosed = { route -> model.video.pageClosed("route:$route/") }; it.tabLink = { url -> model.openTabLink(url, setOf(it.mainHost)) }
            it.browse = { url ->
                if (browserOn && org.rellm.core.browser.BrowserAddress.isWeb(url)) {
                    model.browser.open(url)
                    // (A calendar preview a link was tapped in doesn't wait behind the browser.)
                    if (it.overlay(it.page()) !is MediaItemState) it.setOverlay(it.page(), null)
                    it.clearStack(tabs.size)
                    it.select(tabs.size)
                    true
                } else false
            }
        }
    // The tabs' pushed pages and the selection are kept by position: when the bar changes (a dynamic tab added, moved or dropped, the server's
    // navigation updated) they move with their tab, else one tab would show another's pages.
    val tabTracker = remember { object { var ids = pages.map { it.id } } }
    pages.map { it.id }.let { ids -> if (ids != tabTracker.ids) { nav.tabsChanged(tabTracker.ids, ids); tabTracker.ids = ids } }
    val context = LocalContext.current
    // A wide window (a tablet, a phone on its side, a desktop window) gets a sidebar in place of the bottom bar -- from 700 dp, the iOS app's width.
    val wide = LocalConfiguration.current.screenWidthDp >= 700
    val currentWide by androidx.compose.runtime.rememberUpdatedState(wide)
    val tabCount by androidx.compose.runtime.rememberUpdatedState(tabs.size)
    LaunchedEffect(model) {
        model.shortcuts.collect { key ->
            when {
                key == org.rellm.app.SHORTCUT_SIDEBAR -> if (currentWide) model.prefs.chooseSidebarExpanded(!model.prefs.sidebarExpanded)
                key in 0 until tabCount -> nav.select(key)
            }
        }
    }
    if (nav.selectedTab >= pages.size) nav.selectedTab = 0

    // External links open in a Custom Tab of the reader's browser; the app's own addresses never get here (Nav.openLink handles them).
    // The browser is named outright: an unscoped ACTION_VIEW for an address this app claims (`/videos?search_text=...` is one of its
    // verified paths) would come straight back to the app instead of being shown.
    LaunchedEffect(nav.externalLink) {
        val url = nav.externalLink ?: return@LaunchedEffect
        nav.externalLink = null
        // Only a web address is pinned to the browser: mailto:, tel: and the like belong to whatever app the system picks for them.
        val web = Uri.parse(url).scheme.let { it.equals("https", ignoreCase = true) || it.equals("http", ignoreCase = true) }
        val browser = if (web) defaultBrowserPackage(context) else null
        runCatching {
            if (!web) {
                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } else {
                val tab = CustomTabsIntent.Builder().build()
                browser?.let { tab.intent.setPackage(it) }
                tab.launchUrl(context, Uri.parse(url))
            }
        }.onFailure {
            if (web) {
                runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE).apply { browser?.let { setPackage(it) } }.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
            }
        }
    }
    // A sign-in through the server's own page opens in the reader's browser app itself (see `Nav.browserLink`), not a Custom Tab.
    LaunchedEffect(nav.browserLink) {
        val url = nav.browserLink ?: return@LaunchedEffect
        nav.browserLink = null
        val view = Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        // An explicit ACTION_VIEW to the default browser (a selector intent would deliver ACTION_MAIN, which a browser may take as a plain launch and ignore the address).
        runCatching { context.startActivity(Intent(view).apply { defaultBrowserPackage(context)?.let { setPackage(it) } }) }
            .onFailure { runCatching { context.startActivity(view) } }
    }
    // The finish of that sign-in arrives as a link to the app (even to an app started fresh by it) and opens the Accounts panel, which finishes it.
    val browserSignInLink by model.browserSignInLink.collectAsState()
    LaunchedEffect(browserSignInLink) { if (browserSignInLink != null) nav.open(Panel.ACCOUNTS) }
    // The browser handing a Mastodon sign-in back (even to an app started fresh by it) opens the Accounts panel, which finishes it.
    val mastodonCallback by model.mastodonCallback.collectAsState()
    LaunchedEffect(mastodonCallback) { if (mastodonCallback != null) nav.open(Panel.ACCOUNTS) }
    // A link to a post or event on this server opens in the app; what another app shared starts a post.
    val incomingLink by model.incomingLink.collectAsState()
    LaunchedEffect(incomingLink) { incomingLink?.let { model.consumeIncomingLink(); nav.openLink(it) } }
    val incomingNotification by model.incomingNotification.collectAsState()
    LaunchedEffect(incomingNotification) { incomingNotification?.let { model.consumeIncomingNotification(); nav.openNotification(it) } }
    // A link to a page asked for a tab: select it once the bar has it (a dynamic one is added a moment before).
    val requestedTab by model.requestedTab.collectAsState()
    LaunchedEffect(requestedTab, tabs) {
        val id = requestedTab ?: return@LaunchedEffect
        val index = tabs.indexOfFirst { it.id == id }
        if (index >= 0) { model.consumeRequestedTab(); nav.clearStack(index); nav.select(index) }
    }
    val incomingShare by model.incomingShare.collectAsState()
    LaunchedEffect(incomingShare) { incomingShare?.let { model.consumeIncomingShare(); nav.compose(ComposerRequest.Post(text = it.text, files = it.files)) } }
    BackHandler(enabled = nav.panel != null || nav.current.isNotEmpty() || nav.selectedTab != 0) {
        when {
            nav.panel != null -> nav.closePanel()
            nav.current.isNotEmpty() -> nav.pop()
            else -> nav.selectedTab = 0
        }
    }

    val pageDrag = remember { TabPageDrag() }
    val railDrag = remember { RailDrag(model.prefs.sidebarExpanded) }
    androidx.compose.runtime.CompositionLocalProvider(LocalNav provides nav, LocalModel provides model) {
        PolicyPrompt(model)
        Scaffold(
            // Test tags become accessibility resource IDs for everything inside: the tabs' `tab-<page>` (see AppTab.pageKey).
            modifier = Modifier.semantics { testTagsAsResourceId = true },
            containerColor = theme.background,
            contentWindowInsets = WindowInsets(0),
            topBar = { AppTopBar(model, branding, pages) },
            bottomBar = { Column { MiniPlayer(); if (!wide) AppBottomBar(branding, tabs, model, pageDrag, browserOn) } },
        ) { padding ->
            Row(Modifier.fillMaxSize().padding(padding)) {
                // A wide window always has the sidebar, open (icons and names) or folded to its icons.
                if (wide) AppRail(branding, tabs, model, browserOn, railDrag)
                Box(
                    Modifier.weight(1f).fillMaxSize().besideRail(railDrag)
                        .onGloballyPositioned { model.video.miniCorner = it.boundsInWindow().bottomRight },
                ) {
                    // (A web page keeps its own sideways drags: swiping back to the tabs starts from the bars.)
                    val pageDrags = browserOn && nav.selectedTab == tabs.size && nav.current.isEmpty() && model.browser.session.selected.url != null
                    Content(pages, Modifier.tabSwipe(pages.size, pageDrag, enabled = !pageDrags))
                    // A video whose post has scrolled away carries on in a small window over the page.
                    VideoMiniPlayer(Modifier.align(Alignment.BottomEnd))
                }
            }
        }
        Panels(model)
        PlayerSheet()
        VideoViewer()
    }
}

@Composable
private fun Content(tabs: List<AppTab>, modifier: Modifier = Modifier) {
    val nav = LocalNav.current
    val top = nav.current.lastOrNull()
    // The bar eases its color once the page under it has been scrolled (what the iOS bar does as content passes under its glass).
    val scrollTracker = remember(nav) {
        object : androidx.compose.ui.input.nestedscroll.NestedScrollConnection {
            override fun onPostScroll(consumed: androidx.compose.ui.geometry.Offset, available: androidx.compose.ui.geometry.Offset, source: androidx.compose.ui.input.nestedscroll.NestedScrollSource): androidx.compose.ui.geometry.Offset {
                nav.scrolledPx = (nav.scrolledPx - consumed.y).coerceAtLeast(0f)
                return androidx.compose.ui.geometry.Offset.Zero
            }
        }
    }
    LaunchedEffect(top, nav.selectedTab) { nav.scrolledPx = 0f }
    AnimatedContent(
        targetState = top to nav.selectedTab,
        transitionSpec = {
            val deeper = (targetState.first != null) && (initialState.first == null || nav.current.size >= 1) && targetState.second == initialState.second
            if (targetState.second != initialState.second) fadeIn(tween(160)) togetherWith fadeOut(tween(120))
            else if (targetState.first != null && initialState.first == null) slideInHorizontally(tween(220)) { it / 5 } + fadeIn(tween(220)) togetherWith fadeOut(tween(160))
            else fadeIn(tween(200)) togetherWith slideOutHorizontally(tween(200)) { it / 5 } + fadeOut(tween(160))
        },
        label = "page",
        modifier = modifier.nestedScroll(scrollTracker),
    ) { (route, tabIndex) ->
        val tab = tabs[tabIndex.coerceIn(0, tabs.lastIndex)]
        androidx.compose.runtime.CompositionLocalProvider(LocalMediaScope provides (route?.let { "route:$it" } ?: "tab:${tab.id}")) {
            ErrorHost { if (route != null) RouteContent(route) else if (tab.id == BROWSER_TAB_ID) BrowserPage() else TabContent(tab) }
        }
    }
}

/** How far the page has followed a finger -- a sideways swipe on the page, or a scrub along the tab bar ([tabScrub]) -- shared by both. */
@androidx.compose.runtime.Stable
class TabPageDrag {
    val offset = androidx.compose.animation.core.Animatable(0f)
}

/**
 * A sideways swipe on a tab's page moves to the next/previous tab (the iOS app's tab swipe): the page follows the finger, rubber-bands past the
 * first/last tab, and on release settles on the nearest one -- a flick counts for a bit more. Whatever handles sideways drags itself (the calendar,
 * a photo pager, a slider, a scrolling row) takes the drag first, so the tabs only move when nothing under the finger wanted it. Never on a pushed
 * page or while a panel is open.
 */
@Composable
private fun Modifier.tabSwipe(count: Int, drag: TabPageDrag, enabled: Boolean = true): Modifier {
    val nav = LocalNav.current
    val offset = drag.offset
    val scope = rememberCoroutineScope()
    val width = LocalConfiguration.current.screenWidthDp * LocalDensity.current.density
    val swipes = enabled && count > 1 && nav.current.isEmpty() && nav.panel == null
    val state = androidx.compose.foundation.gestures.rememberDraggableState { delta ->
        val tab = nav.selectedTab
        val next = offset.value + delta
        val pastEnd = (tab == 0 && next > 0) || (tab == count - 1 && next < 0)
        scope.launch { offset.snapTo(if (pastEnd) offset.value + delta * 0.25f else next) }
    }
    return this
        .draggable(
            state, androidx.compose.foundation.gestures.Orientation.Horizontal, enabled = swipes,
            onDragStopped = { velocity ->
                val tab = nav.selectedTab
                val shift = offset.value
                val flick = kotlin.math.abs(velocity) > 1400f
                val target = when {
                    (shift < -width * 0.22f || (flick && velocity < 0 && shift < 0)) && tab < count - 1 -> tab + 1
                    (shift > width * 0.22f || (flick && velocity > 0 && shift > 0)) && tab > 0 -> tab - 1
                    else -> tab
                }
                if (target != tab) nav.select(target)
                offset.animateTo(0f, androidx.compose.animation.core.spring(stiffness = androidx.compose.animation.core.Spring.StiffnessMedium))
            },
        )
        .graphicsLayer { translationX = offset.value * 0.6f; alpha = 1f - (kotlin.math.abs(offset.value) / width).coerceIn(0f, 0.5f) * 0.6f }
}

@Composable
private fun AppTopBar(model: AppModel, branding: ServerBranding, tabs: List<AppTab>) {
    val theme = LocalAppTheme.current
    val nav = LocalNav.current
    val badges by model.badges.collectAsState()
    val inboxLoaded by model.inboxLoadedFlow.collectAsState()
    val book by model.accounts.bookFlow.collectAsState()
    val route = nav.current.lastOrNull()
    val tab = tabs.getOrNull(nav.selectedTab)
    val title = when {
        route != null -> routeTitle(route)
        tab != null && tab.id != "home" -> tab.title
        else -> branding.shortDisplayName(model.appName)
    }
    val logo = branding.squareLogoMediaId(theme.dark)?.let { model.endpoint.mediaUrl(it, "small") }
    // On the browser's page its tabs take the title's place.
    val browsing = route == null && tab?.id == BROWSER_TAB_ID
    val scrolled = nav.scrolledPx > with(androidx.compose.ui.platform.LocalDensity.current) { 12.dp.toPx() }
    val barColor by androidx.compose.animation.animateColorAsState(if (scrolled) androidx.compose.ui.graphics.lerp(theme.primary, theme.background, 0.07f) else theme.primary, tween(200), label = "bar")
    val lift by androidx.compose.animation.core.animateDpAsState(if (scrolled) 4.dp else 0.dp, tween(200), label = "lift")
    Surface(color = Color.Transparent, shadowElevation = lift) { Column {
    TopAppBar(
        // Panels drop from just under the title row, over the pinned Countabilibar (as on iOS), so only the row is measured.
        modifier = Modifier.onGloballyPositioned { nav.barBottomPx = it.boundsInWindow().bottom.toInt() },
        colors = TopAppBarDefaults.topAppBarColors(containerColor = barColor, titleContentColor = theme.onPrimary, actionIconContentColor = theme.onPrimary, navigationIconContentColor = theme.onPrimary),
        title = { if (browsing) BrowserTabRow(model.browser) else Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Medium) },
        navigationIcon = {
            Row(verticalAlignment = Alignment.CenterVertically) {
            if (browsing) {
                // (The row of tabs needs the room an icon would take.)
            } else if (route != null) {
                IconButton(onClick = { nav.pop() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
            } else if (tab != null && tab.id != "home") {
                // A tab's first page wears the tab's own icon (the server's emoji or image, else the page's symbol); Home wears the server's logo.
                Box(Modifier.padding(start = 14.dp, end = 4.dp).size(30.dp), contentAlignment = Alignment.Center) { TabIcon(tab, model) }
            } else if (logo != null) {
                AsyncImage(logo, null, Modifier.padding(start = 14.dp, end = 4.dp).size(30.dp).clip(RoundedCornerShape(7.dp)))
            } else {
                Image(painterResource(R.drawable.brand_logo), null, Modifier.padding(start = 14.dp, end = 4.dp).size(30.dp).clip(RoundedCornerShape(7.dp)))
            }
            }
        },
        actions = {
            CountedIcon(Icons.Filled.Email, "Messages", badges.messages, badges.tags, { nav.open(Panel.MESSAGES) }, bottomStart = badges.notes, topStart = badges.adminNotes, busy = book.rellm.any { it.enabled && !it.needsPassword } && !inboxLoaded)
            CountedIcon(Icons.Filled.Star, "Starred", badges.starsHere, badges.starsServer, { nav.open(Panel.STARRED) }, bottomEndMore = badges.starsServerMore, bottomEndBusy = badges.starsLoading && badges.starsServer == 0)
            // Only with an account that can post: the composer's own targets (Rellm, Mastodon or Bluesky).
            if (book.rellm.any { it.enabled && !it.needsPassword } || book.enabledMastodon.isNotEmpty() || book.enabledBluesky.isNotEmpty()) {
                IconButton(onClick = { nav.open(Panel.CREATE) }) { Icon(Icons.Filled.Add, "Create") }
            }
        },
    )
    // What the page pins under the bar (the Countabilibar) sits in the same lifted surface, so it doesn't scroll away.
    nav.accessory?.let { (_, pinned) -> Box(Modifier.fillMaxWidth().background(theme.background)) { pinned() }; HorizontalDivider(thickness = 0.5.dp, color = theme.outline) }
    } }
}

/**
 * A top-bar button with up to four counts in its corners (the web app's `UI.CornerBadges`): top-right and bottom-right (messages / starred here and
 * tags / starred on a server), bottom-left and top-left (notes on the reader's own subscriptions / on any subscription, for admins) -- and, in place of
 * the top-right one, a spinner while the first answer is still on its way.
 */
@Composable
private fun CountedIcon(
    icon: ImageVector, description: String, topEnd: Int, bottomEnd: Int, onClick: () -> Unit,
    bottomStart: Int = 0, topStart: Int = 0, busy: Boolean = false, bottomEndMore: Boolean = false, bottomEndBusy: Boolean = false,
) {
    val theme = LocalAppTheme.current
    IconButton(onClick = onClick) {
        Box(Modifier.size(40.dp), contentAlignment = Alignment.Center) {
            Icon(icon, description)
            @Composable
            fun corner(count: Int, alignment: Alignment, color: Color, more: Boolean = false) {
                if (count > 0) Text(
                    if (count > 99) "99+" else if (more) "$count+" else "$count", color = Color.White, fontSize = 9.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false, style = androidx.compose.ui.text.TextStyle(fontFeatureSettings = "tnum"),
                    // One line at its own width, whatever room the button's corner offers (the iOS app's `CornerCount` fix): "40+" never wraps.
                    modifier = Modifier.align(alignment).wrapContentSize(unbounded = true, align = alignment).clip(CircleShape).background(color).padding(horizontal = 4.dp, vertical = 1.dp),
                )
            }
            if (busy && topEnd == 0) CircularProgressIndicator(Modifier.align(Alignment.TopEnd).size(10.dp), strokeWidth = 1.5.dp, color = theme.onPrimary)
            corner(topEnd, Alignment.TopEnd, Color(0xFFD32F2F))
            if (bottomEndBusy && bottomEnd == 0) CircularProgressIndicator(Modifier.align(Alignment.BottomEnd).size(10.dp), strokeWidth = 1.5.dp, color = theme.onPrimary)
            corner(bottomEnd, Alignment.BottomEnd, Color(0xFFE08A1E), bottomEndMore)
            corner(bottomStart, Alignment.BottomStart, Color(0xFF2F7DE1))
            corner(topStart, Alignment.TopStart, Color(0xFF7B4FD6))
        }
    }
}

@Composable
private fun AppBottomBar(branding: ServerBranding, tabs: List<AppTab>, model: AppModel, pageDrag: TabPageDrag, browserOn: Boolean) {
    val theme = LocalAppTheme.current
    val nav = LocalNav.current
    val scroll = androidx.compose.foundation.rememberScrollState()
    // Dragging along the bar (press, hold, slide) scrubs between tabs: the highlight is on the tab under the finger, else the selected one.
    val scrub = remember { TabScrubState() }
    val highlighted = scrub.preview ?: nav.selectedTab
    // Where each tab sits in the strip, to bring the selected one to the middle.
    val spans = remember(tabs.size) { androidx.compose.runtime.mutableStateMapOf<Int, Pair<Int, Int>>() }
    var stripWidth by remember { androidx.compose.runtime.mutableIntStateOf(0) }
    // A pill floating over the page's background rather than a bar across the whole width (the iOS app's floating tab bar). As on iOS every
    // tab is in one strip: few tabs sit in the middle, more than fit scroll sideways (fading at the ends), and the selected one is kept in view.
    val rtl = androidx.compose.ui.platform.LocalLayoutDirection.current == androidx.compose.ui.unit.LayoutDirection.Rtl
    LaunchedEffect(highlighted, stripWidth, spans[highlighted], rtl, scrub.isScrubbing) {
        // (Not while a finger is scrubbing: the tabs it is matched against must hold still under it. The selected tab is brought into view when it lets go.)
        if (scrub.isScrubbing) return@LaunchedEffect
        val (x, w) = spans[highlighted] ?: return@LaunchedEffect
        if (stripWidth == 0) return@LaunchedEffect
        // A tab's position is measured from the left; a right-to-left strip scrolls from its right end (0 = scrolled to the start, on the right).
        val center = x + w / 2
        val fromStart = if (rtl) scroll.maxValue + stripWidth - center else center
        scroll.animateScrollTo((fromStart - stripWidth / 2).coerceIn(0, scroll.maxValue))
    }
    val book by model.accounts.bookFlow.collectAsState()
    val signedIn = book.rellm.any { it.enabled && !it.needsPassword } || book.enabledMastodon.isNotEmpty() || book.enabledBluesky.isNotEmpty()
    // The browser's page, after the tabs: under a scrubbing finger it is one more of them.
    val pageCount = if (browserOn) tabs.size + 1 else tabs.size
    val plain = MaterialTheme.colorScheme.onBackground
    Row(
        Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 12.dp, end = 8.dp, top = 4.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Surface(color = theme.nav, contentColor = theme.onNav, shape = RoundedCornerShape(28.dp), shadowElevation = 10.dp, modifier = Modifier.padding(end = 4.dp).weight(1f).height(64.dp)) {
            androidx.compose.foundation.layout.BoxWithConstraints(
                Modifier.fillMaxSize().onGloballyPositioned { stripWidth = it.size.width; scrub.stripLeft = it.positionInRoot().x }
                    // (Not under a panel: the bar is still on screen then, but the pages under it aren't the reader's to move.)
                    .tabScrub(scrub, pageDrag, pageCount, enabled = nav.panel == null, stripCount = tabs.size),
            ) {
                val minWidth = maxWidth
                Row(
                    Modifier.fillMaxSize().fadingHorizontalScroll(14.dp, scroll),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Row(
                        Modifier.widthIn(min = minWidth).padding(horizontal = 6.dp),
                        horizontalArrangement = Arrangement.SpaceEvenly, verticalAlignment = Alignment.CenterVertically,
                    ) {
                        tabs.forEachIndexed { index, tab ->
                            val selected = nav.selectedTab == index
                            val lit = highlighted == index
                            val highlight by androidx.compose.animation.animateColorAsState(if (lit) theme.onNav.copy(alpha = 0.16f) else Color.Transparent, tween(220), label = "tab-highlight")
                            Column(
                                Modifier
                                    .onGloballyPositioned {
                                        spans[index] = it.positionInParent().x.toInt() to it.size.width
                                        scrub.slots[index] = it.positionInRoot().x to it.size.width.toFloat()
                                    }
                                    .padding(horizontal = 1.dp)
                                    .clip(RoundedCornerShape(24.dp))
                                    .background(highlight)
                                    .clickable(onClickLabel = tab.title) { nav.select(index) }
                                    .semantics { this.selected = selected; role = androidx.compose.ui.semantics.Role.Tab }
                                    .testTag(tabTagFor(tab))
                                    .widthIn(min = 64.dp)
                                    .height(52.dp)
                                    .padding(horizontal = 10.dp),
                                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
                            ) {
                                androidx.compose.runtime.CompositionLocalProvider(
                                    androidx.compose.material3.LocalContentColor provides if (lit) theme.onNav else theme.onNav.copy(alpha = 0.65f),
                                ) {
                                    Box(Modifier.size(26.dp), contentAlignment = Alignment.Center) { TabIcon(tab, model) }
                                    Text(tab.title, maxLines = 1, fontSize = 11.sp, fontWeight = if (lit) FontWeight.Medium else FontWeight.Normal)
                                }
                            }
                        }
                    }
                }
            }
        }
        if (browserOn) BrowserNavButton(
            selected = highlighted == tabs.size,
            modifier = Modifier.onGloballyPositioned { scrub.slots[tabs.size] = it.positionInRoot().x to it.size.width.toFloat() },
        ) { nav.select(tabs.size) }
        // Accounts: narrow and textless, and no part of the tabs' pill.
        Box(
            Modifier.size(width = 48.dp, height = 52.dp).clip(RoundedCornerShape(20.dp))
                .background(if (nav.panel == Panel.ACCOUNTS) theme.tint.copy(alpha = 0.18f) else Color.Transparent)
                .testTag(ACCOUNTS_BUTTON_TAG)
                .clickable(onClickLabel = "Accounts") { nav.open(Panel.ACCOUNTS) },
            contentAlignment = Alignment.Center,
        ) {
            if (signedIn) AccountsMenuIcon(book, model, maxShown = 2, ring = theme.background)
            else Icon(Icons.Filled.AccountCircle, "Login", tint = plain)
        }
    }
}

private val RAIL_FOLDED = 64.dp
private val RAIL_TRAVEL = 24.dp

/**
 * How open the sidebar is: 0 folded to its icons, 1 open, in between while it is being swiped or settles (`SidebarDrag` in core has the rules).
 * Read only while laying out and drawing, so following a finger recomposes nothing.
 */
@androidx.compose.runtime.Stable
private class RailDrag(expanded: Boolean) {
    val openness = androidx.compose.animation.core.Animatable(if (expanded) 1f else 0f)

    /** While a finger holds the sidebar, the openness the page beside it stays laid out for: it is moved aside, and laid out again only on release. */
    var held by mutableStateOf<Float?>(null)

    /** What the page is laid out for. */
    val laidOut: Float get() = held ?: openness.value
}

/** The page beside the sidebar, moved along with it while a finger has hold of it. */
private fun Modifier.besideRail(rail: RailDrag): Modifier =
    offset { androidx.compose.ui.unit.IntOffset(((rail.openness.value - rail.laidOut) * RAIL_TRAVEL.toPx()).roundToInt(), 0) }

/** The sidebar as wide as it is open; what it takes from the page is [RailDrag.laidOut]. */
private fun Modifier.railWidth(rail: RailDrag): Modifier = layout { measurable, constraints ->
    fun width(openness: Float) = (RAIL_FOLDED.toPx() + RAIL_TRAVEL.toPx() * openness).roundToInt()
    val drawn = width(rail.openness.value)
    val placeable = measurable.measure(constraints.copy(minWidth = drawn, maxWidth = drawn))
    layout(width(rail.laidOut), placeable.height) { placeable.placeRelative(0, 0) }
}

/** A sideways swipe on the sidebar opens and folds it, following the finger and settling on the nearer end (a flick counts for a bit more). */
@Composable
private fun Modifier.railSwipe(rail: RailDrag, expanded: Boolean, choose: (Boolean) -> Unit): Modifier {
    val travel = with(LocalDensity.current) { RAIL_TRAVEL.toPx() }
    val scope = rememberCoroutineScope()
    val dragged = remember { floatArrayOf(0f) }
    val state = androidx.compose.foundation.gestures.rememberDraggableState { delta ->
        dragged[0] += delta
        val openness = SidebarDrag.openness(expanded, dragged[0], travel)
        scope.launch { rail.openness.snapTo(openness) }
    }
    return draggable(
        state, androidx.compose.foundation.gestures.Orientation.Horizontal,
        // (The sidebar is at the right, and opens to the left, in a right-to-left layout.)
        reverseDirection = androidx.compose.ui.platform.LocalLayoutDirection.current == androidx.compose.ui.unit.LayoutDirection.Rtl,
        onDragStarted = {
            dragged[0] = 0f
            rail.held = if (expanded) 1f else 0f
        },
        onDragStopped = { velocity ->
            val opens = SidebarDrag.opens(rail.openness.value, velocity, travel)
            rail.held = null
            if (opens != expanded) choose(opens)
            scope.launch { rail.openness.animateTo(if (opens) 1f else 0f, tween(220)) }
        },
    )
}

@Composable
private fun AppRail(branding: ServerBranding, tabs: List<AppTab>, model: AppModel, browserOn: Boolean, rail: RailDrag) {
    val theme = LocalAppTheme.current
    val nav = LocalNav.current
    val book by model.accounts.bookFlow.collectAsState()
    val signedIn = book.rellm.any { it.enabled && !it.needsPassword } || book.enabledMastodon.isNotEmpty() || book.enabledBluesky.isNotEmpty()
    val itemColors = NavigationRailItemDefaults.colors(
        selectedIconColor = theme.onNav, selectedTextColor = theme.onNav, unselectedIconColor = theme.onNav.copy(alpha = 0.65f), unselectedTextColor = theme.onNav.copy(alpha = 0.65f),
        indicatorColor = theme.onNav.copy(alpha = 0.16f),
    )
    // The iOS sidebar's counterpart: a button at the top or a sideways swipe folds it to its icons, the tabs scroll when there are more than fit, and Accounts sits at its foot.
    // At most a narrow column, whatever the server names its tabs or the reader's font scale: a long title is cut short, never the page.
    val expanded = model.prefs.sidebarExpanded
    LaunchedEffect(expanded) { rail.openness.animateTo(if (expanded) 1f else 0f, tween(220)) }
    // (The window narrowed with a finger still on it.)
    androidx.compose.runtime.DisposableEffect(rail) { onDispose { rail.held = null } }
    // A name under its icon while the rail is open, growing in and out with it; folded, the icon alone (still named for accessibility).
    fun label(title: String): @Composable () -> Unit = {
        Text(
            title, maxLines = 1, fontSize = 11.sp, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
            modifier = (if (expanded) Modifier else Modifier.clearAndSetSemantics {})
                .graphicsLayer { alpha = rail.openness.value.coerceIn(0f, 1f); clip = true }
                .layout { measurable, constraints ->
                    val placeable = measurable.measure(constraints)
                    layout(placeable.width, (placeable.height * rail.openness.value.coerceIn(0f, 1f)).roundToInt()) { placeable.placeRelative(0, 0) }
                },
        )
    }
    fun named(title: String) = if (expanded) Modifier else Modifier.semantics { contentDescription = title }
    NavigationRail(
        modifier = Modifier.railWidth(rail).railSwipe(rail, expanded) { model.prefs.chooseSidebarExpanded(it) },
        containerColor = theme.nav, contentColor = theme.onNav,
        header = {
            IconButton(onClick = { model.prefs.chooseSidebarExpanded(!expanded) }) {
                Icon(Icons.AutoMirrored.Filled.MenuOpen, if (expanded) "Collapse sidebar" else "Expand sidebar", Modifier.graphicsLayer { scaleX = if (expanded) -1f else 1f })
            }
        },
    ) {
        Column(Modifier.weight(1f).verticalScroll(androidx.compose.foundation.rememberScrollState()), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            tabs.forEachIndexed { index, tab ->
                NavigationRailItem(
                    selected = nav.selectedTab == index, onClick = { nav.select(index) },
                    icon = { TabIcon(tab, model) }, label = label(tab.title),
                    colors = itemColors, modifier = named(tab.title).testTag(tabTagFor(tab)),
                )
            }
        }
        HorizontalDivider(Modifier.width(56.dp).padding(vertical = 4.dp), color = theme.onNav.copy(alpha = 0.2f))
        if (browserOn) NavigationRailItem(
            selected = nav.selectedTab == tabs.size, onClick = { nav.select(tabs.size) },
            icon = { Icon(browserTab.icon, null) }, label = label(browserTab.title),
            colors = itemColors, modifier = named(browserTab.title),
        )
        NavigationRailItem(
            selected = nav.panel == Panel.ACCOUNTS, onClick = { nav.open(Panel.ACCOUNTS) },
            // Folded there is room for one avatar.
            icon = { if (signedIn) AccountsMenuIcon(book, model, maxShown = if (expanded) 3 else 1) else Icon(Icons.Filled.AccountCircle, null) },
            label = label(if (signedIn) "Accounts" else "Login"),
            colors = itemColors, modifier = named(if (signedIn) "Accounts" else "Login").padding(bottom = 8.dp).testTag(ACCOUNTS_BUTTON_TAG),
        )
    }
}

/** A tab's icon: the server's emoji or uploaded image when it set one, else a Material icon for the page. */
@Composable
fun TabIcon(tab: AppTab, model: AppModel, tint: Boolean = true) {
    val t = tab.tab
    when {
        t?.emojiIsInfo == true -> Icon(Icons.Filled.Info, tab.title)
        t?.emoji != null -> Text(t.emoji!!.trim().take(2), fontSize = 20.sp)
        t?.iconMediaId != null -> AsyncImage(model.endpoint.mediaUrl(t.iconMediaId!!, "small"), tab.title, Modifier.size(24.dp).clip(RoundedCornerShape(6.dp)))
        else -> Icon(tab.icon, tab.title)
    }
}

private fun routeTitle(route: Route): String = when (route) {
    is Route.Post, is Route.Federated -> "Post"
    is Route.Event -> "Event"
    is Route.Profile -> "Profile"
    is Route.Media -> "Media"
    is Route.UserList -> route.kind.title
    is Route.Search -> "Search"
    Route.MyMedia -> "My Media"
    Route.Sessions -> "Sessions"
    is Route.EditProfile -> "Edit Profile"
    is Route.ServerSettings -> "Server Settings"
    is Route.ServerInfo -> "Server Info"
    Route.Settings -> "Settings"
}

val LocalModel = androidx.compose.runtime.staticCompositionLocalOf<AppModel> { error("no AppModel") }

/**
 * The package of the reader's default browser (what answers a plain `https://` address), never this app: used to send a link to a browser
 * explicitly. Null when the system names none (a chooser would show), in which case the link goes out unscoped.
 */
internal fun defaultBrowserPackage(context: android.content.Context): String? {
    val probe = Intent(Intent.ACTION_VIEW, Uri.parse("https://www.example.com/")).addCategory(Intent.CATEGORY_BROWSABLE)
    val resolved = runCatching { context.packageManager.resolveActivity(probe, android.content.pm.PackageManager.MATCH_DEFAULT_ONLY) }.getOrNull()
    val name = resolved?.activityInfo?.packageName ?: return null
    return name.takeIf { it != context.packageName && it != "android" }
}
