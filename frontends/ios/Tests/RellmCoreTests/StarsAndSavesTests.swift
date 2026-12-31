import Foundation
import SwiftProtobuf
import XCTest

@testable import RellmCore

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let rellm = FeedSource(kind: .rellm, host: "rellm.org")
private let main = "rellm.org"

private func markable(_ id: String, on source: FeedSource = rellm, count: Int = 0, starred: Bool = false, readAt: Date? = nil) -> Markable {
    Markable(id: FederatedPostId.of(source: source, sourceId: id, permalink: nil), source: source, sourceId: id, count: count, starred: starred, readAt: readAt)
}

private func mediaMarkable(_ id: String, on host: String) -> Markable {
    Markable(id: FederatedMediaId.of(host: host, mediaId: id), source: FeedSource(kind: .rellm, host: host), sourceId: id)
}

private func account(_ host: String, _ user: String = "ann") -> RellmAccount {
    RellmAccount(host: host, userId: "u-\(user)", username: user, refreshToken: "r-\(host)", accessToken: "a-\(host)")
}

private func book(_ accounts: [RellmAccount]) -> AccountBook {
    var book = AccountBook()
    book.rellm = accounts
    book.extraServers = accounts.map(\.host).filter { $0 != main }
    return book
}

/// The same cases as the web app's `FederatedIdTests` and the backend's `federated_post_id_marshaling.rs`.
final class FederatedIdTests: XCTestCase {
    private func id(_ source: FeedSource, _ id: String, _ link: String? = nil) -> String {
        FederatedPostId.of(source: source, sourceId: id, permalink: link.flatMap(URL.init(string:)))
    }

    private func mastodon(_ host: String) -> FeedSource { FeedSource(kind: .mastodon, host: host) }

    func testPosts() {
        XCTAssertEqual(id(FeedSource(kind: .rellm, host: "Rellm.org"), "8bL"), "8bL@rellm.org")
        XCTAssertEqual(id(mastodon("mastodon.social"), "123", "https://mastodon.social/@ann/123"), "123@mastodon:mastodon.social")
        XCTAssertEqual(id(mastodon("other.example"), "999", "https://mastodon.social/@ann/123"), "123@mastodon:mastodon.social",
                       "a status read through another instance goes by the ID it was posted under")
        XCTAssertEqual(id(mastodon("other.example"), "999", "https://mastodon.social/users/ann/statuses/123"), "123@mastodon:mastodon.social")
        XCTAssertEqual(id(mastodon("other.example"), "999", "https://Mastodon.social/ap/users/456/statuses/123"), "123@mastodon:mastodon.social")
        XCTAssertEqual(id(mastodon("other.example"), "999", "https://other.example/@ann@mastodon.social/999"), "999@mastodon:other.example",
                       "an instance's page for someone else's status isn't its origin")
        XCTAssertEqual(id(mastodon("other.example"), "999", "https://peertube.example/w/abc"), "999@mastodon:other.example")
    }

    func testABlueskyPostThereAndBack() {
        let uri = "at://did:plc:abc/app.bsky.feed.post/3kxyz"
        let made = id(.bluesky, uri)
        XCTAssertEqual(made, "did:plc:abc~3kxyz@bluesky")
        XCTAssertEqual(FederatedPostId.parse(made)?.source, .bluesky)
        XCTAssertEqual(FederatedPostId.parse(made)?.sourceId, uri)
    }

    func testParsing() {
        XCTAssertEqual(FederatedPostId.parse("123@mastodon:mastodon.social")?.source, mastodon("mastodon.social"))
        XCTAssertEqual(FederatedPostId.parse("123@mastodon:mastodon.social")?.sourceId, "123")
        for half in ["", "abc", "@rellm.org", "abc@", "a@b@c", "abc@bluesky", "1@mastodon:"] { XCTAssertNil(FederatedPostId.parse(half), half) }
    }

