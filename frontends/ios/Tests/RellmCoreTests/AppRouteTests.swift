import XCTest

@testable import RellmCore

final class AppRouteTests: XCTestCase {
    private let known: Set<String> = ["rellm.org", "bullcity.social"]

    private func route(_ text: String) -> AppRoute? { URL(string: text).flatMap { AppRoute(url: $0, knownHosts: known) } }

    func testLinksToPostsAndEventsOnKnownServersStayInTheApp() {
        XCTAssertEqual(route("https://rellm.org/post/abc123"), .post(host: "rellm.org", id: "abc123"))
        XCTAssertEqual(route("https://bullcity.social/event/e-1"), .event(host: "bullcity.social", id: "e-1"))
    }

    func testANotificationsConversationGoesStraightOverThePageTheReaderWasOn() {
        let thread = AppRoute.messageThread(accountId: "a", threadId: "t")
        var path: [AppRoute] = []
        path.show(thread, insideMessages: false)
        XCTAssertEqual(path, [thread])
        // Tapped again while it is on top: nothing is added, so one back still leaves it.
        path.show(thread, insideMessages: false)
        XCTAssertEqual(path, [thread])
        XCTAssertTrue(path.leave(thread))
        XCTAssertEqual(path, [])
    }

    func testAMaximizedConversationOpensInsideMessages() {
        let thread = AppRoute.messageThread(accountId: "a", threadId: "t")
        let chat = AppRoute.fulfillmentThread(accountId: "a", threadId: "s", admin: true)
        let post = AppRoute.post(host: "rellm.org", id: "p")
        var path = [post]
        path.show(thread, insideMessages: true)
        XCTAssertEqual(path, [post, .messages, thread])
        XCTAssertTrue(path.leave(thread))
        path.show(chat, insideMessages: true)
        XCTAssertEqual(path, [post, .messages, chat])
        // Only the page on top can be left.
        XCTAssertFalse(path.leave(post))
        XCTAssertEqual(path, [post, .messages, chat])
    }

    func testOtherHostsAndOtherPathsAreLeftToTheBrowser() {
        XCTAssertNil(route("https://evil.example/post/abc"))
        XCTAssertNil(route("https://rellm.org/about"))
        XCTAssertNil(route("https://rellm.org/post/abc/extra"))
        XCTAssertNil(route("https://rellm.org/post/a%20b"))
        XCTAssertNil(route("ftp://rellm.org/post/abc"))
    }

    func testTheMessagesPageOpensInTheAppButOnlyOnAKnownServer() {
        XCTAssertEqual(route("https://rellm.org/messages"), .messages)
        XCTAssertEqual(route("https://rellm.org/messages/"), .messages)
        XCTAssertNil(route("https://rellm.org/messages?x=1"))  // it selects something the native page can't show
        XCTAssertNil(route("https://rellm.org/messages#message-5"))
        XCTAssertNil(route("https://evil.example/messages"))
        XCTAssertNil(route("https://rellm.org/messages/extra"))
        XCTAssertNil(route("https://rellm.org/messages/extra/more"))
    }

    func testAMentionBecomesAProfileRoute() {
        let url = ProfileRef.rellm(username: "ann", host: "rellm.org").url!
        XCTAssertEqual(AppRoute(url: url, knownHosts: known), .profile(.rellm(username: "ann", host: "rellm.org")))
    }

    func testAPortIsPartOfTheHost() {
        let local = AppRoute(url: URL(string: "http://localhost:8080/post/p1")!, knownHosts: ["localhost:8080"])
        XCTAssertEqual(local, .post(host: "localhost:8080", id: "p1"))
        XCTAssertNil(AppRoute(url: URL(string: "http://localhost:9999/post/p1")!, knownHosts: ["localhost:8080"]))
    }
}

final class WriteFailureTests: XCTestCase {
    func testKnownCodesBecomeSentencesAndUnknownOnesDontLeakTheServersText() {
        XCTAssertEqual(WriteFailure.message(for: RPCError(code: 3, message: "duplicate_username")), "That username is taken.")
        let unknown = WriteFailure.message(for: RPCError(code: 13, message: "ERROR user ann@example.com"))
        XCTAssertFalse(unknown.contains("ann"))
        XCTAssertEqual(WriteFailure.message(for: RPCError(code: 7, message: nil)), "You don't have permission to do that.")
        XCTAssertEqual(WriteFailure.message(for: RPCError(code: 16, message: "invalid_auth_token")), "Sign in again to do that.")
        XCTAssertEqual(WriteFailure.message(for: URLError(.notConnectedToInternet)), "You appear to be offline. Try again when you're connected.")
    }
}
