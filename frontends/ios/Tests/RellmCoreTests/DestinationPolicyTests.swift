import XCTest

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@testable import RellmCore

final class DestinationPolicyTests: XCTestCase {
    func testPublicNamesArePublic() {
        for host in ["rellm.org", "Backend.Rellm.org:27707", "a.example", "social.example.co.uk", "xn--bcher-kva.example", "rellm.org."] {
            XCTAssertTrue(DestinationPolicy.isPublic(host), host)
        }
    }

    func testLocalPrivateAndNonNamesAreNot() {
        let refused = [
            "localhost", "localhost:8000", "api.localhost", "printer.local", "nas.lan", "router.home", "x.internal", "wiki.corp",
            "host.home.arpa", "intranet", "myserver",
            "127.0.0.1", "10.0.0.5", "192.168.1.1", "172.16.0.9", "169.254.169.254", "100.64.0.1", "0.0.0.0", "8.8.8.8:443",
            "2130706433", "0x7f.0x0.0x0.0x1", "0x7f000001.1", "017700000001.0",
            "[::1]", "::1", "[fd00::1]:443", "", " ", "a..b", ".rellm.org",
        ]
        for host in refused { XCTAssertFalse(DestinationPolicy.isPublic(host), host) }
    }

    func testAServerTheReaderTrustsIsAllowedAtThatPortOnly() {
        XCTAssertFalse(DestinationPolicy.allows("192.168.1.5:8000", trusted: ["rellm.org"]))
        XCTAssertTrue(DestinationPolicy.allows("192.168.1.5:8000", trusted: ["rellm.org", "192.168.1.5:8000"]))
        XCTAssertFalse(DestinationPolicy.allows("192.168.1.5:9000", trusted: ["192.168.1.5:8000"]), "another port of the same machine is another service")
        XCTAssertFalse(DestinationPolicy.allows("192.168.1.5", trusted: ["192.168.1.5:8000"]))
        XCTAssertTrue(DestinationPolicy.allows("192.168.1.5:443", trusted: ["192.168.1.5"]), "no port means 443")
        XCTAssertTrue(DestinationPolicy.allows("LOCALHOST", trusted: ["localhost"]), "names compare case-insensitively")
        XCTAssertTrue(DestinationPolicy.allows("rellm.org", trusted: [String]()))
    }

    func testARedirectMayNotLeadToAPrivateAddressUnlessItStaysOnTheSameHostAndPort() {
        XCTAssertTrue(DestinationPolicy.allowsRedirect(from: "rellm.org:443", to: "www.rellm.org:443"))
        XCTAssertFalse(DestinationPolicy.allowsRedirect(from: "rellm.org:443", to: "169.254.169.254:443"))
        XCTAssertFalse(DestinationPolicy.allowsRedirect(from: "rellm.org:443", to: "localhost:443"))
        XCTAssertTrue(DestinationPolicy.allowsRedirect(from: "localhost:8000", to: "LOCALHOST:8000"), "a development server stays where it is")
        XCTAssertFalse(DestinationPolicy.allowsRedirect(from: "localhost:8000", to: "localhost:22"), "not another port")
        XCTAssertFalse(DestinationPolicy.allowsRedirect(from: "", to: "localhost:8000"), "an unknown origin fails closed")
        // private -> public -> back to the private host: the second hop is issued by the public server, so it inherits nothing.
        XCTAssertFalse(DestinationPolicy.allowsRedirect(from: "public.example:443", to: "localhost:8000"))
    }

    func testAPublicServerCannotPointTheAppAtAPrivateBackend() async {
        for named in ["169.254.169.254", "localhost:27707", "router.local", "10.0.0.2:443"] {
            let transport = FakeTransport { _ in (Data(named.utf8), 200, [:]) }
            let host = await RellmServerClient(transport: transport).backendHost(for: ServerEndpoint("rellm.org")!)
            XCTAssertEqual(host, "rellm.org", "\(named) is not taken as the backend")
        }
        let own = FakeTransport { _ in (Data("backend.rellm.org".utf8), 200, [:]) }
        let ok = await RellmServerClient(transport: own).backendHost(for: ServerEndpoint("rellm.org")!)
        XCTAssertEqual(ok, "backend.rellm.org")
    }

    func testAPrivateServerTheReaderConfiguredMayNameASiblingBackend() async {
        let split = FakeTransport { _ in (Data("192.168.1.9:27707".utf8), 200, [:]) }
        let host = await RellmServerClient(transport: split).backendHost(for: ServerEndpoint("192.168.1.5:8000")!)
        XCTAssertEqual(host, "192.168.1.9:27707", "a split LAN/dev deployment keeps working")
        let dev = FakeTransport { _ in (Data("localhost:27707".utf8), 200, [:]) }
        let same = await RellmServerClient(transport: dev).backendHost(for: ServerEndpoint("localhost:8000")!)
        XCTAssertEqual(same, "localhost:27707")
    }

    func testAProfileDoesNotMakeTheFeedsReadAPrivateServerItNames() {
        var filter = FeedAuthorFilter(rellmHost: "a.example", rellmUserId: "me")
        filter.federated = [
            FederatedRellmAuthor(host: "192.168.1.5:8000", userId: "u1", verified: true),
            FederatedRellmAuthor(host: "b.example", userId: "u2", verified: true),
            FederatedRellmAuthor(host: "dev.local", userId: "u3", verified: true),
        ]
        var book = AccountBook()
        book.extraServers = ["a.example", "dev.local"]
        let sources = FeedLoader.sources(book: book, mainHost: "a.example", mode: .recent, filter: filter)
        XCTAssertEqual(sources.map(\.id), ["rellm:a.example", "rellm:b.example", "rellm:dev.local"], "the reader's own dev.local stays; the named 192.168 host goes")
    }

