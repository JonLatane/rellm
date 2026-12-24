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
    fun aLinkThatNamesNoConversationIsNone() {
        for (link in listOf(
            "https://rellm.org/messages", "https://rellm.org/jon#subscriptions", "http://rellm.org/messages?messaging_group=a",
            "https://rellm.org/messages?messaging_group=", "https://rellm.org/messages?messaging_group=a%2Fb", "",
        )) assertNull(NotificationTarget.parse(link), link)
    }
}
