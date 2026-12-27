package org.rellm.core

import kotlinx.serialization.Serializable
import rellm.Federation
import rellm.ServerConfigurationOuterClass as Sc

/**
 * Everything the app shows that a server's admin controls: name, logo, colors and navigation. All of it is read
 * from the server at launch (`GetServerConfiguration`), so a branding change never needs an app rebuild.
 */
@Serializable
data class ServerBranding(
    val name: String? = null,
    val shortName: String? = null,
    val description: String? = null,
    val logo: Logo = Logo(),
    /** `ServerColors.primary` / `.navigation`: ARGB `uint32`s of which, as everywhere in Rellm, only the low 24 bits count. */
    val primaryColor: Long? = null,
    val navigationColor: Long? = null,
    val tabs: NavigationTabs = NavigationTabs(),
    /** The servers the admin recommends: federated Rellm servers, Mastodon instances and Bluesky AppViews. */
    val federation: FederationDefaults = FederationDefaults(),
    /** How wide the Events calendar starts out; null until a server has said. */
    val calendarSpan: CalendarSpan? = null,
    /** `MediaSettings.hls_streaming_enabled`: the server also serves its videos as HLS (`VideoStream`). Null until it has said. */
    val streamsVideo: Boolean? = null,
    /** `ExternalCDNConfig.frontend_host`, lowercased: the public address the server says it has, which its push links name. */
    val frontendHost: String? = null,
    /** `EventSettings.show_started_or_long_events_by_default`: the Events filter starts *off* when true. */
    val showStartedOrLongEventsByDefault: Boolean? = null,
    val calendarLookbackDays: Int? = null,
    val defaultPostsSort: DefaultPostsSort? = null,
) {
    @Serializable
    data class Logo(
        val squareMediaId: String? = null, val squareMediaIdDark: String? = null,
        val wideMediaId: String? = null, val wideMediaIdDark: String? = null,
    )

    enum class DefaultPostsSort { RECENT, POPULAR, FOLLOWING }

    /** Whether the Events filter starts on: unless the server chose to show everything (a server that has said nothing: on). */
    val hidesStartedOrLongEventsByDefault: Boolean get() = showStartedOrLongEventsByDefault != true

    /** How the Posts feed starts out (`PostSettings.default_sort`; a server that has said nothing: Recent). */
    val defaultFeedMode: FeedMode
        get() = when (defaultPostsSort) {
            DefaultPostsSort.POPULAR -> FeedMode.POPULAR
            DefaultPostsSort.FOLLOWING -> FeedMode.FOLLOWING
            else -> FeedMode.RECENT
        }

    fun displayName(fallback: String): String = listOf(name, shortName).firstNotNullOfOrNull { it?.trim()?.takeIf(String::isNotEmpty) } ?: fallback

    fun shortDisplayName(fallback: String): String = listOf(shortName, name).firstNotNullOfOrNull { it?.trim()?.takeIf(String::isNotEmpty) } ?: fallback

    val primary: RGBColor get() = RGBColor(primaryColor ?: DEFAULT_PRIMARY_COLOR)
    val navigation: RGBColor get() = RGBColor(navigationColor ?: DEFAULT_NAVIGATION_COLOR)

    /**
     * The Elm app's `UI.ServerTheme.fromColorMetas` for this server's colors in one appearance: the single place the app turns branding
     * into colors, so links, tints and fills follow the web app's rules (anchor, contrast, accent...) and nothing derives its own.
     */
    fun serverTheme(dark: Boolean) = ServerTheme(
        ColorMeta.fromArgb(primaryColor ?: DEFAULT_PRIMARY_COLOR), ColorMeta.fromArgb(navigationColor ?: DEFAULT_NAVIGATION_COLOR), dark,
    )

    /** The square logo's media ID for the given appearance, falling back to the other appearance's. */
    fun squareLogoMediaId(dark: Boolean): String? {
        val preferred = if (dark) logo.squareMediaIdDark else logo.squareMediaId
        val other = if (dark) logo.squareMediaId else logo.squareMediaIdDark
        return listOf(preferred, other).firstOrNull { !it.isNullOrEmpty() }
    }

    /** Ids of the posts that the server's navigation features: tabs, the Home override and its pinned posts. */
    val customNavPostIds: Set<String>
        get() = buildSet {
            for (tab in tabs.tabs) (tab.target as? NavigationTab.Target.Post)?.id?.takeIf { it.isNotEmpty() }?.let(::add)
            tabs.home?.let { home ->
                (home.target as? HomeConfig.Target.Post)?.id?.let(::add)
                addAll(home.pinnedPostIds)
            }
        }

    companion object {
        /** Used until a server has ever answered: Rellm's own defaults and the default tab set. */
        val FALLBACK = ServerBranding()
        const val DEFAULT_PRIMARY_COLOR = 0x424242L
        const val DEFAULT_NAVIGATION_COLOR = 0xFFFFFFL

        /** Reads the branding out of a serialized `ServerConfiguration` message. A malformed optional block costs only itself. */
        fun decode(bytes: ByteArray): ServerBranding = from(Sc.ServerConfiguration.parseFrom(bytes))

        fun from(config: Sc.ServerConfiguration): ServerBranding {
            var branding = ServerBranding()
            if (config.hasServerInfo()) {
                val info = config.serverInfo
                branding = branding.copy(
                    name = if (info.hasName()) info.name else null,
                    shortName = if (info.hasShortName()) info.shortName else null,
                    description = if (info.hasDescription()) info.description else null,
                )
                if (info.hasLogo()) {
                    val l = info.logo
                    branding = branding.copy(
                        logo = Logo(
                            if (l.hasSquareMediaId()) l.squareMediaId else null, if (l.hasSquareMediaIdDark()) l.squareMediaIdDark else null,
                            if (l.hasWideMediaId()) l.wideMediaId else null, if (l.hasWideMediaIdDark()) l.wideMediaIdDark else null,
                        ),
                    )
                }
                if (info.hasColors()) {
                    val c = info.colors
                    branding = branding.copy(
                        primaryColor = if (c.hasPrimary()) c.primary.toLong() and 0xFFFFFFFFL else null,
                        navigationColor = if (c.hasNavigation()) c.navigation.toLong() and 0xFFFFFFFFL else null,
                    )
                }
            }
            if (config.hasExternalCdnConfig()) branding = branding.copy(frontendHost = config.externalCdnConfig.frontendHost.lowercase().ifEmpty { null })
            if (config.hasFederationInfo()) branding = branding.copy(federation = FederationDefaults.from(config.federationInfo))
            if (config.hasCustomTabs()) branding = branding.copy(tabs = NavigationTabs.from(config.customTabs))
            if (config.hasPostSettings()) {
                branding = branding.copy(
                    defaultPostsSort = when (config.postSettings.defaultSort) {
                        Sc.DefaultPostsSort.DEFAULT_POSTS_SORT_POPULAR -> DefaultPostsSort.POPULAR
                        Sc.DefaultPostsSort.DEFAULT_POSTS_SORT_FOLLOWING -> DefaultPostsSort.FOLLOWING
                        else -> DefaultPostsSort.RECENT
                    },
                )
            }
            if (config.hasMediaSettings()) branding = branding.copy(streamsVideo = config.mediaSettings.hlsStreamingEnabled)
            if (config.hasEventSettings()) {
                val e = config.eventSettings
                branding = branding.copy(
                    calendarSpan = CalendarSpan.of(e.defaultCalendarDisplayModeValue),
                    showStartedOrLongEventsByDefault = e.showStartedOrLongEventsByDefault,
                    calendarLookbackDays = if (e.hasCalendarLookbackDays()) e.calendarLookbackDays else null,
                )
            }
            return branding
        }
    }
}

