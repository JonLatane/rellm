package org.rellm.core.accounts

import kotlin.test.Test
import kotlin.test.assertEquals

class OneAccountPerServerTests {
    private fun rellm(host: String, id: String, enabled: Boolean = true, needsPassword: Boolean = false) =
        RellmAccount(host = host, userId = id, username = id, refreshToken = "t", enabled = enabled, needsPassword = needsPassword)

    private fun mastodon(host: String, name: String, enabled: Boolean = true) =
        MastodonAccount(instanceHost = host, username = name, accessToken = "t", clientId = "c", enabled = enabled)

    @Test fun switchingAnAccountOnSwitchesOffTheOthersOnItsServerOnly() {
        var book = AccountBook(
            rellm = listOf(rellm("a.example", "1"), rellm("a.example", "2", enabled = false), rellm("b.example", "3")),
            mastodon = listOf(mastodon("m.example", "x"), mastodon("m.example", "y", enabled = false), mastodon("n.example", "z")),
        )
        book = book.withEnabled(true, "rellm:a.example:2")
        assertEquals(listOf(false, true, true), book.rellm.map { it.enabled })
        assertEquals(listOf(true, false, true), book.mastodon.map { it.enabled }, "another network is left alone")

        book = book.withEnabled(true, "mastodon:m.example:y")
        assertEquals(listOf(false, true, true), book.mastodon.map { it.enabled })

        book = book.withEnabled(false, "rellm:a.example:2")
        assertEquals(listOf(false, false, true), book.rellm.map { it.enabled }, "switching one off switches nothing else on")
    }

    @Test fun aSavedBookKeepsTheAccountThatWasBeingActedAs() {
        val book = AccountBook(
            rellm = listOf(
                rellm("a.example", "1", needsPassword = true), rellm("a.example", "2"), rellm("a.example", "3"),
                rellm("b.example", "4", needsPassword = true),
            ),
            mastodon = listOf(mastodon("m.example", "x"), mastodon("m.example", "y")),
        ).withOneAccountPerServer()
        assertEquals(listOf(false, true, false, true), book.rellm.map { it.enabled })
        assertEquals(listOf(true, false), book.mastodon.map { it.enabled })
    }
}
