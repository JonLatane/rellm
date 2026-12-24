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

    func testAnAudioTrackInAPostShowsItsWaveformNotItsCoverArt() {
        let adapter = RellmAdapter(endpoint: endpoint)
        var track = media(id: "a1", type: "audio/mpeg")
        XCTAssertNil(adapter.feedMedia(track)?.previewURL, "no waveform made yet: nothing is asked for")
        XCTAssertEqual(adapter.feedMedia(track)?.previewIsWaveform, false)
        var small = Rellm_MediaSize()
        small.conversion = .audioPreviewThumbnailSmall
        small.contentType = "image/png"
        var cover = Rellm_MediaSize()
        cover.conversion = .audioCoverArtMedium
        cover.contentType = "image/jpeg"
        track.sizes.append(contentsOf: [cover, small])
        XCTAssertEqual(adapter.feedMedia(track)?.previewURL?.absoluteString, "https://rellm.org/media/a1?size=audio_preview_small", "the waveform, not the cover")
        var medium = small
        medium.conversion = .audioPreviewThumbnailMedium
        track.sizes.append(medium)
        XCTAssertEqual(adapter.feedMedia(track)?.previewURL?.absoluteString, "https://rellm.org/media/a1?size=audio_preview_medium", "the medium one when there is one")
        XCTAssertEqual(adapter.feedMedia(track)?.previewIsWaveform, true)
        XCTAssertEqual(adapter.feedMedia(track)?.kind, .audio)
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
        XCTAssertFalse(request.timeFilter.hasStartsBefore, "the listing stops itself once past it")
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

    // MARK: has_next_page

    func testEventsFollowThePagesTheServerSays() async throws {
        let (fake, _, data) = harness()
        fake.on("GetEvents") { call in
            let request = (try? Rellm_GetEventsRequest(serializedBytes: call.body)) ?? Rellm_GetEventsRequest()
            switch request.page {
            case 0: return feedEventResponse(["a", "b"], hasNextPage: true)
            default: return feedEventResponse(["c"], hasNextPage: false)
            }
        }
        let result = try await data.eventsListing(.init())
        XCTAssertEqual(result.events.map(\.eventId), ["a", "b", "c"])
        XCTAssertTrue(result.isComplete)
        let pages = try fake.calls("GetEvents").map { try Rellm_GetEventsRequest(serializedBytes: $0.body).page }
        XCTAssertEqual(pages, [0, 1])
    }

    func testEventsFromAServerThatCannotPageAreNotAskedAgain() async throws {
        let (fake, _, data) = harness()
        // No `has_next_page` (an older server, which ignores `page` too): a short answer is complete, a full one may be cut off.
        fake.on("GetEvents") { _ in feedEventResponse(["a"], hasNextPage: nil) }
        var result = try await data.eventsListing(.init())
        XCTAssertTrue(result.isComplete)
        XCTAssertEqual(fake.calls("GetEvents").count, 1)

        fake.on("GetEvents") { _ in feedEventResponse((0..<1000).map { "e\($0)" }, hasNextPage: nil) }
        result = try await data.eventsListing(.init())
        XCTAssertFalse(result.isComplete)
        XCTAssertEqual(fake.calls("GetEvents").count, 2, "one request each, not a loop")
    }

    func testAFullPageOfEventsThatIsTheLastOneIsComplete() async throws {
        let (fake, _, data) = harness()
        fake.on("GetEvents") { _ in feedEventResponse((0..<1000).map { "e\($0)" }, hasNextPage: false) }
        let result = try await data.eventsListing(.init())
        XCTAssertTrue(result.isComplete)
        XCTAssertEqual(fake.calls("GetEvents").count, 1)
    }

    func testPostsAndUsersTrustHasNextPageAndOnlyGuessWithoutIt() async throws {
        let (fake, _, data) = harness()
        // The server says there is no next page, though this one is full: believed.
        fake.on("GetPosts") { _ in feedPostsResponse(count: 200, hasNextPage: false) }
        var result = try await data.posts(.init())
        XCTAssertFalse(result.hasMore)
        // Says there is one: believed (and a short page can't contradict it).
        fake.on("GetPosts") { _ in feedPostsResponse(count: 3, hasNextPage: true) }
        result = try await data.posts(.init())
        XCTAssertTrue(result.hasMore)
        // Says nothing (an older server): a full page has a successor, a short one doesn't.
        fake.on("GetPosts") { _ in feedPostsResponse(count: 200, hasNextPage: nil) }
        result = try await data.posts(.init())
        XCTAssertTrue(result.hasMore)
        fake.on("GetPosts") { _ in feedPostsResponse(count: 199, hasNextPage: nil) }
        result = try await data.posts(.init())
        XCTAssertFalse(result.hasMore)

        fake.on("GetUsers") { _ in feedUsersResponse(count: 1000, hasNextPage: false) }
        var userResult = try await data.users()
        XCTAssertFalse(userResult.hasMore)
        fake.on("GetUsers") { _ in feedUsersResponse(count: 1000, hasNextPage: nil) }
        userResult = try await data.users()
        XCTAssertTrue(userResult.hasMore)
    }

    func testAConversationReadsOlderMessagesWhileTheServerSaysThereAreSome() async throws {
        let (fake, _, data) = harness()
        fake.on("GetMessages") { call in
            let request = (try? Rellm_GetMessagesRequest(serializedBytes: call.body)) ?? Rellm_GetMessagesRequest()
            return request.hasSentBefore ? feedMessagesResponse(["old"], from: 100, hasNextPage: false) : feedMessagesResponse(["new1", "new2"], from: 2000, hasNextPage: true)
        }
        let history = try await data.messageHistory(groupId: "g1")
        XCTAssertEqual(history.messages.map(\.id), ["old", "new2", "new1"])
        XCTAssertNil(history.older)
        let requests = try fake.calls("GetMessages").map { try Rellm_GetMessagesRequest(serializedBytes: $0.body) }
        XCTAssertEqual(requests.map(\.hasSentBefore), [false, true])
        // From a server that sends no cursor: the oldest answer is at 1999 s; timestamps are whole seconds and `sent_before` is
        // exclusive, so asking from the end of that second keeps older messages that share it.
        XCTAssertEqual(requests[1].sentBefore.date, Date(timeIntervalSince1970: 2000))
    }

    func testAConversationFollowsTheServersCursorThroughABusySecond() async throws {
        let (fake, _, data) = harness()
        fake.on("GetMessages") { call in
            let request = (try? Rellm_GetMessagesRequest(serializedBytes: call.body)) ?? Rellm_GetMessagesRequest()
            // Every message of the first two pages shares one second: only the server's cursor can step through them.
            switch request.hasPageCursor ? request.pageCursor : "" {
            case "": return feedMessagesResponse(["a", "b"], from: 500, hasNextPage: true, nextPageCursor: "c1", sameSecond: true)
            case "c1": return feedMessagesResponse(["c", "d"], from: 500, hasNextPage: true, nextPageCursor: "c2", sameSecond: true)
            default: return feedMessagesResponse(["e"], from: 100, hasNextPage: false)
            }
        }
        let history = try await data.messageHistory(groupId: "g1")
        // The server's order (newest first: a, b, c, d, e) reversed -- not re-sorted on the tied whole seconds.
        XCTAssertEqual(history.messages.map(\.id), ["e", "d", "c", "b", "a"])
        XCTAssertNil(history.older)
        let requests = try fake.calls("GetMessages").map { try Rellm_GetMessagesRequest(serializedBytes: $0.body) }
        XCTAssertEqual(requests.map { $0.hasPageCursor ? $0.pageCursor : "-" }, ["-", "c1", "c2"])
        XCTAssertFalse(requests.contains { $0.hasSentBefore })
    }

    func testAConversationLongerThanTheCapSaysWhereItContinues() async throws {
        let (fake, _, data) = harness()
        fake.on("GetMessages") { call in
            let request = (try? Rellm_GetMessagesRequest(serializedBytes: call.body)) ?? Rellm_GetMessagesRequest()
            let page = Int(request.hasPageCursor ? request.pageCursor : "0") ?? 0
            return feedMessagesResponse(["m\(page)"], from: 10_000 - page, hasNextPage: page < 11, nextPageCursor: page < 11 ? String(page + 1) : nil)
        }
        let first = try await data.messageHistory(groupId: "g1")
        XCTAssertEqual(first.messages.count, RellmDataSource.maxMessagePages)
        let older = try XCTUnwrap(first.older, "the cap is not the start of the conversation")
        XCTAssertEqual(older.pageCursor, String(RellmDataSource.maxMessagePages))
        let rest = try await data.messageHistory(groupId: "g1", from: older)
        XCTAssertEqual(rest.messages.map(\.id), ["m11", "m10"])
        XCTAssertNil(rest.older)
    }
}


