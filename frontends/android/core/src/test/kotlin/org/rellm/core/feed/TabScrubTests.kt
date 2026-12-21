package org.rellm.core.feed

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TabScrubTests {
    // Three tabs of different widths with gaps between them (as `SpaceEvenly` leaves): 0..60, 80..120, 150..250.
    private val slots = listOf(0f..60f, 80f..120f, 150f..250f)

    @Test fun theTabUnderTheFingerIsFoundByTheMeasuredPlacesNotAGuessedPitch() {
        assertEquals(0, TabScrub.tabAt(30f, slots))
        assertEquals(1, TabScrub.tabAt(100f, slots))
        assertEquals(2, TabScrub.tabAt(240f, slots))
        // In a gap: the tab whose edge is nearest; past the ends: the end tab.
        assertEquals(0, TabScrub.tabAt(65f, slots))
        assertEquals(1, TabScrub.tabAt(75f, slots))
        assertEquals(2, TabScrub.tabAt(300f, slots))
        assertEquals(0, TabScrub.tabAt(-20f, slots))
        assertNull(TabScrub.tabAt(Float.NaN, slots))
        assertNull(TabScrub.tabAt(10f, listOf(null, null)))
        // A tab not laid out yet is skipped, never answered.
        assertEquals(2, TabScrub.tabAt(10f, listOf(null, null, 150f..250f)))
    }

    @Test fun aMirroredBarHasItsTabsRunningTheOtherWay() {
        val mirrored = listOf(150f..250f, 80f..120f, 0f..60f)
        assertEquals(0, TabScrub.tabAt(200f, mirrored))
        assertEquals(2, TabScrub.tabAt(10f, mirrored))
        assertEquals(1f, TabScrub.fractionAt(100f, mirrored))
    }

    @Test fun theFractionalTabFollowsTheTabsCentersAndContinuesPastTheEnds() {
        assertEquals(0f, TabScrub.fractionAt(30f, slots))
        assertEquals(1f, TabScrub.fractionAt(100f, slots))
        assertEquals(2f, TabScrub.fractionAt(200f, slots))
        // Halfway between the centers of tabs 0 (30) and 1 (100).
        assertEquals(0.5f, TabScrub.fractionAt(65f, slots))
        // Past the last tab it keeps going at the last pair's spacing (centers 100 and 200).
        assertEquals(3f, TabScrub.fractionAt(300f, slots))
        assertTrue(TabScrub.fractionAt(-40f, slots) < 0f)
        assertEquals(0f, TabScrub.fractionAt(5f, emptyList()))
        assertEquals(3f, TabScrub.fractionAt(5f, listOf(null, null, null, 0f..10f)))
    }

    @Test fun thePageLeansTowardTheTabItsBeingScrubbedToAndResistsPastTheEnds() {
        assertEquals(0f, TabScrub.lean(2f, 2, 5))
        // Toward a later tab the page leans left (negative), toward an earlier one right.
        assertEquals(-0.5f, TabScrub.lean(2.5f, 2, 5))
        assertEquals(0.5f, TabScrub.lean(1.5f, 2, 5))
        // Never more than one page however far the finger goes inside the bar.
        assertEquals(-1f, TabScrub.lean(4f, 2, 5))
        // Past the last tab it only gives a little.
        assertTrue(TabScrub.lean(5f, 4, 5) in -0.3f..-0.2f)
        assertTrue(TabScrub.lean(-1f, 0, 5) in 0.2f..0.3f)
    }
}
