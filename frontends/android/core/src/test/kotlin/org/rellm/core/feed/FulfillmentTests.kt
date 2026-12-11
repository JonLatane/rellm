package org.rellm.core.feed

import com.google.protobuf.Timestamp
import org.rellm.core.ServerEndpoint
import rellm.Market
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun ts(seconds: Long) = Timestamp.newBuilder().setSeconds(seconds).build()

private fun note(user: String, at: Long, text: String = "hi", status: Market.FulfillmentStatus = Market.FulfillmentStatus.FULFILLMENT_STATUS_AWAITING_HOST_ADMIN) =
    Market.FulfillmentNote.newBuilder().setUserId(user).setNote(text).setFulfillmentStatus(status).setCreatedAt(ts(at)).build()

private fun mediaSubscription(notes: List<Market.FulfillmentNote>, buyerRead: Long? = null, adminRead: Long? = null): Market.MarketSubscription {
    val details = Market.MediaStorageSubscriptionDetails.newBuilder().addAllFulfillmentNotes(notes)
    buyerRead?.let { details.notesLastRead = ts(it) }
    val b = Market.MarketSubscription.newBuilder().setId("s1").setType(Market.PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE).setCreatedAt(ts(1)).setMediaStorageSubscriptionDetails(details)
    b.setBuyer(rellm.MediaOuterClass.Author.newBuilder().setUserId("buyer"))
    adminRead?.let { b.adminNotesLastRead = ts(it) }
    return b.build()
}

private val adapter = RellmAdapter(ServerEndpoint("a.example")!!)

class FulfillmentTests {
    @Test fun noteAuthoredByTheReaderIsNeverUnread() {
        val thread = adapter.fulfillmentThread(mediaSubscription(listOf(note("buyer", 10), note("admin", 20))))
        assertEquals(1, thread.unreadCount("buyer", asAdmin = false))
        assertEquals(1, thread.unreadCount("admin", asAdmin = false))
    }

    @Test fun buyerAndAdminReadAgainstTheirOwnMarkers() {
        val thread = adapter.fulfillmentThread(mediaSubscription(listOf(note("admin", 10), note("admin", 30)), buyerRead = 20, adminRead = null))
        assertEquals(1, thread.unreadCount("buyer", asAdmin = false))
        // The admin's marker is separate: with none yet, any note by someone else counts.
        assertEquals(2, thread.unreadCount("buyer", asAdmin = true))
        val read = adapter.fulfillmentThread(mediaSubscription(listOf(note("admin", 10), note("admin", 30)), buyerRead = 30, adminRead = 30))
        assertEquals(0, read.unreadCount("buyer", asAdmin = false))
        assertEquals(0, read.unreadCount("someone", asAdmin = true))
    }

    @Test fun withChatReplacesNotesAndStatusForEveryDetailsType() {
        val s = mediaSubscription(listOf(note("admin", 10)))
        val updated = s.withChat(s.chat().notes + note("buyer", 11, "more"), Market.FulfillmentStatus.FULFILLMENT_STATUS_FULFILLED)
        val chat = updated.chat()
        assertEquals(2, chat.notes.size)
        assertEquals(Market.FulfillmentStatus.FULFILLMENT_STATUS_FULFILLED, chat.status)
        assertEquals("s1", updated.id)
    }

    @Test fun threadsAreNotHostingUnlessTheKindSaysSo() {
        val thread = adapter.fulfillmentThread(mediaSubscription(emptyList()))
        assertFalse(thread.isHosting)
        assertEquals("Awaiting host admin", thread.statusText)
        assertTrue(thread.processHint(asAdmin = true).contains("fulfilled automatically"))
        assertNull(thread.adminNotesLastRead)
        assertEquals(Instant.ofEpochSecond(1), thread.createdAt)
    }
}

class VideoPositionsTests {
    @Test fun aVideoResumesPastItsFirstSecondsAndStartsOverNearTheEnd() {
        val p = VideoPositions()
        p.set("a", 3_000, 100_000, 1)
        assertNull(p.position("a"))
        p.set("a", 60_000, 100_000, 2)
        assertEquals(60_000L, p.position("a"))
        p.set("a", 95_000, 100_000, 3)
        assertNull(p.position("a"))
        assertEquals(0, p.size)
    }

    @Test fun theOldestEntriesGoPastTheLimitAndTheListSurvivesEncoding() {
        val p = VideoPositions(limit = 3)
        for (i in 1..5) p.set("v$i", 20_000L * i, null, i.toLong())
        assertEquals(3, p.size)
        assertNull(p.position("v1"))
        assertEquals(100_000L, p.position("v5"))
        val again = VideoPositions.decode(p.encode(), 3)
        assertEquals(60_000L, again.position("v3"))
        assertEquals(3, again.size)
    }

    @Test fun anAttachmentIdWithSlashesAndColonsRoundTrips() {
        val p = VideoPositions()
        p.set("attachment/https://cdn.example/a.mp4?x=1", 30_000, null, 9)
        assertEquals(30_000L, VideoPositions.decode(p.encode()).position("attachment/https://cdn.example/a.mp4?x=1"))
    }
}