// Canned `has_next_page` answers for the paging specs below.
fileprivate func feedEventResponse(_ ids: [String], hasNextPage: Bool?) -> Rellm_GetEventsResponse {
    var response = Rellm_GetEventsResponse()
    response.events = ids.map { id in
        var event = Rellm_Event()
        event.post.id = id
        var occasion = Rellm_Occasion()
        occasion.post.id = "o-\(id)"
        event.occasions = [occasion]
        return event
    }
    if let hasNextPage { response.hasNextPage_p = hasNextPage }
    return response
}

fileprivate func feedPostsResponse(count: Int, hasNextPage: Bool?) -> Rellm_GetPostsResponse {
    var response = Rellm_GetPostsResponse()
    response.posts = (0..<count).map { index in
        var post = Rellm_Post()
        post.id = "p\(index)"
        return post
    }
    if let hasNextPage { response.hasNextPage_p = hasNextPage }
    return response
}

fileprivate func feedUsersResponse(count: Int, hasNextPage: Bool?) -> Rellm_GetUsersResponse {
    var response = Rellm_GetUsersResponse()
    response.users = (0..<count).map { index in
        var user = Rellm_User()
        user.id = "u\(index)"
        user.username = "user\(index)"
        return user
    }
    if let hasNextPage { response.hasNextPage_p = hasNextPage }
    return response
}

fileprivate func feedMessagesResponse(_ ids: [String], from seconds: Int, hasNextPage: Bool?, nextPageCursor: String? = nil, sameSecond: Bool = false) -> Rellm_GetMessagesResponse {
    var response = Rellm_GetMessagesResponse()
    response.messages = ids.enumerated().map { index, id in
        var message = Rellm_Message()
        message.id = id
        message.createdAt = .init(date: Date(timeIntervalSince1970: Double(sameSecond ? seconds : seconds - index)))
        return message
    }
    if let hasNextPage { response.hasNextPage_p = hasNextPage }
    if let nextPageCursor { response.nextPageCursor = nextPageCursor }
    return response
}
