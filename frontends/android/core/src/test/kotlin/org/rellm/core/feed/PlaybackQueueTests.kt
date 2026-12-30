package org.rellm.core.feed

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

/** The one queue of audio and video (the Elm `AudioPlayerPanelQueueTests`, iOS's `PlaybackQueueTests`). */
class PlaybackQueueTests {
    private fun item(id: String, kind: MediaKind = if (id.startsWith("v")) MediaKind.VIDEO else MediaKind.AUDIO, loops: Boolean = false) =
        MediaItem(id = id, mediaId = id, source = FeedSource(SourceKind.RELLM, "x.example"), contentType = "", kind = kind, fileUrl = "https://x.example/$id", isLoopingClip = loops)

    private fun queue(vararg ids: String) = PlaybackQueue().playNow(item(ids[0]), ids.drop(1).map { item(it) })
    private val PlaybackQueue.ids get() = items.map { it.id }

    @Test fun startingSomethingPutsTheExistingQueueAfterIt() {
        val queue = queue("a", "b", "c").playNow(item("v"))
        assertEquals(listOf("v", "a", "b", "c"), queue.ids)
        assertEquals("v", queue.currentId)
        val again = queue.playNow(item("b"), listOf(item("d"), item("a"), item("pic", MediaKind.IMAGE), item("vgif", loops = true)))
        assertEquals(listOf("b", "d", "a", "v", "c"), again.ids)
    }

    @Test fun queueingNextAndLast() {
        val queue = queue("a", "b").enqueue(item("v"), PlaybackQueue.Placement.LAST).enqueue(item("n"), PlaybackQueue.Placement.NEXT)
        assertEquals(listOf("a", "n", "b", "v"), queue.ids)
        assertEquals(listOf("a", "v", "n", "b"), queue.enqueue(item("v"), PlaybackQueue.Placement.NEXT).ids)
        assertEquals(queue, queue.enqueue(item("a"), PlaybackQueue.Placement.LAST))
        assertEquals("a", PlaybackQueue().enqueue(item("a"), PlaybackQueue.Placement.LAST).currentId)
        assertEquals(PlaybackQueue(), PlaybackQueue().enqueue(item("pic", MediaKind.IMAGE), PlaybackQueue.Placement.LAST))
    }

    @Test fun reordering() {
        val queue = queue("a", "b", "c", "d").moveOnto("a", "c")
        assertEquals(listOf("b", "c", "a", "d"), queue.ids)
        assertEquals("d", queue.next?.id)
        assertEquals("c", queue.previous?.id)
        assertEquals(listOf("d", "b", "c", "a"), queue.moveOnto("d", "b").ids)
        assertEquals(listOf("b", "a", "c", "d"), queue.move("a", -1).ids)
        assertEquals(queue, queue.move("b", -1))
        assertEquals(queue, queue.moveOnto("b", "gone"))
    }

    @Test fun removing() {
        val queue = queue("a", "b", "c")
        assertEquals("a", queue.remove("c").currentId)
        assertEquals("b", queue.remove("a").currentId)
        assertEquals("b", queue.select("c").remove("c").currentId)
        assertNull(queue("a").remove("a").current)
        assertEquals(listOf("c"), queue.select("c").clearOthers().ids)
        assertEquals("a", queue.select("nope").currentId)
    }

    @Test fun closingAVideoLeavesTheNearestTrackWaiting() {
        val queue = queue("a", "v1", "v2", "b")
        assertEquals("b", queue.select("v1").closeVideo("v1").currentId)
        assertEquals(listOf("a", "v2", "b"), queue.select("v1").closeVideo("v1").ids)
        assertEquals("a", queue("a", "v1", "v2").select("v2").closeVideo("v2").currentId)
        assertEquals(PlaybackQueue(), queue("v1", "v2").closeVideo("v1"))
        assertEquals(queue, queue.closeVideo("v1"))
    }

    @Test fun theSystemPlayerGetsTheTracksAroundTheCurrentOne() {
        val queue = queue("a", "v1", "b", "c", "v2", "d")
        assertEquals(listOf("a"), queue.audioRun.map { it.id })
        assertEquals(listOf("b", "c"), queue.select("c").audioRun.map { it.id })
        assertEquals(emptyList(), queue.select("v1").audioRun)
        assertEquals(emptyList(), PlaybackQueue().audioRun)
    }

    @Test fun anEditShowsInTheQueue() = assertEquals("New", queue("a", "b").update(item("b").copy(name = "New")).items[1].title)

    @Test fun anEntryKeepsTheAccountItWasQueuedWith() {
        val queue = queue("a").enqueue(item("b").copy(accountId = "me"), PlaybackQueue.Placement.LAST)
        assertEquals(setOf("me"), queue.accountIds)
        assertEquals("me", queue.update(item("b").copy(name = "New")).items[1].accountId)
        assertEquals(emptySet(), queue.remove("b").accountIds)
    }

    @Test fun meetingAQueuedItemInAPublicListKeepsItsAccount() {
        val queue = queue("a").enqueue(item("b").copy(accountId = "me"), PlaybackQueue.Placement.LAST)
        val started = queue.playNow(item("c"), listOf(item("b"), item("d")))
        assertEquals(listOf("c", "b", "d", "a"), started.ids)
        assertEquals(listOf(null, "me", null, null), started.items.map { it.accountId })
        assertEquals("me", queue.playNow(item("b")).current?.accountId)
        assertEquals("me", queue.enqueue(item("b"), PlaybackQueue.Placement.NEXT).next?.accountId)
        // Queued as someone in particular, it is theirs.
        assertEquals("other", queue.enqueue(item("b").copy(accountId = "other"), PlaybackQueue.Placement.LAST).next?.accountId)
    }
}
