import SwiftProtobuf
import XCTest

@testable import RellmCore

final class RellmFeedTests: XCTestCase {
    private let endpoint = ServerEndpoint("rellm.org")!

    private func media(id: String, type: String, aspect: Float? = nil, poster: Bool = false) -> Rellm_MediaReference {
        var media = Rellm_MediaReference()
        media.id = id
        var original = Rellm_MediaSize()
        original.conversion = .original
        original.contentType = type
        if let aspect { original.aspectRatio = aspect }
        media.sizes = [original]
        if poster {
            var thumb = Rellm_MediaSize()
            thumb.conversion = .videoPreviewThumbnailMedium
            thumb.contentType = "image/jpeg"
            media.sizes.append(thumb)
        }
        return media
    }

    private func post(id: String = "p1") -> Rellm_Post {
        var post = Rellm_Post()
        post.id = id
        post.title = "Hello"
        post.content = "Hi **there** @ann"
        post.replyCount = 3
        post.unauthenticatedStarCount = 7
        post.createdAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 1000))
        post.author.userID = "u1"
        post.author.username = "jon"
        post.author.realName = "Jon L"
        post.author.avatar = media(id: "av1", type: "image/png")
        return post
    }

    func testPostMapsAuthorContentAndCounts() {
        let feed = RellmAdapter(endpoint: endpoint).post(post())
        XCTAssertEqual(feed.id, "rellm:rellm.org/p1")
        XCTAssertEqual(feed.sourceId, "p1")
        XCTAssertEqual(feed.title, "Hello")
        XCTAssertEqual(feed.author.name, "Jon L")
        XCTAssertEqual(feed.author.handle, "@jon@rellm.org")
        XCTAssertEqual(feed.author.profile, .rellm(username: "jon", host: "rellm.org"))
        XCTAssertEqual(feed.author.avatarURL?.absoluteString, "https://rellm.org/media/av1?size=small")
        XCTAssertEqual(feed.replyCount, 3)
        XCTAssertEqual(feed.likeCount, 7)
        XCTAssertEqual(feed.permalink?.absoluteString, "https://rellm.org/post/p1")
        XCTAssertEqual(feed.createdAt, Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(feed.content, [.paragraph([
            .text("Hi ", []), .text("there", .bold), .text(" ", []), .mention(label: "@ann", profile: .rellm(username: "ann", host: "rellm.org")),
        ])])
    }

    func testAnAuthorWithoutARealNameShowsTheUsername() {
        var raw = post()
        raw.author.clearRealName()
        XCTAssertEqual(RellmAdapter(endpoint: endpoint).post(raw).author.name, "jon")
    }

    func testPublishedAtWinsOverCreatedAt() {
        var raw = post()
        raw.publishedAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 5000))
        XCTAssertEqual(RellmAdapter(endpoint: endpoint).post(raw).createdAt, Date(timeIntervalSince1970: 5000))
    }

    func testMediaKindsAndUrls() {
        var raw = post()
        raw.media = [
            media(id: "i1", type: "image/jpeg", aspect: 1.5),
            media(id: "v1", type: "video/mp4", poster: true),
            media(id: "v2", type: "video/mp4"),
            media(id: "a1", type: "audio/mpeg"),
            media(id: "d1", type: "application/pdf"),
        ]
        let items = RellmAdapter(endpoint: endpoint).post(raw).media
        XCTAssertEqual(items.map(\.kind), [.image, .video, .video, .audio, .other])
        XCTAssertEqual(items[0].url.absoluteString, "https://rellm.org/media/i1?size=large")
        XCTAssertEqual(items[0].previewURL?.absoluteString, "https://rellm.org/media/i1?size=medium")
        XCTAssertEqual(items[0].aspectRatio, 1.5)
        XCTAssertEqual(items[1].url.absoluteString, "https://rellm.org/media/v1")
        XCTAssertEqual(items[1].previewURL?.absoluteString, "https://rellm.org/media/v1?size=video_preview_medium")
        XCTAssertNil(items[2].previewURL, "no poster conversion yet")
    }

    func testMediaUrlsCarryNoTokenAndTheAuthorizerAddsItOnlyForTheServersOwnMedia() {
        var raw = post()
        var external = media(id: "x1", type: "image/png")
        external.url = "https://files.mastodon.example/a.png"
        raw.media = [media(id: "i1", type: "image/png"), external]
        let items = RellmAdapter(endpoint: endpoint).post(raw).media
        XCTAssertEqual(items[0].url.absoluteString, "https://rellm.org/media/i1?size=large", "a stored URL never holds a token")
        let authorizer = MediaAuthorizer(tokens: ["rellm.org": "tok/en+1"])
        XCTAssertEqual(authorizer.authorize(items[0].url).absoluteString, "https://rellm.org/media/i1?size=large&authorization=tok%2Fen%2B1")
        XCTAssertEqual(authorizer.authorize(items[1].url).absoluteString, "https://files.mastodon.example/a.png", "a foreign host must never see the Rellm token")
        XCTAssertEqual(
            authorizer.authorize(URL(string: "https://rellm.org/user/1")!).absoluteString, "https://rellm.org/user/1", "only /media/ URLs are authorized")
        let plain = URL(string: "https://rellm.org/media/m1")!
        XCTAssertEqual(authorizer.authorize(plain).absoluteString, "https://rellm.org/media/m1?authorization=tok%2Fen%2B1")
        let already = URL(string: "https://rellm.org/media/m1?authorization=x")!
        XCTAssertEqual(authorizer.authorize(already), already, "an existing token is left alone")
        XCTAssertEqual(MediaAuthorizer().authorize(plain), plain, "no token known: unchanged")
        XCTAssertEqual(authorizer.authorize(URL(string: "https://other.example/media/m1")!).absoluteString, "https://other.example/media/m1")
    }

    func testTheTokenBelongsToOneOriginHostAndPort() {
        let authorizer = MediaAuthorizer(tokens: ["rellm.org": "a", "dev.example:8443": "b"])
        func go(_ s: String) -> String { authorizer.authorize(URL(string: s)!).absoluteString }
        XCTAssertEqual(go("https://rellm.org/media/m"), "https://rellm.org/media/m?authorization=a")
        XCTAssertEqual(go("https://rellm.org:8443/media/m"), "https://rellm.org:8443/media/m", "another port is another server")
        XCTAssertEqual(go("https://dev.example:8443/media/m"), "https://dev.example:8443/media/m?authorization=b")
        XCTAssertEqual(go("https://dev.example/media/m"), "https://dev.example/media/m", "the default port isn't the 8443 server")
        XCTAssertEqual(go("http://rellm.org/media/m"), "http://rellm.org/media/m", "never over plain HTTP")
        XCTAssertEqual(go("https://rellm.org:443/media/m"), "https://rellm.org:443/media/m", "a differently spelled address never borrows the token")
    }

    func testAnUnsafeExternalMediaUrlIsIgnored() {
        var raw = post()
        var external = media(id: "x1", type: "image/png")
        external.url = "javascript:alert(1)"
        raw.media = [external]
        // Falls back to the server's own /media/<id> path rather than using the unsafe URL.
        XCTAssertEqual(RellmAdapter(endpoint: endpoint).post(raw).media.first?.url.absoluteString, "https://rellm.org/media/x1?size=large")
    }

    func testBareLinkPostShowsTheLink() {
        var raw = post()
        raw.clearContent()
        raw.link = "https://example.com/story"
        XCTAssertEqual(RellmAdapter(endpoint: endpoint).post(raw).content, [
            .paragraph([.link([.text("https://example.com/story", [])], url: "https://example.com/story")]),
        ])
    }

    func testTagsKeepTheirModeration() {
        var raw = post()
        for (name, moderation) in [("a", Rellm_Moderation.approved), ("b", .pending), ("c", .rejected), ("d", .unmoderated)] {
            var tag = Rellm_Tag()
            tag.postID = "p1"
            tag.taggedUser.userID = name
            tag.taggedUser.username = name
            tag.moderation = moderation
            raw.tags.append(tag)
        }
        let tags = RellmAdapter(endpoint: endpoint).post(raw).tags
        XCTAssertEqual(tags.map(\.status), [.approved, .pending, .rejected, .approved])
        XCTAssertEqual(tags.map(\.user.name), ["a", "b", "c", "d"])
    }

    func testQuotedPostIsEmbedded() {
        var raw = post()
        raw.quotedPost = post(id: "q1")
        XCTAssertEqual(RellmAdapter(endpoint: endpoint).post(raw).quoted.map(\.sourceId), ["q1"])
    }

    func testEventBecomesOneEntryPerOccasion() {
        var event = Rellm_Event()
        event.post = post(id: "e1")
        event.occasionCount = 2
        for (id, start) in [("o1", 1000.0), ("o2", 90000.0)] {
            var occasion = Rellm_Occasion()
            occasion.post.id = id
            occasion.startsAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: start))
            occasion.endsAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: start - 10))  // bad data: ends first
            occasion.location.uniformlyFormattedAddress = "1 Main St"
            occasion.timezone = "America/New_York"
            occasion.info.rsvpInfo.goingAttendees = 4
            occasion.info.rsvpInfo.interestedAttendees = 9
            event.occasions.append(occasion)
        }
        let entries = RellmAdapter(endpoint: endpoint).events(event)
        XCTAssertEqual(entries.map(\.occasionId), ["o1", "o2"])
        XCTAssertEqual(entries[0].eventId, "e1")
        XCTAssertEqual(entries[0].title, "Hello")
        XCTAssertEqual(entries[0].location, "1 Main St")
        XCTAssertEqual(entries[0].timeZoneId, "America/New_York")
        XCTAssertEqual(entries[0].goingCount, 4)
        XCTAssertEqual(entries[0].interestedCount, 9)
        XCTAssertEqual(entries[0].occasionCount, 2)
        XCTAssertEqual(entries[0].endsAt, entries[0].startsAt, "an end before the start is clamped")
        XCTAssertEqual(entries[0].permalink?.absoluteString, "https://rellm.org/event/e1")
    }
}

