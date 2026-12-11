package org.rellm.app.ui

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
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.People
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.ShoppingCart
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Article
import androidx.compose.material.icons.filled.VideoLibrary
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.NavigationRail
import androidx.compose.material3.NavigationRailItem
import androidx.compose.material3.NavigationRailItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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

/** One entry of the tab bar: the always-first Home, then the server's own tabs. */
data class AppTab(val id: String, val title: String, val target: NavigationTab.Target?, val tab: NavigationTab?, val icon: ImageVector)

fun tabsOf(branding: ServerBranding): List<AppTab> {
    val home = AppTab("home", "Home", NavigationTab.Target.Page(PredefinedPage.HOME), null, Icons.Filled.Home)
    return listOf(home) + branding.tabs.effectiveTabs.map { tab ->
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
        if (LocalInPictureInPicture.current && model.video.isOpen) { PictureInPictureSurface(); return@RellmTheme }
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

@Composable
fun Shell(model: AppModel, branding: ServerBranding) {
    val theme = LocalAppTheme.current
    val tabs = remember(branding) { tabsOf(branding) }
    val nav = remember { Nav { tabs.size } }.also { it.mainHost = model.endpoint.host }
    val context = LocalContext.current
    val wide = LocalConfiguration.current.screenWidthDp >= 720
    if (nav.selectedTab >= tabs.size) nav.selectedTab = 0

    // External links open in a Custom Tab; the app's own addresses never get here (Nav.openLink handles them).
    LaunchedEffect(nav.externalLink) {
        val url = nav.externalLink ?: return@LaunchedEffect
        nav.externalLink = null
        runCatching { CustomTabsIntent.Builder().build().launchUrl(context, Uri.parse(url)) }
            .onFailure { runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } }
    }
    // The browser handing a Mastodon sign-in back (even to an app started fresh by it) opens the Accounts panel, which finishes it.
    val mastodonCallback by model.mastodonCallback.collectAsState()
    LaunchedEffect(mastodonCallback) { if (mastodonCallback != null) nav.open(Panel.ACCOUNTS) }
    BackHandler(enabled = nav.panel != null || nav.current.isNotEmpty() || nav.selectedTab != 0) {
        when {
            nav.panel != null -> nav.closePanel()
            nav.current.isNotEmpty() -> nav.pop()
            else -> nav.selectedTab = 0
        }
    }

    androidx.compose.runtime.CompositionLocalProvider(LocalNav provides nav, LocalModel provides model) {
        Scaffold(
            containerColor = theme.background,
            contentWindowInsets = WindowInsets(0),
            topBar = { AppTopBar(model, branding, tabs) },
            bottomBar = { Column { AudioMiniPlayer(); if (!wide) AppBottomBar(branding, tabs, model) } },
        ) { padding ->
            Row(Modifier.fillMaxSize().padding(padding)) {
                if (wide) AppRail(branding, tabs, model)
                Box(Modifier.weight(1f).fillMaxSize()) {
                    Content(tabs)
                    // A video whose post has scrolled away carries on in a small window over the page.
                    VideoMiniPlayer(Modifier.align(Alignment.BottomEnd))
                }
            }
        }
        Panels(model)
        AudioPlayerSheet()
        VideoViewer()
    }
}

@Composable
private fun Content(tabs: List<AppTab>) {
    val nav = LocalNav.current
    val top = nav.current.lastOrNull()
    AnimatedContent(
        targetState = top to nav.selectedTab,
        transitionSpec = {
            val deeper = (targetState.first != null) && (initialState.first == null || nav.current.size >= 1) && targetState.second == initialState.second
            if (targetState.second != initialState.second) fadeIn(tween(160)) togetherWith fadeOut(tween(120))
            else if (targetState.first != null && initialState.first == null) slideInHorizontally(tween(220)) { it / 5 } + fadeIn(tween(220)) togetherWith fadeOut(tween(160))
            else fadeIn(tween(200)) togetherWith slideOutHorizontally(tween(200)) { it / 5 } + fadeOut(tween(160))
        },
        label = "page",
    ) { (route, tabIndex) ->
        val tab = tabs[tabIndex.coerceIn(0, tabs.lastIndex)]
        androidx.compose.runtime.CompositionLocalProvider(LocalMediaScope provides (route?.let { "route:$it" } ?: "tab:${tab.id}")) {
            if (route != null) RouteContent(route) else TabContent(tab)
        }
    }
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
    TopAppBar(
        colors = TopAppBarDefaults.topAppBarColors(containerColor = theme.primary, titleContentColor = theme.onPrimary, actionIconContentColor = theme.onPrimary, navigationIconContentColor = theme.onPrimary),
        title = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Medium) },
        navigationIcon = {
            if (route != null) {
                IconButton(onClick = { nav.pop() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
            } else if (logo != null) {
                AsyncImage(logo, null, Modifier.padding(start = 14.dp, end = 4.dp).size(30.dp).clip(RoundedCornerShape(7.dp)))
            } else {
                Image(painterResource(R.drawable.brand_logo), null, Modifier.padding(start = 14.dp, end = 4.dp).size(30.dp).clip(RoundedCornerShape(7.dp)))
            }
        },
        actions = {
            val signedIn = book.rellm.any { it.enabled && !it.needsPassword } || book.enabledMastodon.isNotEmpty() || book.enabledBluesky.isNotEmpty()
            CountedIcon(Icons.Filled.Email, "Messages", badges.messages, badges.tags, { nav.open(Panel.MESSAGES) }, bottomStart = badges.notes, topStart = badges.adminNotes, busy = book.rellm.any { it.enabled && !it.needsPassword } && !inboxLoaded)
            CountedIcon(Icons.Filled.Star, "Starred", badges.starsHere, badges.starsServer, { nav.open(Panel.STARRED) }, bottomEndMore = badges.starsServerMore, bottomEndBusy = badges.starsLoading && badges.starsServer == 0)
            IconButton(onClick = { nav.open(Panel.CREATE) }) { Icon(Icons.Filled.Add, "Create") }
            if (signedIn) {
                IconButton(onClick = { nav.open(Panel.ACCOUNTS) }) { AccountsMenuIcon(book, model) }
            } else {
                TextButton(onClick = { nav.open(Panel.ACCOUNTS) }) { Text("Login", color = theme.onPrimary) }
            }
        },
    )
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
                    if (count > 99) "99+" else if (more) "$count+" else "$count", color = Color.White, fontSize = 9.sp, fontWeight = FontWeight.Bold, maxLines = 1,
                    modifier = Modifier.align(alignment).clip(CircleShape).background(color).padding(horizontal = 4.dp, vertical = 1.dp),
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
private fun AppBottomBar(branding: ServerBranding, tabs: List<AppTab>, model: AppModel) {
    val theme = LocalAppTheme.current
    val nav = LocalNav.current
    var more by remember { mutableStateOf(false) }
    val visible = if (tabs.size <= 5) tabs else tabs.take(4)
    val overflow = if (tabs.size <= 5) emptyList() else tabs.drop(4)
    NavigationBar(containerColor = theme.nav, contentColor = theme.onNav, tonalElevation = 0.dp) {
        visible.forEachIndexed { index, tab ->
            NavigationBarItem(
                selected = nav.selectedTab == index, onClick = { nav.select(index) },
                icon = { TabIcon(tab, model) }, label = { Text(tab.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 11.sp) },
                colors = NavigationBarItemDefaults.colors(
                    selectedIconColor = theme.onNav, selectedTextColor = theme.onNav, unselectedIconColor = theme.onNav.copy(alpha = 0.65f), unselectedTextColor = theme.onNav.copy(alpha = 0.65f),
                    indicatorColor = theme.onNav.copy(alpha = 0.16f),
                ),
            )
        }
        if (overflow.isNotEmpty()) {
            NavigationBarItem(
                selected = nav.selectedTab >= 4, onClick = { more = true },
                icon = {
                    Box { Icon(Icons.Filled.MoreHoriz, "More")
                        DropdownMenu(more, { more = false }) {
                            overflow.forEachIndexed { i, tab -> DropdownMenuItem(text = { Text(tab.title) }, leadingIcon = { TabIcon(tab, model, tint = false) }, onClick = { more = false; nav.select(4 + i) }) }
                        }
                    }
                },
                label = { Text("More", fontSize = 11.sp) },
                colors = NavigationBarItemDefaults.colors(selectedIconColor = theme.onNav, selectedTextColor = theme.onNav, unselectedIconColor = theme.onNav.copy(alpha = 0.65f), unselectedTextColor = theme.onNav.copy(alpha = 0.65f), indicatorColor = theme.onNav.copy(alpha = 0.16f)),
            )
        }
    }
}

@Composable
private fun AppRail(branding: ServerBranding, tabs: List<AppTab>, model: AppModel) {
    val theme = LocalAppTheme.current
    val nav = LocalNav.current
    NavigationRail(containerColor = theme.nav, contentColor = theme.onNav) {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.Center) {
            tabs.forEachIndexed { index, tab ->
                NavigationRailItem(
                    selected = nav.selectedTab == index, onClick = { nav.select(index) },
                    icon = { TabIcon(tab, model) }, label = { Text(tab.title, maxLines = 1, fontSize = 11.sp) },
                    colors = NavigationRailItemDefaults.colors(
                        selectedIconColor = theme.onNav, selectedTextColor = theme.onNav, unselectedIconColor = theme.onNav.copy(alpha = 0.65f), unselectedTextColor = theme.onNav.copy(alpha = 0.65f),
                        indicatorColor = theme.onNav.copy(alpha = 0.16f),
                    ),
                )
            }
        }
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
    is Route.UserList -> route.kind.title
    is Route.Search -> "Search"
    Route.MyMedia -> "My Media"
    Route.Sessions -> "Sessions"
    is Route.EditProfile -> "Edit Profile"
    is Route.ServerSettings -> "Server Settings"
    Route.Settings -> "Settings"
}

val LocalModel = androidx.compose.runtime.staticCompositionLocalOf<AppModel> { error("no AppModel") }
