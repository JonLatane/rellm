package org.rellm.core.feed

import rellm.Federation
import rellm.Permissions
import rellm.ServerConfigurationOuterClass.AuthenticationFeature
import rellm.ServerConfigurationOuterClass.CalendarDisplayMode
import rellm.ServerConfigurationOuterClass.ClusterResources
import rellm.ServerConfigurationOuterClass.ContactProtocol
import rellm.ServerConfigurationOuterClass.ContactVerificationAPI
import rellm.ServerConfigurationOuterClass.CustomHomePage
import rellm.ServerConfigurationOuterClass.CustomNavigationTab
import rellm.ServerConfigurationOuterClass.CustomNavigationTabSet
import rellm.ServerConfigurationOuterClass.EmailVerificationAPI
import rellm.ServerConfigurationOuterClass.ExternalCDNConfig
import rellm.ServerConfigurationOuterClass.NavigationTab
import rellm.ServerConfigurationOuterClass.NavigationTabStyle
import rellm.ServerConfigurationOuterClass.PrivateUserStrategy
import rellm.ServerConfigurationOuterClass.DefaultPostsSort
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import rellm.VisibilityModeration.Moderation
import rellm.VisibilityModeration.Visibility

// Editing a server's configuration (the admin's side of the web app's Server Information page, minus its custom CSS). Every save reads a fresh copy of the configuration, changes only the part
// being edited and writes it back, as `ConfigureServer` replaces the whole thing.

/** The About tab: the server's name, descriptions and policies. A blank text clears it. */
data class ServerAboutDraft(
    val name: String = "", val shortName: String = "", val description: String = "", val privacyPolicy: String = "", val mediaPolicy: String = "",
    val disableCountabilibar: Boolean = false,
) {
    fun apply(configuration: ServerConfiguration.Builder) {
        fun text(value: String): String? = value.takeIf { it.isNotBlank() }
        val info = configuration.serverInfo.toBuilder()
        text(name)?.let { info.name = it } ?: info.clearName()
        text(shortName)?.let { info.shortName = it } ?: info.clearShortName()
        text(description)?.let { info.description = it } ?: info.clearDescription()
        text(privacyPolicy)?.let { info.privacyPolicy = it } ?: info.clearPrivacyPolicy()
        text(mediaPolicy)?.let { info.mediaPolicy = it } ?: info.clearMediaPolicy()
        info.disableCountabilibar = disableCountabilibar
        configuration.serverInfo = info.build()
    }

    companion object {
        fun of(configuration: ServerConfiguration): ServerAboutDraft {
            val info = configuration.serverInfo
            return ServerAboutDraft(
                if (info.hasName()) info.name else "", if (info.hasShortName()) info.shortName else "", if (info.hasDescription()) info.description else "",
                if (info.hasPrivacyPolicy()) info.privacyPolicy else "", if (info.hasMediaPolicy()) info.mediaPolicy else "",
                info.hasDisableCountabilibar() && info.disableCountabilibar,
            )
        }
    }
}

enum class FeatureKind(val label: String) { PEOPLE("People"), GROUPS("Groups"), POSTS("Posts"), EVENTS("Events"), MEDIA("Media") }

/** The settings every feature has, plus the few only some have (the others ignore them). */
data class FeatureDraft(
    val visible: Boolean = true, val defaultModeration: Moderation = Moderation.UNMODERATED, val defaultVisibility: Visibility = Visibility.SERVER_PUBLIC,
    val aliasSingular: String = "", val aliasPlural: String = "",
    // Posts and events.
    val enableReplies: Boolean = true,
    // Posts.
    val defaultSort: DefaultPostsSort = DefaultPostsSort.DEFAULT_POSTS_SORT_RECENT,
    // Events.
    val calendarLookbackDays: String = "", val calendarDisplayMode: CalendarDisplayMode = CalendarDisplayMode.CALENDAR_DISPLAY_WEEK, val showStartedOrLongEventsByDefault: Boolean = false,
    // Media.
    val defaultUserAllocationBytes: Long = 0, val serverAllocationBytes: Long = 0, val blockCorsAnonymousMediaAccess: Boolean = false,
    val licensedMediaVisibleGlobally: Boolean = false, val hlsStreamingEnabled: Boolean = false, val disableLinkPreviewImages: Boolean = false,
    val preferMetadataForLinkPreviewImages: Boolean = false,
) {
    /** Writes this draft into one feature's settings. Usage figures the server computes are left alone. */
    fun apply(configuration: ServerConfiguration.Builder, kind: FeatureKind) {
        fun alias(value: String): String? = value.trim().takeIf { it.isNotEmpty() }
        when (kind) {
            FeatureKind.PEOPLE -> configuration.peopleSettings = configuration.peopleSettings.toBuilder().also {
                it.visible = visible; it.defaultModeration = defaultModeration; it.defaultVisibility = defaultVisibility
                alias(aliasSingular)?.let { a -> it.aliasSingular = a } ?: it.clearAliasSingular()
                alias(aliasPlural)?.let { a -> it.aliasPlural = a } ?: it.clearAliasPlural()
            }.build()
            FeatureKind.GROUPS -> configuration.groupSettings = configuration.groupSettings.toBuilder().also {
                it.visible = visible; it.defaultModeration = defaultModeration; it.defaultVisibility = defaultVisibility
                alias(aliasSingular)?.let { a -> it.aliasSingular = a } ?: it.clearAliasSingular()
                alias(aliasPlural)?.let { a -> it.aliasPlural = a } ?: it.clearAliasPlural()
            }.build()
            FeatureKind.POSTS -> configuration.postSettings = configuration.postSettings.toBuilder().also {
                it.visible = visible; it.defaultModeration = defaultModeration; it.defaultVisibility = defaultVisibility
                alias(aliasSingular)?.let { a -> it.aliasSingular = a } ?: it.clearAliasSingular()
                alias(aliasPlural)?.let { a -> it.aliasPlural = a } ?: it.clearAliasPlural()
                it.enableReplies = enableReplies; it.defaultSort = defaultSort
            }.build()
            FeatureKind.EVENTS -> configuration.eventSettings = configuration.eventSettings.toBuilder().also {
                it.visible = visible; it.defaultModeration = defaultModeration; it.defaultVisibility = defaultVisibility
                alias(aliasSingular)?.let { a -> it.aliasSingular = a } ?: it.clearAliasSingular()
                alias(aliasPlural)?.let { a -> it.aliasPlural = a } ?: it.clearAliasPlural()
                it.enableReplies = enableReplies
                calendarLookbackDays.trim().toIntOrNull()?.takeIf { d -> d >= 0 }?.let { d -> it.calendarLookbackDays = d } ?: it.clearCalendarLookbackDays()
                it.defaultCalendarDisplayMode = calendarDisplayMode; it.showStartedOrLongEventsByDefault = showStartedOrLongEventsByDefault
            }.build()
            FeatureKind.MEDIA -> configuration.mediaSettings = configuration.mediaSettings.toBuilder().also {
                it.visible = visible; it.defaultModeration = defaultModeration; it.defaultVisibility = defaultVisibility
                it.defaultUserMediaAllocationBytes = defaultUserAllocationBytes; it.serverMediaAllocationBytes = serverAllocationBytes
                it.blockCorsAnonymousMediaAccess = blockCorsAnonymousMediaAccess; it.licensedMediaVisibleGlobally = licensedMediaVisibleGlobally
                it.hlsStreamingEnabled = hlsStreamingEnabled; it.disableLinkPreviewImages = disableLinkPreviewImages
                it.preferMetadataForLinkPreviewImages = preferMetadataForLinkPreviewImages
            }.build()
        }
    }

    companion object {
        fun of(configuration: ServerConfiguration, kind: FeatureKind): FeatureDraft = when (kind) {
            FeatureKind.PEOPLE -> configuration.peopleSettings.let {
                FeatureDraft(it.visible, it.defaultModeration, it.defaultVisibility, if (it.hasAliasSingular()) it.aliasSingular else "", if (it.hasAliasPlural()) it.aliasPlural else "")
            }
            FeatureKind.GROUPS -> configuration.groupSettings.let {
                FeatureDraft(it.visible, it.defaultModeration, it.defaultVisibility, if (it.hasAliasSingular()) it.aliasSingular else "", if (it.hasAliasPlural()) it.aliasPlural else "")
            }
            FeatureKind.POSTS -> configuration.postSettings.let {
                FeatureDraft(
                    it.visible, it.defaultModeration, it.defaultVisibility, if (it.hasAliasSingular()) it.aliasSingular else "", if (it.hasAliasPlural()) it.aliasPlural else "",
                    enableReplies = if (it.hasEnableReplies()) it.enableReplies else true, defaultSort = it.defaultSort,
                )
            }
            FeatureKind.EVENTS -> configuration.eventSettings.let {
                FeatureDraft(
                    it.visible, it.defaultModeration, it.defaultVisibility, if (it.hasAliasSingular()) it.aliasSingular else "", if (it.hasAliasPlural()) it.aliasPlural else "",
                    enableReplies = if (it.hasEnableReplies()) it.enableReplies else true,
                    calendarLookbackDays = if (it.hasCalendarLookbackDays()) it.calendarLookbackDays.toString() else "",
                    calendarDisplayMode = it.defaultCalendarDisplayMode, showStartedOrLongEventsByDefault = it.showStartedOrLongEventsByDefault,
                )
            }
            FeatureKind.MEDIA -> configuration.mediaSettings.let {
                FeatureDraft(
                    it.visible, it.defaultModeration, it.defaultVisibility, defaultUserAllocationBytes = it.defaultUserMediaAllocationBytes, serverAllocationBytes = it.serverMediaAllocationBytes,
                    blockCorsAnonymousMediaAccess = it.blockCorsAnonymousMediaAccess, licensedMediaVisibleGlobally = it.licensedMediaVisibleGlobally, hlsStreamingEnabled = it.hlsStreamingEnabled,
                    disableLinkPreviewImages = it.disableLinkPreviewImages, preferMetadataForLinkPreviewImages = it.preferMetadataForLinkPreviewImages,
                )
            }
        }
    }
}

