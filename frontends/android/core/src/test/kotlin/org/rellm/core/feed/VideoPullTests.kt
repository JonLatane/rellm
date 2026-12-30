package org.rellm.core.feed

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** The same cases as the iOS app's `VideoPullTests`. */
class VideoPullTests {
    @Test fun onlyADownwardDragPulls() {
        assertTrue(VideoPull.begins(5f, 20f))
        assertFalse(VideoPull.begins(20f, 20f))
        assertFalse(VideoPull.begins(0f, -20f))
    }

    @Test fun itGoesToWhicheverEndIsCloser() {
        assertTrue(VideoPull.floats(210f, 0f, 800f))
        assertFalse(VideoPull.floats(190f, 0f, 800f))
        // A slow finger, either way, doesn't change which is closer.
        assertTrue(VideoPull.floats(700f, -200f, 800f))
        assertFalse(VideoPull.floats(60f, 200f, 800f))
        // On its side the screen is shorter, and so is halfway.
        assertTrue(VideoPull.floats(110f, 0f, 400f))
    }

    @Test fun aFlickSaysWhichWay() {
        assertTrue(VideoPull.floats(40f, 900f, 800f))
        assertFalse(VideoPull.floats(500f, -900f, 800f))
    }

    @Test fun whatIsNoPullGoesBack() {
        assertFalse(VideoPull.floats(0f, 5000f, 800f))
        assertFalse(VideoPull.floats(-50f, 5000f, 800f))
        assertFalse(VideoPull.floats(200f, 0f, 0f))
        // No speed to go by: where it is decides.
        assertTrue(VideoPull.floats(300f, Float.NaN, 800f))
    }

    @Test fun theVideoShrinksAndTheBlackFadesWithTheFinger() {
        assertEquals(1f, VideoPull.scale(0f, 800f))
        assertEquals(1f, VideoPull.scale(-40f, 800f))
        assertEquals(0.725f, VideoPull.scale(400f, 800f), 0.0001f)
        assertEquals(VideoPull.SMALLEST, VideoPull.scale(5000f, 800f), 0.0001f)
        assertEquals(1f, VideoPull.scale(100f, 0f))
        assertEquals(1f, VideoPull.backdrop(0f))
        assertEquals(0.5f, VideoPull.backdrop(150f), 0.0001f)
        assertEquals(0f, VideoPull.backdrop(900f))
    }

    @Test fun aVideoGrowsFromExactlyOverItsTile() {
        // A 16:9 tile the width of a 400 dp screen, less margins.
        val wide = VideoExpansion.place(20f, 100f, 320f, 180f, 0f, 0f, 400f, 800f, 16f / 9f)!!
        assertEquals(0.8f, wide.scale, 0.0001f)
        assertEquals(-20f, wide.x, 0.0001f)
        assertEquals(-210f, wide.y, 0.0001f)
        // A tall video in a wide tile: its height is what fits, in the tile and on the screen.
        assertEquals(180f / 800f, VideoExpansion.place(0f, 0f, 320f, 180f, 0f, 0f, 400f, 800f, 0.5f)!!.scale, 0.0001f)
        assertEquals(null, VideoExpansion.place(0f, 0f, 0f, 180f, 0f, 0f, 400f, 800f, 1f))
        assertEquals(null, VideoExpansion.place(0f, 0f, 10f, 10f, 0f, 0f, 400f, 800f, Float.NaN))
    }
}
