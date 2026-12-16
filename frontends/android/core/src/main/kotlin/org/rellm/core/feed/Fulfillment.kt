package org.rellm.core.feed

import com.google.protobuf.Timestamp
import rellm.Market
import java.time.Instant

// The Subscriptions and Fulfillment sides of the Messages panel: each market subscription carries a chat between its buyer and the host
// admins (`fulfillment_notes` in its type-specific details), and an admin sees every subscription on the server. The same model as the web
// app's `Components.FulfillmentThreads`, and the iOS app's `Fulfillment.swift`.

data class FulfillmentNoteItem(val id: Int, val userId: String, val text: String, val status: Market.FulfillmentStatus, val createdAt: Instant?)

data class FulfillmentThread(
    /** The subscription's ID. */
    val id: String,
    /** What was bought ("5 GB of media storage", a permissions bundle's name; a hosting order adds its domain). */
    val title: String,
    val buyer: FeedAuthor?,
    val buyerUserId: String,
    val kind: PurchaseKind,
    val state: SubscriptionItem.State,
    val status: Market.FulfillmentStatus,
    val notes: List<FulfillmentNoteItem>,
    /** The buyer's own read marker, and (admin listings only) the acting admin's. */
    val notesLastRead: Instant?,
    val adminNotesLastRead: Instant?,
    val createdAt: Instant,
    val renewsAt: Instant?,
    val price: String,
    /** The whole subscription as the server sent it: appending a note sends it back (append-only contract). */
    val subscription: Market.MarketSubscription,
) {
    /** Only Rellm hosting is set up by hand, so only it has a status an admin moves; every other type is fulfilled automatically and its chat is just a conversation. */
    val isHosting: Boolean get() = kind == PurchaseKind.HOSTING

    /**
     * Notes the reader hasn't seen: written by somebody else, and newer than the reader's marker (or no marker yet).
     * The buyer reads against their own marker; an admin on the Fulfillment tab against theirs.
     */
    fun unreadCount(readerId: String, asAdmin: Boolean): Int {
        val marker = if (asAdmin) adminNotesLastRead else notesLastRead
        return notes.count { note ->
            when {
                note.userId == readerId -> false
                marker == null -> true
                note.createdAt == null -> false
                else -> note.createdAt.isAfter(marker)
            }
        }
    }

    val lastActivity: Instant get() = notes.lastOrNull()?.createdAt ?: createdAt

    val statusText: String get() = statusText(status)

    val stateText: String get() = when (state) {
        SubscriptionItem.State.ACTIVE -> "Active"
        SubscriptionItem.State.ENDS_AT_RENEWAL -> "Ends at renewal"
        SubscriptionItem.State.CANCELED -> "Canceled"
    }

    /** A one-line explanation of what this chat is for. */
    fun processHint(asAdmin: Boolean): String = when {
        isHosting && !asAdmin -> "Rellm hosting is set up by hand by a host admin. Its status moves from Awaiting Host Admin to In Progress when they start, and to Fulfilled when your site is ready -- you'll get a note each time."
        isHosting -> "Rellm hosting is set up by hand. Opening an order that's awaiting a host admin marks it In Progress; \"Send and mark as Fulfilled\" finishes it. The buyer is notified of each note."
        !asAdmin -> "This subscription takes effect automatically when it's bought or renewed -- there's nothing to wait for. This chat is just for talking with the host admin about it."
        else -> "This subscription is fulfilled automatically when it's bought or renewed, so its status can't be changed. Notes here are just a conversation with the buyer."
    }

    companion object {
        fun statusText(status: Market.FulfillmentStatus): String = when (status) {
            Market.FulfillmentStatus.FULFILLMENT_STATUS_FULFILLED -> "Fulfilled"
            Market.FulfillmentStatus.FULFILLMENT_STATUS_IN_PROGRESS -> "In progress"
            else -> "Awaiting host admin"
        }
    }
}

/** A subscription's chat, whichever kind of subscription it is: every type's details carry the same three fields. */
class SubscriptionChat(val status: Market.FulfillmentStatus, val notes: List<Market.FulfillmentNote>, val lastRead: Instant?, val hostingDomain: String?)

