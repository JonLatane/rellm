package org.rellm.core.feed

/**
 * What one place that picks a *single* item from My Media accepts -- the Android counterpart of iOS's `MediaChoice` and the Elm app's
 * `MyMediaPanel.SelectionType` `SingleSelect { imagesOnly }`: a profile picture, a server logo, a navigation tab's icon. Every one of them goes
 * through the same chooser (`MediaChooserDialog`), so what differs between them is only this rule: which kind of media can be picked, and whether it
 * has to be visible to everyone.
 */
data class MediaChoice(
    /** The chooser's title. */
    val title: String,
    /** Only this kind is listed and offered for upload (null: anything). */
    val kind: MediaKind?,
    /**
     * The picture is fetched without signing in (the app's own launch, every other reader's screen), so a media item that isn't `GLOBAL_PUBLIC` would
     * show as a hole. Such items are listed but can't be picked.
     */
    val requiresPublic: Boolean,
    /** A line under the grid saying why some items can't be picked, or what the choice is used for. */
    val footer: String? = null,
) {
    enum class Refusal { NOT_AN_IMAGE, NOT_PUBLIC }

    /** Why [item] can't be picked here (null: it can). */
    fun refusal(item: MediaItem): Refusal? {
        if (kind != null && item.kind != kind) return Refusal.NOT_AN_IMAGE
        if (item.isExternal) return Refusal.NOT_AN_IMAGE
        if (requiresPublic && item.visibility != rellm.VisibilityModeration.Visibility.GLOBAL_PUBLIC) return Refusal.NOT_PUBLIC
        return null
    }

    fun accepts(item: MediaItem): Boolean = refusal(item) == null

    companion object {
        /** A profile picture: any image; everyone who can see the profile can see it, whatever its own visibility. */
        val AVATAR = MediaChoice("Profile picture", MediaKind.IMAGE, requiresPublic = false, footer = "Pick an image from your media, or upload a new one.")

        /** One of a server's logos: shown on the sign-in screen and every visitor's tab bar, so it has to be public. */
        val LOGO = MediaChoice("Logo", MediaKind.IMAGE, requiresPublic = true, footer = "Logos are shown to everyone, so only images visible to everyone can be used.")

        /** A navigation tab's icon image: drawn in the tab bar of every reader, signed in or not. */
        val TAB_ICON = MediaChoice("Tab icon", MediaKind.IMAGE, requiresPublic = true, footer = "Tab icons are shown to everyone, so only images visible to everyone can be used.")

        /** A track's cover art: any image of the reader's own. It is drawn with the viewer's own access, so it doesn't have to be public. */
        val COVER_ART = MediaChoice("Cover art", MediaKind.IMAGE, requiresPublic = false, footer = "People who can play the track but can't see this image won't see its cover, so pick one that is at least as visible as the track.")
    }
}
