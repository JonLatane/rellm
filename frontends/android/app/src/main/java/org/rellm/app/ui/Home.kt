package org.rellm.app.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import org.rellm.core.HomeConfig
import org.rellm.core.NavigationTab
import org.rellm.core.PredefinedPage
import org.rellm.core.feed.EventLayout

/** The Home tab as the server configured it: the Events strip over the Posts feed, just one of them, or a single post. */
@Composable
fun HomePage() {
    val model = LocalModel.current
    val branding by model.branding.collectAsState()
    val home = branding.tabs.home ?: HomeConfig()
    when (val target = home.target) {
        HomeConfig.Target.Events -> EventsPage("home")
        HomeConfig.Target.Posts -> PostsPage("home")
        is HomeConfig.Target.Post -> Column(Modifier.fillMaxSize()) {
            if (home.showsEventsStrip) HomeStrip(home)
            Box1 { PostDetailPage(model.endpoint.host, target.id) }
        }
        HomeConfig.Target.Feed -> Column(Modifier.fillMaxSize()) {
            HomeStrip(home)
            Box1 { PostsPage("home") }
        }
    }
}

@Composable
private fun Box1(content: @Composable () -> Unit) = androidx.compose.foundation.layout.Box(Modifier.fillMaxSize()) { content() }

@Composable
private fun HomeStrip(home: HomeConfig) {
    val model = LocalModel.current
    val events = remember("home-strip") {
        model.pageModel("events:home-strip") { EventsModel(model, embedded = true, remembersLayout = false, span = home.stripCalendarSpan, layout = if (home.stripAsRow) EventLayout.ROW else EventLayout.CALENDAR) }
    }
    Column(Modifier.fillMaxWidth().heightIn(max = 360.dp)) { EventsView(events, showSearch = false) }
}

@Composable
fun TabContent(tab: AppTab) {
    val target = tab.target
    val key = tab.id
    when (target) {
        is NavigationTab.Target.Page -> when (target.page) {
            PredefinedPage.HOME -> HomePage()
            PredefinedPage.EVENTS -> EventsPage(key)
            PredefinedPage.POSTS -> PostsPage(key)
            PredefinedPage.PEOPLE -> PeoplePage(key)
            PredefinedPage.ABOUT -> AboutPage()
            PredefinedPage.MARKET -> MarketPage()
            PredefinedPage.MEDIA -> MediaPage(key, null)
            PredefinedPage.VIDEO -> MediaPage(key, org.rellm.core.feed.MediaKind.VIDEO)
            PredefinedPage.AUDIO -> MediaPage(key, org.rellm.core.feed.MediaKind.AUDIO)
            PredefinedPage.IMAGES -> MediaPage(key, org.rellm.core.feed.MediaKind.IMAGE)
        }
        is NavigationTab.Target.Post -> PostTabPage(target.id)
        null -> HomePage()
        NavigationTab.Target.Profile -> ProfilePage(org.rellm.core.content.ProfileRef.Rellm(tab.tab?.path.orEmpty(), model().endpoint.host))
    }
}

@Composable private fun model() = LocalModel.current

@Composable
fun RouteContent(route: Route) {
    when (route) {
        is Route.Post -> PostDetailPage(route.host, route.id)
        is Route.Federated -> FederatedPostPage(route.source, route.id)
        is Route.Event -> EventDetailPage(route.host, route.id)
        is Route.Profile -> ProfilePage(route.ref)
        is Route.UserList -> UserListPage(route)
        is Route.Search -> PostsPage("search:${route.text}", initialSearch = route.text)
        Route.MyMedia -> MyMediaPage()
        Route.Sessions -> SessionsPage()
        is Route.EditProfile -> EditProfilePage(route.accountId)
        Route.Settings -> SettingsPage()
    }
}
