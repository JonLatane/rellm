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

    func testTheRecipientPicksAmongAccountsOnOneServer() {
        let accounts = [(host: "a.b", user: "1"), (host: "a.b", user: "2"), (host: "c.d", user: "2")]
        func pick(_ link: String, holds: String? = nil) -> String? {
            NotificationTarget(link: link)?.account(
                among: accounts, host: \.host, userId: \.user, frontendHost: { $0.host == "c.d" ? "public.example" : nil }, holds: { $0.host == holds })
                .map { "\($0.user)@\($0.host)" }
        }
        XCTAssertEqual(pick("https://a.b/messages?messaging_group=g&to=2#message-1"), "2@a.b")
        // A subdomain of the link's server, or its parent, is that server; anything else never is, even holding the same ID.
        XCTAssertEqual(pick("https://www.a.b/messages?messaging_group=g&to=1"), "1@a.b")
        XCTAssertEqual(pick("https://www.a.b/messages?messaging_group=g&to=2", holds: "c.d"), "2@a.b")
        XCTAssertNil(pick("https://x.y/messages?messaging_group=g&to=1", holds: "a.b"))
        // A server's own word for its public address counts.
        XCTAssertEqual(pick("https://public.example/messages?messaging_group=g&to=2"), "2@c.d")
        // The recipient is looked for first, so someone else on the exact host doesn't hide them.
        let site = [(host: "a.b", user: "1"), (host: "alice.a.b", user: "2")]
        XCTAssertEqual(NotificationTarget(link: "https://a.b/messages?messaging_group=g&to=2")?
            .account(among: site, host: \.host, userId: \.user, frontendHost: { _ in nil }, holds: { _ in false })?.host, "alice.a.b")
        // The recipient is gone from that server: the same ID elsewhere is somebody else.
        XCTAssertNil(pick("https://c.d/messages?messaging_group=g&to=1"))
        XCTAssertNil(pick("https://a.b/messages?messaging_group=g"))
        XCTAssertNil(pick("https://a.b/messages?messaging_group=g&to=9"))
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
