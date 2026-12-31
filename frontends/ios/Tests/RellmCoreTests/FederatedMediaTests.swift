import XCTest

@testable import RellmCore

final class FederatedMediaTests: XCTestCase {
    private let instance = FeedSource(kind: .mastodon, host: "m.example")

    private func post(_ id: String, _ media: [FeedMedia], sensitive: Bool = false, text: String = "Hello  there") -> FeedPost {
        FeedPost(
            id: "\(instance.id)/\(id)", sourceId: id, source: instance,
            author: FeedAuthor(id: "7", source: instance, name: "Ann :cat:", handle: "@ann@m.example", emoji: ["cat": "https://m.example/cat.png"]),
            createdAt: Date(timeIntervalSince1970: 100), title: nil, content: [.paragraph([.text(text, [])])], sensitive: sensitive, media: media)
    }

    private func media(_ kind: FeedMediaKind, _ name: String, alt: String = "", looping: Bool = false) -> FeedMedia {
        FeedMedia(kind: kind, url: URL(string: "https://files.example/\(name)")!, alt: alt, isLooping: looping)
    }

    // MARK: Sources

    private func book() -> AccountBook {
        var book = AccountBook()
        book.mastodon = [MastodonAccount(instanceHost: "m.example", username: "ann", accessToken: "t", clientId: "c")]
        book.browsedMastodon = ["n.example", "m.example"]
        book.browsedBluesky = "public.api.bsky.app"
        return book
    }

    func testVideoAndImagesReadEveryNetworkAndAudioOnlyMastodon() {
        func hosts(_ kind: MediaKind?) -> [String] { FeedLoader.mediaSources(book: book(), mainHost: "rellm.org", kind: kind).map(\.id) }
        XCTAssertEqual(hosts(.video), ["mastodon:m.example", "mastodon:n.example", "bluesky:bsky.app"])
        XCTAssertEqual(hosts(.audio), ["mastodon:m.example", "mastodon:n.example"])
        XCTAssertEqual(hosts(.image), hosts(.video))
        XCTAssertEqual(hosts(nil), [])
    }

    func testASourceSwitchedOffIsNotRead() {
        var book = book()
        book.setPaused(true, instance)
        book.setPaused(true, .bluesky)
        XCTAssertEqual(FeedLoader.mediaSources(book: book, mainHost: "rellm.org", kind: .video).map(\.id), ["mastodon:n.example"])
    }

    // MARK: Items

    func testItemsAreThePostsOwnAttachmentsOfTheKind() {
        let posts = [
            post("1", [media(.image, "a.png"), media(.video, "b.mp4", alt: "A boat"), media(.video, "c.mp4", looping: true)]),
            post("2", [media(.video, "d.mp4")], sensitive: true),
            post("3", [media(.audio, "e.mp3")]),
        ]
        let videos = FederatedMedia.items(in: posts, kind: .video)
        XCTAssertEqual(videos.map(\.title), ["A boat", "Hello there"], "its description, else the post's text; nothing sensitive")
        XCTAssertEqual(videos.map(\.postId), ["1", "1"])
        XCTAssertEqual(videos[0].authorName, "Ann")
        XCTAssertEqual(videos[0].author?.id, "7")
        XCTAssertEqual(videos[0].createdAt, Date(timeIntervalSince1970: 100))
        XCTAssertTrue(videos.allSatisfy { $0.isExternal && PlaybackQueue.accepts($0) }, "a GIF is a video like any other here")
        XCTAssertEqual(FederatedMedia.items(in: posts, kind: .audio).map(\.postId), ["3"])
        XCTAssertEqual(FederatedMedia.items(in: posts, kind: .image).map(\.viewURL?.lastPathComponent), ["a.png"])
    }

    func testALongTextIsCutAndNoTextLeavesItUntitled() {
        XCTAssertEqual(FederatedMedia.title(of: post("1", [], text: String(repeating: "a", count: 95))), String(repeating: "a", count: 90) + "…")
        XCTAssertEqual(FederatedMedia.items(in: [post("1", [media(.video, "a.mp4")], text: " ")], kind: .video).first?.title, "Untitled video")
        var warned = post("1", [])
        warned.contentWarning = "Spoilers"
        XCTAssertEqual(FederatedMedia.title(of: warned), "Spoilers")
    }

    func testAHashtagIsTheFirstWord() {
        XCTAssertEqual(FederatedMedia.hashtag("  #hip-hop beats"), "hiphop")
        XCTAssertEqual(FederatedMedia.hashtag("猫_1"), "猫_1")
        XCTAssertNil(FederatedMedia.hashtag("!!! x"))
        XCTAssertNil(FederatedMedia.hashtag(""))
    }

    // MARK: Reading on

    private func page(_ videos: Int, at index: Int, next: String?) -> FeedLoader.Page {
        FeedLoader.Page(posts: [post("p\(index)", (0..<videos).map { media(.video, "\(index)-\($0).mp4") })], next: next)
    }

    func testItReadsOnUntilThereIsEnough() async throws {
        var asked: [String?] = []
        let result = try await FederatedMedia.collect(kind: .video, from: "start") { cursor in
            asked.append(cursor)
            return self.page(5, at: asked.count, next: "c\(asked.count)")
        }
        XCTAssertEqual(asked, ["start", "c1", "c2"])
        XCTAssertEqual(result.items.count, 15)
        XCTAssertEqual(result.next, "c3")
    }

