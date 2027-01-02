package org.rellm.app.ui

import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.rellm.app.FakeServer
import org.rellm.core.ServerEndpoint
import org.rellm.core.feed.MediaAdapter
import rellm.MediaOuterClass
import rellm.MediaOuterClass.MediaConversion
import rellm.VisibilityModeration.Visibility

/** The media editor: name, credits, visibility, cover art and the stored copies of a file. */
class MediaEditorTest : PageTest() {
    private var closed = false
    private val changes = mutableListOf<String>()

    private fun size(conversion: MediaConversion, type: String, bytes: Long) =
        MediaOuterClass.MediaSize.newBuilder().setConversion(conversion).setContentType(type).setSizeBytes(bytes).build()

    private fun track(type: String = "audio/mpeg") = FakeServer.media[1].toBuilder().setName("Slow blues").clearSizes()
        .addSizes(size(MediaConversion.MEDIA_CONVERSION_ORIGINAL, type, 3_000_000))
        .addSizes(size(MediaConversion.MEDIA_CONVERSION_SMALL, type, 1_000_000))
        .setMetadata(MediaOuterClass.MediaMetadata.newBuilder().setArtist("Frankie"))
        .build()

    private fun edit(media: MediaOuterClass.Media = track()) {
        app
        server.on("GetMedia") { call ->
            val asked = MediaOuterClass.GetMediaRequest.parseFrom(call.body)
            MediaOuterClass.GetMediaResponse.newBuilder().addAllMedia(if (asked.hasMediaId()) listOf(media) else FakeServer.media).build()
        }
        server.on("UpdateMedia") { MediaOuterClass.Media.parseFrom(it.body).toBuilder().addAllSizes(media.sizesList).build() }
        open(media)
    }

    private fun open(media: MediaOuterClass.Media) {
        val item = MediaAdapter(ServerEndpoint(FakeServer.HOST)!!).item(media)
        show { ErrorHost { MediaEditorDialog(MediaEditTarget(item, account), onChanged = { changes += it.title }) { closed = true } } }
    }

    private fun saved() = MediaOuterClass.Media.parseFrom(nextCall("UpdateMedia").body)
    private val save = hasText("Save") and hasClickAction()

    @Test fun whatIsTypedIsSavedWithWhatTheEditorDoesntShow() {
        edit()
        see("Edit Details")
        fill("Name", "Slower blues")
        fill("Artist", "Riley")
        tap(hasText("Add Credit", substring = true) and hasClickAction())
        tap(hasText("Album") and hasClickAction())
        fill("Album", "Nights")
        tap(hasText("Add Credit", substring = true) and hasClickAction())
        tap(hasText("Start BPM") and hasClickAction())
        fill("Start BPM", "fast")
        see("Enter a number above 0, up to 999")
        assertFalse(enabled(save))
        fill("Start BPM", "120")
        tap(hasText("Add Credit", substring = true) and hasClickAction())
        tap(hasText("Start Key") and hasClickAction())
        fill("Start Key", "H")
        see("A letter A–G")
        fill("Start Key", "F♯m")
        fill("Description", "Late set.")
        tap("Global Public")
        tap(hasText("Server Public") and hasClickAction())
        see("Anyone signed in to this server.")
        tap(save)
        val sent = saved()
        assertEquals("Slower blues", sent.name)
        assertEquals("Late set.", sent.description)
        assertEquals(Visibility.SERVER_PUBLIC, sent.visibility)
        assertEquals("Riley", sent.metadata.artist)
        assertEquals("Nights", sent.metadata.album)
        assertEquals(120f, sent.metadata.startBpm)
        assertEquals("F♯m", sent.metadata.startKey)
        waitFor("the editor to close") { closed }
        assertEquals(listOf("Slower blues"), changes)
    }

    @Test fun aRefusedSaveIsSaidAndUnsavedChangesAreAskedAbout() {
        edit()
        see("Edit Details")
        tap(hasContentDescription("Close"))
        assertTrue("nothing changed, so it just closes", closed)
        closed = false
        fill("Name", "Other")
        server.refuse("UpdateMedia", "min_bpm_exceeds_max_bpm")
        tap(save)
        see("Min BPM can't be above Max BPM.")
        tap(hasContentDescription("Close"))
        see("Discard your changes?")
        tap("Keep Editing")
        assertFalse(closed)
        tap(hasContentDescription("Close"))
        tap("Discard")
        assertTrue(closed)
    }

