package org.rellm.app.ui

import android.net.Uri
import android.os.Message
import android.webkit.WebResourceRequest
import android.webkit.WebView
import androidx.compose.foundation.layout.Column
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.robolectric.Shadows.shadowOf

/** The in-app browser: its tabs, address field, history, and what it does with what a page asks of it. */
class BrowserTest : PageTest() {
    private val browser get() = model.browser

    private fun page(history: Boolean = false) {
        app
        model.prefs.chooseKeepsClosedTabHistory(history)
        show { ErrorHost { Column { BrowserTabRow(browser); BrowserPage() } } }
        see("Type an address or a search above.")
    }

    private fun address(text: String) {
        val field = find(hasSetTextAction())
        field.performTextReplacement(text)
        field.performImeAction()
        app.waitForIdle()
    }

    private fun view(): WebView {
        waitFor("a web view") { browser.hasWebView(browser.session.selectedId) }
        lateinit var view: WebView
        app.runOnUiThread { view = browser.webView(app.activity, browser.session.selected) }
        return view
    }

    private fun ui(work: () -> Unit) { app.runOnUiThread(work); app.waitForIdle() }

    private fun request(url: String, method: String = "GET", main: Boolean = true, redirect: Boolean = false, gesture: Boolean = false) = object : WebResourceRequest {
        override fun getUrl(): Uri = Uri.parse(url)
        override fun isForMainFrame() = main
        override fun isRedirect() = redirect
        override fun hasGesture() = gesture
        override fun getMethod() = method
        override fun getRequestHeaders() = emptyMap<String, String>()
    }

