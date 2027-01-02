package org.rellm.app.ui

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextReplacement
import org.rellm.core.ServerBranding
import org.robolectric.annotation.Config

/**
 * One page (or panel) on its own, in the real activity with the real [org.rellm.app.AppModel] against the [org.rellm.app.FakeServer]: what a
 * page asks of the shell (a page to push, a link to open) lands on [pageNav] for the test to read. The window is tall, so a long form is all
 * there to be used. It is wide too: under Robolectric a dialog with a text field in it never stops laying itself out on a phone-width screen.
 */
@Config(qualifiers = "w800dp-h4000dp-mdpi")
abstract class PageTest : AppTest() {
    /** The page's navigator. */
    val pageNav = Nav { 5 }.apply { mainHost = org.rellm.app.FakeServer.HOST; serverHosts = setOf(org.rellm.app.FakeServer.HOST) }

    val account get() = model.accounts.book.rellm.first()

    fun show(content: @Composable () -> Unit) {
        find(androidx.compose.ui.test.hasTestTag("tab-home"))
        app.runOnUiThread {
            app.activity.setContent {
                RellmTheme(AppTheme(ServerBranding.FALLBACK, false)) {
                    CompositionLocalProvider(LocalModel provides model, LocalNav provides pageNav) {
                        Surface { Box(Modifier.fillMaxSize()) { content() } }
                    }
                }
            }
        }
        app.waitForIdle()
    }

    /** The one of [matcher]'s nodes level with [label] (rows have no semantics of their own, so "beside" is where it is drawn). */
    fun beside(label: String, matcher: SemanticsMatcher = androidx.compose.ui.test.isToggleable()): androidx.compose.ui.test.SemanticsNodeInteraction {
        find(hasText(label))
        val y = find(hasText(label)).fetchSemanticsNode().boundsInRoot.center.y
        find(matcher)
        val nodes = app.onAllNodes(matcher)
        val bounds = nodes.fetchSemanticsNodes().map { kotlin.math.abs(it.boundsInRoot.center.y - y) }
        return nodes[bounds.indices.minBy { bounds[it] }]
    }

    fun toggle(label: String) { beside(label).performClick(); app.waitForIdle() }

    /** Taps the last match once there are [count]: the button of the dialog opened over another that has one like it. */
    fun tapTopmost(matcher: SemanticsMatcher, count: Int = 2) {
        waitFor("$count of ${matcher.description}") { app.onAllNodes(matcher).fetchSemanticsNodes().size >= count }
        app.onAllNodes(matcher)[app.onAllNodes(matcher).fetchSemanticsNodes().lastIndex].performClick()
        app.waitForIdle()
    }

    /** Replaces what a text field holds (found by its label). */
    fun fill(field: String, text: String) {
        find(hasText(field, substring = true) and hasSetTextAction()).performTextReplacement(text)
        app.waitForIdle()
    }

    fun shows(text: String): Boolean = app.onAllNodes(hasText(text, substring = true) or hasContentDescription(text)).fetchSemanticsNodes().isNotEmpty()

    /** The calls of [method] after the first [after] of them, once there is one more. */
    fun nextCall(method: String, after: Int = 0): org.rellm.app.FakeServer.Call {
        waitFor("another $method") { server.count(method) > after }
        return server.last(method)
    }

    fun enabled(matcher: SemanticsMatcher): Boolean =
        !find(matcher).fetchSemanticsNode().config.contains(androidx.compose.ui.semantics.SemanticsProperties.Disabled)
}
