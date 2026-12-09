import XCTest

@testable import RellmCore

final class FeedLoaderTests: XCTestCase {
    private func book() -> AccountBook {
        var book = AccountBook()
        book.extraServers = ["other.example", "rellm.org"]
        book.rellm = [RellmAccount(host: "other.example", userId: "u1", username: "ann", refreshToken: "r")]
        book.mastodon = [
            MastodonAccount(instanceHost: "m.example", username: "ann", accessToken: "t", clientId: "c"),
            MastodonAccount(instanceHost: "m.example", username: "ann2", accessToken: "t", clientId: "c"),
            MastodonAccount(instanceHost: "off.example", username: "x", accessToken: "t", clientId: "c", enabled: false),
        ]
        book.bluesky = [BlueskyAccount(did: "did:plc:a", handle: "a.test", pdsHost: "p.example", accessJwt: "j", refreshJwt: "r")]
        return book
    }

    /// Home's Posts heading is the sort, worded as the Elm app's select.
    func testFeedModesHaveTheElmAppsPostsHeadings() {
        XCTAssertEqual(FeedMode.recent.postsTitle, "Recent Posts")
        XCTAssertEqual(FeedMode.popular.postsTitle, "Recently Popular Posts")
        XCTAssertEqual(FeedMode.following.postsTitle, "Following Posts")
    }

    func testSourcesCombineEveryNetworkTheReaderUses() {
        let sources = FeedLoader.sources(book: book(), mainHost: "rellm.org", mode: .recent)
        XCTAssertEqual(sources.map(\.id), ["rellm:rellm.org", "rellm:other.example", "mastodon:m.example", "bluesky:bsky.app"])
    }

    func testSwitchingASourceOffAppliesToSignedInMastodonAndBlueskyToo() {
        var book = book()
        book.setPaused(true, FeedSource(kind: .mastodon, host: "m.example"))
        book.setPaused(true, .bluesky)
        let sources = FeedLoader.sources(book: book, mainHost: "rellm.org", mode: .recent)
        XCTAssertEqual(sources.map(\.id), ["rellm:rellm.org", "rellm:other.example"])
    }

    func testFollowingOnlyReadsServersTheReaderIsSignedInOn() {
        let sources = FeedLoader.sources(book: book(), mainHost: "rellm.org", mode: .following)
        XCTAssertEqual(sources.map(\.id), ["rellm:other.example", "mastodon:m.example", "bluesky:bsky.app"])
    }

    func testAnAnonymousReaderStillGetsTheMainServer() {
        XCTAssertEqual(FeedLoader.sources(book: AccountBook(), mainHost: "rellm.org", mode: .recent).map(\.id), ["rellm:rellm.org"])
        XCTAssertTrue(FeedLoader.sources(book: AccountBook(), mainHost: "rellm.org", mode: .following).isEmpty)
    }

    func testAProfileReadsOnlyTheNetworksThePersonIsOn() {
        let filter = FeedAuthorFilter(rellmHost: "other.example", rellmUserId: "u9", mastodonInstance: nil, mastodonAccountId: nil, blueskyActor: "a.test")
        let sources = FeedLoader.sources(book: book(), mainHost: "rellm.org", mode: .recent, filter: filter)
        XCTAssertEqual(sources.map(\.id), ["rellm:other.example", "bluesky:bsky.app"])
    }

    func testDisabledAndNeedsReauthAccountsAreNotUsed() {
        var b = book()
        b.bluesky[0].needsReauth = true
        b.mastodon[0].enabled = false
        b.mastodon[1].enabled = false
        XCTAssertEqual(FeedLoader.sources(book: b, mainHost: "rellm.org", mode: .recent).map(\.id), ["rellm:rellm.org", "rellm:other.example"])
    }

    private func loader(_ accounts: AccountService) -> FeedLoader { FeedLoader(accounts: accounts, rpc: RellmRPC(transport: FakeTransport { _ in (Data(), 500, [:]) }), mainHost: "rellm.org") }