/** A byte size typed as a number and a unit. "MB"/"GB" are binary (1024-based), as everywhere in the apps. */
enum class ByteUnit(val label: String, val bytes: Long) {
    MEGABYTES("MB", 1L shl 20), GIGABYTES("GB", 1L shl 30);

    /** The bytes for a typed amount (decimals allowed); null when it isn't a non-negative number. */
    fun bytesForText(text: String): Long? {
        val value = text.trim().replace(',', '.').toDoubleOrNull() ?: return null
        if (value < 0 || !value.isFinite()) return null
        val total = Math.round(value * bytes.toDouble()).toDouble()
        // Larger than a 64-bit byte count can hold is not a size.
        if (total >= 9.2e18) return null
        return total.toLong()
    }

    companion object {
        /** The largest unit that shows a whole-looking number: 3 GB, 512 MB, 1.5 GB. */
        fun display(bytes: Long): Pair<String, ByteUnit> {
            val unit = if (bytes >= GIGABYTES.bytes) GIGABYTES else MEGABYTES
            val value = bytes.toDouble() / unit.bytes
            val text = if (value == Math.rint(value)) value.toLong().toString() else String.format(java.util.Locale.ROOT, "%.2f", value)
            return text to unit
        }
    }
}

/** The three permission sets a server hands out by default. */
enum class PermissionSet(val label: String) {
    ANONYMOUS("Signed-out visitors"), STANDARD("New accounts"), BASIC("Basic users");

    fun permissions(configuration: ServerConfiguration): List<Permissions.Permission> = when (this) {
        ANONYMOUS -> configuration.anonymousUserPermissionsList
        STANDARD -> configuration.defaultUserPermissionsList
        BASIC -> configuration.basicUserPermissionsList
    }

    fun set(permissions: List<Permissions.Permission>, configuration: ServerConfiguration.Builder) {
        when (this) {
            ANONYMOUS -> configuration.clearAnonymousUserPermissions().addAllAnonymousUserPermissions(permissions)
            STANDARD -> configuration.clearDefaultUserPermissions().addAllDefaultUserPermissions(permissions)
            BASIC -> configuration.clearBasicUserPermissions().addAllBasicUserPermissions(permissions)
        }
    }

    companion object {
        /** Every permission an admin can hand out, in the order the protocol lists them: all but the internal `UNKNOWN` and the unrecognized marker. */
        val grantable: List<Permissions.Permission> get() = Permissions.Permission.entries.filter { it != Permissions.Permission.UNRECOGNIZED && it.number != 0 }

        /** "VIEW_USERS" -> "View Users". */
        fun label(permission: Permissions.Permission): String = permission.name.lowercase().split('_').joinToString(" ") { it.replaceFirstChar(Char::uppercase) }
    }
}

/** The server's five theme colors. */
enum class ServerColorField(val label: String) {
    PRIMARY("Primary"), NAVIGATION("Navigation"), AUTHOR("Author"), ADMIN("Admin"), MODERATOR("Moderator");

    fun argb(colors: rellm.ServerConfigurationOuterClass.ServerColors): Int? = when (this) {
        PRIMARY -> if (colors.hasPrimary()) colors.primary else null
        NAVIGATION -> if (colors.hasNavigation()) colors.navigation else null
        AUTHOR -> if (colors.hasAuthor()) colors.author else null
        ADMIN -> if (colors.hasAdmin()) colors.admin else null
        MODERATOR -> if (colors.hasModerator()) colors.moderator else null
    }

    fun set(argb: Int?, colors: rellm.ServerConfigurationOuterClass.ServerColors.Builder) {
        when (this) {
            PRIMARY -> if (argb != null) colors.primary = argb else colors.clearPrimary()
            NAVIGATION -> if (argb != null) colors.navigation = argb else colors.clearNavigation()
            AUTHOR -> if (argb != null) colors.author = argb else colors.clearAuthor()
            ADMIN -> if (argb != null) colors.admin = argb else colors.clearAdmin()
            MODERATOR -> if (argb != null) colors.moderator = argb else colors.clearModerator()
        }
    }
}