    func testTheProfileTheReaderOpenedIsReadWhereverItIs() {
        let filter = FeedAuthorFilter(rellmHost: "192.168.1.5:8000", rellmUserId: "me")
        let sources = FeedLoader.sources(book: AccountBook(), mainHost: "a.example", mode: .recent, filter: filter)
        XCTAssertEqual(sources.map(\.id), ["rellm:192.168.1.5:8000"])
    }

    func testARecommendationTheReaderNeverSwitchedOnDoesNotCountAsApproval() {
        var filter = FeedAuthorFilter(rellmHost: "a.example", rellmUserId: "me")
        filter.federated = [FederatedRellmAuthor(host: "dev.local", userId: "u3", verified: true)]
        var book = AccountBook()
        book.extraServers = ["a.example", "dev.local"]
        book.setPaused(true, FeedSource(kind: .rellm, host: "dev.local"))
        let sources = FeedLoader.sources(book: book, mainHost: "a.example", mode: .recent, filter: filter)
        XCTAssertEqual(sources.map(\.id), ["rellm:a.example"], "dev.local was added switched off, so a profile can't make the app read it")
        book.setPaused(false, FeedSource(kind: .rellm, host: "dev.local"))
        XCTAssertEqual(FeedLoader.sources(book: book, mainHost: "a.example", mode: .recent, filter: filter).map(\.id), ["rellm:a.example", "rellm:dev.local"])
    }

    /// A transport whose answers claim to come from `from` (as after a redirect).
    private struct RedirectedTransport: HTTPTransport {
        let from: String
        let body: String
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            (Data(body.utf8), HTTPURLResponse(url: URL(string: "https://\(from)/backend_host")!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!)
        }
    }

    func testAPublicHopCannotHandAPrivateFrontendsLookupToAnotherPrivateBackend() async {
        // the private frontend's lookup was redirected to a public server, which names a different private backend
        let hijacked = RedirectedTransport(from: "public.example", body: "192.168.1.99:27707")
        let host = await RellmServerClient(transport: hijacked).backendHost(for: ServerEndpoint("192.168.1.5:8000")!)
        XCTAssertEqual(host, "192.168.1.5:8000", "the answer didn't come from the approved frontend")
        let direct = RedirectedTransport(from: "192.168.1.5:8000", body: "192.168.1.9:27707")
        let ok = await RellmServerClient(transport: direct).backendHost(for: ServerEndpoint("192.168.1.5:8000")!)
        XCTAssertEqual(ok, "192.168.1.9:27707", "an answer from the frontend itself still delegates")
        let publicName = RedirectedTransport(from: "public.example", body: "backend.public.example")
        let named = await RellmServerClient(transport: publicName).backendHost(for: ServerEndpoint("192.168.1.5:8000")!)
        XCTAssertEqual(named, "backend.public.example", "a public backend is always fine")
    }

    func testAPrivateHostIsOnlyAskedForBrandingOnThePortItWasApprovedAt() async {
        let transport = FakeTransport { _ in (Data(), 404, [:]) }
        _ = try? await RellmServerClient(transport: transport).fetchBranding(backendHost: "192.168.1.5")
        XCTAssertEqual(transport.requests.compactMap(\.url?.port), [443], "no probing of the usual gRPC port on a private address")
        let open = FakeTransport { _ in (Data(), 404, [:]) }
        _ = try? await RellmServerClient(transport: open).fetchBranding(backendHost: "public.example")
        XCTAssertEqual(open.requests.compactMap(\.url?.port), [27707, 443], "a public server is probed as always")
    }

    func testAServerOnlyTheRecommendationsAddedIsNoApprovalToContactAPrivateAddress() {
        var defaults = FederationDefaults()
        defaults.servers = [FederationDefaults.Entry(host: "dev.local", configured: true, pinned: true), FederationDefaults.Entry(host: "b.example", configured: true, pinned: true)]
        var book = AccountBook()
        book.apply(defaults, main: "a.example")
        XCTAssertEqual(book.rellmServers(main: "a.example"), ["a.example", "dev.local", "b.example"])
        XCTAssertEqual(book.approvedRellmServers(main: "a.example"), ["a.example"], "pinned or not, recommendations don't count")
        // the reader adding a server of their own does
        book.extraServers.append("nas.local")
        XCTAssertEqual(book.approvedRellmServers(main: "a.example"), ["a.example", "nas.local"])
        // ... and so does signing in to a recommended one (account row from the app's own types)
        let account = RellmAccount(host: "dev.local", userId: "u", username: "me", refreshToken: "r")
        book.rellm.append(account)
        XCTAssertEqual(book.approvedRellmServers(main: "a.example"), ["a.example", "dev.local", "nas.local"])
        // a switched-off server is never approval
        book.setPaused(true, FeedSource(kind: .rellm, host: "nas.local"))
        XCTAssertEqual(book.approvedRellmServers(main: "a.example"), ["a.example", "dev.local"])
    }
}
