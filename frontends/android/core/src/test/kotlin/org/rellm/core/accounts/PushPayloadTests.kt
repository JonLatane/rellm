package org.rellm.core.accounts

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class PushPayloadTests {
    @Test fun aWellFormedPushIsShownAsSent() {
        val payload = PushPayload.parse(mapOf("title" to "New message from Ann", "body" to "See you at 7", "url" to "https://rellm.org/messages?messaging_group=3", "host" to "rellm.org"))
        assertEquals(PushPayload("New message from Ann", "See you at 7", "https://rellm.org/messages?messaging_group=3"), payload)
    }

    @Test fun nothingToShowIsNoNotification() {
        assertNull(PushPayload.parse(emptyMap()))
        assertNull(PushPayload.parse(mapOf("title" to "  ", "body" to "\u0000\u0007", "url" to "https://rellm.org/messages")))
    }

    @Test fun onlyAPlainHttpsLinkIsKept() {
        for (bad in listOf("http://rellm.org/messages", "intent://x#Intent;end", "javascript:alert(1)", "https://user:pw@rellm.org/messages", "https:///messages", "https://rellm.org/a b", "/messages", "https://rellm.org/" + "a".repeat(2100))) {
            assertNull(PushPayload.parse(mapOf("title" to "t", "url" to bad))?.url, bad)
        }
        assertEquals("t", PushPayload.parse(mapOf("title" to "t", "url" to "javascript:alert(1)"))?.title)
    }

    @Test fun textIsTrimmedAndCut() {
        val payload = PushPayload.parse(mapOf("title" to "  Hi\u0000 there  ", "body" to "x".repeat(900)))!!
        assertEquals("Hi there", payload.title)
        assertEquals(600, payload.body.length)
        assertEquals('…', payload.body.last())
    }
}