object ServerColorValue {
    /** The opaque ARGB the server stores for `#rrggbb` (as the Elm app's `argbFromHex`); null if it isn't a color. */
    fun argb(hex: String): Int? {
        var digits = hex.trim().removePrefix("#")
        if (digits.length == 3) digits = digits.map { "$it$it" }.joinToString("")
        if (digits.length != 6) return null
        val rgb = digits.toIntOrNull(16) ?: return null
        return (0xFF000000.toInt()) or rgb
    }

    fun hex(argb: Int): String = String.format(java.util.Locale.ROOT, "#%02x%02x%02x", (argb shr 16) and 0xFF, (argb shr 8) and 0xFF, argb and 0xFF)
}

// Search

/** The Search page: semantic search on or off, and which embedding model (when the cluster doesn't choose it). */
data class SearchDraft(val enabled: Boolean = false, val modelId: String = "") {
    fun apply(configuration: ServerConfiguration.Builder) {
        val search = configuration.searchSettings.toBuilder().setSemanticSearchEnabled(enabled)
        if (modelId.isNotEmpty()) search.embeddingModel = modelId
        configuration.searchSettings = search.build()
    }

    companion object {
        fun of(configuration: ServerConfiguration): SearchDraft = configuration.searchSettings.let { SearchDraft(it.semanticSearchEnabled, it.embeddingModel) }
    }
}

// Logo

/** The four images a server's logo can have (each picked from the admin's media). */
enum class LogoSlot(val label: String) {
    SQUARE("Square"), SQUARE_DARK("Square (dark)"), WIDE("Wide"), WIDE_DARK("Wide (dark)");

    /** The wide logos are wordmarks: their preview is drawn wider. */
    val isWide: Boolean get() = this == WIDE || this == WIDE_DARK

    fun mediaId(logo: rellm.ServerConfigurationOuterClass.ServerLogo): String? = when (this) {
        SQUARE -> if (logo.hasSquareMediaId()) logo.squareMediaId else null
        SQUARE_DARK -> if (logo.hasSquareMediaIdDark()) logo.squareMediaIdDark else null
        WIDE -> if (logo.hasWideMediaId()) logo.wideMediaId else null
        WIDE_DARK -> if (logo.hasWideMediaIdDark()) logo.wideMediaIdDark else null
    }

    fun set(mediaId: String?, logo: rellm.ServerConfigurationOuterClass.ServerLogo.Builder) {
        when (this) {
            SQUARE -> if (mediaId != null) logo.squareMediaId = mediaId else logo.clearSquareMediaId()
            SQUARE_DARK -> if (mediaId != null) logo.squareMediaIdDark = mediaId else logo.clearSquareMediaIdDark()
            WIDE -> if (mediaId != null) logo.wideMediaId = mediaId else logo.clearWideMediaId()
            WIDE_DARK -> if (mediaId != null) logo.wideMediaIdDark = mediaId else logo.clearWideMediaIdDark()
        }
    }
}

// Navigation

/** What the navigation editor knows about the built-in pages a tab can open. */
object NavigationPages {
    /** The built-in pages a navigation tab can open (Home is always there, so it isn't one of them). */
    val choosable: List<NavigationTab> = listOf(
        NavigationTab.EVENTS_TAB, NavigationTab.POSTS_TAB, NavigationTab.PEOPLE_TAB, NavigationTab.ABOUT_TAB, NavigationTab.MARKET_TAB,
        NavigationTab.MEDIA_TAB, NavigationTab.VIDEO_TAB, NavigationTab.AUDIO_TAB, NavigationTab.IMAGES_TAB,
    )

    /** What the Home tab can show instead of the home page: the server accepts only these (or a post). */
    val homeChoices: List<NavigationTab> = listOf(NavigationTab.HOME_TAB, NavigationTab.EVENTS_TAB, NavigationTab.POSTS_TAB)

    /** The tabs a server shows until its admin customizes them (the web app's `defaultTabs`). */
    val defaultSet: List<NavigationTab> = listOf(
        NavigationTab.EVENTS_TAB, NavigationTab.POSTS_TAB, NavigationTab.MEDIA_TAB, NavigationTab.VIDEO_TAB, NavigationTab.AUDIO_TAB,
        NavigationTab.PEOPLE_TAB, NavigationTab.MARKET_TAB, NavigationTab.ABOUT_TAB,
    )

    val styles: List<NavigationTabStyle> = listOf(
        NavigationTabStyle.NAVIGATION_TAB_ICON_ONLY, NavigationTabStyle.NAVIGATION_TAB_TEXT_ONLY,
        NavigationTabStyle.NAVIGATION_TAB_ICON_AND_TEXT_BELOW, NavigationTabStyle.NAVIGATION_TAB_ICON_AND_TEXT_RIGHT,
    )

    fun label(page: NavigationTab): String = when (page) {
        NavigationTab.HOME_TAB -> "Home"
        NavigationTab.EVENTS_TAB -> "Events"
        NavigationTab.POSTS_TAB -> "Posts"
        NavigationTab.PEOPLE_TAB -> "People"
        NavigationTab.ABOUT_TAB -> "About"
        NavigationTab.MARKET_TAB -> "Market"
        NavigationTab.MEDIA_TAB -> "Media"
        NavigationTab.VIDEO_TAB -> "Video"
        NavigationTab.AUDIO_TAB -> "Audio"
        NavigationTab.IMAGES_TAB -> "Images"
        else -> "Page"
    }

    /** The path the web app gives the tab by default: a bare segment (`events`), as the server requires. */
    fun defaultPath(page: NavigationTab): String = when (page) {
        NavigationTab.EVENTS_TAB -> "events"
        NavigationTab.POSTS_TAB -> "posts"
        NavigationTab.PEOPLE_TAB -> "people"
        NavigationTab.ABOUT_TAB -> "about"
        NavigationTab.MARKET_TAB -> "market"
        NavigationTab.MEDIA_TAB -> "media"
        NavigationTab.VIDEO_TAB -> "video"
        NavigationTab.AUDIO_TAB -> "audio"
        NavigationTab.IMAGES_TAB -> "images"
        else -> ""
    }

    /** The emoji the web app gives a built-in tab by default. */
    fun defaultEmoji(page: NavigationTab): String = when (page) {
        NavigationTab.EVENTS_TAB -> "📅"
        NavigationTab.POSTS_TAB -> "📝"
        NavigationTab.PEOPLE_TAB -> "👥"
        NavigationTab.ABOUT_TAB -> "i"
        NavigationTab.MARKET_TAB -> "🛒"
        NavigationTab.MEDIA_TAB -> "🎨"
        NavigationTab.VIDEO_TAB -> "🎥"
        NavigationTab.AUDIO_TAB -> "🎵"
        NavigationTab.IMAGES_TAB -> "🖼️"
        else -> ""
    }

    fun styleLabel(style: NavigationTabStyle): String = when (style) {
        NavigationTabStyle.NAVIGATION_TAB_TEXT_ONLY -> "Text only"
        NavigationTabStyle.NAVIGATION_TAB_ICON_AND_TEXT_BELOW -> "Icons with text below"
        NavigationTabStyle.NAVIGATION_TAB_ICON_AND_TEXT_RIGHT -> "Icons with text beside"
        else -> "Icons only"
    }