    func testMastodonAnonymousReadsThePublicTimelineAndSignedInReadsHome() async throws {
        let transport = FakeTransport { _ in (Data(#"[{"id":"9","account":{"id":"1","username":"a"},"content":"<p>x</p>"}]"#.utf8), 200, [:]) }
        let store = InMemorySecretStore()
        let accounts = AccountService(store: store, mastodon: MastodonAPI(transport: transport))
        let anonymous = try await loader(accounts).page(source: FeedSource(kind: .mastodon, host: "m.example"), mode: .recent, cursor: nil)
        XCTAssertEqual(transport.requests[0].url?.path, "/api/v1/timelines/public")
        XCTAssertEqual(anonymous.posts.count, 1)
        XCTAssertEqual(anonymous.next, "9")

        await accounts.update { $0.mastodon = [MastodonAccount(instanceHost: "m.example", username: "ann", accessToken: "tok", clientId: "c")] }
        _ = try await loader(accounts).page(source: FeedSource(kind: .mastodon, host: "m.example"), mode: .following, cursor: "20")
        XCTAssertEqual(transport.requests[1].url?.path, "/api/v1/timelines/home")
        XCTAssertEqual(transport.requests[1].value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertTrue(transport.requests[1].url!.query!.contains("max_id=20"))

        _ = try await loader(accounts).page(source: FeedSource(kind: .mastodon, host: "m.example"), mode: .popular, cursor: nil)
        XCTAssertEqual(transport.requests[2].url?.path, "/api/v1/trends/statuses")

        let filter = FeedAuthorFilter(mastodonInstance: "m.example", mastodonAccountId: "77")
        _ = try await loader(accounts).page(source: FeedSource(kind: .mastodon, host: "m.example"), mode: .recent, cursor: nil, filter: filter)
        XCTAssertEqual(transport.requests[3].url?.path, "/api/v1/accounts/77/statuses")
    }

    func testBlueskyAnonymousReadsWhatsHotAndSignedInReadsTheTimeline() async throws {
        let transport = FakeTransport { _ in (Data(#"{"feed":[],"cursor":"c2"}"#.utf8), 200, [:]) }
        let accounts = AccountService(store: InMemorySecretStore(), bluesky: BlueskyAPI(transport: transport))
        let anonymous = try await loader(accounts).page(source: .bluesky, mode: .recent, cursor: nil)
        XCTAssertEqual(transport.requests[0].url?.host, "public.api.bsky.app")
        XCTAssertEqual(anonymous.next, "c2")

        await accounts.update { $0.bluesky = [BlueskyAccount(did: "did:plc:a", handle: "a.test", pdsHost: "p.example.com", accessJwt: "jwt", refreshJwt: "r")] }
        _ = try await loader(accounts).page(source: .bluesky, mode: .recent, cursor: nil)
        XCTAssertEqual(transport.requests[1].url?.host, "p.example.com")
        XCTAssertEqual(transport.requests[1].url?.path, "/xrpc/app.bsky.feed.getTimeline")

        _ = try await loader(accounts).page(source: .bluesky, mode: .popular, cursor: nil)
        XCTAssertTrue(transport.requests[2].url!.query!.contains("feed=") || transport.requests[2].url?.path.contains("getFeed") == true)

        _ = try await loader(accounts).page(source: .bluesky, mode: .recent, cursor: nil, filter: FeedAuthorFilter(blueskyActor: "bob.test"))
        XCTAssertEqual(transport.requests[3].url?.path, "/xrpc/app.bsky.feed.getAuthorFeed")
    }

    func testMastodonCutoffAlsoDropsPostsTheServerIgnoredTheCursorFor() async throws {
        let body = #"[{"id":"9","created_at":"2026-03-01T00:00:00Z","account":{"id":"1","username":"a"},"content":"<p>new</p>"},"#
            + #"{"id":"8","created_at":"2026-01-01T00:00:00Z","account":{"id":"1","username":"a"},"content":"<p>old</p>"}]"#
        let transport = FakeTransport { _ in (Data(body.utf8), 200, [:]) }
        let accounts = AccountService(store: InMemorySecretStore(), mastodon: MastodonAPI(transport: transport))
        let cutoff = ISO8601DateFormatter().date(from: "2026-02-01T00:00:00Z")!
        let page = try await loader(accounts).page(source: FeedSource(kind: .mastodon, host: "m.example"), mode: .recent, cursor: nil, before: cutoff)
        XCTAssertEqual(page.posts.map(\.sourceId), ["8"])
    }

    func testBlueskyFollowingWithACutoffReadsTheTimelineNotASearch() async throws {
        let transport = FakeTransport { _ in (Data(#"{"feed":[],"cursor":null}"#.utf8), 200, [:]) }
        let accounts = AccountService(store: InMemorySecretStore(), bluesky: BlueskyAPI(transport: transport))
        await accounts.update { $0.bluesky = [BlueskyAccount(did: "did:plc:a", handle: "a.test", pdsHost: "p.example.com", accessJwt: "jwt", refreshJwt: "r")] }
        _ = try await loader(accounts).page(source: .bluesky, mode: .following, cursor: nil, before: Date())
        XCTAssertEqual(transport.requests[0].url?.path, "/xrpc/app.bsky.feed.getTimeline")
        _ = try await loader(accounts).page(source: .bluesky, mode: .recent, cursor: nil, before: Date())
        XCTAssertEqual(transport.requests[1].url?.path, "/xrpc/app.bsky.feed.searchPosts")
    }

    func testABlueskyCutoffScanThatFindsNothingYetKeepsItsCursor() async throws {
        let transport = FakeTransport { _ in (Data(#"{"feed":[],"cursor":"more"}"#.utf8), 200, [:]) }
        let accounts = AccountService(store: InMemorySecretStore(), bluesky: BlueskyAPI(transport: transport))
        await accounts.update { $0.bluesky = [BlueskyAccount(did: "did:plc:a", handle: "a.test", pdsHost: "p.example.com", accessJwt: "jwt", refreshJwt: "r")] }
        let page = try await loader(accounts).page(source: .bluesky, mode: .following, cursor: nil, before: Date())
        XCTAssertEqual(transport.requests.count, FeedLoader.maxCutoffPages, "one batch reads a bounded number of pages")
        XCTAssertEqual(page.next, "more", "older posts further down stay reachable")
    }

    func testASearchBeatsTheSortAndACutoffBeatsPopular() {
        XCTAssertEqual(FeedMode.popular.effective(search: "cats", before: nil), .recent)
        XCTAssertEqual(FeedMode.following.effective(search: " cats ", before: nil), .recent, "Following falls back to everyone while searching")
        XCTAssertEqual(FeedMode.following.effective(search: "  ", before: Date()), .following, "blank text isn't a search; a cutoff keeps Following")
        XCTAssertEqual(FeedMode.popular.effective(search: nil, before: Date()), .recent)
        XCTAssertEqual(FeedMode.popular.effective(search: "", before: nil), .popular)
        XCTAssertEqual(FeedMode.popular.order(search: nil), .rank)
        XCTAssertEqual(FeedMode.recent.order(search: "cats"), .rank, "a search is ordered by the sources' own relevance")
        XCTAssertEqual(FeedMode.popular.order(search: nil, before: Date()), .recency, "a cutoff is newest first")
    }

    func testMastodonSnowflakeCutoff() {
        // 2020-01-01T00:00:00Z is 1577836800000 ms.
        XCTAssertEqual(FeedLoader.mastodonMaxId(before: Date(timeIntervalSince1970: 1_577_836_800)), String(UInt64(1_577_836_800_000) << 16))
        XCTAssertEqual(FeedLoader.mastodonMaxId(before: Date(timeIntervalSince1970: -5)), "0")
    }

    func testMastodonHasNothingToSearchAndAStartsAtACutoff() async throws {
        let transport = FakeTransport { _ in (Data(#"[]"#.utf8), 200, [:]) }
        let accounts = AccountService(store: InMemorySecretStore(), mastodon: MastodonAPI(transport: transport))
        let source = FeedSource(kind: .mastodon, host: "m.example")
        let searched = try await loader(accounts).page(source: source, mode: .recent, cursor: nil, search: "cats")
        XCTAssertTrue(searched.posts.isEmpty)
        XCTAssertNil(searched.next)
        XCTAssertTrue(transport.requests.isEmpty, "an anonymous timeline can't be searched, so nothing is asked")

        let cutoff = Date(timeIntervalSince1970: 1_577_836_800)
        _ = try await loader(accounts).page(source: source, mode: .recent, cursor: nil, before: cutoff)
        XCTAssertTrue(transport.requests[0].url!.query!.contains("max_id=\(FeedLoader.mastodonMaxId(before: cutoff))"))
        // A later page continues from its own cursor, not the cutoff.
        _ = try await loader(accounts).page(source: source, mode: .recent, cursor: "123", before: cutoff)
        XCTAssertTrue(transport.requests[1].url!.query!.contains("max_id=123"))
    }

    func testBlueskySearchesTheWholeNetworkForATextOrACutoff() async throws {
        let transport = FakeTransport { _ in (Data(#"{"posts":[],"cursor":"c9"}"#.utf8), 200, [:]) }
        let accounts = AccountService(store: InMemorySecretStore(), bluesky: BlueskyAPI(transport: transport))
        let found = try await loader(accounts).page(source: .bluesky, mode: .recent, cursor: nil, search: "cats")
        XCTAssertEqual(transport.requests[0].url?.host, "api.bsky.app", "the public AppView's search front door")
        XCTAssertEqual(transport.requests[0].url?.path, "/xrpc/app.bsky.feed.searchPosts")
        XCTAssertTrue(transport.requests[0].url!.query!.contains("q=cats"))
        XCTAssertTrue(transport.requests[0].url!.query!.contains("sort=top"))
        XCTAssertEqual(found.next, "c9")

        let cutoff = Date(timeIntervalSince1970: 1_577_836_800)
        _ = try await loader(accounts).page(source: .bluesky, mode: .recent, cursor: nil, before: cutoff)
        let query = transport.requests[1].url!.query!
        XCTAssertTrue(query.contains("q=a"))
        XCTAssertTrue(query.contains("sort=latest"))
        XCTAssertTrue(query.contains("until=2020-01-01T00:00:00Z"))

        await accounts.update { $0.bluesky = [BlueskyAccount(did: "did:plc:a", handle: "a.test", pdsHost: "p.example.com", accessJwt: "jwt", refreshJwt: "r")] }
        _ = try await loader(accounts).page(source: .bluesky, mode: .recent, cursor: "x", search: "dogs")
        XCTAssertEqual(transport.requests[2].url?.host, "p.example.com")
        XCTAssertEqual(transport.requests[2].value(forHTTPHeaderField: "Authorization"), "Bearer jwt")

        // A person's own posts have no search: their author feed is read as before.
        let ownerFeed = FeedAuthorFilter(blueskyActor: "bob.test")
        _ = try await loader(accounts).page(source: .bluesky, mode: .recent, cursor: nil, filter: ownerFeed, search: "dogs")
        XCTAssertEqual(transport.requests[3].url?.path, "/xrpc/app.bsky.feed.getAuthorFeed")
    }

    func testFailureMessagesNeverCarryDetails() {
        XCTAssertEqual(FeedFailure.message(for: URLError(.notConnectedToInternet)), "Offline")
        XCTAssertEqual(FeedFailure.message(for: MastodonError.unauthorized), "Sign in again")
        XCTAssertEqual(FeedFailure.message(for: BlueskyError.expiredToken), "Sign in again")
        XCTAssertEqual(FeedFailure.message(for: AccountError.sessionEnded), "Sign in again")
        XCTAssertEqual(FeedFailure.message(for: RPCError(code: 13, message: "john@example.com")), "Server error")
        XCTAssertEqual(FeedFailure.message(for: CocoaError(.fileReadUnknown)), "Couldn't load")
    }
}

final class ProfileLoaderTests: XCTestCase {
    private func loader(_ accounts: AccountService) -> ProfileLoader {
        ProfileLoader(accounts: accounts, rpc: RellmRPC(transport: FakeTransport { _ in (Data(), 500, [:]) }), mainHost: "rellm.org")
    }

    func testMastodonProfile() async throws {
        let transport = FakeTransport { _ in
            (Data(#"{"id":"77","username":"ann","acct":"ann","display_name":"Ann :cat:","avatar":"https://f.example/a.png","url":"https://m.example/@ann","note":"<p>Hi <a href=\"https://x.example\">x</a></p>","emojis":[{"shortcode":"cat","url":"https://f.example/cat.png"}]}"#.utf8), 200, [:])
        }
        let accounts = AccountService(store: InMemorySecretStore(), mastodon: MastodonAPI(transport: transport))
        let profile = try await loader(accounts).load(.mastodon(username: "ann", instance: "m.example"))
        XCTAssertEqual(transport.requests[0].url?.path, "/api/v1/accounts/lookup")
        XCTAssertEqual(transport.requests[0].url?.query, "acct=ann")
        XCTAssertEqual(profile.filter, FeedAuthorFilter(mastodonInstance: "m.example", mastodonAccountId: "77"))
        XCTAssertEqual(profile.author.emoji["cat"], "https://f.example/cat.png")
        XCTAssertEqual(profile.bio.first?.plainText, "Hi x")
        XCTAssertEqual(profile.webURL?.absoluteString, "https://m.example/@ann")
        XCTAssertFalse(profile.isRellm)
    }

    func testMastodonLookupMissIsNotFound() async {
        let accounts = AccountService(store: InMemorySecretStore(), mastodon: MastodonAPI(transport: FakeTransport { _ in (Data(#"{"error":"nope"}"#.utf8), 200, [:]) }))
        do {
            _ = try await loader(accounts).load(.mastodon(username: "ghost", instance: "m.example"))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? ProfileError, .notFound)
        }
    }

    func testBlueskyProfileUsesTheDidForTheFeed() async throws {
        let transport = FakeTransport { _ in
            (Data(#"{"did":"did:plc:abc","handle":"ann.test","displayName":"Ann","description":"Hello there","avatar":"https://cdn.bsky.app/a.jpg"}"#.utf8), 200, [:])
        }
        let accounts = AccountService(store: InMemorySecretStore(), bluesky: BlueskyAPI(transport: transport))
        let profile = try await loader(accounts).load(.bluesky(handle: "@Ann.Test"))
        XCTAssertEqual(profile.filter.blueskyActor, "did:plc:abc")
        XCTAssertEqual(profile.author.name, "Ann")
        XCTAssertEqual(profile.bio.first?.plainText, "Hello there")
        XCTAssertEqual(profile.webURL?.absoluteString, "https://bsky.app/profile/ann.test")
        XCTAssertTrue(transport.requests[0].url!.query!.contains("actor=ann.test"))
    }

    func testABadBlueskyHandleNeverMakesARequest() async {
        let transport = FakeTransport { _ in (Data(), 200, [:]) }
        let accounts = AccountService(store: InMemorySecretStore(), bluesky: BlueskyAPI(transport: transport))
        do {
            _ = try await loader(accounts).load(.bluesky(handle: "no dots"))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? ProfileError, .notFound)
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }
}