    func testMedia() {
        let id = FederatedMediaId.of(host: "Rellm.org", mediaId: "8bL")
        XCTAssertEqual(id, "media:8bL@rellm.org")
        XCTAssertTrue(FederatedMediaId.isMedia(id))
        XCTAssertFalse(FederatedMediaId.isMedia("8bL@rellm.org"))
        XCTAssertEqual(FederatedMediaId.onServer("Rellm.org", id), "8bL", "its own server is asked for it by its plain ID")
        XCTAssertEqual(FederatedMediaId.onServer("bullcity.social", id), "8bL@rellm.org")
        XCTAssertEqual(FederatedMediaId.named(by: "rellm.org", "8bL"), id)
        XCTAssertEqual(FederatedMediaId.named(by: "bullcity.social", "8bL@rellm.org"), id)
    }
}

final class MarkPlaceTests: XCTestCase {
    func testAMarkGoesToTheAccountOnThePostsOwnServerElseTheFirstOne() {
        let (own, other) = (account("rellm.org"), account("bullcity.social"))
        let both = book([other, own])
        XCTAssertEqual(both.markPlace(.star, markable("p"), main: main), .ownServer(accountId: own.id))
        XCTAssertEqual(both.markPlace(.save, markable("p", on: .bluesky), main: main), .otherServer(accountId: other.id, host: other.host))
        XCTAssertEqual(both.markPlace(.star, mediaMarkable("m", on: "rellm.org"), main: main), .otherServer(accountId: own.id, host: own.host),
                       "media has one call for either")
        XCTAssertEqual(both.markPlace(.star, markable("p"), main: main, unsupported: ["rellm.org"]), .otherServer(accountId: other.id, host: other.host),
                       "a server too old to keep it is passed over")
    }

    func testAPostOnMastodonOrBlueskyIsTheConnectedAccountsToMark() {
        var both = book([account("rellm.org")])
        both.mastodon = [MastodonAccount(instanceHost: "a.example", username: "ann", accessToken: "t", clientId: "c")]
        let post = markable("1", on: FeedSource(kind: .mastodon, host: "b.example"))
        XCTAssertEqual(both.markPlace(.save, post, main: main), .network(accountId: "mastodon:a.example:ann"))
        XCTAssertEqual(both.markPlace(.save, markable("at://d/app.bsky.feed.post/1", on: .bluesky), main: main)?.accountId, both.rellm[0].id)
    }

    func testWithNoAccountAStarIsTheDevicesAndNothingElseCanBeMarked() {
        var signedOut = account("rellm.org")
        signedOut.needsPassword = true
        for nobody in [AccountBook(), book([signedOut])] {
            XCTAssertEqual(nobody.markPlace(.star, markable("p"), main: main), .device)
            XCTAssertNil(nobody.markPlace(.save, markable("p"), main: main))
            XCTAssertNil(nobody.markPlace(.star, mediaMarkable("m", on: "rellm.org"), main: main))
        }
    }
}

final class StarsStateTests: XCTestCase {
    func testCountsFollowTheServersThatAreOn() {
        let (own, other) = (account("rellm.org"), account("bullcity.social"))
        var both = book([own, other])
        var state = StarsState()
        state.sync(book: both, main: main)
        let post = markable("p", count: 3)
        XCTAssertTrue(state.show(post))
        XCTAssertFalse(state.show(post), "asked about once")
        let requests = state.takeRequests()
        XCTAssertEqual(requests.map(\.host), ["bullcity.social"], "a post carries its own server's stars")
        XCTAssertEqual(requests.map(\.ids), [["p@rellm.org"]])
        XCTAssertTrue(state.takeRequests().isEmpty)
        state.record(["p@rellm.org": MarkSay(count: 2, starred: true)], from: "bullcity.social", as: other.id)
        XCTAssertEqual(state.count(post), 5)
        XCTAssertEqual(state.countElsewhere(post), 2)
        XCTAssertTrue(state.has(.star, post))
        XCTAssertEqual(state.places(.star, post, accounts: both.rellm), [.otherServer(accountId: other.id, host: other.host)])

        both.setServerShown(false, FeedSource(kind: .rellm, host: "bullcity.social"))
        XCTAssertTrue(state.sync(book: both, main: main))
        XCTAssertEqual(state.count(post), 3, "switched off, its stars go")
        XCTAssertFalse(state.has(.star, post))
        state.record(["p@rellm.org": MarkSay(count: 2)], from: "bullcity.social", as: other.id)
        XCTAssertEqual(state.count(post), 3, "a late answer brings nothing back")

        both.setServerShown(true, FeedSource(kind: .rellm, host: "bullcity.social"))
        state.sync(book: both, main: main)
        XCTAssertEqual(state.takeRequests().map(\.host), ["bullcity.social"], "switched on again, it is asked again")
    }