    fun calendarLabel(mode: CalendarDisplayMode): String = when (mode) {
        CalendarDisplayMode.CALENDAR_DISPLAY_DAY -> "Day"
        CalendarDisplayMode.CALENDAR_DISPLAY_MONTH -> "Month"
        else -> "Week"
    }

    val calendarModes = listOf(CalendarDisplayMode.CALENDAR_DISPLAY_DAY, CalendarDisplayMode.CALENDAR_DISPLAY_WEEK, CalendarDisplayMode.CALENDAR_DISPLAY_MONTH)
}

/** One row in the navigation editor: a tab that opens a built-in page, a post or the viewer's profile. */
data class NavigationTabDraft(
    val id: Int,
    val target: Target,
    val emoji: String = "",
    /** A media icon this editor doesn't change (kept as it was while no emoji is set). */
    val iconMediaId: String? = null,
    val title: String = "",
    val path: String = "",
) {
    /**
     * Whether the tab shows an image from My Media rather than an emoji (an emoji, if there is one, always wins -- as in the proto, whose icon is a
     * `oneof`).
     */
    val usesImage: Boolean get() = emoji.isBlank() && iconMediaId != null

    /** The tab's icon becomes the picked image: its emoji is dropped, since the two are alternatives. */
    fun chooseImage(mediaId: String): NavigationTabDraft = copy(iconMediaId = mediaId, emoji = "")

    /** Back to an emoji icon (the page's own, for a built-in page; none for a post or the profile, which the person types). */
    fun useEmoji(): NavigationTabDraft = copy(iconMediaId = null, emoji = (target as? Target.Page)?.let { NavigationPages.defaultEmoji(it.page) } ?: "")

    sealed interface Target {
        data class Page(val page: NavigationTab) : Target
        data class Post(val postId: String) : Target
        data object Profile : Target
    }

    /** What the row is called when it has no title: "Events", "A post", "Profile". */
    val targetName: String get() = when (target) {
        is Target.Page -> NavigationPages.label(target.page)
        is Target.Post -> "A post"
        Target.Profile -> "Profile"
    }

    /** The icon a tab gets when the admin gave none. */
    val defaultIcon: String get() = when (target) {
        is Target.Page -> NavigationPages.defaultEmoji(target.page).ifEmpty { "•" }
        is Target.Post -> "📝"
        Target.Profile -> "👤"
    }

    /** A post or profile tab needs a path of its own (a page's falls back to its default); a post tab needs the post. */
    val isComplete: Boolean get() = when (target) {
        is Target.Page -> true
        is Target.Post -> target.postId.isNotBlank() && path.isNotBlank()
        Target.Profile -> path.isNotBlank()
    }

    fun toProto(): CustomNavigationTab {
        val tab = CustomNavigationTab.newBuilder()
        when (target) {
            is Target.Page -> tab.tab = target.page
            is Target.Post -> tab.postId = target.postId.trim()
            Target.Profile -> tab.isProfile = true
        }
        val emoji = emoji.trim()
        // Every tab carries an icon (the web app skips one without): the chosen emoji, else a media icon it already had, else a default for what it opens.
        if (emoji.isNotEmpty()) tab.emojiIcon = emoji else if (iconMediaId != null) tab.iconMediaId = iconMediaId else tab.emojiIcon = defaultIcon
        val title = title.trim()
        if (title.isNotEmpty()) tab.title = title
        val path = path.trim()
        if (path.isNotEmpty()) tab.path = path else if (target is Target.Page) tab.path = NavigationPages.defaultPath(target.page)
        return tab.build()
    }

    companion object {
        fun of(id: Int, tab: CustomNavigationTab): NavigationTabDraft {
            val target = when (tab.targetCase) {
                CustomNavigationTab.TargetCase.TAB -> Target.Page(tab.tab)
                CustomNavigationTab.TargetCase.POST_ID -> Target.Post(tab.postId)
                CustomNavigationTab.TargetCase.IS_PROFILE -> Target.Profile
                else -> Target.Page(NavigationTab.HOME_TAB)
            }
            val emoji = if (tab.iconCase == CustomNavigationTab.IconCase.EMOJI_ICON) tab.emojiIcon else ""
            val media = if (tab.iconCase == CustomNavigationTab.IconCase.ICON_MEDIA_ID) tab.iconMediaId else null
            return NavigationTabDraft(id, target, emoji, media, if (tab.hasTitle()) tab.title else "", tab.path)
        }
    }
}

/** The Theme tab's navigation: tab style, home page and the tabs. Branding colors are separate. */
data class NavigationDraft(
    val style: NavigationTabStyle = NavigationTabStyle.NAVIGATION_TAB_ICON_AND_TEXT_BELOW,
    val tabs: List<NavigationTabDraft> = emptyList(),
    val homeTarget: HomeTarget = HomeTarget.Home,
    val homePostId: String = "",
    val showEventsStrip: Boolean = false,
    val eventsStripAsRow: Boolean = false,
    val eventsStripMode: CalendarDisplayMode = CalendarDisplayMode.CALENDAR_DISPLAY_WEEK,
    /** Pinned posts and anything else about the home page this editor doesn't show stay as they were. */
    val preservedHome: CustomHomePage? = null,
    /** Whether the server has its own tab set (otherwise it follows the defaults). */
    val isCustomized: Boolean = false,
    /** The next id for a new row. */
    val nextId: Int = 0,
) {
    sealed interface HomeTarget {
        data object Home : HomeTarget
        data class Page(val page: NavigationTab) : HomeTarget
        data object Post : HomeTarget
    }

    fun adding(tab: NavigationTabDraft): NavigationDraft = copy(tabs = tabs + tab.copy(id = nextId), nextId = nextId + 1)
    fun replacing(tab: NavigationTabDraft): NavigationDraft = copy(tabs = tabs.map { if (it.id == tab.id) tab else it })
    fun removing(id: Int): NavigationDraft = copy(tabs = tabs.filterNot { it.id == id })

    /** The tabs the server shows when it has not customized them, in place of the current ones (the style and the home page stay as they are). */
    fun withDefaultTabs(): NavigationDraft {
        val defaults = NavigationPages.defaultSet.mapIndexed { index, page ->
            NavigationTabDraft(nextId + index, NavigationTabDraft.Target.Page(page), NavigationPages.defaultEmoji(page), path = NavigationPages.defaultPath(page))
        }
        return copy(tabs = defaults, nextId = nextId + defaults.size)
    }

    /** Moves a row one place ([by] = -1 up, +1 down); a no-op past either end. */
    fun moving(id: Int, by: Int): NavigationDraft {
        val index = tabs.indexOfFirst { it.id == id }
        val target = index + by
        if (index < 0 || target !in tabs.indices) return this
        val moved = tabs.toMutableList()
        moved.add(target, moved.removeAt(index))
        return copy(tabs = moved)
    }

    fun apply(configuration: ServerConfiguration.Builder) {
        val set = CustomNavigationTabSet.newBuilder().setTabStyle(style)
        tabs.forEach { set.addTabs(it.toProto()) }
        val home = (preservedHome ?: CustomHomePage.getDefaultInstance()).toBuilder()
        when (homeTarget) {
            HomeTarget.Home -> home.tab = NavigationTab.HOME_TAB
            is HomeTarget.Page -> home.tab = homeTarget.page
            HomeTarget.Post -> { val id = homePostId.trim(); if (id.isEmpty()) home.tab = NavigationTab.HOME_TAB else home.postId = id }
        }
        home.showEventsStrip = showEventsStrip
        home.defaultEventsStripToRow = eventsStripAsRow
        home.defaultEventsStripCalendarDisplayMode = eventsStripMode
        set.home = home.build()
        configuration.customTabs = set.build()
    }

    companion object {
        fun of(configuration: ServerConfiguration): NavigationDraft {
            if (!configuration.hasCustomTabs()) {
                // Nothing customized yet: start from the tabs the server shows (saving an *empty* list would remove every tab).
                val tabs = NavigationPages.defaultSet.mapIndexed { index, page ->
                    NavigationTabDraft(index, NavigationTabDraft.Target.Page(page), NavigationPages.defaultEmoji(page), path = NavigationPages.defaultPath(page))
                }
                return NavigationDraft(tabs = tabs, nextId = tabs.size)
            }
            val set = configuration.customTabs
            var draft = NavigationDraft(
                style = set.tabStyle, tabs = set.tabsList.mapIndexed { index, tab -> NavigationTabDraft.of(index, tab) }, isCustomized = true, nextId = set.tabsCount,
            )
            if (set.hasHome()) {
                val home = set.home
                draft = draft.copy(
                    preservedHome = home, showEventsStrip = home.showEventsStrip, eventsStripAsRow = home.defaultEventsStripToRow,
                    eventsStripMode = home.defaultEventsStripCalendarDisplayMode,
                )
                draft = when (home.targetCase) {
                    CustomHomePage.TargetCase.TAB -> draft.copy(homeTarget = if (home.tab == NavigationTab.HOME_TAB) HomeTarget.Home else HomeTarget.Page(home.tab))
                    CustomHomePage.TargetCase.POST_ID -> draft.copy(homeTarget = HomeTarget.Post, homePostId = home.postId)
                    else -> draft
                }
            }
            return draft
        }
    }
}

