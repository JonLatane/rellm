import XCTest

@testable import RellmCore

final class NotificationTargetTests: XCTestCase {
    func testAMessageLinkNamesItsConversation() {
        let target = NotificationTarget(link: "https://Rellm.org/messages?messaging_group=aB3#message-x9")
        XCTAssertEqual(target?.host, "rellm.org")
        XCTAssertEqual(target?.conversation, .messages(groupId: "aB3"))
    }

    func testSubscriptionNotesNameTheirSubscription() {
        XCTAssertEqual(
            NotificationTarget(link: "https://rellm.org/messages?fulfillment_order=s1")?.conversation, .subscription(id: "s1", admin: true))
        XCTAssertEqual(
            NotificationTarget(link: "https://localhost:8000/jon?subscription=s2#subscriptions"),
            NotificationTarget(link: "https://LOCALHOST:8000/x?subscription=s2"))
        XCTAssertEqual(
            NotificationTarget(link: "https://rellm.org/jon?subscription=s2#subscriptions")?.conversation,
            .subscription(id: "s2", admin: false))
    }

    func testALinkThatNamesNoConversationIsNone() {
        for link in [
            "https://rellm.org/messages", "https://rellm.org/jon#subscriptions", "http://rellm.org/messages?messaging_group=a",
            "https://rellm.org/messages?messaging_group=", "https://rellm.org/messages?messaging_group=a%2Fb", "",
        ] {
            XCTAssertNil(NotificationTarget(link: link), link)
        }
    }
}
