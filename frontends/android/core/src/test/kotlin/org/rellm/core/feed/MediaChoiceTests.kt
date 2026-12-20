package org.rellm.core.feed

import rellm.VisibilityModeration.Visibility
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class MediaChoiceTests {
    private fun item(kind: MediaKind, visibility: Visibility, external: Boolean = false) = MediaItem(
        id = "a.example/x", mediaId = "x", source = FeedSource(SourceKind.RELLM, "a.example"),
        contentType = if (kind == MediaKind.IMAGE) "image/png" else "video/mp4", kind = kind, visibility = visibility, isExternal = external,
    )

    @Test fun everyChooserTakesImagesOnly() {
        for (choice in listOf(MediaChoice.AVATAR, MediaChoice.LOGO, MediaChoice.TAB_ICON)) {
            assertEquals(MediaChoice.Refusal.NOT_AN_IMAGE, choice.refusal(item(MediaKind.VIDEO, Visibility.GLOBAL_PUBLIC)))
            assertEquals(MediaChoice.Refusal.NOT_AN_IMAGE, choice.refusal(item(MediaKind.IMAGE, Visibility.GLOBAL_PUBLIC, external = true)))
            assertTrue(choice.accepts(item(MediaKind.IMAGE, Visibility.GLOBAL_PUBLIC)))
        }
    }

    @Test fun logosAndTabIconsNeedPublicImagesButAvatarsDoNot() {
        val hidden = item(MediaKind.IMAGE, Visibility.PRIVATE)
        assertTrue(MediaChoice.AVATAR.accepts(hidden))
        assertEquals(MediaChoice.Refusal.NOT_PUBLIC, MediaChoice.LOGO.refusal(hidden))
        assertEquals(MediaChoice.Refusal.NOT_PUBLIC, MediaChoice.TAB_ICON.refusal(hidden))
        assertEquals(MediaChoice.Refusal.NOT_PUBLIC, MediaChoice.TAB_ICON.refusal(item(MediaKind.IMAGE, Visibility.SERVER_PUBLIC)))
        assertNull(MediaChoice.TAB_ICON.refusal(item(MediaKind.IMAGE, Visibility.GLOBAL_PUBLIC)))
    }
}
