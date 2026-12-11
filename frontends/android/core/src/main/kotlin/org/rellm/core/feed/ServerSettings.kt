package org.rellm.core.feed

import rellm.Permissions
import rellm.ServerConfigurationOuterClass.CalendarDisplayMode
import rellm.ServerConfigurationOuterClass.DefaultPostsSort
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import rellm.VisibilityModeration.Moderation
import rellm.VisibilityModeration.Visibility

// Editing a server's configuration (the admin's side of the web app's Server Information page, minus its custom CSS, navigation tabs,
// sign-in providers, federation keys, CDN and cluster). Every save reads a fresh copy of the configuration, changes only the part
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