// Sign-in and contact

object SignInChoices {
    val features: List<AuthenticationFeature> = listOf(
        AuthenticationFeature.CREATE_ACCOUNT_WITH_PASSWORD, AuthenticationFeature.CREATE_ACCOUNT_WITH_SMS, AuthenticationFeature.CREATE_ACCOUNT_WITH_EMAIL,
        AuthenticationFeature.LOGIN_WITH_PASSWORD, AuthenticationFeature.LOGIN_WITH_SMS, AuthenticationFeature.LOGIN_WITH_EMAIL,
    )
    val strategies: List<PrivateUserStrategy> = listOf(PrivateUserStrategy.ACCOUNT_IS_FROZEN, PrivateUserStrategy.LIMITED_CREEPINESS, PrivateUserStrategy.LET_ME_CREEP_ON_PPL)
    val protocols: List<ContactProtocol> = listOf(ContactProtocol.CONTACT_PROTOCOL_TEL, ContactProtocol.CONTACT_PROTOCOL_MAILTO)
    val phoneApis: List<ContactVerificationAPI> = listOf(
        ContactVerificationAPI.CONTACT_VERIFICATION_API_TWILIO, ContactVerificationAPI.CONTACT_VERIFICATION_API_BIRD, ContactVerificationAPI.CONTACT_VERIFICATION_API_TELNYX,
    )
    val emailApis: List<EmailVerificationAPI> = listOf(
        EmailVerificationAPI.EMAIL_VERIFICATION_API_POSTMARK, EmailVerificationAPI.EMAIL_VERIFICATION_API_SENDGRID,
        EmailVerificationAPI.EMAIL_VERIFICATION_API_MAILGUN, EmailVerificationAPI.EMAIL_VERIFICATION_API_STALWART,
    )

    fun label(feature: AuthenticationFeature): String = when (feature) {
        AuthenticationFeature.CREATE_ACCOUNT_WITH_PASSWORD -> "Create account with a password"
        AuthenticationFeature.CREATE_ACCOUNT_WITH_SMS -> "Create account with a text message"
        AuthenticationFeature.CREATE_ACCOUNT_WITH_EMAIL -> "Create account with email"
        AuthenticationFeature.LOGIN_WITH_PASSWORD -> "Sign in with a password"
        AuthenticationFeature.LOGIN_WITH_SMS -> "Sign in with a text message"
        AuthenticationFeature.LOGIN_WITH_EMAIL -> "Sign in with email"
        else -> "Unknown"
    }

    fun label(strategy: PrivateUserStrategy): String = when (strategy) {
        PrivateUserStrategy.LIMITED_CREEPINESS -> "Limited visibility for private accounts"
        PrivateUserStrategy.LET_ME_CREEP_ON_PPL -> "Private accounts stay visible to people who can see their content"
        else -> "Private accounts are frozen"
    }

    fun label(api: ContactVerificationAPI): String = when (api) {
        ContactVerificationAPI.CONTACT_VERIFICATION_API_TWILIO -> "Twilio"
        ContactVerificationAPI.CONTACT_VERIFICATION_API_BIRD -> "Bird"
        ContactVerificationAPI.CONTACT_VERIFICATION_API_TELNYX -> "Telnyx"
        else -> "Unknown"
    }

    fun label(api: EmailVerificationAPI): String = when (api) {
        EmailVerificationAPI.EMAIL_VERIFICATION_API_POSTMARK -> "Postmark"
        EmailVerificationAPI.EMAIL_VERIFICATION_API_SENDGRID -> "SendGrid"
        EmailVerificationAPI.EMAIL_VERIFICATION_API_MAILGUN -> "Mailgun"
        EmailVerificationAPI.EMAIL_VERIFICATION_API_STALWART -> "Stalwart"
        else -> "Unknown"
    }
}

/** Switches a member on or off in an ordered list: turning one on appends it, so the order is the order they were turned on. */
fun <T> List<T>.toggled(element: T, on: Boolean): List<T> = if (on) (if (element in this) this else this + element) else this - element

/** Ways to sign up and in, private accounts, the contact methods people can add, and which providers send the texts and emails. */
data class SignInDraft(
    val features: Set<AuthenticationFeature>,
    val strategy: PrivateUserStrategy,
    val protocols: Set<ContactProtocol>,
    val phoneApis: List<ContactVerificationAPI>,
    val emailApis: List<EmailVerificationAPI>,
) {
    fun apply(configuration: ServerConfiguration.Builder) {
        // Modes this app doesn't list (a newer server's) are kept as they are.
        val knownFeatures = SignInChoices.features.map { it.number }.toSet()
        val keptFeatures = configuration.authenticationFeaturesValueList.filter { it !in knownFeatures }
        configuration.clearAuthenticationFeatures()
        configuration.addAllAuthenticationFeaturesValue(keptFeatures + SignInChoices.features.filter { it in features }.map { it.number })
        configuration.privateUserStrategy = strategy
        val knownProtocols = SignInChoices.protocols.map { it.number }.toSet()
        val keptProtocols = configuration.supportedContactProtocolsValueList.filter { it !in knownProtocols }
        configuration.clearSupportedContactProtocols()
        configuration.addAllSupportedContactProtocolsValue(keptProtocols + SignInChoices.protocols.filter { it in protocols }.map { it.number })
        configuration.clearPreferredVerificationApis()
        configuration.addAllPreferredVerificationApis(phoneApis)
        configuration.clearPreferredEmailApis()
        configuration.addAllPreferredEmailApis(emailApis)
    }

    companion object {
        fun of(configuration: ServerConfiguration) = SignInDraft(
            configuration.authenticationFeaturesList.toSet(), configuration.privateUserStrategy, configuration.supportedContactProtocolsList.toSet(),
            configuration.preferredVerificationApisList, configuration.preferredEmailApisList,
        )
    }
}

