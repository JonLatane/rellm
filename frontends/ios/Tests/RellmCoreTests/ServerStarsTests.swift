import XCTest

@testable import RellmCore

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private func federatedPost(_ source: FeedSource, id: String, permalink: String? = nil) -> FeedPost {
    FeedPost(
        id: "\(source.id)/\(id)", sourceId: id, source: source,
        author: FeedAuthor(id: "u", source: source, name: "u", handle: "@u", avatarURL: nil, profile: nil),
        createdAt: Date(timeIntervalSince1970: 1), title: nil, content: [], permalink: permalink.flatMap(URL.init(string:)))
}

final class MastodonServerStarTests: XCTestCase {
    private func book(_ transport: FakeTransport, instances: [String]) async -> AccountService {
        let accounts = AccountService(store: InMemorySecretStore(), mastodon: MastodonAPI(transport: transport))
        await accounts.update { book in
            for instance in instances {
                book.mastodon.append(
                    MastodonAccount(instanceHost: instance, username: "ann", accessToken: "tok-\(instance)", clientId: "cid"))
            }
        }
        return accounts
    }

    func testAPostOnTheAccountsOwnInstanceIsFavouritedByItsId() async throws {
        let transport = FakeTransport { _ in (Data(#"{"id":"109","favourites_count":5}"#.utf8), 200, [:]) }
        let accounts = await book(transport, instances: ["a.example"])
        let post = federatedPost(FeedSource(kind: .mastodon, host: "a.example"), id: "109")
        let accountId = await accounts.book.serverStarAccountId(for: post.source)
        XCTAssertEqual(accountId, "mastodon:a.example:ann")

        let result = try await accounts.setServerStar(true, post: post, accountId: accountId!)
        XCTAssertEqual(result, .mastodon(count: 5))
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(transport.requests[0].httpMethod, "POST")
        XCTAssertEqual(transport.requests[0].url?.absoluteString, "https://a.example/api/v1/statuses/109/favourite")
        XCTAssertEqual(transport.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer tok-a.example")

        _ = try await accounts.setServerStar(false, post: post, accountId: accountId!)
        XCTAssertEqual(transport.requests[1].url?.path, "/api/v1/statuses/109/unfavourite")
    }

    func testAnAccountOnThePostsInstanceIsPreferred() async {
        let accounts = await book(FakeTransport { _ in (Data("{}".utf8), 200, [:]) }, instances: ["a.example", "b.example"])
        let book = await accounts.book
        XCTAssertEqual(book.serverStarAccountId(for: FeedSource(kind: .mastodon, host: "B.example")), "mastodon:b.example:ann")
        XCTAssertEqual(book.serverStarAccountId(for: FeedSource(kind: .mastodon, host: "c.example")), "mastodon:a.example:ann", "else the first")
        XCTAssertNil(book.serverStarAccountId(for: FeedSource(kind: .rellm, host: "a.example")))
    }

    func testAPostSeenThroughAnotherInstanceIsLookedUpOnTheAccountsOwn() async throws {
        let transport = FakeTransport { request in
            switch (request.url!.host!, request.url!.path) {
            case ("origin.example", "/api/v1/statuses/77"):
                return (Data(#"{"id":"77","uri":"https://origin.example/users/bob/statuses/77"}"#.utf8), 200, [:])
            case ("a.example", "/api/v2/search"):
                return (Data(#"{"statuses":[{"id":"9001"}]}"#.utf8), 200, [:])
            case ("a.example", "/api/v1/statuses/9001/favourite"):
                return (Data(#"{"id":"9001","favourites_count":2}"#.utf8), 200, [:])
            default: return (Data("{}".utf8), 404, [:])
            }
        }
        let accounts = await book(transport, instances: ["a.example"])
        let post = federatedPost(FeedSource(kind: .mastodon, host: "origin.example"), id: "77")
        let result = try await accounts.setServerStar(true, post: post, accountId: "mastodon:a.example:ann")
        XCTAssertEqual(result, .mastodon(count: 2))

        let search = try XCTUnwrap(transport.requests.first { $0.url?.path == "/api/v2/search" })
        let query = try XCTUnwrap(URLComponents(url: search.url!, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.first { $0.name == "q" }?.value, "https://origin.example/users/bob/statuses/77")
        XCTAssertEqual(query.first { $0.name == "resolve" }?.value, "true")
        XCTAssertEqual(search.value(forHTTPHeaderField: "Authorization"), "Bearer tok-a.example", "the account's own token")
        let origin = try XCTUnwrap(transport.requests.first { $0.url?.host == "origin.example" })
        XCTAssertNil(origin.value(forHTTPHeaderField: "Authorization"), "the account's token is never sent to another instance")
    }

    func testAStatusTheInstanceCannotFindIsAnErrorNotAFavouriteOfSomethingElse() async throws {
        let transport = FakeTransport { request in
            request.url!.path == "/api/v2/search" ? (Data(#"{"statuses":[]}"#.utf8), 200, [:]) : (Data("{}".utf8), 404, [:])
        }
        let accounts = await book(transport, instances: ["a.example"])
        let post = federatedPost(
            FeedSource(kind: .mastodon, host: "origin.example"), id: "77", permalink: "https://origin.example/@bob/77")
        do {
            _ = try await accounts.setServerStar(true, post: post, accountId: "mastodon:a.example:ann")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? MastodonError, .http(404))
        }
        XCTAssertFalse(transport.requests.contains { $0.url?.path.hasSuffix("/favourite") == true })
        let search = try XCTUnwrap(transport.requests.first { $0.url?.path == "/api/v2/search" })
        XCTAssertTrue(search.url!.absoluteString.contains("origin.example"), "the web address stands in for an unreadable uri")
    }
}

final class BlueskyServerStarTests: XCTestCase {
    private let post = federatedPost(FeedSource(kind: .bluesky, host: "bsky.app"), id: "at://did:plc:bob/app.bsky.feed.post/3k")

    private func setup(viewerLike: String?, _ log: Log, recordMissing: Bool = false, missingKeys: Set<String> = [], otherPostKeys: Set<String> = [], racedKeys: [String: Bool] = [:], cidlessKeys: Set<String> = []) async -> AccountService {
        let transport = FakeTransport { request in
            let path = request.url!.path
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            log.add(path, body)
            switch path {
            case "/xrpc/app.bsky.feed.getPosts":
                let like = viewerLike.map { #","viewer":{"like":"\#($0)"}"# } ?? ""
                return (Data(#"{"posts":[{"cid":"bafy1"\#(like)}]}"#.utf8), 200, [:])
            case "/xrpc/com.atproto.repo.getRecord":
                let query = request.url?.query ?? ""
                let gone = recordMissing || missingKeys.contains { query.hasSuffix("rkey=\($0)") || query.contains("rkey=\($0)&") }
                let elsewhere = otherPostKeys.contains { query.hasSuffix("rkey=\($0)") || query.contains("rkey=\($0)&") }
                // A key another client replaced after it was first read now answers with a new version (of the same post, or not).
                let key = racedKeys.keys.first { query.hasSuffix("rkey=\($0)") || query.contains("rkey=\($0)&") }
                let replaced = key.map { log.hasReplaced($0) } ?? false
                let otherNow = replaced && racedKeys[key!] == false
                let subject = elsewhere || otherNow ? "at://did:plc:carol/app.bsky.feed.post/other" : "at://did:plc:bob/app.bsky.feed.post/3k"
                let cid = replaced ? "cid-new" : "cid-old"
                let cidless = cidlessKeys.contains { query.hasSuffix("rkey=\($0)") || query.contains("rkey=\($0)&") }
                let cidField = cidless ? "" : #""cid":"\#(cid)","#
                return gone ? (Data(#"{"error":"RecordNotFound"}"#.utf8), 400, [:])
                    : (Data(#"{\#(cidField)"value":{"subject":{"uri":"\#(subject)"}}}"#.utf8), 200, [:])
            case "/xrpc/com.atproto.repo.deleteRecord":
                // A delete that names the old version of a raced key fails once -- the key was replaced meanwhile.
                if let rkey = body?["rkey"] as? String, racedKeys[rkey] != nil, !log.hasReplaced(rkey) {
                    log.markReplaced(rkey)
                    return (Data(#"{"error":"InvalidSwap"}"#.utf8), 400, [:])
                }
                return (Data("{}".utf8), 200, [:])
            case "/xrpc/com.atproto.repo.createRecord":
                return (Data(#"{"uri":"at://did:plc:abc/app.bsky.feed.like/NEW","cid":"c"}"#.utf8), 200, [:])
            default: return (Data("{}".utf8), 200, [:])
            }
        }
        let accounts = AccountService(store: InMemorySecretStore(), bluesky: BlueskyAPI(transport: transport))
        await accounts.update {
            $0.bluesky.append(BlueskyAccount(did: "did:plc:abc", handle: "a.test", pdsHost: "pds.example.com", accessJwt: "jwt", refreshJwt: "r"))
        }
        return accounts
    }

    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [(String, [String: Any]?)] = []
        private var replaced: Set<String> = []
        func add(_ path: String, _ body: [String: Any]?) { lock.withLock { entries.append((path, body)) } }
        func hasReplaced(_ key: String) -> Bool { lock.withLock { replaced.contains(key) } }
        func markReplaced(_ key: String) { lock.withLock { _ = replaced.insert(key) } }
        func bodies(of path: String) -> [[String: Any]] { lock.withLock { entries.filter { $0.0 == path }.compactMap(\.1) } }
        var paths: [String] { lock.withLock { entries.map(\.0) } }
        func body(of path: String) -> [String: Any]? { lock.withLock { entries.first { $0.0 == path }?.1 ?? nil } }
    }

    func testLikingCreatesALikeRecordNamingThePostAndItsCid() async throws {
        let log = Log()
        let accounts = await setup(viewerLike: nil, log)
        let result = try await accounts.setServerStar(true, post: post, accountId: "bluesky:did:plc:abc")
        XCTAssertEqual(result, .blueskyLiked(likeURI: "at://did:plc:abc/app.bsky.feed.like/NEW"))
        XCTAssertEqual(log.paths, ["/xrpc/app.bsky.feed.getPosts", "/xrpc/com.atproto.repo.createRecord"])
        let body = try XCTUnwrap(log.body(of: "/xrpc/com.atproto.repo.createRecord"))
        XCTAssertEqual(body["repo"] as? String, "did:plc:abc")
        XCTAssertEqual(body["collection"] as? String, "app.bsky.feed.like")
        let record = try XCTUnwrap(body["record"] as? [String: Any])
        XCTAssertEqual(record["subject"] as? [String: String], ["uri": post.sourceId, "cid": "bafy1"])
    }

    func testUnlikingDeletesTheViewersLikeByItsKey() async throws {
        let log = Log()
        let accounts = await setup(viewerLike: "at://did:plc:abc/app.bsky.feed.like/OLD", log)
        let result = try await accounts.setServerStar(false, post: post, accountId: "bluesky:did:plc:abc")
        XCTAssertEqual(result, .blueskyUnliked)
        let body = try XCTUnwrap(log.body(of: "/xrpc/com.atproto.repo.deleteRecord"))
        XCTAssertEqual(body["rkey"] as? String, "OLD")
        XCTAssertEqual(body["collection"] as? String, "app.bsky.feed.like")
    }

    func testALikeThatIsGoneIsLikedAgainWhateverTheAppViewRemembers() async throws {
        // The AppView still shows a like the account removed (it lags), and the PDS says the record is gone: liking creates a new one.
        let log = Log()
        let accounts = await setup(viewerLike: "at://did:plc:abc/app.bsky.feed.like/STALE", log, recordMissing: true)
        let result = try await accounts.setServerStar(true, post: post, accountId: "bluesky:did:plc:abc")
        XCTAssertEqual(result, .blueskyLiked(likeURI: "at://did:plc:abc/app.bsky.feed.like/NEW"))
        XCTAssertEqual(log.paths, ["/xrpc/app.bsky.feed.getPosts", "/xrpc/com.atproto.repo.getRecord", "/xrpc/com.atproto.repo.createRecord"])
        // A like that is still there is left alone (checked against the PDS, not trusted).
        let kept = Log()
        let other = await setup(viewerLike: "at://did:plc:abc/app.bsky.feed.like/LIVE", kept)
        let same = try await other.setServerStar(true, post: post, accountId: "bluesky:did:plc:abc")
        XCTAssertEqual(same, .unchanged)
        XCTAssertFalse(kept.paths.contains("/xrpc/com.atproto.repo.createRecord"))
    }

    func testALikeTheAppViewHasNotSeenYetIsStillRemovedAndAnExistingOneIsNotDoubled() async throws {
        let log = Log()
        let accounts = await setup(viewerLike: nil, log)
        let known = "at://did:plc:abc/app.bsky.feed.like/JUSTNOW"
        let removed = try await accounts.setServerStar(false, post: post, accountId: "bluesky:did:plc:abc", knownLike: known)
        XCTAssertEqual(removed, .blueskyUnliked)
        XCTAssertEqual(log.body(of: "/xrpc/com.atproto.repo.deleteRecord")?["rkey"] as? String, "JUSTNOW")

        let again = try await accounts.setServerStar(true, post: post, accountId: "bluesky:did:plc:abc", knownLike: known)
        XCTAssertEqual(again, .unchanged, "already liked: no second like record")
        let nothing = try await accounts.setServerStar(false, post: post, accountId: "bluesky:did:plc:abc")
        XCTAssertEqual(nothing, .unchanged, "no like to remove")
        XCTAssertEqual(log.paths.filter { $0.hasSuffix("createRecord") }.count, 0)
    }

    func testALikeAnotherClientRemovedAndReAddedIsFoundWhicheverRecordTheAppRemembers() async throws {
        // The remembered record is gone; the AppView reports the replacement. Unliking removes the replacement, and liking leaves it be.
        let remembered = "at://did:plc:abc/app.bsky.feed.like/OLD"
        let replacement = "at://did:plc:abc/app.bsky.feed.like/REPLACED"
        let log = Log()
        let accounts = await setup(viewerLike: replacement, log, missingKeys: ["OLD"])
        let removed = try await accounts.setServerStar(false, post: post, accountId: "bluesky:did:plc:abc", knownLike: remembered)
        XCTAssertEqual(removed, .blueskyUnliked)
        XCTAssertEqual(log.body(of: "/xrpc/com.atproto.repo.deleteRecord")?["rkey"] as? String, "REPLACED")

        let kept = Log()
        let other = await setup(viewerLike: replacement, kept, missingKeys: ["OLD"])
        let liked = try await other.setServerStar(true, post: post, accountId: "bluesky:did:plc:abc", knownLike: remembered)
        XCTAssertEqual(liked, .unchanged, "the live replacement already is the like: no duplicate")
        XCTAssertFalse(kept.paths.contains("/xrpc/com.atproto.repo.createRecord"))
    }

    func testAKeyThatNowLikesAnotherPostIsNeverDeleted() async throws {
        let remembered = "at://did:plc:abc/app.bsky.feed.like/REUSED"
        let real = "at://did:plc:abc/app.bsky.feed.like/REAL"
        let log = Log()
        let accounts = await setup(viewerLike: real, log, otherPostKeys: ["REUSED"])
        let removed = try await accounts.setServerStar(false, post: post, accountId: "bluesky:did:plc:abc", knownLike: remembered)
        XCTAssertEqual(removed, .blueskyUnliked)
        let deleted = log.paths.enumerated().filter { $0.element == "/xrpc/com.atproto.repo.deleteRecord" }.count
        XCTAssertEqual(deleted, 1)
        XCTAssertEqual(log.body(of: "/xrpc/com.atproto.repo.deleteRecord")?["rkey"] as? String, "REAL")
    }

    func testADeleteNamesTheVersionThatWasCheckedAndNeverRemovesAReplacementOfAnotherPost() async throws {
        let key = "at://did:plc:abc/app.bsky.feed.like/RACED"
        // The key is replaced by a like of another post between the check and the delete: nothing more is deleted.
        let log = Log()
        let accounts = await setup(viewerLike: key, log, racedKeys: ["RACED": false])
        let removed = try await accounts.setServerStar(false, post: post, accountId: "bluesky:did:plc:abc")
        XCTAssertEqual(removed, .blueskyUnliked)
        let attempts = log.bodies(of: "/xrpc/com.atproto.repo.deleteRecord")
        XCTAssertEqual(attempts.count, 1, "no unconditional retry against a record that now likes another post")
        XCTAssertEqual(attempts.first?["swapRecord"] as? String, "cid-old")

        // Replaced by a new like of the same post: read again, and that version is the one deleted.
        let again = Log()
        let other = await setup(viewerLike: key, again, racedKeys: ["RACED": true])
        _ = try await other.setServerStar(false, post: post, accountId: "bluesky:did:plc:abc")
        let tries = again.bodies(of: "/xrpc/com.atproto.repo.deleteRecord")
        XCTAssertEqual(tries.compactMap { $0["swapRecord"] as? String }, ["cid-old", "cid-new"])
    }

    func testARecordWhoseVersionCannotBeNamedIsNeverDeletedAndFailsTheUnlikeBeforeAnyDelete() async throws {
        let log = Log()
        let first = "at://did:plc:abc/app.bsky.feed.like/ONE"
        let second = "at://did:plc:abc/app.bsky.feed.like/TWO"
        let accounts = await setup(viewerLike: first, log, cidlessKeys: ["TWO"])
        do {
            _ = try await accounts.setServerStar(false, post: post, accountId: "bluesky:did:plc:abc", knownLike: second)
            XCTFail("an unlike that would need an unconditional delete must fail")
        } catch {}
        XCTAssertTrue(log.bodies(of: "/xrpc/com.atproto.repo.deleteRecord").isEmpty, "not even the record that had a version is deleted first")

        // After InvalidSwap, a record that still likes the post but has lost its version is not deleted either.
        let raced = Log()
        let other = await setup(viewerLike: first, raced, racedKeys: ["ONE": true], cidlessKeys: ["ONE"])
        _ = try? await other.setServerStar(false, post: post, accountId: "bluesky:did:plc:abc")
        XCTAssertTrue(raced.bodies(of: "/xrpc/com.atproto.repo.deleteRecord").isEmpty)
    }
}