    /** The chosen tab's menu. Pressed by its action: Robolectric's text is so narrow that the middle of the tab is its close button. */
    private fun menu(label: String) {
        find(hasText(label) and hasClickAction()).performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.OnClick)
        app.waitForIdle()
    }

    private val loaded get() = shadowOf(view()).lastLoadedUrl
    private val client get() = shadowOf(view()).webViewClient
    private val chrome get() = shadowOf(view()).webChromeClient!!

    @Test fun anAddressOrASearchIsLoadedSecurely() {
        page()
        address("http://example.com/a")
        assertEquals("https://example.com/a", loaded)
        assertEquals("https://example.com/a", browser.session.selected.url)
        address("jazz chords")
        assertTrue(loaded, loaded.startsWith("https://duckduckgo.com/") && "jazz" in loaded)
        ui { client.onPageStarted(view(), loaded, null); chrome.onProgressChanged(view(), 40) }
        assertEquals(40, browser.selectedState.progress)
        ui { client.onPageFinished(view(), "https://example.com/b") }
        assertEquals(100, browser.selectedState.progress)
        assertEquals("https://example.com/b", browser.session.selected.url)
        see("https://example.com/b")
    }

    @Test fun aFailedPageSaysSoAndTriesAgain() {
        page()
        address("example.com")
        // (Android lets nobody but itself make the error `onReceivedError` is given, so the state it leaves is set here.)
        ui { browser.states[browser.session.selectedId] = BrowserPageState(error = "No such host") }
        see("No such host")
        tap("Try Again")
        waitFor("the error to clear") { !shows("No such host") }
    }

    @Test fun whatAPageNavigatesToIsChecked() {
        page()
        address("example.com")
        val view = view()
        val client = client
        ui { assertFalse(client.shouldOverrideUrlLoading(view, request("https://example.com/next"))) }
        ui { assertTrue(client.shouldOverrideUrlLoading(view, request("http://example.com/plain"))) }
        assertEquals("https://example.com/plain", loaded)
        // Sent back to http by the server: let through rather than go round for ever.
        ui { assertFalse(client.shouldOverrideUrlLoading(view, request("http://example.com/plain", redirect = true))) }
        ui { assertFalse(client.shouldOverrideUrlLoading(view, request("http://example.com/form", method = "POST"))) }
        // Only what was tapped leaves the app.
        ui { assertTrue(client.shouldOverrideUrlLoading(view, request("mailto:a@example.com"))) }
        assertNull(pageNav.externalLink)
        ui { assertTrue(client.shouldOverrideUrlLoading(view, request("intent://x", gesture = true))) }
        assertNull(pageNav.externalLink)
        ui { assertTrue(client.shouldOverrideUrlLoading(view, request("mailto:a@example.com", gesture = true))) }
        assertEquals("mailto:a@example.com", pageNav.externalLink)
    }

    @Test fun aDownloadIsAskedAbout() {
        page()
        address("example.com")
        ui { shadowOf(view()).downloadListener.onDownloadStart("https://files.example.com/a.zip", "ua", "", "application/zip", 1) }
        see("It opens in your system browser, from files.example.com.")
        ui { shadowOf(view()).downloadListener.onDownloadStart("https://other.example.com/b.zip", "ua", "", "application/zip", 1) }
        tap("Open")
        assertEquals("https://files.example.com/a.zip", pageNav.externalLink)
        ui { shadowOf(view()).downloadListener.onDownloadStart("https://other.example.com/b.zip", "ua", "", "application/zip", 1) }
        tap("Cancel")
        assertNull(browser.download)
    }

    @Test fun tabsAreOpenedSwitchedMovedSharedAndClosed() {
        page()
        address("one.example.com")
        val first = browser.session.selectedId
        tap(hasContentDescription("New tab"))
        assertEquals(2, browser.session.tabs.size)
        see("Type an address or a search above.")
        address("two.example.com")
        val second = browser.session.selectedId
        tap(hasText("one.example.com") and hasClickAction())
        assertEquals(first, browser.session.selectedId)
        // The chosen tab's menu.
        menu("one.example.com")
        see("Move Right")
        assertFalse(shows("Move Left"))
        tap("Move Right")
        assertEquals(listOf(second, first), browser.session.tabs.map { it.id })
        menu("one.example.com")
        tap("Move Left")
        assertEquals(listOf(first, second), browser.session.tabs.map { it.id })
        menu("one.example.com")
        tap("Open in System Browser")
        assertEquals("https://one.example.com", pageNav.externalLink)
        menu("one.example.com")
        tap("Share")
        val chooser = shadowOf(app.activity).nextStartedActivity
        assertEquals("https://one.example.com", chooser.getParcelableExtra(android.content.Intent.EXTRA_INTENT, android.content.Intent::class.java)!!.getStringExtra(android.content.Intent.EXTRA_TEXT))
        menu("one.example.com")
        tap("Close Tab")
        assertEquals(listOf(second), browser.session.tabs.map { it.id })
        tap(hasContentDescription("Close tab"))
        assertEquals(1, browser.session.tabs.size)
        assertNull(browser.session.selected.url)
    }

    @Test fun aPageOpensAndClosesWindows() {
        page()
        address("example.com")
        val opener = view()
        val chrome = chrome
        val message = Message.obtain(android.os.Handler(android.os.Looper.getMainLooper())).apply { obj = opener.WebViewTransport() }
        ui { assertFalse(chrome.onCreateWindow(opener, false, false, message)) }
        ui { assertTrue(chrome.onCreateWindow(opener, false, true, message)) }
        assertEquals(2, browser.session.tabs.size)
        val child = view()
        ui { shadowOf(child).webChromeClient!!.onCloseWindow(child) }
        assertEquals(1, browser.session.tabs.size)
    }

    @Test fun aCrashedPageIsLoadedAgain() {
        page()
        address("example.com")
        val before = view()
        ui { client.onRenderProcessGone(before, object : android.webkit.RenderProcessGoneDetail() {
            override fun didCrash() = true
            override fun rendererPriorityAtExit() = 0
        }) }
        waitFor("a new view") { browser.hasWebView(browser.session.selectedId) }
        assertTrue(view() !== before)
        assertEquals("https://example.com", loaded)
    }

    @Test fun backAndForwardFollowThePage() {
        page()
        address("one.example.com")
        val view = view()
        address("two.example.com")
        ui {
            shadowOf(view).pushEntryToHistory("https://one.example.com")
            shadowOf(view).pushEntryToHistory("https://two.example.com")
            client.doUpdateVisitedHistory(view, "https://two.example.com", false)
        }
        assertTrue(browser.selectedState.canGoBack)
        find(hasContentDescription("Back")).performTouchInput { longClick() }
        see("https://one.example.com")
        tap("https://one.example.com")
        assertEquals(0, view.copyBackForwardList().currentIndex)
    }

    @Test fun historyIsListedWhenItIsKept() {
        page(history = true)
        tap(hasContentDescription("History"))
        see("No history yet.")
        tap("Done")
        address("one.example.com")
        ui { client.onPageFinished(view(), "https://one.example.com"); chrome.onReceivedTitle(view(), "Page One") }
        address("two.example.com")
        ui { client.onPageFinished(view(), "https://two.example.com") }
        tap(hasContentDescription("History"))
        see("Page One")
        tap("https://one.example.com")
        assertEquals("https://one.example.com", loaded)
        tap(hasContentDescription("History"))
        tap("Clear")
        see("No history yet.")
        assertTrue(browser.session.history.isEmpty())
    }

    @Test fun typingCanBeGivenUpAndThePageReloaded() {
        page()
        address("example.com")
        find(hasSetTextAction()).performTextReplacement("half typed")
        tap(hasContentDescription("Cancel"))
        see("https://example.com")
        val reloads = shadowOf(view()).reloadInvocations
        tap(hasContentDescription("Reload"))
        assertEquals(reloads + 1, shadowOf(view()).reloadInvocations)
    }

    @Test fun switchingTheBrowserOffKeepsItsTabs() {
        page()
        address("example.com")
        ui { browser.unload() }
        assertFalse(browser.hasWebView(browser.session.selectedId))
        assertEquals("https://example.com", browser.session.selected.url)
        ui { browser.open("http://next.example.com") }
        assertEquals("https://next.example.com", browser.session.selected.url)
    }
}