/**
 * One provider's credentials (a text-message, email or payment provider): an enabled switch, text fields (secrets hidden) and any extra
 * switches, read from and written into one of the configuration's provider messages. Each saves on its own.
 */
class ProviderSpec(
    val title: String,
    val texts: List<Text>,
    val switches: List<Switch>,
    private val readValues: (ServerConfiguration) -> ProviderValues,
    private val writeValues: (ServerConfiguration.Builder, ProviderValues) -> Unit,
) {
    class Text(val key: String, val label: String, val secret: Boolean = false)
    class Switch(val key: String, val label: String)

    fun read(configuration: ServerConfiguration): ProviderValues = readValues(configuration)
    fun write(configuration: ServerConfiguration.Builder, values: ProviderValues) = writeValues(configuration, values)
}

/** A provider's values by field key; the key `enabled` is its on/off switch. */
data class ProviderValues(val switches: Map<String, Boolean> = emptyMap(), val texts: Map<String, String> = emptyMap()) {
    fun switch(key: String): Boolean = switches[key] ?: false
    fun text(key: String): String = texts[key] ?: ""
    fun withSwitch(key: String, on: Boolean) = copy(switches = switches + (key to on))
    fun withText(key: String, value: String) = copy(texts = texts + (key to value))
}

object Providers {
    private fun Text(key: String, label: String) = ProviderSpec.Text(key, label)
    private fun Secret(key: String, label: String) = ProviderSpec.Text(key, label, secret = true)

    val twilio = ProviderSpec(
        "Twilio",
        listOf(Text("sid", "Account SID"), Text("keySid", "API key SID"), Secret("keySecret", "API key secret"), Text("from", "From number"), Secret("webhookKey", "Webhook signing key")),
        listOf(ProviderSpec.Switch("webhookCheck", "Check webhook signatures")),
        { c -> c.twilioConfig.let { ProviderValues(mapOf("enabled" to it.twilioEnabled, "webhookCheck" to it.useTwilioWebhookSigningKey), mapOf("sid" to it.twilioAccountSid, "keySid" to it.twilioApiKeySid, "keySecret" to it.twilioApiKeySecret, "from" to it.twilioFromNumber, "webhookKey" to it.twilioWebhookSigningKey)) } },
        { b, v ->
            b.twilioConfig = b.twilioConfig.toBuilder().setTwilioEnabled(v.switch("enabled")).setTwilioAccountSid(v.text("sid")).setTwilioApiKeySid(v.text("keySid"))
                .setTwilioApiKeySecret(v.text("keySecret")).setTwilioFromNumber(v.text("from")).setTwilioWebhookSigningKey(v.text("webhookKey")).setUseTwilioWebhookSigningKey(v.switch("webhookCheck")).build()
        },
    )

    val bird = ProviderSpec(
        "Bird",
        listOf(Secret("accessKey", "Access key"), Text("from", "From"), Text("region", "Region"), Secret("webhookKey", "Webhook signing key")),
        listOf(ProviderSpec.Switch("webhookCheck", "Check webhook signatures")),
        { c -> c.birdConfig.let { ProviderValues(mapOf("enabled" to it.birdEnabled, "webhookCheck" to it.useBirdWebhookSigningKey), mapOf("accessKey" to it.birdAccessKey, "from" to it.birdFrom, "region" to it.birdRegion, "webhookKey" to it.birdWebhookSigningKey)) } },
        { b, v ->
            b.birdConfig = b.birdConfig.toBuilder().setBirdEnabled(v.switch("enabled")).setBirdAccessKey(v.text("accessKey")).setBirdFrom(v.text("from")).setBirdRegion(v.text("region"))
                .setBirdWebhookSigningKey(v.text("webhookKey")).setUseBirdWebhookSigningKey(v.switch("webhookCheck")).build()
        },
    )

    val telnyx = ProviderSpec(
        "Telnyx",
        listOf(Secret("apiKey", "API key"), Text("from", "From number"), Text("profile", "Messaging profile ID"), Secret("webhookKey", "Webhook signing key")),
        listOf(ProviderSpec.Switch("webhookCheck", "Check webhook signatures")),
        { c -> c.telnyxConfig.let { ProviderValues(mapOf("enabled" to it.telnyxEnabled, "webhookCheck" to it.useTelnyxWebhookSigningKey), mapOf("apiKey" to it.telnyxApiKey, "from" to it.telnyxFromNumber, "profile" to it.telnyxMessagingProfileId, "webhookKey" to it.telnyxWebhookSigningKey)) } },
        { b, v ->
            b.telnyxConfig = b.telnyxConfig.toBuilder().setTelnyxEnabled(v.switch("enabled")).setTelnyxApiKey(v.text("apiKey")).setTelnyxFromNumber(v.text("from"))
                .setTelnyxMessagingProfileId(v.text("profile")).setTelnyxWebhookSigningKey(v.text("webhookKey")).setUseTelnyxWebhookSigningKey(v.switch("webhookCheck")).build()
        },
    )

    val postmark = ProviderSpec(
        "Postmark",
        listOf(Secret("serverToken", "Server token"), Secret("accountToken", "Account token"), Text("fromAddress", "From address"), Text("fromName", "From name"), Text("stream", "Message stream")),
        emptyList(),
        { c -> c.postmarkConfig.let { ProviderValues(mapOf("enabled" to it.postmarkEnabled), mapOf("serverToken" to it.postmarkServerToken, "accountToken" to it.postmarkAccountToken, "fromAddress" to it.postmarkFromAddress, "fromName" to it.postmarkFromName, "stream" to it.postmarkMessageStream)) } },
        { b, v ->
            b.postmarkConfig = b.postmarkConfig.toBuilder().setPostmarkEnabled(v.switch("enabled")).setPostmarkServerToken(v.text("serverToken")).setPostmarkAccountToken(v.text("accountToken"))
                .setPostmarkFromAddress(v.text("fromAddress")).setPostmarkFromName(v.text("fromName")).setPostmarkMessageStream(v.text("stream")).build()
        },
    )

    val sendgrid = ProviderSpec(
        "SendGrid",
        listOf(Secret("apiKey", "API key"), Text("fromAddress", "From address"), Text("fromName", "From name"), Text("region", "Region")),
        emptyList(),
        { c -> c.sendgridConfig.let { ProviderValues(mapOf("enabled" to it.sendgridEnabled), mapOf("apiKey" to it.sendgridApiKey, "fromAddress" to it.sendgridFromAddress, "fromName" to it.sendgridFromName, "region" to it.sendgridRegion)) } },
        { b, v ->
            b.sendgridConfig = b.sendgridConfig.toBuilder().setSendgridEnabled(v.switch("enabled")).setSendgridApiKey(v.text("apiKey")).setSendgridFromAddress(v.text("fromAddress"))
                .setSendgridFromName(v.text("fromName")).setSendgridRegion(v.text("region")).build()
        },
    )