/** How wide a calendar looks (`CalendarDisplayMode`). */
@Serializable
enum class CalendarSpan(val raw: Int) {
    WEEK(0), MONTH(1), DAY(3);

    companion object {
        fun of(raw: Int) = entries.firstOrNull { it.raw == raw } ?: WEEK
    }
}

// MARK: Navigation

/** The server's navigation (`CustomNavigationTabSet`). */
@Serializable
data class NavigationTabs(
    /** The tabs after Home. With [customized] false ("the server didn't customize") the default Events/Posts/People/About set is shown instead. */
    val tabs: List<NavigationTab> = emptyList(),
    /** The server has its own tab set. One with no tabs in it is an admin who removed them all (as on the web): only Home is shown. */
    val customized: Boolean = false,
    /** What the Home tab shows, when the server customized it. */
    val home: HomeConfig? = null,
) {
    /** The tabs to show, after the always-present Home tab. */
    val effectiveTabs: List<NavigationTab> get() = if (customized) tabs else NavigationTab.DEFAULTS

    companion object {
        fun from(set: Sc.CustomNavigationTabSet): NavigationTabs = NavigationTabs(
            tabs = set.tabsList.mapNotNull { NavigationTab.from(it) },
            customized = true,
            home = if (set.hasHome()) HomeConfig.from(set.home) else null,
        )
    }
}

