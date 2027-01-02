import XCTest

@testable import RellmCore

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One Mastodon status or Bluesky post with its conversation, and when each read was asked for (the Android twin has the same cases).
final class FederatedPostLoaderTests: XCTestCase {
    private let mastodon = FeedSource(kind: .mastodon, host: "m.example")
    private let uri = "at://d/app.bsky.feed.post/1"

    private static func status(_ id: String) -> String { #"{"id":"\#(id)","account":{"username":"a"},"content":"\#(id)","favourited":false}"# }
    private static let thread = #"{"thread":{"post":{"uri":"at://d/app.bsky.feed.post/1","author":{"handle":"a.b"},"record":{"text":"one"},"viewer":{}}}}"#

    private func setup(signedIn: Bool = false) async -> (FakeTransport, FederatedPostLoader) {
        let thread = Self.thread
        let one = Self.status("1")
        let two = Self.status("2")
        let transport = FakeTransport { request in
            let path = request.url!.path
            let body: String
            if path.hasSuffix("/context") {
                body = #"{"ancestors":[\#(one)],"descendants":[]}"#
            } else if path.contains("/statuses/") {
                body = two
            } else {
                body = thread
            }
            return (Data(body.utf8), 200, [:])
        }
        let accounts = AccountService(
            store: InMemorySecretStore(), mastodon: MastodonAPI(transport: transport), bluesky: BlueskyAPI(transport: transport))
        if signedIn {
            await accounts.update {
                $0.mastodon = [MastodonAccount(instanceHost: "m.example", username: "a", accessToken: "t", clientId: "c")]
                $0.bluesky = [BlueskyAccount(did: "did:plc:a", handle: "a.bsky.social", pdsHost: "pds.bsky.network", accessJwt: "j", refreshJwt: "r")]
            }
        }
        return (transport, FederatedPostLoader(accounts: accounts))
    }

    func testAMastodonStatusComesWithItsContext() async throws {
        let (transport, loader) = await setup()
        let read = try await loader.load(source: mastodon, id: "2")
        XCTAssertEqual(read?.post.sourceId, "2")
        XCTAssertEqual(read?.ancestors.map(\.sourceId), ["1"])
        XCTAssertNil(transport.requests.first?.value(forHTTPHeaderField: "Authorization"))
        let (signedTransport, signedLoader) = await setup(signedIn: true)
        _ = try await signedLoader.load(source: mastodon, id: "2")
        XCTAssertEqual(signedTransport.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer t")
    }

    func testThePostAloneNeverAsksForTheConversation() async throws {
        let (transport, loader) = await setup()
        let post = try await loader.post(source: mastodon, id: "2")
        XCTAssertEqual(post?.sourceId, "2")
        XCTAssertFalse(transport.requests.contains { $0.url!.path.hasSuffix("/context") })
        let bluesky = try await loader.post(source: .bluesky, id: uri)
        XCTAssertNotNil(bluesky)
        XCTAssertTrue(transport.requests.last!.url!.query!.contains("depth=0"))
        XCTAssertEqual(transport.requests.last!.url!.host, "public.api.bsky.app")
        let (signedTransport, signedLoader) = await setup(signedIn: true)
        let read = try await signedLoader.load(source: .bluesky, id: uri)
        XCTAssertNotNil(read)
        XCTAssertEqual(signedTransport.requests.last!.url!.host, "pds.bsky.network")
    }

    func testARellmPostIsNotReadHere() async throws {
        let (transport, loader) = await setup()
        let rellm = FeedSource(kind: .rellm, host: "rellm.org")
        let read = try await loader.load(source: rellm, id: "1")
        let post = try await loader.post(source: rellm, id: "1")
        XCTAssertNil(read)
        XCTAssertNil(post)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    /// A star made while a read is on its way must count as newer than what the read says.
    func testAPostSaysWhenItWasAskedForNotWhenTheAnswerArrived() async throws {
        let answered = Answered()
        let two = Self.status("2")
        let transport = FakeTransport { _ in
            Thread.sleep(forTimeInterval: 0.05)
            answered.at = Date()
            return (Data(two.utf8), 200, [:])
        }
        let accounts = AccountService(store: InMemorySecretStore(), mastodon: MastodonAPI(transport: transport))
        await accounts.update { $0.mastodon = [MastodonAccount(instanceHost: "m.example", username: "a", accessToken: "t", clientId: "c")] }
        let post = try await FederatedPostLoader(accounts: accounts).post(source: mastodon, id: "2")
        XCTAssertLessThan(post!.viewerStar!.readAt, try XCTUnwrap(answered.at))
    }

    /// A captive portal's page, served with a 200, is a failed read rather than an empty conversation.
    func testAnHtmlPageIsNotAStatus() async throws {
        let transport = FakeTransport { _ in (Data("<html>Sign in to the Wi-Fi</html>".utf8), 200, [:]) }
        let accounts = AccountService(store: InMemorySecretStore(), mastodon: MastodonAPI(transport: transport))
        do {
            _ = try await FederatedPostLoader(accounts: accounts).post(source: mastodon, id: "2")
            XCTFail("expected a failure")
        } catch {}
    }

    private final class Answered: @unchecked Sendable { var at: Date? }
}
