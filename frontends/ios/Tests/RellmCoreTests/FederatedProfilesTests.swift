import SwiftProtobuf
import XCTest

@testable import RellmCore

private let hostA = FeedSource(kind: .rellm, host: "a.example")
private let hostB = FeedSource(kind: .rellm, host: "b.example")

final class FederatedProfilesTests: XCTestCase {
    private func info(_ name: String, links: [(String, String)] = []) -> FederatedProfileInfo {
        FederatedProfileInfo(
            author: FeedAuthor(id: name, source: hostB, name: name, handle: name, avatarURL: nil, profile: nil),
            username: name, realName: "", federatedProfiles: links.map { FederatedAccountRef(host: $0.0, userId: $0.1) })
    }

    private func state(_ statuses: [(FederatedAccountRef, FederatedProfileStatus?)], choice: Bool? = nil) -> FederatedProfiles {
        var profiles = FederatedProfiles(ownHost: "a.example", ownUserId: "me")
        profiles.accounts = statuses.map(\.0)
        for (account, status) in statuses { if let status { profiles.statuses[account.key] = status } }
        profiles.choice = choice
        return profiles
    }

    private let linked = FederatedAccountRef(host: "b.example", userId: "u2")
    private let other = FederatedAccountRef(host: "c.example", userId: "u3")

    func testALinkIsVerifiedOnlyWhenTheLinkedProfileLinksBack() {
        let good = state([(linked, .loaded(info("bob", links: [("A.example", "me")])))])
        XCTAssertEqual(good.isVerified(linked), true, "hosts compare case-insensitively")
        let bad = state([(linked, .loaded(info("bob", links: [("a.example", "someone-else")])))])
        XCTAssertEqual(bad.isVerified(linked), false)
        XCTAssertNil(state([(linked, .loading)]).isVerified(linked), "no answer until the profile loads")
        XCTAssertNil(state([(linked, .failed)]).isVerified(linked))
    }

    func testTheSwitchTurnsItselfOnOnlyOnceEveryLinkHasSettledAndChecksOut() {
        XCTAssertFalse(FederatedProfiles(ownHost: "a.example", ownUserId: "me").isEnabled, "nothing linked: nothing to include")
        XCTAssertFalse(state([(linked, .loading)]).isEnabled, "still loading")
        XCTAssertFalse(state([(linked, nil)]).isEnabled, "not even started")
        XCTAssertTrue(state([(linked, .loaded(info("bob", links: [("a.example", "me")])))]).isEnabled)
        XCTAssertFalse(state([(linked, .loaded(info("bob")))]).isEnabled, "one that doesn't link back keeps it off")
        let mixed = state([(linked, .loaded(info("bob", links: [("a.example", "me")]))), (other, .loaded(info("cy")))])
        XCTAssertFalse(mixed.isEnabled)
        XCTAssertTrue(state([(linked, .loaded(info("bob", links: [("a.example", "me")]))), (other, .failed)]).isEnabled, "an unreadable profile counts neither way")
        XCTAssertFalse(state([(linked, .loaded(info("bob", links: [("a.example", "me")]))), (other, .loading)]).isEnabled)
    }

    func testTheReadersChoiceBeatsTheDefaultBothWays() {
        let unverified = state([(linked, .loaded(info("bob")))], choice: true)
        XCTAssertTrue(unverified.isEnabled)
        XCTAssertEqual(unverified.authors, [FederatedRellmAuthor(host: "b.example", userId: "u2", verified: false)], "included, but flagged")
        let verified = state([(linked, .loaded(info("bob", links: [("a.example", "me")])))], choice: false)
        XCTAssertFalse(verified.isEnabled)
        XCTAssertTrue(verified.authors.isEmpty)
    }

    func testOnlyLoadedProfilesAreReadAndEachIsMarkedVerifiedOrNot() {
        let profiles = state([
            (linked, .loaded(info("bob", links: [("a.example", "me")]))), (other, .failed),
        ])
        XCTAssertEqual(profiles.authors, [FederatedRellmAuthor(host: "b.example", userId: "u2", verified: true)])
        XCTAssertFalse(profiles.hasUnverified)
        XCTAssertTrue(state([(linked, .loaded(info("bob")))], choice: true).hasUnverified)
    }

