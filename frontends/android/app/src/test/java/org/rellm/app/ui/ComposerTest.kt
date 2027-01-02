package org.rellm.app.ui

import android.net.Uri
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.rellm.app.FakeServer
import org.rellm.app.UploadServer
import rellm.Events
import rellm.MediaOuterClass
import rellm.Messages
import rellm.Posts
import rellm.VisibilityModeration.Visibility
import java.io.File

/** The create sheet (a post, an event, a message) and attaching media to it, uploading included. */
class ComposerTest : PageTest() {
    private val uploads = UploadServer()

    private fun compose(request: ComposerRequest? = null) {
        app
        model.uploadClient = uploads.client
        app.runOnUiThread { pageNav.compose(request ?: ComposerRequest.Post()) }
        show { ErrorHost { CreatePanel() } }
    }

    private fun file(name: String, size: Int = 100): Uri =
        Uri.fromFile(File(org.robolectric.RuntimeEnvironment.getApplication().cacheDir, name).apply { writeBytes(ByteArray(size)) })

    private val post = hasText("Post") and hasClickAction()

    @Test fun aPostIsSentWithItsTitleLinkTagsAndAudience() {
        compose()
        fill("Title (optional)", "A title")
        fill("What's on your mind?", "Hello")
        fill("Link (optional)", "https://example.com/x")
        tap(hasText("Who can see it", substring = true) and hasClickAction())
        tap(hasText("Server Public") and hasClickAction())
        tap(hasText("Tag someone", substring = true) and hasClickAction())
        tap(hasContentDescription("Frankie Friend") and hasClickAction())
        tap("Done")
        see("Frankie Friend")
        tapTopmost(post, 1)
        val sent = Posts.Post.parseFrom(nextCall("CreatePost").body)
        assertEquals("A title", sent.title)
        assertEquals("Hello", sent.content)
        assertEquals("https://example.com/x", sent.link)
        assertEquals(Visibility.SERVER_PUBLIC, sent.visibility)
        assertEquals("friend", sent.getTags(0).taggedUser.userId)
        waitFor("the post's page to open") { pageNav.current.lastOrNull() is Route.Post }
    }

    @Test fun aRefusedPostSaysSoAndKeepsTheDraft() {
        compose(ComposerRequest.Post(text = "Shared words"))
        server.refuse("CreatePost", "no", 13)
        see("Shared words")
        tapTopmost(post, 1)
        see("Server error")
        see("Shared words")
    }

    @Test fun anEventNeedsATitleAndIsSentWithWhenAndWhere() {
        compose(ComposerRequest.Event())
        see("New Event")
        val create = hasText("Create Event") and hasClickAction()
        assertTrue(!enabled(create))
        fill("Title", "Gig")
        fill("Location", "The cellar")
        tap(hasText("Time zone") and hasClickAction())
        fill("Search", "new york")
        tap(hasText("America/New_York") and hasClickAction())
        see("America/New_York")
        tap(hasContentDescription("Starts", substring = true))
        tap("Next")
        see("Starts — America/New_York")
        tap("OK")
        tap(hasContentDescription("Ends", substring = true))
        tap("Cancel")
        tap(create)
        val sent = Events.Event.parseFrom(nextCall("CreateEvent").body)
        assertEquals("Gig", sent.post.title)
        assertEquals("The cellar", sent.getOccasions(0).location.uniformlyFormattedAddress)
        waitFor("the event's page to open") { pageNav.current.lastOrNull() is Route.Event }
    }

    @Test fun aMessageIsSentToThePeoplePicked() {
        compose(ComposerRequest.Message())
        val send = hasText("Send") and hasClickAction()
        assertTrue(!enabled(send))
        tap(hasText("Add people", substring = true) and hasClickAction())
        fill("Search people", "frank")
        tap(hasContentDescription("Frankie Friend") and hasClickAction())
        tap(hasContentDescription("Frankie Friend, selected") and hasClickAction())
        tap(hasContentDescription("Frankie Friend") and hasClickAction())
        tap("Done")
        tap(hasContentDescription("Remove Frankie Friend"))
        assertTrue(!enabled(send))
        tap(hasText("Add people", substring = true) and hasClickAction())
        tap(hasContentDescription("Frankie Friend") and hasClickAction())
        tap("Done")
        fill("Subject (optional)", "Tonight")
        fill("Message", "See you")
        tap(send)
        val sent = Messages.SendMessageRequest.parseFrom(nextCall("SendMessage").body)
        assertEquals("Tonight", sent.subject)
        assertEquals("See you", sent.bodyText)
        assertEquals(listOf("friend"), sent.toUserIdsList)
    }

