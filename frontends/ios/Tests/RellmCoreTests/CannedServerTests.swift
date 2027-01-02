import Foundation
import SwiftProtobuf
import XCTest

@testable import RellmCore

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

#if DEBUG
/// The made-up server the iOS UI tests run against: what it says has to be readable by the app's own clients, or those tests
/// would be looking at empty screens.
final class CannedServerTests: XCTestCase {
    private var server: CannedServer!

    override func setUp() {
        super.setUp()
        server = CannedServer()
        server.install()
    }

    override func tearDown() {
        CannedServer.uninstall()
        super.tearDown()
    }

    private func source() async throws -> RellmDataSource {
        let accounts = AccountService(store: server.accountStore(), rpc: RellmRPC())
        await accounts.load()
        return RellmDataSource(endpoint: try XCTUnwrap(ServerEndpoint(CannedServer.host)), rpc: RellmRPC(), accounts: accounts)
    }

    func testTheAppsOwnClientsReadIt() async throws {
        let data = try await source()
        let users = try await data.users()
        XCTAssertEqual(users.users.count, 3)
        let casey = try await data.user(username: "casey")
        XCTAssertNotNil(casey)
        XCTAssertTrue(server.requests.contains("AccessToken"), "the signed-in account is used")
        XCTAssertTrue(server.requests.contains("GetUsers"))
    }

    func testEveryReadAndWriteTheAppMakesIsAnswered() throws {
        var post = Rellm_Post()
        post.id = "p1"
        var federated = Rellm_FederatedPostRequest()
        federated.postID = "x@oak.rellm.invalid"
        var media = Rellm_MediaStarRequest()
        media.mediaID = "photo"
        var ids = Rellm_GetMediaStarsRequest()
        ids.mediaIds = ["photo"]
        var stars = Rellm_GetFederatedStarsRequest()
        stars.postIds = ["x@oak.rellm.invalid"]
        var read = Rellm_MarkMessagesReadRequest()
        read.messageIds = ["m3"]
        var send = Rellm_SendMessageRequest()
        send.bodyText = "hi"
        let bodies: [String: Data] = [
            "StarPost": try post.serializedData(), "SavePost": try post.serializedData(), "UnstarPost": try post.serializedData(),
            "UnsavePost": try post.serializedData(), "StarFederatedPost": try federated.serializedData(),
            "SaveFederatedPost": try federated.serializedData(), "StarMedia": try media.serializedData(),
            "SaveMedia": try media.serializedData(), "GetMediaStars": try ids.serializedData(),
            "GetFederatedStars": try stars.serializedData(), "MarkMessagesRead": try read.serializedData(),
            "SendMessage": try send.serializedData(),
        ]
        let methods = [
            "GetServiceVersion", "GetServerConfiguration", "AccessToken", "GetCurrentUser", "AcceptPolicies", "GetUsers", "GetPosts",
            "GetEvents", "GetMedia", "GetInbox", "GetMessages", "GetMarketProducts", "GetMarketSubscriptions", "GetAIProviders",
            "GetAppleProductStatuses", "SetUpAppStore", "GetRsvps", "GetCurrentUserRefreshTokens", "GetAccountSessions", "UpdateRefreshToken",
            "GetServerFailures", "GetStarredPosts", "GetSavedPosts", "GetStarredMedia", "GetSavedMedia", "UpdatePost", "DeleteOccasion",
            "MarkFulfillmentNotesRead", "DeleteMedia",
        ] + Array(bodies.keys)
        for method in methods {
            for host in [CannedServer.host, CannedServer.otherHost] {
                XCTAssertNotNil(try server.rpc(method, bodies[method] ?? Data(), host: host), method)
            }
        }
        XCTAssertNil(try server.rpc("ResetData", Data(), host: CannedServer.host))
    }

    func testListingsHonorWhatIsAskedFor() throws {
        var request = Rellm_GetPostsRequest()
        request.postID = "p1"
        let one = try Rellm_GetPostsResponse(serializedBytes: XCTUnwrap(server.rpc("GetPosts", request.serializedData(), host: CannedServer.host)))
        XCTAssertEqual(one.posts.map(\.id), ["p1"])
        request.replyDepth = 2
        let replies = try Rellm_GetPostsResponse(serializedBytes: XCTUnwrap(server.rpc("GetPosts", request.serializedData(), host: CannedServer.host)))
        XCTAssertEqual(replies.posts.first?.replies.first?.id, "r2")
        var events = Rellm_GetEventsRequest()
        events.postID = "e1-o1"
        let series = try Rellm_GetEventsResponse(serializedBytes: XCTUnwrap(server.rpc("GetEvents", events.serializedData(), host: CannedServer.host)))
        XCTAssertEqual(series.events.map(\.post.id), ["e1"])
        var users = Rellm_GetUsersRequest()
        users.listingType = .followRequests
        let requests = try Rellm_GetUsersResponse(serializedBytes: XCTUnwrap(server.rpc("GetUsers", users.serializedData(), host: CannedServer.host)))
        XCTAssertEqual(requests.users.map(\.username), ["sam"])
    }

