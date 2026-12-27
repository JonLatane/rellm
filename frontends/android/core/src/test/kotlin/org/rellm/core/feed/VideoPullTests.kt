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

    @Test fun itFloatsPastADistanceOrOnAFlick() {
        assertTrue(VideoPull.floats(120f, 0f))
        assertFalse(VideoPull.floats(60f, 0f))
        assertTrue(VideoPull.floats(40f, 900f))
    }

    @Test fun aPullOnItsWayBackUpIsTakenBack() {
        assertFalse(VideoPull.floats(200f, -900f))
        assertFalse(VideoPull.floats(180f, -200f))
        assertFalse(VideoPull.floats(700f, -60f))
        assertTrue(VideoPull.floats(180f, -20f))
        assertFalse(VideoPull.floats(0f, 5000f))
        assertFalse(VideoPull.floats(-50f, 5000f))
        assertFalse(VideoPull.floats(200f, Float.NaN))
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
