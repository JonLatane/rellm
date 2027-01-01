import XCTest

@testable import RellmCore

final class AppRouteTests: XCTestCase {
    private let known: Set<String> = ["rellm.org", "bullcity.social"]

    private func route(_ text: String) -> AppRoute? { URL(string: text).flatMap { AppRoute(url: $0, knownHosts: known) } }

    func testLinksToPostsAndEventsOnKnownServersStayInTheApp() {
        XCTAssertEqual(route("https://rellm.org/post/abc123"), .post(host: "rellm.org", id: "abc123"))
        XCTAssertEqual(route("https://bullcity.social/event/e-1"), .event(host: "bullcity.social", id: "e-1"))
    }

    func testConversationsOpenOverTheListOnTheMessagesScreen() {
        let thread = AppRoute.messageThread(accountId: "a", threadId: "t")
        let chat = AppRoute.fulfillmentThread(accountId: "a", threadId: "s", admin: true)
        // The list is the screen's first page: nothing to go back to.
        XCTAssertEqual(AppRoute.messages.screenStack, [])
        XCTAssertEqual(thread.screenStack, [thread])
        XCTAssertEqual(chat.screenStack, [chat])
        for route in [.messages, thread, chat] { XCTAssertEqual(route.screen, .messages) }
    }

    func testStarredIsAScreenOfItsOwnAndOtherPagesAreAnyTabs() {
        XCTAssertEqual(AppRoute.starred.screen, .starred)
        XCTAssertEqual(AppRoute.starred.screenStack, [])
        XCTAssertNil(AppRoute.post(host: "rellm.org", id: "p").screen)
        XCTAssertNil(AppRoute.sessions.screen)
    }

    func testOnlyThePageOnTopCanBeLeft() {
        let thread = AppRoute.messageThread(accountId: "a", threadId: "t")
        let post = AppRoute.post(host: "rellm.org", id: "p")
        var path = [thread, post]
        XCTAssertFalse(path.leave(thread))
        XCTAssertEqual(path, [thread, post])
        XCTAssertTrue(path.leave(post))
        XCTAssertEqual(path, [thread])
    }

    func testDeletingAnAccountGoesBackToBeforeItsProfile() {
        let jon = RellmAccount(host: "rellm.org", userId: "u1", username: "jon", refreshToken: "r")
        let post = AppRoute.post(host: "rellm.org", id: "p")
        let edit = AppRoute.editProfile(accountId: jon.id)
        let namesake = AppRoute.profile(.rellm(username: "jon", host: "other.example"))
        func left(_ path: [AppRoute]) -> [AppRoute] {
            var path = path
            path.leavePages(ofDeleted: jon, mainHost: "rellm.org")
            return path
        }
        let byId = AppRoute.profile(.rellmUser(id: "u1", host: "Rellm.org"))
        XCTAssertEqual(left([post, byId, edit]), [post])
        XCTAssertEqual(left([.profile(.rellm(username: "Jon", host: nil)), edit]), [])
        XCTAssertEqual(left([edit]), [])
        // Back to before the *first* time it was opened: nothing under it can lead to the deleted profile.
        XCTAssertEqual(left([post, byId, post, byId, edit]), [post])
        XCTAssertEqual(left([namesake, .userList(host: "rellm.org", userId: "u1", kind: .followers)]), [namesake])
        XCTAssertEqual(left([post, namesake]), [post, namesake])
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
