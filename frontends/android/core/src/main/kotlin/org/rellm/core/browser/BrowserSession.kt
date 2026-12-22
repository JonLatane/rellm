package org.rellm.core.browser

import java.net.IDN
import java.net.URI
import java.net.URLEncoder
import java.util.UUID
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/**
 * The in-app browser's tabs and history: everything about them that isn't a web view. The iOS twin is
 * `RellmCore/Browser/BrowserSession.swift`; keep the two in step.
 */
@Serializable
data class BrowserTab(
    val id: String = UUID.randomUUID().toString(),
    /** The page it is on; null for a tab nothing has been opened in yet. */
    val url: String? = null,
    val title: String = "",
) {
    /** What the tab is called in the row at the top. */
    val label: String
        get() = title.ifEmpty { url?.let { runCatching { URI(it).host }.getOrNull() ?: it } ?: "New Tab" }
}

/** A page some tab has been to. */
@Serializable
data class BrowserVisit(val id: String, val tabId: String, val url: String, val title: String, val visitedAt: Long) {
    val label: String get() = title.ifEmpty { url }
}

/** Immutable: every change answers a new session. */
@Serializable
data class BrowserSession(
    /** In the order shown; never empty. */
    val tabs: List<BrowserTab>,
    val selectedId: String,
    /** Oldest first. */
    val history: List<BrowserVisit> = emptyList(),
) {
    val selected: BrowserTab get() = tabs.firstOrNull { it.id == selectedId } ?: tabs.first()

    /** Newest first, for the History list. */
    val recentHistory: List<BrowserVisit> get() = history.asReversed()

    fun isOpen(id: String): Boolean = tabs.any { it.id == id }

    /** A tab for a page's new window: always a fresh one, so the page that opened it keeps its own. */
    fun openWindow(): BrowserSession = BrowserTab().let { copy(tabs = tabs + it, selectedId = it.id) }

    /** A new tab at the end of the row, selected. An untouched empty tab that is selected is used instead of a second one. */
    fun open(url: String? = null): BrowserSession {
        if (selected.url == null && history.none { it.tabId == selectedId }) return copy(tabs = tabs.map { if (it.id == selectedId) it.copy(url = url) else it })
        val tab = BrowserTab(url = url)
        return copy(tabs = tabs + tab, selectedId = tab.id)
    }

    fun select(id: String): BrowserSession = if (isOpen(id)) copy(selectedId = id) else this

    /**
     * Closes a tab, selecting its neighbor (the one to the right, else the left); closing the last one leaves an empty tab. Its history
     * goes with it unless closed tabs' history is kept.
     */
    fun close(id: String, keepsHistory: Boolean): BrowserSession {
        val index = tabs.indexOfFirst { it.id == id }
        if (index < 0) return this
        val rest = (tabs - tabs[index]).ifEmpty { listOf(BrowserTab()) }
        return BrowserSession(
            rest,
            if (selectedId == id) rest[minOf(index, rest.lastIndex)].id else selectedId,
            if (keepsHistory) history else history.filter { it.tabId != id },
        )
    }

    /** Moves a tab to where `target` is (dragged onto it). */
    fun moveOnto(id: String, target: String): BrowserSession {
        val to = tabs.indexOfFirst { it.id == target }
        return if (to < 0 || id == target) this else moveTo(id, to)
    }

    /** Moves a tab `offset` places along the row (the menu's Move Left / Move Right). */
    fun moveBy(id: String, offset: Int): BrowserSession {
        val from = tabs.indexOfFirst { it.id == id }
        return if (from < 0) this else moveTo(id, (from + offset).coerceIn(0, tabs.lastIndex))
    }

    private fun moveTo(id: String, to: Int): BrowserSession {
        val tab = tabs.firstOrNull { it.id == id } ?: return this
        return copy(tabs = (tabs - tab).toMutableList().apply { add(to, tab) })
    }

    /**
     * The tab's web view is on `url` now. Only web pages are remembered; staying on a page (a reload, a title arriving late) updates
     * its visit rather than adding one.
     */
    fun visit(tabId: String, url: String, title: String, at: Long = System.currentTimeMillis()): BrowserSession {
        val tab = tabs.firstOrNull { it.id == tabId }
        if (tab == null || !BrowserAddress.isWeb(url)) return this
        val next = tabs.map { if (it.id == tabId) it.copy(url = url, title = title) else it }
        val last = history.indexOfLast { it.tabId == tabId }
        if (last >= 0 && history[last].url == url) {
            if (title.isEmpty() && tab.url == url) return copy(tabs = next)
            return copy(tabs = next, history = history.toMutableList().apply { set(last, history[last].copy(title = title)) })
        }
        return copy(tabs = next, history = (history + BrowserVisit(UUID.randomUUID().toString(), tabId, url, title, at)).takeLast(MAX_VISITS))
    }

    /** Closed tabs' history is no longer wanted (the setting was switched off). */
    fun forgetClosedHistory(): BrowserSession = copy(history = history.filter { isOpen(it.tabId) })

    fun clearHistory(): BrowserSession = copy(history = emptyList())

    fun encoded(): String = json.encodeToString(this)

    companion object {
        /** The oldest visits are dropped past this many. */
        const val MAX_VISITS = 500

        private val json = Json { ignoreUnknownKeys = true }

        fun fresh(): BrowserSession = BrowserTab().let { BrowserSession(listOf(it), it.id) }

        /** A saved session, or a fresh one when there is none or it can't be read. */
        fun decode(text: String?): BrowserSession {
            val saved = text?.let { runCatching { json.decodeFromString<BrowserSession>(it) }.getOrNull() }
            if (saved == null || saved.tabs.isEmpty()) return fresh()
            return if (saved.isOpen(saved.selectedId)) saved else saved.copy(selectedId = saved.tabs.first().id)
        }
    }
}