    val mailgun = ProviderSpec(
        "Mailgun",
        listOf(Secret("apiKey", "API key"), Text("domain", "Domain"), Text("region", "Region"), Text("fromAddress", "From address"), Text("fromName", "From name")),
        emptyList(),
        { c -> c.mailgunConfig.let { ProviderValues(mapOf("enabled" to it.mailgunEnabled), mapOf("apiKey" to it.mailgunApiKey, "domain" to it.mailgunDomain, "region" to it.mailgunRegion, "fromAddress" to it.mailgunFromAddress, "fromName" to it.mailgunFromName)) } },
        { b, v ->
            b.mailgunConfig = b.mailgunConfig.toBuilder().setMailgunEnabled(v.switch("enabled")).setMailgunApiKey(v.text("apiKey")).setMailgunDomain(v.text("domain")).setMailgunRegion(v.text("region"))
                .setMailgunFromAddress(v.text("fromAddress")).setMailgunFromName(v.text("fromName")).build()
        },
    )

    val stalwart = ProviderSpec(
        "Stalwart",
        listOf(
            Text("host", "SMTP host"), Text("user", "SMTP username"), Secret("password", "SMTP password"), Text("fromAddress", "From address"), Text("fromName", "From name"),
            Text("managementUrl", "Management URL"), Secret("managementToken", "Management token"),
        ),
        listOf(ProviderSpec.Switch("receiving", "Receive mail")),
        { c -> c.stalwartConfig.let { ProviderValues(mapOf("enabled" to it.stalwartSendingEnabled, "receiving" to it.stalwartReceivingEnabled), mapOf("host" to it.stalwartSmtpHost, "user" to it.stalwartSmtpUsername, "password" to it.stalwartSmtpPassword, "fromAddress" to it.stalwartFromAddress, "fromName" to it.stalwartFromName, "managementUrl" to it.stalwartManagementUrl, "managementToken" to it.stalwartManagementToken)) } },
        { b, v ->
            b.stalwartConfig = b.stalwartConfig.toBuilder().setStalwartSendingEnabled(v.switch("enabled")).setStalwartReceivingEnabled(v.switch("receiving")).setStalwartSmtpHost(v.text("host"))
                .setStalwartSmtpUsername(v.text("user")).setStalwartSmtpPassword(v.text("password")).setStalwartFromAddress(v.text("fromAddress")).setStalwartFromName(v.text("fromName"))
                .setStalwartManagementUrl(v.text("managementUrl")).setStalwartManagementToken(v.text("managementToken")).build()
        },
    )

    val stripe = ProviderSpec(
        "Stripe",
        listOf(Secret("secretKey", "Secret key"), Text("publishableKey", "Publishable key"), Secret("webhookSecret", "Webhook signing secret")),
        emptyList(),
        { c -> c.stripeConfig.let { ProviderValues(mapOf("enabled" to it.stripeEnabled), mapOf("secretKey" to it.stripeSecretKey, "publishableKey" to it.stripePublishableKey, "webhookSecret" to it.stripeWebhookSigningSecret)) } },
        { b, v ->
            b.stripeConfig = b.stripeConfig.toBuilder().setStripeEnabled(v.switch("enabled")).setStripeSecretKey(v.text("secretKey")).setStripePublishableKey(v.text("publishableKey"))
                .setStripeWebhookSigningSecret(v.text("webhookSecret")).build()
        },
    )

    /** No secrets: the server checks purchases against Apple's own root certificate. */
    val appStore = ProviderSpec(
        "App Store",
        listOf(Text("bundleId", "Bundle ID of the iOS app")),
        listOf(ProviderSpec.Switch("sandbox", "Accept sandbox (TestFlight) purchases")),
        { c -> c.marketSettings.appleConfig.let { ProviderValues(mapOf("enabled" to it.appleEnabled, "sandbox" to it.appleAllowSandbox), mapOf("bundleId" to it.appleBundleId)) } },
        { b, v ->
            val apple = b.marketSettings.appleConfig.toBuilder().setAppleEnabled(v.switch("enabled")).setAppleBundleId(v.text("bundleId")).setAppleAllowSandbox(v.switch("sandbox")).build()
            b.marketSettings = b.marketSettings.toBuilder().setAppleConfig(apple).build()
        },
    )

    /** The API key `SyncApplePrice` uses to set App Store prices; the private key is write-only (blank keeps the stored one). */
    val appStoreConnect = ProviderSpec(
        "App Store Connect",
        listOf(Text("issuerId", "Issuer ID"), Text("keyId", "Key ID"), Secret("privateKey", "Private key (.p8 contents; blank keeps the saved one)")),
        emptyList(),
        { c -> c.appStoreConnectConfig.let { ProviderValues(emptyMap(), mapOf("issuerId" to it.connectIssuerId, "keyId" to it.connectKeyId, "privateKey" to "")) } },
        { b, v ->
            b.appStoreConnectConfig = b.appStoreConnectConfig.toBuilder().setConnectIssuerId(v.text("issuerId")).setConnectKeyId(v.text("keyId")).setConnectPrivateKey(v.text("privateKey")).build()
        },
    )

    val phone = listOf(twilio, bird, telnyx)
    val email = listOf(postmark, sendgrid, mailgun, stalwart)
}

// CDN and cluster

data class CdnDraft(
    val frontendHost: String = "", val backendHost: String = "", val secureMedia: Boolean = false,
    val mediaIPv4Allowlist: String = "", val mediaIPv6Allowlist: String = "", val cdnGrpc: Boolean = false,
) {
    /** A DNS name is at most 253 characters (the server refuses longer ones: the frontend address is repeated in every push notification's link). */
    val hostTooLong: Boolean get() = frontendHost.trim().length > MAX_HOST_LENGTH || backendHost.trim().length > MAX_HOST_LENGTH

    /** Both hosts blank removes the CDN configuration. */
    fun apply(configuration: ServerConfiguration.Builder) {
        val frontend = frontendHost.trim()
        val backend = backendHost.trim()
        if (frontend.isEmpty() && backend.isEmpty()) { configuration.clearExternalCdnConfig(); return }
        val cdn = ExternalCDNConfig.newBuilder().setFrontendHost(frontend).setBackendHost(backend).setSecureMedia(secureMedia).setCdnGrpc(cdnGrpc)
        mediaIPv4Allowlist.trim().takeIf { it.isNotEmpty() }?.let { cdn.mediaIpv4Allowlist = it }
        mediaIPv6Allowlist.trim().takeIf { it.isNotEmpty() }?.let { cdn.mediaIpv6Allowlist = it }
        configuration.externalCdnConfig = cdn.build()
    }

    companion object {
        const val MAX_HOST_LENGTH = 253

        fun of(configuration: ServerConfiguration): CdnDraft {
            if (!configuration.hasExternalCdnConfig()) return CdnDraft()
            val cdn = configuration.externalCdnConfig
            return CdnDraft(
                cdn.frontendHost, cdn.backendHost, cdn.secureMedia, if (cdn.hasMediaIpv4Allowlist()) cdn.mediaIpv4Allowlist else "",
                if (cdn.hasMediaIpv6Allowlist()) cdn.mediaIpv6Allowlist else "", cdn.cdnGrpc,
            )
        }
    }
}

