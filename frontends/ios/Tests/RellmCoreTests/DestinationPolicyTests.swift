import XCTest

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

    func testAServerTheReaderConfiguredIsAlwaysAllowed() {
        XCTAssertFalse(DestinationPolicy.allows("192.168.1.5:8000", configured: ["rellm.org"]))
        XCTAssertTrue(DestinationPolicy.allows("192.168.1.5:8000", configured: ["rellm.org", "192.168.1.5:8000"]))
        XCTAssertTrue(DestinationPolicy.allows("LOCALHOST", configured: ["localhost"]), "names compare case-insensitively")
        XCTAssertTrue(DestinationPolicy.allows("rellm.org", configured: [String]()))
    }

    func testARedirectMayNotLeadToAPrivateAddressUnlessItStaysOnTheSameHost() {
        XCTAssertTrue(DestinationPolicy.allowsRedirect(from: "rellm.org", to: "www.rellm.org"))
        XCTAssertFalse(DestinationPolicy.allowsRedirect(from: "rellm.org", to: "169.254.169.254"))
        XCTAssertFalse(DestinationPolicy.allowsRedirect(from: "rellm.org", to: "localhost"))
        XCTAssertTrue(DestinationPolicy.allowsRedirect(from: "localhost", to: "localhost"), "a development server stays where it is")
        XCTAssertTrue(DestinationPolicy.allowsRedirect(from: "localhost:8000", to: "LOCALHOST"))
    }

    func testAServerCannotPointTheAppAtAPrivateBackend() async {
        for named in ["169.254.169.254", "localhost:27707", "router.local", "10.0.0.2:443"] {
            let transport = FakeTransport { _ in (Data(named.utf8), 200, [:]) }
            let host = await RellmServerClient(transport: transport).backendHost(for: ServerEndpoint("rellm.org")!)
            XCTAssertEqual(host, "rellm.org", "\(named) is not taken as the backend")
        }
        let own = FakeTransport { _ in (Data("backend.rellm.org".utf8), 200, [:]) }
        let ok = await RellmServerClient(transport: own).backendHost(for: ServerEndpoint("rellm.org")!)
        XCTAssertEqual(ok, "backend.rellm.org")
        let local = FakeTransport { _ in (Data("localhost:27707".utf8), 200, [:]) }
        let dev = await RellmServerClient(transport: local).backendHost(for: ServerEndpoint("localhost:8000")!)
        XCTAssertEqual(dev, "localhost:27707", "a development server may name itself")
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
}
