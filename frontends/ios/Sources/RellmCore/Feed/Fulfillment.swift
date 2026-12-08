import Foundation
import SwiftProtobuf

// The Subscriptions and Fulfillment sides of the Messages page: each market subscription carries a chat between its buyer
// and the host admins (`fulfillment_notes` in its type-specific details), and an admin sees every subscription on the
// server. The same model as the web app's `Components.FulfillmentThreads`.

struct FulfillmentNoteItem: Identifiable, Equatable, Sendable {
    var id: Int
    var userId: String
    var text: String
    var status: Rellm_FulfillmentStatus
    var createdAt: Date?
}

struct FulfillmentThread: Identifiable, Equatable, Sendable {
    /// The subscription's ID.
    var id: String
    /// What was bought ("5 GB of media storage", a permissions bundle's name; a hosting order adds its domain).
    var title: String
    var buyer: FeedAuthor?
    var kind: PurchaseKind
    var state: SubscriptionItem.State
    var status: Rellm_FulfillmentStatus
    var notes: [FulfillmentNoteItem]
    /// The buyer's own read marker, and (admin listings only) the acting admin's.
    var notesLastRead: Date?
    var adminNotesLastRead: Date?
    var createdAt: Date
    var renewsAt: Date?
    var price: String
    /// The whole subscription as the server sent it: appending a note sends it back (append-only contract).
    var subscription: Rellm_MarketSubscription

    /// Only Rellm hosting is set up by hand, so only it has a status an admin moves; every other type is fulfilled
    /// automatically and its chat is just a conversation.
    var isHosting: Bool { kind == .hosting }

    var buyerId: String { buyer?.id ?? subscription.buyer.userID }

    /// Notes the reader hasn't seen: written by somebody else, and newer than the reader's marker (or no marker yet).
    /// The buyer reads against their own marker; an admin on the Fulfillment tab against theirs.
    func unreadCount(readerId: String, asAdmin: Bool) -> Int {
        let marker = asAdmin ? adminNotesLastRead : notesLastRead
        return notes.filter { note in
            guard note.userId != readerId else { return false }
            guard let marker else { return true }
            guard let created = note.createdAt else { return false }
            return created > marker
        }.count
    }

    var lastActivity: Date { notes.last?.createdAt ?? createdAt }

    var statusText: String {
        switch status {
        case .fulfilled: return "Fulfilled"
        case .inProgress: return "In progress"
        default: return "Awaiting host admin"
        }
    }

    var stateText: String {
        switch state {
        case .active: return "Active"
        case .endsAtRenewal: return "Ends at renewal"
        case .canceled: return "Canceled"
        }
    }

    /// A one-line explanation of what this chat is for.
    func processHint(asAdmin: Bool) -> String {
        switch (isHosting, asAdmin) {
        case (true, false):
            return "Rellm hosting is set up by hand by a host admin. Its status moves from Awaiting Host Admin to In Progress when they start, and to Fulfilled when your site is ready -- you'll get a note each time."
        case (true, true):
            return "Rellm hosting is set up by hand. Opening an order that's awaiting a host admin marks it In Progress; \"Send and mark as Fulfilled\" finishes it. The buyer is notified of each note."
        case (false, false):
            return "This subscription takes effect automatically when it's bought or renewed -- there's nothing to wait for. This chat is just for talking with the host admin about it."
        case (false, true):
            return "This subscription is fulfilled automatically when it's bought or renewed, so its status can't be changed. Notes here are just a conversation with the buyer."
        }
    }

    /// The same thread after the server answered with `subscription` (a note saved, a read marker moved).
    func replacing(_ subscription: Rellm_MarketSubscription, adapter: RellmAdapter) -> FulfillmentThread {
        adapter.fulfillmentThread(subscription)
    }
}

extension Rellm_MarketSubscription {
    /// The fulfillment chat, whichever kind of subscription this is: every type's details carry the same three fields.
    var chat: (status: Rellm_FulfillmentStatus, notes: [Rellm_FulfillmentNote], lastRead: Date?, hostingDomain: String?) {
        func lastRead(_ read: SwiftProtobuf.Google_Protobuf_Timestamp, _ has: Bool) -> Date? { has ? read.date : nil }
        switch details {
        case .mediaStorageSubscriptionDetails(let d)?: return (d.fulfillmentStatus, d.fulfillmentNotes, lastRead(d.notesLastRead, d.hasNotesLastRead), nil)
        case .aiGrantSubscriptionDetails(let d)?: return (d.fulfillmentStatus, d.fulfillmentNotes, lastRead(d.notesLastRead, d.hasNotesLastRead), nil)
        case .rellmHostingSubscriptionDetails(let d)?:
            return (d.fulfillmentStatus, d.fulfillmentNotes, lastRead(d.notesLastRead, d.hasNotesLastRead), d.domain.isEmpty ? nil : d.domain)
        case .permissionsAccessSubscriptionDetails(let d)?: return (d.fulfillmentStatus, d.fulfillmentNotes, lastRead(d.notesLastRead, d.hasNotesLastRead), nil)
        case .subdomainSubscriptionDetails(let d)?: return (d.fulfillmentStatus, d.fulfillmentNotes, lastRead(d.notesLastRead, d.hasNotesLastRead), nil)
        case nil: return (.awaitingHostAdmin, [], nil, nil)
        }
    }