    func testAProfileFilterReadsEveryAccountOnEachServerOnce() {
        var filter = FeedAuthorFilter(rellmHost: "a.example", rellmUserId: "me")
        filter.federated = [
            FederatedRellmAuthor(host: "b.example", userId: "u2", verified: true),
            FederatedRellmAuthor(host: "A.example", userId: "alt", verified: false),
            FederatedRellmAuthor(host: "a.example", userId: "me", verified: true),
            FederatedRellmAuthor(host: "b.example", userId: "u2", verified: true),
        ]
        XCTAssertEqual(filter.rellmUserIds(on: "a.example"), ["me", "alt"], "the person first; a link to themself is not read twice")
        XCTAssertEqual(filter.rellmUserIds(on: "b.example"), ["u2"])
        XCTAssertTrue(filter.rellmUserIds(on: "c.example").isEmpty)
        XCTAssertEqual(filter.rellmHosts, ["a.example", "b.example"])
        XCTAssertTrue(filter.isUnverified(host: "a.example", userId: "alt"))
        XCTAssertFalse(filter.isUnverified(host: "a.example", userId: "me"), "the person's own is never flagged")
        XCTAssertFalse(filter.isUnverified(host: "b.example", userId: "u2"))
    }

    func testAProfilePageAlsoReadsTheServersOfItsLinkedProfiles() {
        var filter = FeedAuthorFilter(rellmHost: "a.example", rellmUserId: "me", blueskyActor: "me.bsky.social")
        filter.federated = [FederatedRellmAuthor(host: "b.example", userId: "u2", verified: true)]
        var book = AccountBook()
        book.extraServers = ["a.example", "b.example"]
        let sources = FeedLoader.sources(book: book, mainHost: "a.example", mode: .recent, filter: filter)
        XCTAssertEqual(sources.map(\.id), ["rellm:a.example", "rellm:b.example", "bluesky:bsky.app"])
    }
}

final class FederatedProfileRequestTests: XCTestCase {
    private func harness() -> (FakeRellm, FeedLoader, RellmDataSource) {
        let fake = FakeRellm()
        let rpc = RellmRPC(transport: fake)
        let accounts = AccountService(store: InMemorySecretStore(), rpc: rpc)
        let loader = FeedLoader(accounts: accounts, rpc: rpc, mainHost: "a.example")
        return (fake, loader, RellmDataSource(endpoint: ServerEndpoint("a.example")!, rpc: rpc, accounts: accounts))
    }

    private static func ok<M: SwiftProtobuf.Message>(_ message: M) throws -> Result<[UInt8], RPCError> {
        let bytes: [UInt8] = try message.serializedBytes()
        return .success(bytes)
    }