    func testMediaIsAskedOfItsOwnServerToo() {
        var state = StarsState()
        state.sync(book: book([account("rellm.org"), account("bullcity.social")]), main: main)
        _ = state.show(mediaMarkable("m", on: "rellm.org"))
        XCTAssertEqual(state.takeRequests().map(\.host), ["bullcity.social", "rellm.org"])
    }

    func testAnAnswerIsOnlyForTheAccountItWasAskedAs() {
        let first = account("rellm.org")
        var state = StarsState()
        state.sync(book: book([first]), main: main)
        let post = markable("1", on: FeedSource(kind: .mastodon, host: "a.example"), count: 1)
        _ = state.show(post)
        _ = state.takeRequests()
        state.sync(book: book([account("rellm.org", "bob")]), main: main)
        state.record([post.id: MarkSay(count: 1, starred: true)], from: "rellm.org", as: first.id)
        XCTAssertFalse(state.has(.star, post))
        XCTAssertEqual(state.takeRequests().count, 1, "asked again as whoever is signed in now")
    }

    func testAFailureIsAskedAgainButATooOldServerIsNot() {
        let own = account("rellm.org")
        var state = StarsState()
        state.sync(book: book([own]), main: main)
        let post = markable("at://d/app.bsky.feed.post/1", on: .bluesky)
        _ = state.show(post)
        _ = state.takeRequests()
        state.fail([post.id], from: "rellm.org", as: own.id, unsupported: false)
        XCTAssertEqual(state.takeRequests().count, 1)
        state.fail([post.id], from: "rellm.org", as: own.id, unsupported: true)
        XCTAssertTrue(state.takeRequests().isEmpty)
        XCTAssertEqual(state.unsupported, ["rellm.org"])
    }

    func testManyPostsAreAskedAboutInBatches() {
        var state = StarsState()
        state.sync(book: book([account("rellm.org")]), main: main)
        for n in 0..<450 { _ = state.show(markable("at://d/app.bsky.feed.post/\(n)", on: .bluesky)) }
        XCTAssertEqual(state.takeRequests().map(\.ids.count), [200, 200, 50])
    }

    func testAMarkShowsAtOnceAndCanBePutBack() {
        let (own, other) = (account("rellm.org"), account("bullcity.social"))
        var state = StarsState()
        state.sync(book: book([own, other]), main: main)
        let post = markable("p", count: 3)
        for place in [MarkPlace.ownServer(accountId: own.id), .otherServer(accountId: other.id, host: other.host)] {
            state.apply(.star, true, post, at: place)
            XCTAssertEqual(state.count(post), 4)
            XCTAssertTrue(state.has(.star, post))
            state.apply(.star, false, post, at: place)
            XCTAssertEqual(state.count(post), 3)
            state.apply(.save, true, post, at: place)
            XCTAssertEqual(state.count(post), 3, "a save isn't counted")
            XCTAssertTrue(state.has(.save, post))
            state.apply(.save, false, post, at: place)
        }
        state.apply(.star, true, post, at: .device)
        XCTAssertEqual(state.count(post), 4, "an unauthenticated star is only a number")
        XCTAssertFalse(state.has(.star, post))
        state.answer(MarkSay(count: 9), post, at: .device)
        XCTAssertEqual(state.count(post), 9)
    }

    func testACopyReadSinceTheStarHasItInItsCount() {
        let own = account("rellm.org")
        var state = StarsState()
        state.sync(book: book([own]), main: main)
        let before = markable("p", count: 3)
        state.apply(.star, true, before, at: .ownServer(accountId: own.id))
        state.answer(MarkSay(count: 4, starred: true), before, at: .ownServer(accountId: own.id))
        XCTAssertEqual(state.count(before), 4)
        XCTAssertEqual(state.count(markable("p", count: 6, starred: true, readAt: .distantFuture)), 6)
        XCTAssertEqual(state.count(markable("p", count: 3, readAt: .distantFuture)), 4, "asked for before the star, answered after")
    }