    func testItStopsAtTheEndAfterEnoughPagesAndWhenTimeIsUp() async throws {
        let ended = try await FederatedMedia.collect(kind: .video, from: nil) { _ in self.page(1, at: 1, next: nil) }
        XCTAssertEqual(ended.items.count, 1)
        XCTAssertNil(ended.next)

        var asked = 0
        let sparse = try await FederatedMedia.collect(kind: .video, from: nil) { _ in asked += 1; return self.page(0, at: asked, next: "c\(asked)") }
        XCTAssertEqual(asked, FederatedMedia.maxPages)
        XCTAssertEqual(sparse.next, "c5", "nothing found is no end: the next load goes on from there")

        asked = 0
        var clock = Date(timeIntervalSince1970: 0)
        _ = try await FederatedMedia.collect(kind: .video, from: nil, now: { clock }) { _ in
            asked += 1
            clock += 6
            return self.page(0, at: asked, next: "c")
        }
        XCTAssertEqual(asked, 2)
    }

    func testAFailureKeepsWhatWasFoundAndAsksForThatPageAgain() async throws {
        var asked = 0
        let result = try await FederatedMedia.collect(kind: .video, from: nil) { _ in
            asked += 1
            if asked == 2 { throw MastodonError.http(500) }
            return self.page(1, at: asked, next: "c\(asked)")
        }
        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.next, "c1")
        do {
            _ = try await FederatedMedia.collect(kind: .video, from: nil) { _ in throw MastodonError.http(500) }
            XCTFail("nothing found is a failure")
        } catch {}
    }

    // MARK: Requests

    private func loader(_ accounts: AccountService) -> FeedLoader {
        FeedLoader(accounts: accounts, rpc: RellmRPC(transport: FakeTransport { _ in (Data(), 500, [:]) }), mainHost: "rellm.org")
    }

    func testMastodonIsAskedForPostsWithMediaOrAHashtag() async throws {
        let body = #"[{"id":"9","created_at":"2026-03-01T00:00:00Z","account":{"id":"1","username":"a"},"content":"<p>x</p>","media_attachments":[{"id":"5","type":"audio","url":"https://m.example/a.mp3"}]}]"#
        let transport = FakeTransport { ($0.url!.query!.contains("max_id") ? Data("[]".utf8) : Data(body.utf8), 200, [:]) }
        let accounts = AccountService(store: InMemorySecretStore(), mastodon: MastodonAPI(transport: transport))
        let found = try await loader(accounts).mediaPage(source: instance, kind: .audio, cursor: nil, search: "")
        XCTAssertEqual(found.items.map(\.title), ["x"])
        XCTAssertNil(found.next, "the empty page after it is the end")
        XCTAssertEqual(transport.requests[0].url?.path, "/api/v1/timelines/public")
        XCTAssertEqual(transport.requests[0].url?.query, "limit=40&local=true&only_media=true")
        XCTAssertNil(transport.requests[0].value(forHTTPHeaderField: "Authorization"))

        _ = try await loader(accounts).mediaPage(source: instance, kind: .audio, cursor: "20", search: "jazz trio")
        XCTAssertEqual(transport.requests[2].url?.path, "/api/v1/timelines/tag/jazz")
        XCTAssertEqual(transport.requests[2].url?.query, "limit=40&only_media=true&max_id=20")

        let none = try await loader(accounts).mediaPage(source: instance, kind: .audio, cursor: nil, search: "!!!")
        XCTAssertTrue(none.items.isEmpty)
        XCTAssertEqual(transport.requests.count, 3)
    }

    func testBlueskyReadsWhatsHotOrSearches() async throws {
        let transport = FakeTransport { _ in (Data(#"{"feed":[],"posts":[]}"#.utf8), 200, [:]) }
        let accounts = AccountService(store: InMemorySecretStore(), bluesky: BlueskyAPI(transport: transport))
        _ = try await loader(accounts).mediaPage(source: .bluesky, kind: .video, cursor: nil, search: " ")
        XCTAssertEqual(transport.requests[0].url?.path, "/xrpc/app.bsky.feed.getFeed")
        _ = try await loader(accounts).mediaPage(source: .bluesky, kind: .video, cursor: nil, search: "boats")
        XCTAssertEqual(transport.requests[1].url?.path, "/xrpc/app.bsky.feed.searchPosts")
        XCTAssertTrue(transport.requests[1].url!.query!.contains("sort=top"))
    }

    // MARK: The merged list

    func testTheListKeepsEachSourcesCursorAndShowsAFileOnce() {
        let other = FeedSource(kind: .mastodon, host: "n.example")
        let video = FederatedMedia.items(in: [post("1", [media(.video, "a.mp4")])], kind: .video)
        var state = MediaFeedState()
        state.reset(sources: [instance, other])
        state.record(video + video, next: "c1", for: instance)
        state.record(video, next: nil, for: other)
        XCTAssertEqual(state.items.count, 1)
        XCTAssertEqual(state.cursor(for: instance), "c1")
        XCTAssertEqual(state.pending, [instance])
        state.resync(sources: [instance, other], resetting: [instance])
        XCTAssertNil(state.cursor(for: instance))
    }

    func testTheBarCountsAndHidesMedia() {
        let video = FederatedMedia.items(in: [post("1", [media(.video, "a.mp4")])], kind: .video)[0]
        var bar = Countabilibar()
        let chips = bar.counts(for: [video].compactMap(CountedMedia.init), sources: [instance])
        XCTAssertEqual(chips.first?.spoken(noun: "items"), "1 video")
        bar.toggle(video.author!)
        XCTAssertTrue(bar.isHidden(video))
        bar.showAll()
        var unnamed = video
        unnamed.author = nil
        XCTAssertFalse(bar.isHidden(unnamed))
        bar.toggle(instance)
        XCTAssertTrue(bar.isHidden(unnamed))
    }
}
