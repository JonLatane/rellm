package org.rellm.core.feed

import org.rellm.core.feed.Arrivals.Change
import org.rellm.core.feed.Arrivals.Entrance
import kotlin.test.Test
import kotlin.test.assertEquals

class ArrivalsTests {
    @Test fun `a list opened with its rows loaded shows them in place`() {
        val arrivals = Arrivals()
        assertEquals(Change.NONE, arrivals.note(listOf("a", "b"), 0))
        assertEquals(Entrance.NONE, arrivals.entrance("a", 0))
    }

    @Test fun `rows loaded later animate in, but not when they are scrolled to afterwards`() {
        val arrivals = Arrivals()
        arrivals.note(emptyList(), 0)
        assertEquals(Change.ARRIVED, arrivals.note(listOf("a", "b"), 1000))
        assertEquals(Entrance.GROW, arrivals.entrance("a", 1010))
        assertEquals(Entrance.NONE, arrivals.entrance("b", 1000 + Arrivals.FRESH_MILLIS))
        // The next page: only what is new in it.
        assertEquals(Change.ARRIVED, arrivals.note(listOf("a", "b", "c"), 5000))
        assertEquals(Entrance.NONE, arrivals.entrance("a", 5000))
        assertEquals(Entrance.GROW, arrivals.entrance("c", 5000))
    }

    @Test fun `a row that comes back animates in again`() {
        val arrivals = Arrivals()
        arrivals.note(listOf("a", "b"), 0)
        assertEquals(Change.MOVED, arrivals.note(listOf("b"), 1000))
        assertEquals(Change.ARRIVED, arrivals.note(listOf("a", "b"), 2000))
        assertEquals(Entrance.GROW, arrivals.entrance("a", 2000))
        assertEquals(Entrance.NONE, arrivals.entrance("b", 2000))
    }

    @Test fun `the same rows in another order only move`() {
        val arrivals = Arrivals()
        arrivals.note(listOf("a", "b"), 0)
        assertEquals(Change.NONE, arrivals.note(listOf("a", "b"), 10))
        assertEquals(Change.MOVED, arrivals.note(listOf("b", "a"), 20))
        assertEquals(Entrance.NONE, arrivals.entrance("a", 20))
    }

    @Test fun `only the first few rows of a batch grow`() {
        val arrivals = Arrivals()
        arrivals.note(emptyList(), 0)
        val page = List(30) { "row$it" }
        arrivals.note(page, 100)
        val entrances = page.map { arrivals.entrance(it, 110) }
        assertEquals(Arrivals.MOST_GROWING, entrances.count { it == Entrance.GROW })
        assertEquals(page.size - Arrivals.MOST_GROWING, entrances.count { it == Entrance.OPEN })
        assertEquals(Entrance.GROW, arrivals.entrance("row0", 120))
        // The next batch has a few of its own.
        arrivals.note(page + "later", 5000)
        assertEquals(Entrance.GROW, arrivals.entrance("later", 5000))
    }

    @Test fun `rows on their way out stay where they were`() {
        fun drawn(current: String, before: String) = Arrivals.withLeaving(current.map { "$it" }, before.map { "$it" }) { it }.joinToString("")
        assertEquals("abcd", drawn("ad", "abcd"))
        assertEquals("abxc", drawn("bxc", "abc"))
        assertEquals("ab", drawn("", "ab"))
        assertEquals("cba", drawn("cba", "abc"))
        assertEquals("ab", drawn("ab", ""))
    }
}
