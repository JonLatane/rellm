package org.rellm.core.feed

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** The same cases as iOS's `SidebarDragTests`. */
class SidebarDragTests {
    @Test fun theSidebarFollowsTheFinger() {
        assertEquals(0f, SidebarDrag.openness(false, 0f, 200f))
        assertEquals(0.25f, SidebarDrag.openness(false, 50f, 200f))
        assertEquals(0.75f, SidebarDrag.openness(true, -50f, 200f))
        assertEquals(1f, SidebarDrag.openness(true, 0f, 200f))
    }

    @Test fun itResistsPastOpenAndNeverFoldsPastItsIcons() {
        assertEquals(0f, SidebarDrag.openness(false, -80f, 200f))
        assertEquals(0f, SidebarDrag.openness(true, -900f, 200f))
        val a = SidebarDrag.openness(true, 40f, 200f)
        val b = SidebarDrag.openness(true, 4000f, 200f)
        assertTrue(a > 1f)
        assertTrue(b > a)
        assertTrue(b < 1f + SidebarDrag.STRETCH)
    }

    @Test fun itSettlesOnTheNearerEndUnlessFlicked() {
        assertTrue(SidebarDrag.opens(0.6f, 0f, 200f))
        assertFalse(SidebarDrag.opens(0.4f, 0f, 200f))
        assertTrue(SidebarDrag.opens(0.2f, 800f, 200f))
        assertFalse(SidebarDrag.opens(0.8f, -800f, 200f))
    }

    @Test fun nonsenseLeavesItWhereItWas() {
        assertEquals(1f, SidebarDrag.openness(true, Float.NaN, 200f))
        assertEquals(0f, SidebarDrag.openness(false, 10f, 0f))
        assertTrue(SidebarDrag.opens(1f, Float.NaN, 200f))
    }
}