    @Test fun aCopyIsDeletedAndTheLastOneKept() {
        val original = track()
        edit(original)
        see("2 versions")
        server.on("DeleteMediaSizes") { original.toBuilder().clearSizes().addSizes(original.getSizes(0)).build() }
        tap("2 versions")
        see("Original")
        tap(hasContentDescription("Delete Small"))
        see("It's deleted from the server right away.")
        tap("Cancel")
        assertEquals(0, server.count("DeleteMediaSizes"))
        tap(hasContentDescription("Delete Original"))
        see("This is the file as it was uploaded.")
        tap("Cancel")
        tap(hasContentDescription("Delete Small"))
        tapTopmost(hasText("Delete") and hasClickAction(), 1)
        val sent = MediaOuterClass.Media.parseFrom(nextCall("DeleteMediaSizes").body)
        assertEquals(MediaConversion.MEDIA_CONVERSION_SMALL, sent.getSizes(0).conversion)
        see("1 version")
        assertFalse(enabled(hasContentDescription("Delete Original")))
        assertEquals(1, changes.size)
    }

    @Test fun aCopyThatCantBeDeletedSaysWhy() {
        edit()
        server.refuse("DeleteMediaSizes", "would_leave_media_with_no_sizes")
        tap("2 versions")
        tap(hasContentDescription("Delete Small"))
        tapTopmost(hasText("Delete") and hasClickAction(), 1)
        see("This is the only copy left.")
    }

    @Test fun anItemThatCantBeReadSaysSo() {
        app
        server.refuse("GetMedia", "media_not_found", 5)
        open(track())
        see("This item isn't on the server any more.")
        server.accept("GetMedia")
        server.on("GetMedia") { MediaOuterClass.GetMediaResponse.getDefaultInstance() }
        tap("Retry")
        see("This item isn't on the server any more.")
        server.on("GetMedia") { MediaOuterClass.GetMediaResponse.newBuilder().addMedia(track()).build() }
        tap("Retry")
        see("Cover Art")
    }

    @Test fun coverArtIsChosenFromMyMediaAndTakenAway() {
        edit()
        tap("Choose Image…")
        tap(hasContentDescription("Stage picture", substring = true) and hasClickAction())
        see("Choose Another Image…")
        tap(save)
        assertEquals("image", saved().metadata.coverArtMediaId)
    }

    @Test fun removingCoverArtSavesWithoutIt() {
        edit(track().toBuilder().setMetadata(MediaOuterClass.MediaMetadata.newBuilder().setCoverArtMediaId("image")).build())
        tap("Remove Cover Art")
        see("Choose Image…")
        tap(save)
        assertFalse(saved().metadata.hasCoverArtMediaId())
    }

    @Test fun aPictureHasNoTempoAndNoCoverArt() {
        edit(FakeServer.media[0])
        see("Edit Details")
        see("Credits")
        assertFalse(shows("Cover Art"))
        tap(hasText("Add Credit", substring = true) and hasClickAction())
        assertFalse(shows("Start BPM"))
    }

    @Test fun whoMayEditAnItemIsItsOwnerOrAnAdmin() {
        app
        val mine = MediaAdapter(ServerEndpoint(FakeServer.HOST)!!).item(track())
        val theirs = mine.copy(authorId = "friend")
        val book = model.accounts.book
        assertEquals(account.id, mediaEditTarget(book, emptySet(), mine)?.account?.id)
        assertEquals(null, mediaEditTarget(book, emptySet(), theirs))
        assertEquals(account.id, mediaEditTarget(book, setOf(account.id), theirs)?.account?.id)
        assertEquals(null, mediaEditTarget(book, setOf(account.id), mine.copy(source = org.rellm.core.feed.FeedSource(org.rellm.core.feed.SourceKind.MASTODON, "m.social"))))
    }
}