    func testAPolicyIsOwedUntilAccepted() {
        let owing = CannedServer(pendingPolicy: true)
        XCTAssertTrue(owing.currentUser(other: false).hasPendingPolicies)
        owing.acceptPolicy()
        XCTAssertFalse(owing.currentUser(other: false).hasPendingPolicies)
        XCTAssertFalse(CannedServer(isAdmin: false).currentUser(other: false).permissions.contains(.admin))
    }

    func testTheFeedsAndSettingsParse() async throws {
        let endpoint = try XCTUnwrap(ServerEndpoint(CannedServer.host))
        let branding = try await RellmServerClient().fetchBranding(for: endpoint)
        XCTAssertEqual(branding.name, "Canned Commons")
        let data = try await source()
        let posts = try await data.posts(.init())
        XCTAssertFalse(posts.posts.isEmpty)
        let events = try await data.eventsListing(.init())
        XCTAssertFalse(events.events.isEmpty)
        let media = try await data.media(.init())
        XCTAssertEqual(media.items.count, 5)
        let products = try await data.products()
        XCTAssertEqual(products.count, 2, "a delisted product is not offered")
        let inbox = try await data.inbox()
        XCTAssertFalse(inbox.threads.isEmpty)
        let details = await data.accountDetails()
        XCTAssertFalse(details.subscriptions.isEmpty)
        let toots = try await MastodonAPI().timeline(.local, instance: CannedServer.mastodonHost, token: "canned")
        XCTAssertEqual(toots.statuses.count, 5)
        let skeets = try await BlueskyAPI().feed(.whatsHot, host: nil, accessJwt: nil)
        XCTAssertEqual(skeets.items.count, 2)
    }

    func testMastodonBlueskyAndPictures() async throws {
        let mastodon = try await MastodonAPI().instanceInfo(instance: CannedServer.mastodonHost)
        XCTAssertEqual(mastodon.title, "Canned Mastodon")
        for address in [
            "https://\(CannedServer.mastodonHost)/api/v1/timelines/public", "https://\(CannedServer.mastodonHost)/api/v1/statuses/101",
            "https://\(CannedServer.mastodonHost)/api/v1/statuses/101/context", "https://\(CannedServer.mastodonHost)/api/v1/accounts/lookup",
            "https://\(CannedServer.mastodonHost)/api/v2/search", "https://public.api.bsky.app/xrpc/app.bsky.feed.getFeed",
            "https://public.api.bsky.app/xrpc/app.bsky.feed.searchPosts", "https://public.api.bsky.app/xrpc/app.bsky.feed.getPostThread",
            "https://public.api.bsky.app/xrpc/app.bsky.actor.getProfile", "https://bsky.social/xrpc/app.bsky.bookmark.getBookmarks",
            "https://bsky.social/xrpc/com.atproto.server.refreshSession", "https://\(CannedServer.host)/media/avatar",
        ] {
            let (data, response) = server.respond(to: URLRequest(url: try XCTUnwrap(URL(string: address))))
            XCTAssertEqual(response.statusCode, 200, address)
            XCTAssertFalse(data.isEmpty, address)
        }
        let missing = server.respond(to: URLRequest(url: try XCTUnwrap(URL(string: "https://\(CannedServer.host)/backend_host"))))
        XCTAssertEqual(missing.1.statusCode, 404)
        XCTAssertFalse(CannedURLProtocol.canInit(with: URLRequest(url: try XCTUnwrap(URL(string: CannedServer.mediaOrigin + "/a.mp4")))))
    }

    func testTheInboxStreamStartsWithASnapshot() async throws {
        let (response, body) = server.stream(URLRequest(url: try XCTUnwrap(URL(string: "https://\(CannedServer.host)/rellm.Rellm/StreamInbox"))))
        XCTAssertEqual(response.statusCode, 200)
        var iterator = body.makeAsyncIterator()
        let first = try await iterator.next()
        let bytes = try XCTUnwrap(first)
        let frame = try Rellm_InboxFrame(serializedBytes: Data(bytes.dropFirst(5)))
        XCTAssertEqual(frame.snapshot.messages.count, 4)
    }

    func testMediaIsServedWithByteRanges() {
        XCTAssertFalse(CannedMedia.video.isEmpty)
        XCTAssertFalse(CannedMedia.image.isEmpty)
        let whole = CannedMediaServer.answer("GET /clip.mp4 HTTP/1.1\r\nHost: x\r\n\r\n")
        XCTAssertTrue(String(decoding: whole.prefix(40), as: UTF8.self).hasPrefix("HTTP/1.1 200 OK"))
        let part = CannedMediaServer.answer("GET /tune.wav?a=1 HTTP/1.1\r\nRange: bytes=0-1\r\n\r\n")
        let text = String(decoding: part, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 206"), text)
        XCTAssertTrue(text.contains("Content-Range: bytes 0-1/480044"), text)
        XCTAssertTrue(text.hasSuffix("RI"), text)
    }
}
#endif
