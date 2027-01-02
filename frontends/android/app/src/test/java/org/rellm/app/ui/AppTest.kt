package org.rellm.app.ui

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.AndroidComposeTestRule
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.rules.ActivityScenarioRule
import org.junit.Rule
import org.junit.runner.RunWith
import org.rellm.app.FakeServer
import org.rellm.app.MainActivity
import org.rellm.app.TestApplication
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/**
 * The real app, started on the JVM (Robolectric, no emulator) against a [FakeServer]: every test begins at Home and uses it as a reader would.
 * What is on screen arrives when the server has answered, so everything here waits for what it needs.
 */
@RunWith(RobolectricTestRunner::class)
abstract class AppTest {
    @get:Rule val app: AndroidComposeTestRule<ActivityScenarioRule<MainActivity>, MainActivity> = createAndroidComposeRule<MainActivity>()

    val server: FakeServer get() = (RuntimeEnvironment.getApplication() as TestApplication).server

    val model: org.rellm.app.AppModel get() = (RuntimeEnvironment.getApplication() as TestApplication).model

    fun waitFor(what: String, condition: () -> Boolean) {
        try {
            app.waitUntil(15_000, condition)
        } catch (e: Throwable) {
            val shown = app.onAllNodes(hasText("", substring = true) or hasContentDescription("", substring = true)).fetchSemanticsNodes().map { node ->
                (node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text } + node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty())
                    .joinToString(", ")
            }
            throw AssertionError("waited for $what; on screen: ${shown.joinToString(" | ")}\ncalls: ${server.calls.joinToString { it.method }}", e)
        }
    }

    /** The first thing that matches, once there is one. */
    fun find(matcher: SemanticsMatcher): SemanticsNodeInteraction {
        waitFor(matcher.description) { app.onAllNodes(matcher).fetchSemanticsNodes().isNotEmpty() }
        return app.onAllNodes(matcher).onFirst()
    }

    /** A text on screen (or part of one). */
    fun see(text: String) { find(hasText(text, substring = true)) }

    /** Further down the page than is drawn yet. */
    fun scrollTo(text: String) {
        waitFor("\"$text\" somewhere down the page") {
            app.onAllNodes(hasScrollToNodeAction()).let { lists ->
                lists.fetchSemanticsNodes().indices.any { runCatching { lists[it].performScrollToNode(hasText(text, substring = true)) }.isSuccess }
            }
        }
    }

    fun dontSee(text: String) = waitFor("\"$text\" to be gone") { app.onAllNodes(hasText(text)).fetchSemanticsNodes().isEmpty() }

    /** Scrolled to if it is in something that scrolls. */
    fun tap(matcher: SemanticsMatcher) {
        val node = find(matcher)
        runCatching { node.performScrollTo() }
        node.performClick()
    }

    /** Taps a button, row or icon by its words. */
    fun tap(words: String) = tap((hasText(words) or hasContentDescription(words)) and hasClickAction())

    fun type(field: String, text: String) = find(hasText(field) and hasSetTextAction()).performTextInput(text)

    /** One of the server's tabs, by its page. */
    fun openTab(page: String) = tap(hasTestTag("tab-$page"))

    fun openAccounts() {
        tap(hasTestTag(ACCOUNTS_BUTTON_TAG))
        see("Accounts & Servers")
    }

    /** A link of the server's, opened in the app as one tapped elsewhere would be. */
    fun openLink(path: String) {
        find(hasTestTag("tab-home"))
        val model = (RuntimeEnvironment.getApplication() as TestApplication).model
        app.runOnUiThread { model.openIncomingLink("https://${FakeServer.HOST}$path") }
    }

    fun waitForCall(method: String): FakeServer.Call {
        waitFor("the app to call $method") { server.called(method) }
        return server.last(method)
    }
}
