import XCTest

@testable import RellmCore

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class NetworkWritesTests: XCTestCase {
    private let uri = "at://did:plc:me/app.bsky.feed.post/3k"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let mastodonSource = FeedSource(kind: .mastodon, host: "a.example")

    private func service(_ transport: FakeTransport) async -> AccountService {
        let accounts = AccountService(store: InMemorySecretStore(), mastodon: MastodonAPI(transport: transport), bluesky: BlueskyAPI(transport: transport))
        await accounts.update { book in
            book.mastodon.append(MastodonAccount(instanceHost: "a.example", username: "ann", accessToken: "tok", clientId: "cid"))
            book.bluesky.append(BlueskyAccount(did: "did:plc:me", handle: "me.example.com", pdsHost: "pds.example.com", accessJwt: "jwt", refreshJwt: "refresh"))
        }
        return accounts
    }

    private func answering(_ body: String) -> FakeTransport { FakeTransport { _ in (Data(body.utf8), 200, [:]) } }

    private func post(_ source: FeedSource, _ id: String, author: String, handle: String, editedAt: Date? = nil) -> FeedPost {
        var post = FeedPost(
            id: "\(source.id)/\(id)", sourceId: id, source: source,
            author: FeedAuthor(id: author, source: source, name: author, handle: handle, avatarURL: nil, profile: nil),
            createdAt: now.addingTimeInterval(-60), title: nil, content: [])
        post.editedAt = editedAt
        return post
    }

    private func body(_ request: URLRequest) -> String { String(decoding: request.httpBody ?? Data(), as: UTF8.self) }

    func testEditingIsOfferedOnlyWhereTheNetworkAllowsIt() async {
        let book = await service(answering("{}")).book
        XCTAssertEqual(book.networkEditAccountId(for: post(mastodonSource, "1", author: "9", handle: "@ann@a.example"), now: now), "mastodon:a.example:ann")
        XCTAssertNil(book.networkEditAccountId(for: post(mastodonSource, "1", author: "9", handle: "@bob@a.example"), now: now))
        let mine = post(.bluesky, uri, author: "did:plc:me", handle: "@me.example.com")
        XCTAssertNotNil(book.networkEditAccountId(for: mine, now: now))
        XCTAssertNil(book.networkEditAccountId(for: mine, now: now.addingTimeInterval(300)), "after five minutes")
        XCTAssertNil(book.networkEditAccountId(for: post(.bluesky, uri, author: "did:plc:me", handle: "@me.example.com", editedAt: now), now: now), "a second edit")
    }

    func testAMastodonReplyKeepsTheParentsVisibility() async throws {
        let transport = answering(#"{"id":"1","visibility":"private"}"#)
        let accounts = await service(transport)
        try await accounts.reply(to: post(mastodonSource, "1", author: "9", handle: "@bob@a.example"), text: "hi", accountId: "mastodon:a.example:ann")
        let sent = body(transport.requests.last!)
        XCTAssertTrue(sent.contains("visibility=private") && sent.contains("in_reply_to_id=1"), sent)
    }

    func testAMastodonEditKeepsItsAttachmentsAndRefusesAPoll() async throws {
        let transport = answering(#"{"id":"1","spoiler_text":"cw","sensitive":true,"media_attachments":[{"id":"5"}]}"#)
        let accounts = await service(transport)
        let mine = post(mastodonSource, "1", author: "9", handle: "@ann@a.example")
        try await accounts.editNetworkPost(mine, text: "new", accountId: "mastodon:a.example:ann")
        XCTAssertEqual(transport.requests.last!.httpMethod, "PUT")
        XCTAssertEqual(body(transport.requests.last!), "status=new&spoiler_text=cw&sensitive=true&media_ids%5B%5D=5")

        let polled = answering(#"{"id":"1","poll":{"id":"2"}}"#)
        let other = await service(polled)
        do {
            try await other.editNetworkPost(mine, text: "new", accountId: "mastodon:a.example:ann")
            XCTFail("a poll would be dropped")
        } catch { XCTAssertEqual(error as? NetworkWriteError, .hasPoll) }
        XCTAssertEqual(polled.requests.count, 1)
    }

    func testABlueskyEditKeepsTheRecordAndItsMention() async throws {
        let record = #"{"$type":"app.bsky.feed.post","text":"hi @bob","createdAt":"2027-01-15T07:59:00Z","langs":["en"],"embed":{"w":1000},"facets":[{"index":{"byteStart":3,"byteEnd":7},"features":[{"$type":"app.bsky.richtext.facet#mention","did":"did:plc:bob"}]}]}"#
        let transport = FakeTransport { request in
            switch request.url!.lastPathComponent {
            case "app.bsky.feed.getPosts": return (Data(#"{"posts":[{"cid":"c1","indexedAt":"2027-01-15T07:59:00Z"}]}"#.utf8), 200, [:])
            case "com.atproto.repo.getRecord": return (Data("{\"cid\":\"c1\",\"value\":\(record)}".utf8), 200, [:])
            default: return (Data("{}".utf8), 200, [:])
            }
        }
        let accounts = await service(transport)
        try await accounts.editNetworkPost(post(.bluesky, uri, author: "did:plc:me", handle: "@me.example.com"), text: "héllo @bob", accountId: "bluesky:did:plc:me", now: { [now] in now })
        let sent = try JSON.parse(transport.requests.last!.httpBody!)
        XCTAssertEqual(sent["swapRecord"]?.text, "c1")
        XCTAssertEqual(sent["record"]?["langs"]?[0]?.text, "en")
        XCTAssertEqual(sent["record"]?["embed"]?["w"]?.int, 1000)
        XCTAssertFalse(body(transport.requests.last!).contains("1000.0"), "no floats")
        XCTAssertEqual(sent["record"]?["facets"]?[0]?["index"]?["byteStart"]?.int, 7)
        XCTAssertEqual(sent["record"]?["facets"]?[0]?["index"]?["byteEnd"]?.int, 11)
    }

    func testALateBlueskyEditWritesNothing() async throws {
        let transport = answering(#"{"posts":[{"cid":"c1","indexedAt":"2020-01-01T00:00:00Z"}]}"#)
        let accounts = await service(transport)
        do {
            try await accounts.editNetworkPost(post(.bluesky, uri, author: "did:plc:me", handle: "@me.example.com"), text: "x", accountId: "bluesky:did:plc:me", now: { [now] in now })
            XCTFail("the window has passed")
        } catch { XCTAssertEqual(error as? NetworkWriteError, .editWindowClosed) }
        XCTAssertEqual(transport.requests.count, 1)
    }

    /// Bluesky still shows the version before an edit, or the window closes while the record is read.
    func testAStaleOrTooSlowBlueskyEditWritesNothing() async throws {
        let cases: [(cid: String, later: TimeInterval, expected: NetworkWriteError)] = [
            ("c2", 0, .alreadyEdited), ("c1", 5 * 60, .editWindowClosed),
        ]
        for test in cases {
            let transport = FakeTransport { request in
                if request.url!.lastPathComponent == "app.bsky.feed.getPosts" {
                    return (Data(#"{"posts":[{"cid":"c1","indexedAt":"2027-01-15T07:59:00Z"}]}"#.utf8), 200, [:])
                }
                return (Data("{\"cid\":\"\(test.cid)\",\"value\":{\"text\":\"a\"}}".utf8), 200, [:])
            }
            let accounts = await service(transport)
            // The first look at the clock is in time; `later` passes while the record is read.
            let clock = EditClock(start: now, later: test.later)
            do {
                try await accounts.editNetworkPost(post(.bluesky, uri, author: "did:plc:me", handle: "@me.example.com"), text: "x", accountId: "bluesky:did:plc:me", now: { clock.read() })
                XCTFail("nothing should be written")
            } catch { XCTAssertEqual(error as? NetworkWriteError, test.expected) }
            XCTAssertEqual(transport.requests.count, 2)
        }
    }

    func testLinksAndTagsBecomeFacetsAtByteOffsets() {
        let facets = BlueskyFacets.facets(for: "é (https://a.example/x). #tag #1\r\n#two")
        XCTAssertEqual(facets.count, 3)
        XCTAssertEqual(facets[0]["index"]?["byteStart"]?.int, 4)
        XCTAssertEqual(facets[0]["features"]?[0]?["uri"]?.text, "https://a.example/x")
        XCTAssertEqual(facets[2]["index"]?["byteStart"]?.int, "é (https://a.example/x). #tag #1\r\n".utf8.count)
    }
}

private final class EditClock: @unchecked Sendable {
    private var time: Date
    private let later: TimeInterval
    init(start: Date, later: TimeInterval) { (time, self.later) = (start, later) }
    func read() -> Date {
        defer { time = time.addingTimeInterval(later) }
        return time
    }
}