    @Test fun mediaIsAttachedFromTheLibraryAndTakenOff() {
        compose()
        tap(hasText("Add media", substring = true) and hasClickAction())
        tap(hasContentDescription("Stage picture") and hasClickAction())
        tap(hasContentDescription("Slow blues") and hasClickAction())
        tap("Done")
        tap(hasContentDescription("Remove Slow blues"))
        tapTopmost(post, 1)
        assertEquals(listOf("image"), Posts.Post.parseFrom(nextCall("CreatePost").body).mediaList.map { it.id })
    }

    @Test fun aSharedFileWaitsToBeUploadedThenIsAttached() {
        var have = FakeServer.media
        server.on("GetMedia") { MediaOuterClass.GetMediaResponse.newBuilder().addAllMedia(have).build() }
        uploads.answer = {
            have = have + FakeServer.media[0].toBuilder().setId("uploaded").setName("Shared shot").build()
            200 to "uploaded"
        }
        compose(ComposerRequest.Post(files = listOf(file("shot.jpg"))))
        see("1 shared file")
        assertTrue(uploads.uploads.isEmpty())
        tap("Upload")
        find(hasContentDescription("Shared shot, selected"))
        assertEquals("/media", uploads.uploads.single().path)
        assertEquals("shot.jpg", uploads.uploads.single().headers["Filename"])
        assertEquals(100L, uploads.uploads.single().bytes)
        tap("Done")
        see("Shared shot")
    }

    @Test fun aSharedFileCanBeDiscarded() {
        compose(ComposerRequest.Post(files = listOf(file("a.jpg"), file("b.jpg"))))
        see("2 shared files")
        tap("Discard")
        waitFor("them to be gone") { !shows("2 shared files") }
        assertTrue(uploads.uploads.isEmpty())
    }

    @Test fun anUploadTheServerRefusesSaysWhy() {
        uploads.answer = { 413 to "" }
        compose(ComposerRequest.Post(files = listOf(file("big.jpg"))))
        tap("Upload")
        see("That file is too large for this server.")
    }

    @Test fun anUploadThatCantBeReadSaysSo() {
        compose(ComposerRequest.Post(files = listOf(Uri.fromFile(File("/nowhere/at/all.jpg")))))
        tap("Upload")
        see("Couldn't read the file you picked.")
    }

    @Test fun aNewDraftAsksBeforeReplacingWhatIsWritten() {
        compose()
        fill("What's on your mind?", "Half a thought")
        waitFor("the draft to count") { pageNav.composerDirty }
        app.runOnUiThread { pageNav.compose(ComposerRequest.Post(text = "shared")) }
        see("Replace your draft?")
        tap("Keep draft")
        see("Half a thought")
        app.runOnUiThread { pageNav.compose(ComposerRequest.Event()) }
        tap("Replace draft")
        waitFor("the dialog to go") { !shows("Replace your draft?") }
    }

    /** A file of the system picker's: its name and size known, and big enough to go up in chunks. */
    private fun bigVideo(): Uri {
        org.robolectric.Robolectric.setupContentProvider(org.rellm.app.TestFiles::class.java, "test.files")
        java.io.RandomAccessFile(File(org.robolectric.RuntimeEnvironment.getApplication().cacheDir, "long.mp4"), "rw").use { it.setLength(40L * 1024 * 1024) }
        return Uri.parse("content://test.files/long.mp4")
    }

    @Test fun aBigFileGoesUpInChunks() {
        val chunk = 20L * 1024 * 1024
        uploads.answer = { upload ->
            200 to if (upload.path == "/media/uploads") """{"upload_id":"u1","chunk_bytes":$chunk,"chunk_count":2}""" else "uploaded"
        }
        compose(ComposerRequest.Post(files = listOf(bigVideo())))
        tap("Upload")
        waitFor("the upload to finish") { app.waitForIdle(); uploads.uploads.size == 4 }
        assertEquals(listOf("/media/uploads", "/media/uploads/u1/chunks/1", "/media/uploads/u1/chunks/2", "/media/uploads/u1/finish"), uploads.uploads.map { it.path })
        assertEquals(listOf(0L, chunk, chunk, 0L), uploads.uploads.map { it.bytes })
        assertEquals("long.mp4", uploads.uploads[0].headers["Filename"])
        assertEquals("${40L * 1024 * 1024}", uploads.uploads[0].headers["Upload-Length"])
    }

    @Test fun aChunkTheServerRefusesGivesTheUploadUp() {
        uploads.answer = { upload ->
            if (upload.path == "/media/uploads") 200 to """{"upload_id":"u1","chunk_bytes":20971520,"chunk_count":2}""" else 400 to "Not that one."
        }
        compose(ComposerRequest.Post(files = listOf(bigVideo())))
        tap("Upload")
        see("Not that one.")
        waitFor("the server to be told") { uploads.uploads.any { it.path == "/media/uploads/u1/cancel" } }
    }
}
