package org.rellm.core.accounts

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import org.rellm.core.accounts.NotificationTarget.Conversation

class NotificationTargetTests {
    @Test
    fun aMessageLinkNamesItsConversation() {
        assertEquals(NotificationTarget("rellm.org", Conversation.Messages("aB3")), NotificationTarget.parse("https://Rellm.org/messages?messaging_group=aB3#message-x9"))
    }

    @Test
    fun subscriptionNotesNameTheirSubscription() {
        assertEquals(Conversation.Subscription("s1", admin = true), NotificationTarget.parse("https://rellm.org/messages?fulfillment_order=s1")?.conversation)
        assertEquals(NotificationTarget("localhost:8000", Conversation.Subscription("s2", admin = false)), NotificationTarget.parse("https://localhost:8000/jon?subscription=s2#subscriptions"))
    }

    @Test
    fun theRecipientPicksAmongAccountsOnOneServer() {
        val accounts = listOf("a.b" to "1", "a.b" to "2", "c.d" to "2")
        fun pick(link: String, holds: String? = null) =
            NotificationTarget.parse(link)?.account(accounts, { it.first }, { it.second }, { if (it.first == "c.d") "public.example" else null }) { it.first == holds }
        assertEquals("a.b" to "2", pick("https://a.b/messages?messaging_group=g&to=2#message-1"))
        // A subdomain of the link's server, or its parent, is that server; anything else never is, even holding the same ID.
        assertEquals("a.b" to "1", pick("https://www.a.b/messages?messaging_group=g&to=1"))
        assertEquals("a.b" to "2", pick("https://www.a.b/messages?messaging_group=g&to=2", holds = "c.d"))
        assertNull(pick("https://x.y/messages?messaging_group=g&to=1", holds = "a.b"))
        // A server's own word for its public address counts.
        assertEquals("c.d" to "2", pick("https://public.example/messages?messaging_group=g&to=2"))
        // The recipient is looked for first, so someone else on the exact host doesn't hide them.
        val site = listOf("a.b" to "1", "alice.a.b" to "2")
        assertEquals("alice.a.b" to "2", NotificationTarget.parse("https://a.b/messages?messaging_group=g&to=2")?.account(site, { it.first }, { it.second }, { null }) { false })
        // The recipient is gone from that server: the same ID elsewhere is somebody else.
        assertNull(pick("https://c.d/messages?messaging_group=g&to=1"))
        assertNull(pick("https://a.b/messages?messaging_group=g"))
        assertNull(pick("https://a.b/messages?messaging_group=g&to=9"))
    }

    @Test
    fun aLinkThatNamesNoConversationIsNone() {
        for (link in listOf(
            "https://rellm.org/messages", "https://rellm.org/jon#subscriptions", "http://rellm.org/messages?messaging_group=a",
            "https://rellm.org/messages?messaging_group=", "https://rellm.org/messages?messaging_group=a%2Fb", "",
        )) assertNull(NotificationTarget.parse(link), link)
    }
}
