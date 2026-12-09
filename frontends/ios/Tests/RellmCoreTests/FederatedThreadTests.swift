import XCTest

@testable import RellmCore

final class FederatedThreadTests: XCTestCase {
    private func json(_ text: String) throws -> JSON { try JSON.parse(Data(text.utf8)) }

    private func status(_ id: String, parent: String? = nil, text: String = "hi") -> String {
        """
        {"id":"\(id)","in_reply_to_id":\(parent.map { "\"\($0)\"" } ?? "null"),"created_at":"2026-01-01T00:00:00.000Z",
         "content":"<p>\(text)</p>","account":{"id":"a\(id)","username":"u\(id)","acct":"u\(id)","display_name":"User \(id)"}}
        """
    }

    func testAMastodonThreadHasTheStatusItsAncestorsAndAReplyTree() throws {
        let adapter = MastodonAdapter(instance: "m.example")
        let thread = try XCTUnwrap(adapter.thread(
            status: json(status("5", parent: "2")),
            ancestors: [json(status("1")), json(status("2", parent: "1"))],
            descendants: [
                json(status("6", parent: "5")), json(status("7", parent: "6")), json(status("8", parent: "5")),
                json(status("9", parent: "unknown")),
            ]))
        XCTAssertEqual(thread.post.sourceId, "5")
        XCTAssertEqual(thread.ancestors.map(\.sourceId), ["1", "2"])
        XCTAssertEqual(thread.replies.map(\.post.sourceId), ["6", "8"])
        XCTAssertEqual(thread.replies[0].replies.map(\.post.sourceId), ["7"])
        XCTAssertEqual(thread.replyTotal, 3, "a reply to something outside the conversation isn't guessed into it")
        XCTAssertEqual(thread.post.source, FeedSource(kind: .mastodon, host: "m.example"))
    }

    func testAMastodonThreadSurvivesAReplyLoop() throws {
        let adapter = MastodonAdapter(instance: "m.example")
        let thread = try XCTUnwrap(adapter.thread(
            status: json(status("1")), ancestors: [],
            descendants: [json(status("2", parent: "1")), json(status("3", parent: "2")), json(status("2", parent: "3"))]))
        XCTAssertEqual(thread.replyTotal, 2)
    }

    func testALongMastodonThreadIsTruncatedByDepthAndByCount() throws {
        let adapter = MastodonAdapter(instance: "m.example")
        // One endless chain: only the first `maxReplyDepth` levels are built.
        let chain = try (2...(MastodonAdapter.maxReplyDepth + 200)).map { try json(status("\($0)", parent: "\($0 - 1)")) }
        let deep = try XCTUnwrap(adapter.thread(status: json(status("1")), ancestors: [], descendants: chain))
        XCTAssertEqual(deep.replyTotal, MastodonAdapter.maxReplyDepth)
        XCTAssertTrue(deep.repliesTruncated, "a cut thread says so")
        // One very wide level: only `maxReplyNodes` replies are kept.
        let wide = try (0..<(MastodonAdapter.maxReplyNodes + 100)).map { try json(status("w\($0)", parent: "1")) }
        let broad = try XCTUnwrap(adapter.thread(status: json(status("1")), ancestors: [], descendants: wide))
        XCTAssertEqual(broad.replyTotal, MastodonAdapter.maxReplyNodes)
        XCTAssertTrue(broad.repliesTruncated)
        let whole = try XCTUnwrap(adapter.thread(status: json(status("1")), ancestors: [], descendants: [json(status("2", parent: "1"))]))
        XCTAssertFalse(whole.repliesTruncated)
    }

    func testTheNodeBudgetIsSpentLevelByLevelNotOnTheFirstBranchAlone() throws {
        let adapter = MastodonAdapter(instance: "m.example")
        // The first branch is a long chain; the second branch is one short reply that must still make it in.
        var items = [try json(status("a1", parent: "1")), try json(status("b1", parent: "1")), try json(status("b2", parent: "b1"))]
        for i in 2...(MastodonAdapter.maxReplyNodes + 50) { items.append(try json(status("a\(i)", parent: "a\(i - 1)"))) }
        let thread = try XCTUnwrap(adapter.thread(status: json(status("1")), ancestors: [], descendants: items))
        let second = try XCTUnwrap(thread.replies.first { $0.post.sourceId == "b1" })
        XCTAssertEqual(second.replies.map(\.post.sourceId), ["b2"])
    }

    private func node(_ rkey: String, parent: String? = nil, replies: [String] = []) -> String {
        """
        {"$type":"app.bsky.feed.defs#threadViewPost",
         "post":{"uri":"at://did:plc:x/app.bsky.feed.post/\(rkey)","author":{"did":"did:plc:x","handle":"x.example"},
                 "record":{"text":"post \(rkey)","createdAt":"2026-01-01T00:00:00Z"},"replyCount":0,"likeCount":0,"repostCount":0}
         \(parent.map { ",\"parent\":\($0)" } ?? ""),"replies":[\(replies.joined(separator: ","))]}
        """
    }

    func testABlueskyThreadHasItsParentChainOldestFirstAndNestedReplies() throws {
        let top = node("a")
        let middle = node("b", parent: top)
        let main = node("c", parent: middle, replies: [node("d", replies: [node("e")]), node("f")])
        let blocked = #"{"$type":"app.bsky.feed.defs#blockedPost","uri":"at://x"}"#
        let withBlocked = main.replacingOccurrences(of: "\"replies\":[", with: "\"replies\":[\(blocked),")
        let thread = try XCTUnwrap(BlueskyAdapter().thread(json("{\"thread\":\(withBlocked)}")))
        XCTAssertTrue(thread.post.sourceId.hasSuffix("/c"))
        XCTAssertEqual(thread.ancestors.map { String($0.sourceId.suffix(1)) }, ["a", "b"])
        XCTAssertEqual(thread.replies.map { String($0.post.sourceId.suffix(1)) }, ["d", "f"], "blocked posts are left out")
        XCTAssertEqual(thread.replies[0].replies.count, 1)
        XCTAssertEqual(thread.replyTotal, 3)
    }

    func testABlueskyThreadThatIsNotFoundIsNil() throws {
        XCTAssertNil(BlueskyAdapter().thread(try json(#"{"thread":{"$type":"app.bsky.feed.defs#notFoundPost","uri":"at://x"}}"#)))
    }
}
