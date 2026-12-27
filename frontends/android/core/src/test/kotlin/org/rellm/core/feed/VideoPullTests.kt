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
}