/** What the address field makes of what was typed. */
object BrowserAddress {
    fun isWeb(url: String): Boolean = url.startsWith("https://", ignoreCase = true) || url.startsWith("http://", ignoreCase = true)

    /**
     * The address to load for `input`: itself if it is a web address, `https://` added to what looks like a host (with or without a
     * path), else a search. Null for blank input. Nothing typed ever becomes a `javascript:`, `file:` or `data:` address.
     */
    fun url(input: String): String? {
        val text = input.trim()
        if (text.isEmpty()) return null
        if (isWeb(text)) webAddress(text)?.let { return it }
        if (looksLikeHost(text)) webAddress("https://$text")?.let { return it }
        return "https://duckduckgo.com/?q=" + URLEncoder.encode(text, "UTF-8").replace("+", "%20")
    }

    /** `address` with an international host in its ASCII (punycode) form; null when it names no host. */
    private fun webAddress(address: String): String? {
        val start = address.indexOf("://") + 3
        val end = address.indexOfAny(charArrayOf('/', '?', '#'), start).let { if (it < 0) address.length else it }
        val authority = address.substring(start, end)
        val userEnd = authority.lastIndexOf('@') + 1
        val hostPort = authority.substring(userEnd)
        val host = if (hostPort.startsWith("[")) hostPort.substringBefore(']') + "]" else hostPort.substringBefore(':')
        if (host.isEmpty() || host.any { it.isWhitespace() }) return null
        val ascii = if (host.all { it.code < 128 }) host else runCatching { IDN.toASCII(host) }.getOrNull() ?: return null
        return address.substring(0, start) + authority.substring(0, userEnd) + ascii + hostPort.substring(host.length) + address.substring(end)
    }

    private fun looksLikeHost(text: String): Boolean {
        if (text.any { it.isWhitespace() } || "://" in text || '@' in text) return false
        val parts = text.takeWhile { it !in "/?#" }.split(':')
        val host = parts.first()
        if (parts.size > 2 || host.isEmpty()) return false
        if (parts.size == 2 && parts[1].toUShortOrNull() == null) return false
        if (host.equals("localhost", ignoreCase = true)) return true
        val labels = host.split('.')
        if (labels.size < 2 || labels.any { label -> label.isEmpty() || label.any { !it.isLetterOrDigit() && it != '-' } }) return false
        // "3.14" is a number; an IPv4 address has four parts.
        return !labels.all { label -> label.all { it.isDigit() } } || labels.size == 4
    }
}
