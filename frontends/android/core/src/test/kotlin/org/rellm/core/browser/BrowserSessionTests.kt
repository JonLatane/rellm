package org.rellm.core.browser

import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import org.junit.Test

class BrowserSessionTests {
    @Test fun openReusesAnUntouchedEmptyTab() {
        val first = BrowserSession.fresh()
        val used = first.open("https://a.example")
        assertEquals(first.selectedId, used.selectedId)
        assertEquals(1, used.tabs.size)
        val two = used.open()
        assertEquals(2, two.tabs.size)
        assertEquals(two.tabs.last().id, two.selectedId)
    }

    @Test fun closingSelectsTheNeighborAndNeverEmptiesTheRow() {
        var s = BrowserSession.fresh().open("https://a.example").open("https://b.example").open("https://c.example")
        val (a, b, c) = s.tabs.map { it.id }
        s = s.select(b).close(b, false)
        assertEquals(c, s.selectedId)
        s = s.close(c, false)
        assertEquals(a, s.selectedId)
        s = s.close(a, false)
        assertEquals(1, s.tabs.size)
        assertNull(s.selected.url)
    }

    @Test fun closedTabsHistoryIsKeptOnlyWhenAsked() {
        var s = BrowserSession.fresh()
        val a = s.selectedId
        s = s.visit(a, "https://a.example", "A").open()
        val b = s.selectedId
        s = s.visit(b, "https://b.example", "B").close(a, true)
        assertEquals(listOf("B", "A"), s.recentHistory.map { it.title })
        s = s.forgetClosedHistory()
        assertEquals(listOf("B"), s.history.map { it.title })
        assertTrue(s.close(b, false).history.isEmpty())
    }

    @Test fun reloadsAndLateTitlesDoNotAddVisits() {
        var s = BrowserSession.fresh()
        val a = s.selectedId
        s = s.visit(a, "https://a.example", "").visit(a, "https://a.example", "A").visit(a, "https://a.example", "").visit(a, "about:blank", "")
        assertEquals(listOf("A"), s.history.map { it.title })
        assertEquals("https://a.example", s.selected.url)
    }

    @Test fun reordering() {
        var s = BrowserSession.fresh().open("https://a.example").open("https://b.example").open("https://c.example")
        val (a, b, c) = s.tabs.map { it.id }
        s = s.moveOnto(c, a)
        assertEquals(listOf(c, a, b), s.tabs.map { it.id })
        s = s.moveBy(c, 1)
        assertEquals(listOf(a, c, b), s.tabs.map { it.id })
        assertEquals(s, s.moveBy(a, -1))
    }

    @Test fun roundTripsAndToleratesGarbage() {
        val s = BrowserSession.fresh().let { it.visit(it.selectedId, "https://a.example", "A") }
        assertEquals(s, BrowserSession.decode(s.encoded()))
        assertEquals(1, BrowserSession.decode("nope").tabs.size)
    }

    @Test fun aNewWindowNeverReusesTheOpenerTab() {
        val session = BrowserSession.fresh()
        val next = session.openWindow()
        assertEquals(2, next.tabs.size)
        assertEquals(next.tabs.last().id, next.selectedId)
        // The window is a page already, so a link opened next gets its own tab.
        assertEquals(3, next.open("https://a.example").tabs.size)
    }

    @Test fun addresses() {
        assertEquals("https://bücher.de/a?b=1", BrowserAddress.url("https://bücher.de/a?b=1"))
        assertEquals("https://faß.de", BrowserAddress.url("faß.de"))
        assertEquals("https://[::1]:8000/a", BrowserAddress.url("https://[::1]:8000/a"))
        // Half typed: a search, not a crash.
        assertEquals("https://duckduckgo.com/?q=https%3A%2F%2F%5B%3A%3A1", BrowserAddress.url("https://[::1"))
        assertEquals("https://rellm.org", BrowserAddress.url(" rellm.org "))
        assertEquals("https://rellm.org/about?x=1", BrowserAddress.url("rellm.org/about?x=1"))
        assertEquals("https://localhost:8000", BrowserAddress.url("localhost:8000"))
        assertEquals("http://a.example", BrowserAddress.url("http://a.example"))
        assertEquals("https://duckduckgo.com/?q=two%20words", BrowserAddress.url("two words"))
        assertEquals("https://duckduckgo.com/?q=3.14", BrowserAddress.url("3.14"))
        assertEquals("https://duckduckgo.com/?q=javascript%3Aalert%281%29", BrowserAddress.url("javascript:alert(1)"))
        assertNull(BrowserAddress.url("  "))
    }
}