final class RellmDataSourceTests: XCTestCase {
    private let endpoint = ServerEndpoint("rellm.org")!

    private func harness() -> (FakeRellm, AccountService, RellmDataSource) {
        let fake = FakeRellm()
        let rpc = RellmRPC(transport: fake)
        let accounts = AccountService(store: InMemorySecretStore(), rpc: rpc)
        return (fake, accounts, RellmDataSource(endpoint: endpoint, rpc: rpc, accounts: accounts))
    }

    private func signIn(_ fake: FakeRellm, _ accounts: AccountService) async throws {
        fake.on("Login") { _ in
            var response = Rellm_RefreshTokenResponse()
            response.refreshToken.token = "refresh"
            response.accessToken.token = "access"
            response.accessToken.expiresAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date().addingTimeInterval(900))
            response.user.id = "u1"
            response.user.username = "jon"
            return response
        }
        _ = try await accounts.signIn(host: "rellm.org", username: "jon", password: "x")
    }

    func testAnExplicitlyAnonymousSourceSendsNoTokenEvenWithAnAccountActive() async throws {
        let (fake, accounts, plain) = harness()
        try await signIn(fake, accounts)
        fake.on("GetUsers") { _ in Rellm_GetUsersResponse() }
        _ = try await plain.users()
        XCTAssertEqual(fake.calls("GetUsers")[0].authorization, "access", "by default the active account is used")
        var guest = plain
        guest.anonymous = true
        _ = try await guest.users()
        XCTAssertNil(fake.calls("GetUsers")[1].authorization)
    }

    func testPostsAreFetchedAnonymouslyWithoutAnAccount() async throws {
        let (fake, _, data) = harness()
        fake.on("GetPosts") { _ in
            var response = Rellm_GetPostsResponse()
            var post = Rellm_Post()
            post.id = "p1"
            response.posts = [post]
            return response
        }
        let result = try await data.posts(.init(listing: .recentlyPopularPosts, page: 2))
        XCTAssertEqual(result.posts.map(\.sourceId), ["p1"])
        XCTAssertFalse(result.hasMore, "a short page is the last one")
        let call = fake.calls("GetPosts")[0]
        XCTAssertNil(call.authorization)
        let request = try Rellm_GetPostsRequest(serializedBytes: call.body)
        XCTAssertEqual(request.listingType, .recentlyPopularPosts)
        XCTAssertEqual(request.page, 2)
    }

    func testPopularPagingPinsTheRankingToTheMomentTheFirstPageWasAsked() async throws {
        let fake = FakeRellm()
        let rpc = RellmRPC(transport: fake)
        let accounts = AccountService(store: InMemorySecretStore(), rpc: rpc)
        fake.on("GetPosts") { _ in
            var response = Rellm_GetPostsResponse()
            response.posts = (0..<RellmDataSource.pageSize).map { index in
                var post = Rellm_Post()
                post.id = "p\(index)"
                return post
            }
            return response
        }
        let loader = FeedLoader(accounts: accounts, rpc: rpc, mainHost: "rellm.org")
        let source = FeedSource(kind: .rellm, host: "rellm.org")
        let first = try await loader.page(source: source, mode: .popular, cursor: nil)
        let cursor = try XCTUnwrap(first.next)
        XCTAssertTrue(cursor.hasPrefix("1@"), cursor)
        _ = try await loader.page(source: source, mode: .popular, cursor: cursor)
        let requests = try fake.calls("GetPosts").map { try Rellm_GetPostsRequest(serializedBytes: $0.body) }
        XCTAssertEqual(requests[1].page, 1)
        XCTAssertTrue(requests[0].hasPublishedOrCreatedBefore)
        XCTAssertEqual(requests[1].publishedOrCreatedBefore, requests[0].publishedOrCreatedBefore, "later pages use the first page's moment")

        let recent = try await loader.page(source: source, mode: .recent, cursor: nil)
        XCTAssertEqual(recent.next, "1", "recent paging needs no pin")
        let last = try Rellm_GetPostsRequest(serializedBytes: fake.calls("GetPosts").last!.body)
        XCTAssertFalse(last.hasPublishedOrCreatedBefore)
    }

    func testAFullPageMeansThereIsMore() async throws {
        let (fake, _, data) = harness()
        fake.on("GetPosts") { _ in
            var response = Rellm_GetPostsResponse()
            response.posts = (0..<RellmDataSource.pageSize).map { index in
                var post = Rellm_Post()
                post.id = "p\(index)"
                return post
            }
            return response
        }
        let result = try await data.posts(.init())
        XCTAssertTrue(result.hasMore)
        XCTAssertEqual(result.posts.count, 200)
    }

    func testTheSignedInAccountIsUsedAndExcludedAuthorsAreSent() async throws {
        let (fake, accounts, data) = harness()
        try await signIn(fake, accounts)
        fake.on("GetPosts") { _ in Rellm_GetPostsResponse() }
        _ = try await data.posts(.init(excludedAuthorUserIds: ["u9", "u8"], searchText: "cats"))
        let call = fake.calls("GetPosts")[0]
        XCTAssertEqual(call.authorization, "access")
        let request = try Rellm_GetPostsRequest(serializedBytes: call.body)
        XCTAssertEqual(request.excludedAuthorUserIds, ["u9", "u8"])
        XCTAssertEqual(request.searchText, "cats")
        XCTAssertEqual(request.listingType, .textSearch, "a search turns the default listing into a text search")
    }

    func testAnEndedSessionFallsBackToAnonymousReading() async throws {
        let (fake, accounts, data) = harness()
        try await signIn(fake, accounts)
        fake.on("GetPosts") { call in
            // The server rejects the token; AccessToken says the session is over.
            guard call.authorization == nil else { return .failure(.invalidToken) }
            let empty: [UInt8] = try Rellm_GetPostsResponse().serializedBytes()
            return .success(empty)
        }
        fake.on("AccessToken") { _ in .failure(.notAuthorized) }
        let result = try await data.posts(.init())
        XCTAssertEqual(result.posts.count, 0)
        XCTAssertNil(fake.calls("GetPosts").last?.authorization)
        let book = await accounts.book
        XCTAssertTrue(book.rellm[0].needsPassword)
    }

    func testEventsSendTheTimeFilter() async throws {
        let (fake, _, data) = harness()
        fake.on("GetEvents") { _ in Rellm_GetEventsResponse() }
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try await data.events(.init(endsAfter: start, startsBefore: start.addingTimeInterval(86400)))
        let request = try Rellm_GetEventsRequest(serializedBytes: fake.calls("GetEvents")[0].body)
        XCTAssertEqual(request.timeFilter.endsAfter.date, start)
        XCTAssertEqual(request.timeFilter.startsBefore.date, start.addingTimeInterval(86400))
        XCTAssertFalse(request.timeFilter.hasStartsAfter)
    }

    func testUsersAndPaging() async throws {
        let (fake, _, data) = harness()
        fake.on("GetUsers") { _ in
            var response = Rellm_GetUsersResponse()
            var user = Rellm_User()
            user.id = "u1"
            user.username = "ann"
            user.bio = "hello"
            response.users = [user]
            response.hasNextPage_p = true
            return response
        }
        let result = try await data.users(search: "an", page: 1)
        XCTAssertEqual(result.users.map(\.author.handle), ["@ann@rellm.org"])
        XCTAssertEqual(result.users[0].bio, "hello")
        XCTAssertTrue(result.hasMore)
        let request = try Rellm_GetUsersRequest(serializedBytes: fake.calls("GetUsers")[0].body)
        XCTAssertEqual(request.searchText, "an")
        XCTAssertEqual(request.page, 1)
        // A search must use the text-search listing: with `EVERYONE` the server ignores `search_text`.
        XCTAssertEqual(request.listingType, .usersTextSearch)
    }

    func testUsersWithoutSearchListEveryone() async throws {
        let (fake, _, data) = harness()
        fake.on("GetUsers") { _ in Rellm_GetUsersResponse() }
        _ = try await data.users(search: "   ")
        let request = try Rellm_GetUsersRequest(serializedBytes: fake.calls("GetUsers")[0].body)
        XCTAssertEqual(request.listingType, .everyone)
        XCTAssertFalse(request.hasSearchText)
    }
}