    func testACopyReadSinceAnUnauthenticatedStarCountsForItself() {
        var state = StarsState()
        state.sync(book: book([]), main: main)
        let before = markable("p", count: 3)
        state.apply(.star, true, before, at: .device)
        state.answer(MarkSay(count: 4), before, at: .device)
        XCTAssertEqual(state.count(before), 4)
        XCTAssertEqual(state.count(markable("p", count: 2, readAt: .distantPast)), 4, "another copy from before the star")
        XCTAssertEqual(state.count(markable("p", count: 6, readAt: .distantFuture)), 6, "others have starred it since")
        XCTAssertEqual(state.count(markable("p", count: 3, readAt: .distantFuture)), 3, "someone has taken theirs back")
    }

    func testAnAnswerForAnAccountThatIsNoLongerThereMarksNothing() {
        let (ann, bob) = (account("rellm.org"), account("rellm.org", "bob"))
        var state = StarsState()
        state.sync(book: book([ann]), main: main)
        let post = markable("p", count: 3)
        state.apply(.save, true, post, at: .ownServer(accountId: ann.id))
        state.sync(book: book([bob]), main: main)
        state.answer(MarkSay(count: 3, saved: true), post, at: .ownServer(accountId: ann.id))
        XCTAssertFalse(state.has(.save, post))
        state.apply(.save, false, post, at: .ownServer(accountId: ann.id))
        XCTAssertEqual(state.count(post), 3)
    }

    func testTakingBackADevicesStarKeepsTheCountsOnlyAnAccountMaySee() {
        var state = StarsState()
        state.sync(book: book([account("rellm.org")]), main: main)
        let post = markable("p", count: 5)
        state.apply(.star, false, post, at: .device)
        state.answer(MarkSay(), post, at: .device)
        XCTAssertEqual(state.count(post), 4)
        state.sync(book: book([]), main: main)
        state.apply(.star, true, post, at: .device)
        state.answer(MarkSay(), post, at: .device)
        XCTAssertEqual(state.count(post), 0, "a guest's answer is a guest's truth: this server doesn't count such stars")
    }
}

final class MarkedListTests: XCTestCase {
    private func item(_ id: String, _ at: Double) -> MarkedItem { MarkedItem(id: id, markedAt: Date(timeIntervalSince1970: at))! }

    func testPostsAndMediaAreMixedByWhenTheyWereMarked() {
        let posts = [item("a@x.org", 50), item("b@x.org", 10)]
        let media = [item("media:m@x.org", 30), item("media:n@x.org", 5)]
        XCTAssertEqual(MarkedItem.merge(posts: posts, morePosts: false, media: media, moreMedia: false).items.map(\.id),
                       ["a@x.org", "media:m@x.org", "b@x.org", "media:n@x.org"])
        XCTAssertEqual(MarkedItem.merge(posts: posts, morePosts: true, media: media, moreMedia: false).items.map(\.id),
                       ["a@x.org", "media:m@x.org", "b@x.org"], "there may be posts from before then, not read yet")
        XCTAssertEqual(MarkedItem.merge(posts: posts, morePosts: true, media: media, moreMedia: false).olderMedia.map(\.id), ["media:n@x.org"],
                       "a list of media alone has it")
        XCTAssertEqual(MarkedItem.merge(posts: posts, morePosts: false, media: media, moreMedia: false).olderMedia, [])
    }

    func testAFileInAPostIsMarkedByThatPostOnlyOnOtherNetworks() {
        let file = FeedMedia(kind: .image, url: URL(string: "https://files.example/a.jpg")!, alt: "")
        for (source, isCarried) in [(FeedSource(kind: .mastodon, host: "a.example"), true), (.bluesky, true), (rellm, false)] {
            let post = FeedPost(id: "\(source.id)/1", sourceId: "1", source: source, author: FeedAuthor(id: "u", source: source, name: "U", handle: "@u"), createdAt: Date(), content: [])
            XCTAssertEqual(MediaItem(attachment: file, source: source, in: post).carrier, isCarried ? CarrierPost(post: post) : nil)
            XCTAssertNil(MediaItem(attachment: file, source: source, in: nil).carrier)
        }
    }