data class ClusterDraft(val namespaceId: String = "", val conductorHost: String = "", val sharedSecret: String = "") {
    /** The conductor's live state isn't sent back; the server owns it. */
    fun apply(configuration: ServerConfiguration.Builder) {
        val cluster = (if (configuration.hasClusterResources()) configuration.clusterResources else ClusterResources.getDefaultInstance()).toBuilder()
            .setNamespaceId(namespaceId.trim()).setConductorHost(conductorHost.trim()).setClusterSharedSecret(sharedSecret)
        cluster.clearConductorState()
        configuration.clusterResources = cluster.build()
    }

    companion object {
        fun of(configuration: ServerConfiguration): ClusterDraft {
            if (!configuration.hasClusterResources()) return ClusterDraft()
            val cluster = configuration.clusterResources
            return ClusterDraft(cluster.namespaceId, cluster.conductorHost, cluster.clusterSharedSecret)
        }
    }
}

// Federation

/** A host the server federates with, with the two switches every kind of federated server has. */
data class FederatedHostDraft(
    val id: Int, val host: String = "", val configuredByDefault: Boolean = false, val pinnedByDefault: Boolean = false,
    /** Mastodon only: the app registered on that server (the secret is write-only; blank keeps the stored one). */
    val appId: String = "", val appSecret: String = "",
    /** Bluesky only. */
    val logoUrl: String = "",
)

data class FederationDraft(
    val servers: List<FederatedHostDraft> = emptyList(),
    val mastodon: List<FederatedHostDraft> = emptyList(),
    val bluesky: List<FederatedHostDraft> = emptyList(),
    val allowLocalhostAuth: Boolean = false,
    val facebookAppId: String = "", val facebookAppSecret: String = "",
    val xClientId: String = "", val xClientSecret: String = "",
    val nextId: Int = 0,
) {
    fun apply(configuration: ServerConfiguration.Builder) {
        // Hosts are lower-cased and trimmed; blank and repeated ones are dropped.
        fun cleaned(drafts: List<FederatedHostDraft>): List<FederatedHostDraft> {
            val seen = HashSet<String>()
            return drafts.map { it.copy(host = it.host.trim().lowercase()) }.filter { it.host.isNotEmpty() && seen.add(it.host) }
        }
        val info = configuration.federationInfo.toBuilder()
        info.clearServers()
        for (d in cleaned(servers)) info.addServers(Federation.FederatedServer.newBuilder().setHost(d.host).apply { if (d.configuredByDefault) configuredByDefault = true; if (d.pinnedByDefault) pinnedByDefault = true })
        info.clearMastodonServers()
        for (d in cleaned(mastodon)) info.addMastodonServers(Federation.MastodonServer.newBuilder().setDomain(d.host).setAppId(d.appId).setAppSecret(d.appSecret).apply { if (d.configuredByDefault) configuredByDefault = true; if (d.pinnedByDefault) pinnedByDefault = true })
        info.clearBlueskyServers()
        for (d in cleaned(bluesky)) info.addBlueskyServers(Federation.BlueskyServer.newBuilder().setHost(d.host).apply {
            if (d.configuredByDefault) configuredByDefault = true
            if (d.pinnedByDefault) pinnedByDefault = true
            d.logoUrl.trim().takeIf { it.isNotEmpty() }?.let { logoUrl = it }
        })
        info.unsecureLocalhostFederatedAuthEnabled = allowLocalhostAuth
        val facebookId = facebookAppId.trim()
        if (facebookId.isEmpty()) info.clearFacebookAuthConfig()
        else info.facebookAuthConfig = Federation.FacebookAuthConfig.newBuilder().setAppId(facebookId).setAppSecret(facebookAppSecret).build() // blank keeps the stored secret
        val xId = xClientId.trim()
        if (xId.isEmpty()) info.clearXTwitterAuthConfig()
        else info.xTwitterAuthConfig = Federation.XTwitterAuthConfig.newBuilder().setClientId(xId).setClientSecret(xClientSecret).build()
        configuration.federationInfo = info.build()
    }

    fun adding(list: Which): FederationDraft = when (list) {
        Which.SERVERS -> copy(servers = servers + FederatedHostDraft(nextId), nextId = nextId + 1)
        Which.MASTODON -> copy(mastodon = mastodon + FederatedHostDraft(nextId), nextId = nextId + 1)
        Which.BLUESKY -> copy(bluesky = bluesky + FederatedHostDraft(nextId), nextId = nextId + 1)
    }

    fun editing(list: Which, id: Int, edit: (FederatedHostDraft) -> FederatedHostDraft): FederationDraft = when (list) {
        Which.SERVERS -> copy(servers = servers.map { if (it.id == id) edit(it) else it })
        Which.MASTODON -> copy(mastodon = mastodon.map { if (it.id == id) edit(it) else it })
        Which.BLUESKY -> copy(bluesky = bluesky.map { if (it.id == id) edit(it) else it })
    }

    fun removing(list: Which, id: Int): FederationDraft = when (list) {
        Which.SERVERS -> copy(servers = servers.filterNot { it.id == id })
        Which.MASTODON -> copy(mastodon = mastodon.filterNot { it.id == id })
        Which.BLUESKY -> copy(bluesky = bluesky.filterNot { it.id == id })
    }

    /** With the write-only secrets forgotten (they come back blank), as after a save. */
    fun withoutSecrets(): FederationDraft = copy(facebookAppSecret = "", xClientSecret = "", mastodon = mastodon.map { it.copy(appSecret = "") })

    enum class Which { SERVERS, MASTODON, BLUESKY }

    companion object {
        fun of(configuration: ServerConfiguration): FederationDraft {
            val info = configuration.federationInfo
            var id = 0
            val servers = info.serversList.map { FederatedHostDraft(id++, it.host, it.hasConfiguredByDefault() && it.configuredByDefault, it.hasPinnedByDefault() && it.pinnedByDefault) }
            val mastodon = info.mastodonServersList.map { FederatedHostDraft(id++, it.domain, it.hasConfiguredByDefault() && it.configuredByDefault, it.hasPinnedByDefault() && it.pinnedByDefault, appId = it.appId) }
            val bluesky = info.blueskyServersList.map { FederatedHostDraft(id++, it.host, it.hasConfiguredByDefault() && it.configuredByDefault, it.hasPinnedByDefault() && it.pinnedByDefault, logoUrl = if (it.hasLogoUrl()) it.logoUrl else "") }
            return FederationDraft(
                servers, mastodon, bluesky, info.hasUnsecureLocalhostFederatedAuthEnabled() && info.unsecureLocalhostFederatedAuthEnabled,
                if (info.hasFacebookAuthConfig()) info.facebookAuthConfig.appId else "", "",
                if (info.hasXTwitterAuthConfig()) info.xTwitterAuthConfig.clientId else "", "", id,
            )
        }
    }
}
