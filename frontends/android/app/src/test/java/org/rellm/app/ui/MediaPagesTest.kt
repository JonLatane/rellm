package org.rellm.app.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.performClick
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.rellm.app.FakeServer
import org.rellm.app.UploadServer
import org.rellm.core.feed.MediaKind
import rellm.MediaOuterClass

/** The Media pages (each kind, My Media, one item's page), the audio player and the video viewer. */
class MediaPagesTest : PageTest() {
    /** What video is fetched from: everything is refused, inside the process. */
    private val web = UploadServer().apply { answer = { 404 to "" } }

    private var running: org.robolectric.android.controller.ServiceController<org.rellm.app.media.PlaybackService>? = null

    /** A media session's name is the process's: the service goes before the next test makes another. */
    @org.junit.After fun stopService() { running?.destroy(); running = null }

    private fun page(content: @androidx.compose.runtime.Composable () -> Unit) {
        app
        model.video.client = web.client
        model.uploadClient = web.client
        // The audio service, bound in this process (its player fetches with the video's client).
        val application = org.robolectric.RuntimeEnvironment.getApplication()
        val built = org.robolectric.Robolectric.buildService(org.rellm.app.media.PlaybackService::class.java).create()
        running = built
        val service = built.get()
        org.robolectric.Shadows.shadowOf(application).setComponentNameAndServiceForBindService(
            android.content.ComponentName(application, org.rellm.app.media.PlaybackService::class.java),
            service.onBind(android.content.Intent(androidx.media3.session.MediaSessionService.SERVICE_INTERFACE)),
        )
        show { Box(Modifier.fillMaxSize()) { content(); MiniPlayer(Modifier.align(androidx.compose.ui.Alignment.BottomCenter)); PlayerSheet(); VideoViewer() } }
    }

    private fun more(index: Int = 0) {
        find(hasContentDescription("More") and hasClickAction())
        app.onAllNodes(hasContentDescription("More") and hasClickAction())[index].let { it.performClick() }
    }

    private fun row(name: String) = hasText(name, substring = true) and hasClickAction()

    @Test fun myMediaIsListedFilteredAndManaged() {
        server.on("DeleteMedia") { MediaOuterClass.Media.getDefaultInstance() }
        page { MyMediaPage() }
        see("Stage picture")
        see("Slow blues")
        see("Encore")
        tap(hasText("Audio") and hasClickAction())
        waitFor("only audio") { !shows("Stage picture") }
        tap(hasText("All") and hasClickAction())
        see("Stage picture")
        more(0)
        tap("Edit Details")
        see("Stored Versions")
        tap(hasContentDescription("Close"))
        more(0)
        tap("Delete")
        see("This can't be undone.")
        tap("Cancel")
        assertEquals(0, server.count("DeleteMedia"))
        more(0)
        tap("Delete")
        tapTopmost(hasText("Delete") and hasClickAction(), 1)
        nextCall("DeleteMedia")
        more(0)
        tap("Copy Link")
        val clip = (org.robolectric.RuntimeEnvironment.getApplication().getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager).primaryClip
        assertTrue(clip!!.getItemAt(0).text.toString().startsWith("https://${FakeServer.HOST}/#"))
    }

    @Test fun whatIsStarredAndSavedHasItsOwnTabs() {
        page { MyMediaPage(title = null) }
        tap("Starred")
        see("Nothing starred yet")
        tap("Saved")
        see("Nothing saved yet")
        tap(hasText("My Media") and hasClickAction())
        see("Stage picture")
    }

    @Test fun theMediaTabHasEveryKind() {
        page { MediaPage("media", null) }
        tap(hasText("Audio") and hasClickAction())
        see("Slow blues")
        tap(hasText("Images") and hasClickAction())
        find(hasContentDescription("Stage picture", substring = true))
        tap(hasText("Video") and hasClickAction())
        see("Encore")
        tap(hasText("My Media") and hasClickAction())
        see("Upload Files")
    }

    @Test fun aTrackPlaysInTheBarAndTheSheet() {
        page { MediaPage("audio", MediaKind.AUDIO) }
        tap(row("Slow blues"))
        find(hasContentDescription("Now playing Slow blues", substring = true))
        tap(hasContentDescription("Now playing Slow blues", substring = true))
        see("Now Playing")
        see("Queue")
        find(hasContentDescription("1 item"))
        tap(hasText("× speed", substring = true) and hasClickAction())
        tap(hasText("1.5×") and hasClickAction())
        see("1.5× speed")
        tap(hasContentDescription("Remove Slow blues from the queue"))
        waitFor("the player to close") { !model.playback.showsFullPlayer || model.playback.current == null }
    }

    @Test fun anythingCanBeQueued() {
        page { MyMediaPage() }
        see("Encore")
        app.runOnUiThread { model.playback.play(listOf(item("track")), 0) }
        find(hasContentDescription("Now playing Slow blues", substring = true))
        // The video's menu: play it next, or put it at the end.
        more(2)
        tap("Play Next")
        waitFor("it to be queued") { model.playback.queue.items.size == 2 }
        tap(hasContentDescription("Stop, clear the queue and close the player"))
        waitFor("the bar to go") { model.playback.current == null }
    }

    private fun item(id: String) = org.rellm.core.feed.MediaAdapter(org.rellm.core.ServerEndpoint(FakeServer.HOST)!!)
        .item(FakeServer.media.first { it.id == id })

    @Test fun aVideoThatCantBeFetchedSaysSoAndIsClosed() {
        page { MediaPage("video", MediaKind.VIDEO) }
        see("Encore")
        app.runOnUiThread { model.video.open(item("video")) }
        waitFor("the viewer") { app.waitForIdle(); model.video.presented }
        tap(hasContentDescription("Close", substring = true) and hasClickAction())
        waitFor("the viewer to close") { !model.video.presented }
        assertTrue(web.uploads.all { it.path.startsWith("/media/") })
    }

    @Test fun oneItemHasAPageOfItsOwn() {
        page { MediaItemPage(Route.Media(FakeServer.HOST, "track")) }
        see("Slow blues")
        waitFor("it to start") { model.playback.current?.id?.endsWith("track") == true }
    }

    @Test fun aPictureOpensInAGallery() {
        page { MediaItemPage(Route.Media(FakeServer.HOST, "image")) }
        find(hasContentDescription("Stage picture", substring = true))
        tap(hasContentDescription("Close", substring = true) and hasClickAction())
        tap(hasContentDescription("Stage picture", substring = true) and hasClickAction())
        find(hasContentDescription("Close", substring = true))
    }

    @Test fun anItemThatIsGoneSaysSo() {
        app
        server.on("GetMedia") { MediaOuterClass.GetMediaResponse.getDefaultInstance() }
        page { MediaItemPage(Route.Media(FakeServer.HOST, "track")) }
        see("Can't open this media")
        server.on("GetMedia") { MediaOuterClass.GetMediaResponse.newBuilder().addMedia(FakeServer.media[1].toBuilder().setName("Found again")).build() }
        tap("Try Again")
        see("Found again")
    }
}