/** The app's predefined pages (`NavigationTab` enum in `server_configuration.proto`). */
@Serializable
enum class PredefinedPage(val raw: Int, val defaultPath: String, val defaultTitle: String) {
    HOME(0, "", "Home"),
    EVENTS(10, "events", "Events"),
    POSTS(11, "posts", "Posts"),
    PEOPLE(12, "people", "People"),
    ABOUT(15, "about", "About"),
    MARKET(16, "market", "Market"),
    MEDIA(17, "media", "Media"),
    VIDEO(18, "video", "Video"),
    AUDIO(19, "audio", "Audio"),
    IMAGES(20, "images", "Images");

    companion object {
        fun of(raw: Int) = entries.firstOrNull { it.raw == raw }
    }
}

/** One tab of the server's navigation (`CustomNavigationTab`). */
@Serializable
data class NavigationTab(
    val target: Target,
    val path: String,
    val title: String? = null,
    val emoji: String? = null,
    val iconMediaId: String? = null,
) {
    @Serializable
    sealed interface Target {
        @Serializable data class Page(val page: PredefinedPage) : Target

        /** A specific post, reachable at `path`. */
        @Serializable data class Post(val id: String) : Target

        /** A user's profile; `path` is their username. */
        @Serializable data object Profile : Target
    }

    val id: String get() = "tab:$webPath"

    /** The URL path (with leading slash) the tab's web page lives at. */
    val webPath: String
        get() = when {
            path.isNotEmpty() -> "/$path"
            target is Target.Page -> "/${target.page.defaultPath}"
            else -> "/"
        }

    val resolvedTitle: String
        get() {
            title?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }
            return when (target) {
                is Target.Page -> target.page.defaultTitle
                else -> {
                    val words = path.replace('-', ' ').replace('_', ' ')
                    if (words.isEmpty()) "Page" else words.substring(0, 1).uppercase() + words.substring(1)
                }
            }
        }

    /**
     * Whether the tab's emoji is a plain "info" glyph (an About tab is usually given a bare "i" or the "ℹ" emoji, which
     * draws poorly): drawn as the "i in a circle" icon instead.
     */
    val emojiIsInfo: Boolean
        get() {
            val e = emoji ?: return false
            val glyph = e.filter { it != '︎' && it != '️' && !it.isWhitespace() }
            return glyph in listOf("i", "I", "ℹ", "ⓘ") || glyph == "🛈"
        }

    companion object {
        val DEFAULTS = listOf(PredefinedPage.EVENTS, PredefinedPage.POSTS, PredefinedPage.PEOPLE, PredefinedPage.ABOUT)
            .map { NavigationTab(Target.Page(it), it.defaultPath) }

        /** A tab whose target this app doesn't know (a newer server's page) is dropped, not shown as a broken tab. */
        fun from(tab: Sc.CustomNavigationTab): NavigationTab? {
            val target: Target = when (tab.targetCase) {
                Sc.CustomNavigationTab.TargetCase.TAB -> PredefinedPage.of(tab.tabValue)?.let { Target.Page(it) } ?: return null
                Sc.CustomNavigationTab.TargetCase.POST_ID -> Target.Post(tab.postId)
                Sc.CustomNavigationTab.TargetCase.IS_PROFILE -> if (tab.isProfile) Target.Profile else return null
                else -> return null
            }
            // A tab with no path can only be a predefined page at its reserved path -- except Home, which is `/`, is always shown
            // first by the app, and would be duplicated. A post or profile tab with no path has nowhere to go.
            if (tab.path.isEmpty() && (target is Target.Post || target is Target.Profile || (target is Target.Page && target.page == PredefinedPage.HOME))) return null
            return NavigationTab(
                target, tab.path,
                if (tab.hasTitle()) tab.title else null,
                if (tab.iconCase == Sc.CustomNavigationTab.IconCase.EMOJI_ICON) tab.emojiIcon else null,
                if (tab.iconCase == Sc.CustomNavigationTab.IconCase.ICON_MEDIA_ID) tab.iconMediaId else null,
            )
        }
    }
}