    func testAnIdThatIsNoneIsLeftOut() {
        XCTAssertNil(MarkedItem(id: "nonsense", markedAt: nil))
        XCTAssertNil(MarkedItem(id: "media:1@bluesky", markedAt: nil))
        XCTAssertTrue(MarkedItem(id: "media:1@x.org", markedAt: nil)!.isMedia)
    }
}

private final class StampBox: @unchecked Sendable { var date = Date.distantPast }

final class StarRPCTests: XCTestCase {
    private func harness() -> (FakeRellm, RellmDataSource) {
        let fake = FakeRellm()
        let rpc = RellmRPC(transport: fake)
        return (fake, RellmDataSource(endpoint: ServerEndpoint("rellm.org")!, rpc: rpc, accounts: AccountService(store: InMemorySecretStore(), rpc: rpc)))
    }

    private func stamp(_ seconds: Double) -> Google_Protobuf_Timestamp { Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: seconds)) }

    func testAPostIsDatedFromWhenItWasAskedFor() async throws {
        let (fake, data) = harness()
        let answered = StampBox()
        fake.on("GetPosts") { _ in
            answered.date = Date()
            Thread.sleep(forTimeInterval: 0.01)
            var response = Rellm_GetPostsResponse()
            var post = Rellm_Post()
            post.id = "p"
            response.posts = [post]
            return response
        }
        let post = try await data.post(id: "p")
        XCTAssertLessThanOrEqual(try XCTUnwrap(post).readAt, answered.date)
    }

    func testEachMarkHasItsOwnCall() async throws {
        let (fake, data) = harness()
        let at = stamp(5)
        fake.on("StarPost") { _ in
            var post = Rellm_Post()
            post.unauthenticatedStarCount = 2
            post.authenticatedStarCount = 3
            post.currentUserStarredAt = at
            return post
        }
        fake.on("SaveFederatedPost") { _ in
            var stars = Rellm_FederatedPostStars()
            stars.starCount = 1
            stars.unauthenticatedStarCount = 1
            stars.currentUserSavedAt = at
            return stars
        }
        fake.on("UnstarMedia") { _ in Rellm_MediaStars() }
        let starred = try await data.setMark(.star, true, markable("p"), federated: false)
        XCTAssertEqual(starred, MarkSay(count: 5, starred: true))
        let saved = try await data.setMark(.save, true, markable("p", on: FeedSource(kind: .rellm, host: "x.org")), federated: true)
        XCTAssertEqual(saved, MarkSay(count: 2, saved: true))
        XCTAssertEqual(try Rellm_FederatedPostRequest(serializedBytes: fake.calls("SaveFederatedPost")[0].body).postID, "p@x.org")
        _ = try await data.setMark(.star, false, mediaMarkable("m", on: "x.org"), federated: true)
        _ = try await data.setMark(.star, false, mediaMarkable("m", on: "rellm.org"), federated: true)
        XCTAssertEqual(try fake.calls("UnstarMedia").map { try Rellm_MediaStarRequest(serializedBytes: $0.body).mediaID }, ["m@x.org", "m"])
    }

    func testPostsAndMediaAreAskedAboutApart() async throws {
        let (fake, data) = harness()
        fake.on("GetFederatedStars") { _ in
            var response = Rellm_GetFederatedStarsResponse()
            var stars = Rellm_FederatedPostStars()
            stars.postID = "p@x.org"
            stars.starCount = 1
            response.stars = [stars]
            return response
        }
        fake.on("GetMediaStars") { _ in
            var response = Rellm_GetMediaStarsResponse()
            var stars = Rellm_MediaStars()
            stars.mediaID = "m"
            stars.starCount = 4
            response.stars = [stars]
            return response
        }
        let says = try await data.stars(on: ["p@x.org", "media:m@rellm.org"])
        XCTAssertEqual(says.mapValues(\.count), ["p@x.org": 1, "media:m@rellm.org": 4])
    }

    func testTheListOfAnAccountsStarsNamesWhatIsElsewhere() async throws {
        let (fake, data) = harness()
        let (early, middle, late) = (stamp(10), stamp(20), stamp(30))
        fake.on("GetStarredPosts") { _ in
            var response = Rellm_GetStarredPostsResponse()
            var own = Rellm_MarkedPost()
            own.postID = "p1"
            own.post.id = "p1"
            own.markedAt = late
            var elsewhere = Rellm_MarkedPost()
            elsewhere.postID = "d~r@bluesky"
            elsewhere.markedAt = early
            response.posts = [own, elsewhere]
            return response
        }
        fake.on("GetStarredMedia") { _ in
            var response = Rellm_GetStarredMediaResponse()
            var media = Rellm_MarkedMedia()
            media.mediaID = "m@x.org"
            media.markedAt = middle
            response.media = [media]
            return response
        }
        let (items, _, hasMore) = try await data.marked(.star, limit: 300)
        XCTAssertEqual(items.map(\.id), ["p1@rellm.org", "media:m@x.org", "d~r@bluesky"])
        XCTAssertNotNil(items[0].post)
        XCTAssertEqual(items[2].sourceId, "at://d/app.bsky.feed.post/r")
        XCTAssertFalse(hasMore)
    }

    func testAPostCarriesItsStarsAndTheReadersMarks() {
        var post = Rellm_Post()
        post.id = "p"
        post.unauthenticatedStarCount = 1
        post.authenticatedStarCount = 2
        post.currentUserSavedAt = stamp(1)
        let read = RellmAdapter(endpoint: ServerEndpoint("rellm.org")!).post(post).markable
        XCTAssertEqual(read, Markable(id: "p@rellm.org", source: rellm, sourceId: "p", count: 3, starred: false, saved: true, readAt: read.readAt))
    }
}

