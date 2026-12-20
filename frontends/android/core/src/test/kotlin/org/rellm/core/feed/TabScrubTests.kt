package org.rellm.core.feed

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class TabScrubTests {
    @Test fun theNearestTabIsClampedToTheBar() {
        assertEquals(2, TabScrub.nearest(1.6f, 5))
        assertEquals(0, TabScrub.nearest(-3f, 5))
        assertEquals(4, TabScrub.nearest(9f, 5))
        assertEquals(0, TabScrub.nearest(Float.NaN, 5))
        assertEquals(0, TabScrub.nearest(2f, 0))
    }

    @Test fun theFingerMovesOneTabPerPitchAndAMirroredBarGoesTheOtherWay() {
        assertEquals(3f, TabScrub.fraction(2, 68f, 68f, rtl = false))
        assertEquals(1f, TabScrub.fraction(2, 68f, 68f, rtl = true))
        assertEquals(1.5f, TabScrub.fraction(2, -34f, 68f, rtl = false))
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