    private static func posts(for call: FakeRellm.Call) throws -> Result<[UInt8], RPCError> {
        let request = try Rellm_GetPostsRequest(serializedBytes: call.body)
        var response = Rellm_GetPostsResponse()
        var post = Rellm_Post()
        post.id = "post-of-\(request.authorUserID)"
        post.createdAt = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: request.authorUserID == "alt" ? 200 : 100))
        response.posts = [post]
        return try ok(response)
    }

    func testAProfileAndItsLinkedAccountsOnOneServerAreEachAskedForAndMergedNewestFirst() async throws {
        let (fake, loader, _) = harness()
        fake.on("GetPosts") { try Self.posts(for: $0) }
        var filter = FeedAuthorFilter(rellmHost: "a.example", rellmUserId: "me")
        filter.federated = [FederatedRellmAuthor(host: "a.example", userId: "alt", verified: true)]
        let page = try await loader.page(source: FeedSource(kind: .rellm, host: "a.example"), mode: .recent, cursor: nil, filter: filter)
        let asked = try fake.calls("GetPosts").map { try Rellm_GetPostsRequest(serializedBytes: $0.body).authorUserID }
        XCTAssertEqual(asked, ["me", "alt"])
        XCTAssertEqual(page.posts.count, 2)
        XCTAssertEqual(page.posts.first?.sourceId, "post-of-alt", "newest first")
    }

    func testALinkedAccountOnAnotherServerIsReadFromThatServerWithItsOwnId() async throws {
        let (fake, loader, _) = harness()
        fake.on("GetPosts") { try Self.posts(for: $0) }
        var filter = FeedAuthorFilter(rellmHost: "a.example", rellmUserId: "me")
        filter.federated = [FederatedRellmAuthor(host: "b.example", userId: "u2", verified: true)]
        _ = try await loader.page(source: FeedSource(kind: .rellm, host: "b.example"), mode: .recent, cursor: nil, filter: filter)
        let request = try Rellm_GetPostsRequest(serializedBytes: fake.calls("GetPosts")[0].body)
        XCTAssertEqual(request.authorUserID, "u2")
    }

    func testOneUnreadableAccountLeavesTheOthersButAllFailingIsAFailure() async throws {
        let (fake, loader, _) = harness()
        fake.on("GetPosts") { call in
            if try Rellm_GetPostsRequest(serializedBytes: call.body).authorUserID == "alt" { return .failure(RPCError(code: RPCError.notFound, message: "nope")) }
            return try Self.posts(for: call)
        }
        var filter = FeedAuthorFilter(rellmHost: "a.example", rellmUserId: "me")
        filter.federated = [FederatedRellmAuthor(host: "a.example", userId: "alt", verified: true)]
        let page = try await loader.page(source: FeedSource(kind: .rellm, host: "a.example"), mode: .recent, cursor: nil, filter: filter)
        XCTAssertEqual(page.posts.count, 1)

        fake.on("GetPosts") { _ in .failure(RPCError(code: RPCError.notFound, message: "nope")) }
        do {
            _ = try await loader.page(source: FeedSource(kind: .rellm, host: "a.example"), mode: .recent, cursor: nil, filter: filter)
            XCTFail("every account failing is the failure")
        } catch {}
    }

    func testAnAccountThatTimesOutIsAskedForTheSamePageAgainWhileTheOthersMoveOn() async throws {
        let (fake, loader, _) = harness()
        let failing = Box(true)
        fake.on("GetPosts") { call in
            let request = try Rellm_GetPostsRequest(serializedBytes: call.body)
            if request.authorUserID == "alt", failing.value { return .failure(RPCError(code: 14, message: nil)) }
            return try Self.posts(for: call)
        }
        var filter = FeedAuthorFilter(rellmHost: "a.example", rellmUserId: "me")
        filter.federated = [FederatedRellmAuthor(host: "a.example", userId: "alt", verified: true)]
        let source = FeedSource(kind: .rellm, host: "a.example")
        let first = try await loader.page(source: source, mode: .recent, cursor: nil, filter: filter)
        XCTAssertEqual(first.posts.map(\.sourceId), ["post-of-me"])
        XCTAssertEqual(first.next, "m:-,0", "me is read to the end; alt keeps its page")
        XCTAssertEqual(first.unfinishedAuthors, ["alt"])

        failing.value = false
        let second = try await loader.page(source: source, mode: .recent, cursor: first.next, filter: filter)
        XCTAssertEqual(second.posts.map(\.sourceId), ["post-of-alt"])
        XCTAssertNil(second.next)
        let asked = try fake.calls("GetPosts").map { try Rellm_GetPostsRequest(serializedBytes: $0.body) }
        XCTAssertEqual(asked.map(\.authorUserID), ["me", "alt", "alt"], "the retry asks only the account that failed")
        XCTAssertEqual(asked.map(\.page), [0, 0, 0])
    }

    func testAnAccountThatCanNeverBeReadIsDroppedFromLaterPages() async throws {
        let (fake, loader, _) = harness()
        fake.on("GetPosts") { call in
            if try Rellm_GetPostsRequest(serializedBytes: call.body).authorUserID == "alt" { return .failure(RPCError(code: RPCError.permissionDenied, message: nil)) }
            return try Self.posts(for: call)
        }
        var filter = FeedAuthorFilter(rellmHost: "a.example", rellmUserId: "me")
        filter.federated = [FederatedRellmAuthor(host: "a.example", userId: "alt", verified: true)]
        let page = try await loader.page(source: FeedSource(kind: .rellm, host: "a.example"), mode: .recent, cursor: nil, filter: filter)
        XCTAssertNil(page.next)
    }

    /// The pager's per-account frontier reads the author ids of the posts: they must be the ids each account was asked for.
    func testAMergedPageSaysWhichAccountsHaveMoreAndItsPostsCarryTheirAuthorIds() async throws {
        let (fake, loader, _) = harness()
        fake.on("GetPosts") { call in
            let request = try Rellm_GetPostsRequest(serializedBytes: call.body)
            var response = Rellm_GetPostsResponse()
            var post = Rellm_Post()
            post.id = "post-of-\(request.authorUserID)"
            post.author.userID = request.authorUserID
            post.createdAt = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: request.authorUserID == "alt" ? 200 : 100))
            response.posts = [post]
            response.hasNextPage_p = request.authorUserID == "me"
            return try Self.ok(response)
        }
        var filter = FeedAuthorFilter(rellmHost: "a.example", rellmUserId: "me")
        filter.federated = [FederatedRellmAuthor(host: "a.example", userId: "alt", verified: true)]
        let page = try await loader.page(source: FeedSource(kind: .rellm, host: "a.example"), mode: .recent, cursor: nil, filter: filter)
        XCTAssertEqual(page.unfinishedAuthors, ["me"])
        XCTAssertEqual(Set(page.posts.map(\.author.id)), ["me", "alt"])

        var pager = FeedPager(sources: [FeedSource(kind: .rellm, host: "a.example")])
        pager.land(FeedSource(kind: .rellm, host: "a.example"), posts: page.posts, next: page.next, unfinishedAuthors: page.unfinishedAuthors)
        XCTAssertEqual(pager.safe().map(\.sourceId), ["post-of-alt", "post-of-me"], "me's page is next, so only what it has handed over so far is safe")
        XCTAssertEqual(pager.safe().count, 2)
    }

    func testAuthorPagesCursor() {
        XCTAssertEqual(FeedLoader.authorPages(nil, count: 2), [0, 0])
        XCTAssertEqual(FeedLoader.authorPages("3", count: 2), [3, 3])
        XCTAssertEqual(FeedLoader.authorPages("m:2,-,0", count: 3), [2, nil, 0])
        XCTAssertEqual(FeedLoader.authorPages("m:2", count: 2), [2, nil], "an account the cursor doesn't know is done")
    }

    func testViewingAProfileByStableIdAsksForTheIdNotTheName() async throws {
        let fake = FakeRellm()
        let rpc = RellmRPC(transport: fake)
        let accounts = AccountService(store: InMemorySecretStore(), rpc: rpc)
        fake.on("GetUsers") { call in
            let request = try Rellm_GetUsersRequest(serializedBytes: call.body)
            var response = Rellm_GetUsersResponse()
            var user = Rellm_User()
            user.id = request.userID
            user.username = "renamed"
            response.users = [user]
            return try Self.ok(response)
        }
        let loader = ProfileLoader(accounts: accounts, rpc: rpc, mainHost: "a.example")
        let profile = try await loader.load(.rellmUser(id: "u9", host: "b.example"))
        XCTAssertEqual(profile.filter, FeedAuthorFilter(rellmHost: "b.example", rellmUserId: "u9"))
        let asked = try Rellm_GetUsersRequest(serializedBytes: fake.calls("GetUsers")[0].body)
        XCTAssertEqual(asked.userID, "u9")
        XCTAssertEqual(asked.username, "")
        // An account the row pinned that can no longer act (switched off, signed out, removed) doesn't block a readable profile.
        let unpinned = try await loader.load(.rellmUser(id: "u9", host: "b.example", accountId: "rellm:gone"))
        XCTAssertEqual(unpinned.filter, profile.filter)
        for ref in [ProfileRef.rellmUser(id: "u9", host: "b.example"), .rellmUser(id: "u9", host: "b.example", accountId: "rellm:b.example:u9")] {
            XCTAssertEqual(ref.url.flatMap { ProfileRef(url: $0) }, ref)
        }
    }

    func testAPinnedAccountWhoseSessionEndsOnRefreshFallsBackToThePublicProfile() async throws {
        let fake = FakeRellm()
        let rpc = RellmRPC(transport: fake)
        let clock = Clock(Date(timeIntervalSince1970: 1_000_000))
        let accounts = AccountService(store: InMemorySecretStore(), rpc: rpc, now: { clock.date })
        fake.on("Login") { _ in
            var response = Rellm_RefreshTokenResponse()
            response.refreshToken.token = "refresh-1"
            response.accessToken.token = "a1"
            response.accessToken.expiresAt = Google_Protobuf_Timestamp(date: clock.date.addingTimeInterval(10))
            response.user.id = "me"
            response.user.username = "me"
            return response
        }
        // The book still says the account can act; the token refresh then finds the session over.
        fake.on("AccessToken") { _ in .failure(RPCError(code: 16, message: "not_authorized")) }
        fake.on("GetUsers") { call in
            var response = Rellm_GetUsersResponse()
            var user = Rellm_User()
            user.id = try Rellm_GetUsersRequest(serializedBytes: call.body).userID
            response.users = [user]
            return try Self.ok(response)
        }
        let account = try await accounts.signIn(host: "b.example", username: "me", password: "x")
        let loader = ProfileLoader(accounts: accounts, rpc: rpc, mainHost: "a.example")
        let profile = try await loader.load(.rellmUser(id: "u9", host: "b.example", accountId: account.id))
        XCTAssertEqual(profile.filter, FeedAuthorFilter(rellmHost: "b.example", rellmUserId: "u9"))
        let book = await accounts.book
        XCTAssertTrue(book.rellm[0].needsPassword, "the refresh did find the session over")
    }

    func testEventsOfSeveralAccountsOnOneServerAreMerged() async throws {
        let (fake, _, data) = harness()
        fake.on("GetEvents") { call in
            let request = try Rellm_GetEventsRequest(serializedBytes: call.body)
            var response = Rellm_GetEventsResponse()
            var event = Rellm_Event()
            event.post.id = "e-\(request.authorUserID)"
            var occasion = Rellm_Occasion()
            occasion.post.id = "o-\(request.authorUserID)"
            event.occasions = [occasion]
            response.events = [event]
            response.hasNextPage_p = false
            return try Self.ok(response)
        }
        let result = try await data.eventsListing(.init(), authors: ["me", "alt"])
        XCTAssertEqual(result.events.count, 2)
        XCTAssertTrue(result.isComplete)
        let asked = try fake.calls("GetEvents").map { try Rellm_GetEventsRequest(serializedBytes: $0.body).authorUserID }
        XCTAssertEqual(asked, ["me", "alt"])
    }

    func testTheLinkedProfilesOfAUserAreReadFromItsServerAndLinkedAndUnlinkedAsTheCaller() async throws {
        let (fake, _, data) = harness()
        fake.on("GetUsers") { call in
            let request = try Rellm_GetUsersRequest(serializedBytes: call.body)
            var response = Rellm_GetUsersResponse()
            var user = Rellm_User()
            user.id = request.userID
            user.username = "bob"
            var account = Rellm_FederatedAccount()
            account.host = "a.example"
            account.userID = "me"
            user.federatedProfiles = [account]
            response.users = [user]
            return try Self.ok(response)
        }
        let found = try await data.federatedProfileInfo(userId: "u2")
        let info = try XCTUnwrap(found)
        XCTAssertEqual(info.username, "bob")
        XCTAssertEqual(info.federatedProfiles, [FederatedAccountRef(host: "a.example", userId: "me")])

        fake.on("FederateProfile") { try Self.ok(try Rellm_FederatedAccount(serializedBytes: $0.body)) }
        fake.on("DefederateProfile") { _ in try Self.ok(Google_Protobuf_Empty()) }
        try await data.federate(with: FederatedAccountRef(host: "b.example", userId: "u2"))
        try await data.defederate(from: FederatedAccountRef(host: "b.example", userId: "u2"))
        let linked = try Rellm_FederatedAccount(serializedBytes: fake.calls("FederateProfile")[0].body)
        XCTAssertEqual(linked.host, "b.example")
        XCTAssertEqual(linked.userID, "u2")
        XCTAssertEqual(fake.calls("DefederateProfile").count, 1)
    }
}

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}