fun Market.MarketSubscription.chat(): SubscriptionChat {
    fun read(has: Boolean, ts: Timestamp): Instant? = if (has) ts.toInstant() else null
    return when (detailsCase) {
        Market.MarketSubscription.DetailsCase.MEDIA_STORAGE_SUBSCRIPTION_DETAILS -> mediaStorageSubscriptionDetails.let { SubscriptionChat(it.fulfillmentStatus, it.fulfillmentNotesList, read(it.hasNotesLastRead(), it.notesLastRead), null) }
        Market.MarketSubscription.DetailsCase.AI_GRANT_SUBSCRIPTION_DETAILS -> aiGrantSubscriptionDetails.let { SubscriptionChat(it.fulfillmentStatus, it.fulfillmentNotesList, read(it.hasNotesLastRead(), it.notesLastRead), null) }
        Market.MarketSubscription.DetailsCase.RELLM_HOSTING_SUBSCRIPTION_DETAILS -> rellmHostingSubscriptionDetails.let { SubscriptionChat(it.fulfillmentStatus, it.fulfillmentNotesList, read(it.hasNotesLastRead(), it.notesLastRead), it.domain.ifEmpty { null }) }
        Market.MarketSubscription.DetailsCase.PERMISSIONS_ACCESS_SUBSCRIPTION_DETAILS -> permissionsAccessSubscriptionDetails.let { SubscriptionChat(it.fulfillmentStatus, it.fulfillmentNotesList, read(it.hasNotesLastRead(), it.notesLastRead), null) }
        Market.MarketSubscription.DetailsCase.SUBDOMAIN_SUBSCRIPTION_DETAILS -> subdomainSubscriptionDetails.let { SubscriptionChat(it.fulfillmentStatus, it.fulfillmentNotesList, read(it.hasNotesLastRead(), it.notesLastRead), null) }
        else -> SubscriptionChat(Market.FulfillmentStatus.FULFILLMENT_STATUS_AWAITING_HOST_ADMIN, emptyList(), null, null)
    }
}

/** This subscription with `notes`/`status` as its chat -- what `UpdateMarketSubscription` is sent. */
fun Market.MarketSubscription.withChat(notes: List<Market.FulfillmentNote>, status: Market.FulfillmentStatus): Market.MarketSubscription {
    val b = toBuilder()
    when (detailsCase) {
        Market.MarketSubscription.DetailsCase.MEDIA_STORAGE_SUBSCRIPTION_DETAILS -> b.mediaStorageSubscriptionDetails = mediaStorageSubscriptionDetails.toBuilder().clearFulfillmentNotes().addAllFulfillmentNotes(notes).setFulfillmentStatus(status).build()
        Market.MarketSubscription.DetailsCase.AI_GRANT_SUBSCRIPTION_DETAILS -> b.aiGrantSubscriptionDetails = aiGrantSubscriptionDetails.toBuilder().clearFulfillmentNotes().addAllFulfillmentNotes(notes).setFulfillmentStatus(status).build()
        Market.MarketSubscription.DetailsCase.RELLM_HOSTING_SUBSCRIPTION_DETAILS -> b.rellmHostingSubscriptionDetails = rellmHostingSubscriptionDetails.toBuilder().clearFulfillmentNotes().addAllFulfillmentNotes(notes).setFulfillmentStatus(status).build()
        Market.MarketSubscription.DetailsCase.PERMISSIONS_ACCESS_SUBSCRIPTION_DETAILS -> b.permissionsAccessSubscriptionDetails = permissionsAccessSubscriptionDetails.toBuilder().clearFulfillmentNotes().addAllFulfillmentNotes(notes).setFulfillmentStatus(status).build()
        Market.MarketSubscription.DetailsCase.SUBDOMAIN_SUBSCRIPTION_DETAILS -> b.subdomainSubscriptionDetails = subdomainSubscriptionDetails.toBuilder().clearFulfillmentNotes().addAllFulfillmentNotes(notes).setFulfillmentStatus(status).build()
        else -> {}
    }
    return b.build()
}

fun RellmAdapter.fulfillmentThread(s: Market.MarketSubscription): FulfillmentThread {
    val chat = s.chat()
    val item = MarketAdapter.subscription(s)
    val title = item.title + (chat.hostingDomain?.let { " · $it" } ?: "")
    return FulfillmentThread(
        id = s.id, title = title, buyer = if (s.hasBuyer()) author(s.buyer) else null, buyerUserId = s.buyer.userId,
        kind = item.kind, state = item.state, status = chat.status,
        notes = chat.notes.mapIndexed { index, note -> FulfillmentNoteItem(index, note.userId, note.note, note.fulfillmentStatus, if (note.hasCreatedAt()) note.createdAt.toInstant() else null) },
        notesLastRead = chat.lastRead, adminNotesLastRead = if (s.hasAdminNotesLastRead()) s.adminNotesLastRead.toInstant() else null,
        createdAt = if (s.hasCreatedAt()) s.createdAt.toInstant() else Instant.EPOCH,
        renewsAt = item.renewsAt, price = item.price, subscription = s,
    )
}
