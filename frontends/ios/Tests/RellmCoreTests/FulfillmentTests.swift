import SwiftProtobuf
import XCTest

@testable import RellmCore

final class FulfillmentTests: XCTestCase {
    private let adapter = RellmAdapter(endpoint: ServerEndpoint("rellm.org")!)

    private func time(_ seconds: TimeInterval) -> SwiftProtobuf.Google_Protobuf_Timestamp {
        .init(date: Date(timeIntervalSince1970: seconds))
    }

    private func note(by user: String, at seconds: TimeInterval, _ text: String = "hi") -> Rellm_FulfillmentNote {
        var note = Rellm_FulfillmentNote()
        note.userID = user
        note.note = text
        note.createdAt = time(seconds)
        return note
    }

    private func storageSubscription(read: TimeInterval? = nil, adminRead: TimeInterval? = nil) -> Rellm_MarketSubscription {
        var details = Rellm_MediaStorageSubscriptionDetails()
        details.fulfillmentNotes = [note(by: "admin", at: 100), note(by: "buyer", at: 200), note(by: "admin", at: 300), note(by: "other-admin", at: 400)]
        details.fulfillmentStatus = .fulfilled
        if let read { details.notesLastRead = time(read) }
        var subscription = Rellm_MarketSubscription()
        subscription.id = "s1"
        subscription.buyer.userID = "buyer"
        subscription.type = .mediaStorage
        subscription.details = .mediaStorageSubscriptionDetails(details)
        subscription.createdAt = time(50)
        if let adminRead { subscription.adminNotesLastRead = time(adminRead) }
        return subscription
    }

    func testBuyerUnreadNotesAreOthersNotesNewerThanTheirMarker() {
        XCTAssertEqual(adapter.fulfillmentThread(storageSubscription()).unreadCount(readerId: "buyer", asAdmin: false), 3)
        XCTAssertEqual(adapter.fulfillmentThread(storageSubscription(read: 250)).unreadCount(readerId: "buyer", asAdmin: false), 2)
        XCTAssertEqual(adapter.fulfillmentThread(storageSubscription(read: 500)).unreadCount(readerId: "buyer", asAdmin: false), 0)
    }

    func testAdminUnreadUsesTheAdminsOwnMarkerNotTheBuyers() {
        // The buyer read everything; this admin hasn't opened it: the buyer's marker is irrelevant on the Fulfillment tab.
        let thread = adapter.fulfillmentThread(storageSubscription(read: 500))
        XCTAssertEqual(thread.unreadCount(readerId: "admin", asAdmin: true), 2)  // the buyer's and the other admin's
        let opened = adapter.fulfillmentThread(storageSubscription(adminRead: 250))
        XCTAssertEqual(opened.unreadCount(readerId: "admin", asAdmin: true), 1)  // only the other admin's, after 250
    }

    func testChatAndTitleComeFromWhicheverDetailsTheSubscriptionHas() {
        var details = Rellm_RellmHostingSubscriptionDetails()
        details.domain = "shop.example"
        details.fulfillmentStatus = .inProgress
        details.fulfillmentNotes = [note(by: "admin", at: 10)]
        var subscription = Rellm_MarketSubscription()
        subscription.id = "h1"
        subscription.type = .rellmHosting
        subscription.details = .rellmHostingSubscriptionDetails(details)
        let thread = adapter.fulfillmentThread(subscription)
        XCTAssertTrue(thread.isHosting)
        XCTAssertEqual(thread.status, .inProgress)
        XCTAssertTrue(thread.title.hasSuffix("· shop.example"))
        XCTAssertEqual(thread.statusText, "In progress")
        XCTAssertFalse(adapter.fulfillmentThread(storageSubscription()).isHosting)
    }

    func testWithChatReplacesOnlyTheNotesAndStatus() {
        let original = storageSubscription(read: 10)
        let added = note(by: "admin", at: 600, "more")
        let updated = original.withChat(notes: original.chat.notes + [added], status: .fulfilled)
        XCTAssertEqual(updated.chat.notes.count, 5)
        XCTAssertEqual(updated.chat.notes.last?.note, "more")
        XCTAssertEqual(updated.chat.lastRead, original.chat.lastRead)
        XCTAssertEqual(updated.id, original.id)
        XCTAssertEqual(original.chat.notes.count, 4)
    }

    func testInboxSnapshotCountsUnreadNotesForTheViewer() {
        let buyerThread = adapter.fulfillmentThread(storageSubscription())
        let snapshot = InboxSnapshot(
            threads: [], tags: [], friendTagModeration: .unmoderated, subscriptions: [buyerThread], fulfillment: [buyerThread], viewerId: "admin")
        XCTAssertEqual(snapshot.unreadSubscriptionNotes, 2)  // the viewer's own two notes never count
        XCTAssertEqual(snapshot.unreadFulfillmentNotes, 2)
    }
}
