package org.rellm.app.ui

import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import com.google.protobuf.Timestamp
import org.junit.Assert.assertEquals
import org.junit.Test
import org.rellm.app.FakeServer
import rellm.InboxOuterClass
import rellm.Market
import rellm.Market.FulfillmentStatus
import rellm.MediaOuterClass

/** The Messages panel's Subscriptions and Fulfillment tabs: the chat about a subscription, as its buyer and as a host admin. */
class FulfillmentTest : AppTest() {
    private fun note(user: String, text: String, status: FulfillmentStatus) =
        Market.FulfillmentNote.newBuilder().setUserId(user).setNote(text).setFulfillmentStatus(status)
            .build()

    private fun order(id: String, buyer: String, status: FulfillmentStatus, vararg notes: Market.FulfillmentNote): Market.MarketSubscription =
        Market.MarketSubscription.newBuilder().setId(id).setType(Market.PurchaseType.PURCHASE_TYPE_RELLM_HOSTING).setPeriod(Market.PurchasePeriod.PURCHASE_PERIOD_MONTHLY)
            .setAmount(2000).setCurrency(840).setBuyer(MediaOuterClass.Author.newBuilder().setUserId(buyer).setUsername(if (buyer == "reader") "riley" else "frankie"))
            .setCreatedAt(Timestamp.newBuilder().setSeconds(1000))
            .setRellmHostingSubscriptionDetails(
                Market.RellmHostingSubscriptionDetails.newBuilder().setDomain("$id.example.com").setFulfillmentStatus(status).addAllFulfillmentNotes(notes.toList()),
            ).build()

    private val mine = order("mine", "reader", FulfillmentStatus.FULFILLMENT_STATUS_IN_PROGRESS, note("admin", "Working on it", FulfillmentStatus.FULFILLMENT_STATUS_IN_PROGRESS))
    private val theirs = order("theirs", "friend", FulfillmentStatus.FULFILLMENT_STATUS_AWAITING_HOST_ADMIN, note("friend", "Please set it up", FulfillmentStatus.FULFILLMENT_STATUS_AWAITING_HOST_ADMIN))

    /** The stream now says there are these; then the panel is opened. */
    private fun inbox() {
        server.push(InboxOuterClass.Inbox.newBuilder().addSubscriptions(mine).addFulfillmentSubscriptions(theirs).build())
        tap("Messages")
    }

    private fun sent() = Market.MarketSubscription.parseFrom(waitForCall("UpdateMarketSubscription").body).rellmHostingSubscriptionDetails

    private fun answers() {
        server.on("MarkFulfillmentNotesRead") { call ->
            val id = Market.MarkFulfillmentNotesReadRequest.parseFrom(call.body).marketSubscriptionId
            val read = Timestamp.newBuilder().setSeconds(9_999_999_999).build()
            val order = if (id == "mine") mine else theirs
            order.toBuilder().setRellmHostingSubscriptionDetails(order.rellmHostingSubscriptionDetails.toBuilder().setNotesLastRead(read)).setAdminNotesLastRead(read).build()
        }
        server.on("UpdateMarketSubscription") { Market.MarketSubscription.parseFrom(it.body) }
    }

    @Test fun theBuyerReadsTheChatAboutTheirOrder() {
        app
        answers()
        inbox()
        tap("Subscriptions")
        tap(hasText("mine.example.com", substring = true) and hasClickAction())
        see("Working on it")
        see("Host admin")
        see("Rellm hosting is set up by hand by a host admin.")
        val read = Market.MarkFulfillmentNotesReadRequest.parseFrom(waitForCall("MarkFulfillmentNotesRead").body)
        assertEquals("mine" to false, read.marketSubscriptionId to read.asHostAdmin)
        tap(hasContentDescription("Back"))
        see("Working on it")
    }

    @Test fun anAdminOpensAnOrderAnswersItAndFulfillsIt() {
        app
        answers()
        inbox()
        tap("Fulfillment")
        tap(hasText("theirs.example.com", substring = true) and hasClickAction())
        see("Bought by")
        // Opening an order that is waiting marks it in progress.
        see("In progress")
        assertEquals(FulfillmentStatus.FULFILLMENT_STATUS_IN_PROGRESS, sent().fulfillmentStatus)
        see("Please set it up")
        type("Write a note…", "Nearly there")
        tap(hasContentDescription("Send note"))
        waitFor("the note to be sent") { server.count("UpdateMarketSubscription") == 2 }
        assertEquals("Nearly there", sent().fulfillmentNotesList.last().note)
        see("Nearly there")
        tap("Send and mark as Fulfilled")
        waitFor("the order to be fulfilled") { server.count("UpdateMarketSubscription") == 3 }
        assertEquals(FulfillmentStatus.FULFILLMENT_STATUS_FULFILLED, sent().fulfillmentStatus)
        see("Marked Fulfilled")
    }

    @Test fun anOrderThatCantBeOpenedCanBeTriedAgain() {
        app
        answers()
        server.refuse("UpdateMarketSubscription", "no", 14)
        inbox()
        tap("Fulfillment")
        tap(hasText("theirs.example.com", substring = true) and hasClickAction())
        see("Couldn't open this order")
        answers()
        server.accept("UpdateMarketSubscription")
        tap("Try Again")
        waitFor("it to be in progress") { server.count("UpdateMarketSubscription") == 2 }
        see("In progress")
    }

    @Test fun aNoteThatIsRefusedIsKeptToSendAgain() {
        app
        answers()
        inbox()
        tap("Fulfillment")
        tap(hasText("theirs.example.com", substring = true) and hasClickAction())
        see("In progress")
        server.refuse("UpdateMarketSubscription", "moved on", 9)
        type("Write a note…", "Hello")
        tap(hasContentDescription("Send note"))
        see("Server error")
        see("Hello")
    }

    @Test fun aChatThatCantBeMarkedReadSaysSo() {
        app
        answers()
        server.refuse("MarkFulfillmentNotesRead", "nope", 13)
        inbox()
        tap("Subscriptions")
        tap(hasText("mine.example.com", substring = true) and hasClickAction())
        see("Couldn't mark this chat as read")
        answers()
        server.accept("MarkFulfillmentNotesRead")
        tap("Try Again")
        waitFor("it to be read") { server.count("MarkFulfillmentNotesRead") >= 2 }
    }
}