final class NetworkSaveTests: XCTestCase {
    func testAStatusOfAnotherInstanceIsBookmarkedByItsIdOnTheAccountsOwn() async throws {
        let transport = FakeTransport { request in
            switch (request.url!.host!, request.url!.path) {
            case ("origin.example", "/api/v1/statuses/77"): return (Data(#"{"id":"77","uri":"https://origin.example/users/bob/statuses/77"}"#.utf8), 200, [:])
            case ("a.example", "/api/v2/search"): return (Data(#"{"statuses":[{"id":"9001"}]}"#.utf8), 200, [:])
            case ("a.example", "/api/v1/statuses/9001/bookmark"): return (Data(#"{"id":"9001","bookmarked":true}"#.utf8), 200, [:])
            default: return (Data("{}".utf8), 404, [:])
            }
        }
        let accounts = AccountService(store: InMemorySecretStore(), mastodon: MastodonAPI(transport: transport))
        await accounts.update { $0.mastodon = [MastodonAccount(instanceHost: "a.example", username: "ann", accessToken: "t", clientId: "c")] }
        try await accounts.setServerSave(
            true, source: FeedSource(kind: .mastodon, host: "origin.example"), sourceId: "77", permalink: nil, accountId: "mastodon:a.example:ann")
        XCTAssertEqual(transport.requests.last?.url?.path, "/api/v1/statuses/9001/bookmark")
    }

    func testABlueskyPostIsSavedByItsVersionAndTakenOffByItsAddress() async throws {
        let transport = FakeTransport { request in
            request.url!.path.hasSuffix("getPosts") ? (Data(#"{"posts":[{"uri":"at://d/app.bsky.feed.post/1","cid":"c1"}]}"#.utf8), 200, [:]) : (Data(), 200, [:])
        }
        let api = BlueskyAPI(transport: transport)
        try await api.setBookmark(true, uri: "at://d/app.bsky.feed.post/1", pds: "pds.example", accessJwt: "j")
        try await api.setBookmark(false, uri: "at://d/app.bsky.feed.post/1", pds: "pds.example", accessJwt: "j")
        let sent = transport.requests.filter { $0.httpMethod == "POST" }
        XCTAssertEqual(sent.map { $0.url!.lastPathComponent }, ["app.bsky.bookmark.createBookmark", "app.bsky.bookmark.deleteBookmark"])
        XCTAssertEqual(try sent.map { try JSONDecoder().decode([String: String].self, from: $0.httpBody!) },
                       [["uri": "at://d/app.bsky.feed.post/1", "cid": "c1"], ["uri": "at://d/app.bsky.feed.post/1"]])
    }
}