/** What the Home tab shows (`CustomHomePage`). */
@Serializable
data class HomeConfig(
    val target: Target = Target.Feed,
    /** Posts pinned to the top, in the order the admin set. */
    val pinnedPostIds: List<String> = emptyList(),
    /** Only meaningful for [Target.Post]: the strip sits above that post. */
    val showEventsStrip: Boolean = false,
    /** The strip opens as a row (else as a calendar). */
    val stripAsRow: Boolean = false,
    val stripCalendarSpan: CalendarSpan = CalendarSpan.WEEK,
) {
    @Serializable
    sealed interface Target {
        /** The default: the Events strip over the Posts feed. */
        @Serializable data object Feed : Target
        @Serializable data object Events : Target
        @Serializable data object Posts : Target

        /** One post instead of the feed. */
        @Serializable data class Post(val id: String) : Target
    }

    /** Whether the Events strip shows over the content: always for the default feed, never when the target already is Events or Posts. */
    val showsEventsStrip: Boolean
        get() = when (target) {
            Target.Feed -> true
            Target.Events, Target.Posts -> false
            is Target.Post -> showEventsStrip
        }

    /** Whether Home has a search box: a single post has nothing to search, unless the events strip is over it. */
    val searchable: Boolean get() = if (target is Target.Post) showsEventsStrip else true

    companion object {
        fun from(page: Sc.CustomHomePage): HomeConfig {
            val target: Target = when (page.targetCase) {
                Sc.CustomHomePage.TargetCase.TAB -> when (page.tabValue) {
                    PredefinedPage.EVENTS.raw -> Target.Events
                    PredefinedPage.POSTS.raw -> Target.Posts
                    else -> Target.Feed
                }
                Sc.CustomHomePage.TargetCase.POST_ID -> if (page.postId.isNotEmpty()) Target.Post(page.postId) else Target.Feed
                else -> Target.Feed
            }
            return HomeConfig(
                target, page.pinnedPostIdsList.filter { it.isNotEmpty() }, page.showEventsStrip, page.defaultEventsStripToRow,
                CalendarSpan.of(page.defaultEventsStripCalendarDisplayModeValue),
            )
        }
    }
}

// MARK: Federation defaults

/**
 * The servers a Rellm server recommends (`FederationInfo`), which the app offers -- and, for the ones the admin marks, adds
 * -- at startup so a new reader sees the same feeds the web app shows. Secrets are never serialized to clients.
 */
@Serializable
data class FederationDefaults(
    val servers: List<Entry> = emptyList(),
    val mastodon: List<Entry> = emptyList(),
    val bluesky: List<Entry> = emptyList(),
) {
    @Serializable
    data class Entry(
        val host: String,
        /** "Add it by default." */
        val configured: Boolean = false,
        /** "Add it and show it alongside the main server by default." */
        val pinned: Boolean = false,
        /** A Bluesky AppView's logo (an `https://` URL; the server's own image). */
        val logoUrl: String? = null,
    ) {
        /** Whether it is added at all: pinned implies configured. */
        val added: Boolean get() = configured || pinned
    }

    val isEmpty: Boolean get() = servers.isEmpty() && mastodon.isEmpty() && bluesky.isEmpty()

    companion object {
        /** Entries with no usable host are dropped, as are repeats. */
        fun from(info: Federation.FederationInfo): FederationDefaults {
            fun entry(host: String, configured: Boolean, pinned: Boolean, logo: String? = null): Entry? {
                val clean = host.trim().lowercase()
                if (ServerEndpoint(clean) == null) return null
                return Entry(clean, configured, pinned, logo?.takeIf { it.startsWith("https://") })
            }
            return FederationDefaults(
                servers = info.serversList.mapNotNull { entry(it.host, it.configuredByDefault, it.pinnedByDefault) }.distinctBy { it.host },
                mastodon = info.mastodonServersList.mapNotNull { entry(it.domain, it.configuredByDefault, it.pinnedByDefault) }.distinctBy { it.host },
                bluesky = info.blueskyServersList.mapNotNull { entry(it.host, it.configuredByDefault, it.pinnedByDefault, if (it.hasLogoUrl()) it.logoUrl else null) }.distinctBy { it.host },
            )
        }
    }
}

/** What the Posts feed shows (`FeedMode` in the iOS app). */
enum class FeedMode(val title: String, val postsTitle: String) {
    RECENT("Recent", "Recent Posts"),
    POPULAR("Popular", "Recently Popular Posts"),
    FOLLOWING("Following", "Following Posts");

    val order: FeedOrder get() = if (this == POPULAR) FeedOrder.RANK else FeedOrder.RECENCY

    /** A search wins over the sort, and a cutoff over Popular (which is ranked, not dated). */
    fun effective(search: String?, before: java.time.Instant?): FeedMode = when {
        !search.isNullOrBlank() -> RECENT
        before != null && this == POPULAR -> RECENT
        else -> this
    }

    fun order(search: String?, before: java.time.Instant? = null): FeedOrder =
        if (!search.isNullOrBlank()) FeedOrder.RANK else effective(null, before).order
}

enum class FeedOrder { RECENCY, RANK }