    /// This subscription with `notes`/`status` as its chat -- what `UpdateMarketSubscription` is sent.
    func withChat(notes: [Rellm_FulfillmentNote], status: Rellm_FulfillmentStatus) -> Rellm_MarketSubscription {
        var copy = self
        switch details {
        case .mediaStorageSubscriptionDetails(var d)?:
            d.fulfillmentNotes = notes; d.fulfillmentStatus = status
            copy.details = .mediaStorageSubscriptionDetails(d)
        case .aiGrantSubscriptionDetails(var d)?:
            d.fulfillmentNotes = notes; d.fulfillmentStatus = status
            copy.details = .aiGrantSubscriptionDetails(d)
        case .rellmHostingSubscriptionDetails(var d)?:
            d.fulfillmentNotes = notes; d.fulfillmentStatus = status
            copy.details = .rellmHostingSubscriptionDetails(d)
        case .permissionsAccessSubscriptionDetails(var d)?:
            d.fulfillmentNotes = notes; d.fulfillmentStatus = status
            copy.details = .permissionsAccessSubscriptionDetails(d)
        case .subdomainSubscriptionDetails(var d)?:
            d.fulfillmentNotes = notes; d.fulfillmentStatus = status
            copy.details = .subdomainSubscriptionDetails(d)
        case nil: break
        }
        return copy
    }
}

extension RellmAdapter {
    func fulfillmentThread(_ subscription: Rellm_MarketSubscription) -> FulfillmentThread {
        let chat = subscription.chat
        let item = MarketAdapter.subscription(subscription)
        let title = item.title + (chat.hostingDomain.map { " · \($0)" } ?? "")
        return FulfillmentThread(
            id: subscription.id, title: title, buyer: subscription.hasBuyer ? author(subscription.buyer) : nil,
            kind: item.kind, state: item.state, status: chat.status,
            notes: chat.notes.enumerated().map { index, note in
                FulfillmentNoteItem(
                    id: index, userId: note.userID, text: note.note, status: note.fulfillmentStatus,
                    createdAt: note.hasCreatedAt ? note.createdAt.date : nil)
            },
            notesLastRead: chat.lastRead, adminNotesLastRead: subscription.hasAdminNotesLastRead ? subscription.adminNotesLastRead.date : nil,
            createdAt: subscription.hasCreatedAt ? subscription.createdAt.date : .distantPast,
            renewsAt: item.renewsAt, price: item.price, subscription: subscription)
    }
}

extension RellmDataSource {
    /// Adds a note (attributed to the account acting, `userId`) with `status`, through `UpdateMarketSubscription`'s
    /// append-only contract: the notes last fetched go back verbatim plus the new one. Returns the thread as saved.
    func appendFulfillmentNote(to thread: FulfillmentThread, userId: String, text: String, status: Rellm_FulfillmentStatus) async throws -> FulfillmentThread {
        var note = Rellm_FulfillmentNote()
        note.userID = userId
        note.note = text
        note.fulfillmentStatus = status
        let chat = thread.subscription.chat
        let updated = thread.subscription.withChat(notes: chat.notes + [note], status: status)
        let response: Rellm_MarketSubscription = try await call("UpdateMarketSubscription", updated)
        let adapter = await adapter()
        var saved = adapter.fulfillmentThread(response)
        // An admin listing's own marker isn't part of the answer to a save: keep what was held.
        if !response.hasAdminNotesLastRead { saved.adminNotesLastRead = thread.adminNotesLastRead }
        return saved
    }

    /// Stamps the chat read -- the buyer's marker, or (an admin on the Fulfillment tab) the acting admin's own.
    func markFulfillmentNotesRead(_ thread: FulfillmentThread, asAdmin: Bool) async throws -> FulfillmentThread {
        var request = Rellm_MarkFulfillmentNotesReadRequest()
        request.marketSubscriptionID = thread.id
        request.asHostAdmin = asAdmin
        let response: Rellm_MarketSubscription = try await call("MarkFulfillmentNotesRead", request)
        return await adapter().fulfillmentThread(response)
    }
}
