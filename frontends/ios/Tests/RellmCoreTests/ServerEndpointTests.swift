import XCTest

@testable import RellmCore

final class ServerEndpointTests: XCTestCase {
    func testNormalizesHosts() {
        XCTAssertEqual(ServerEndpoint(" https://Rellm.org/about?x=1#y ")?.host, "rellm.org")
        XCTAssertEqual(ServerEndpoint("jon.bullcity.social")?.host, "jon.bullcity.social")
        XCTAssertEqual(ServerEndpoint("localhost:8443")?.host, "localhost:8443")
    }

    func testIdentityDropsTheDefaultHttpsPortButHostKeepsRoutingChoices() {
        XCTAssertEqual(ServerEndpoint("rellm.org:443")?.identity, "rellm.org")
        XCTAssertEqual(ServerEndpoint("https://Rellm.org:443/about")?.identity, "rellm.org")
        XCTAssertEqual(ServerEndpoint("rellm.org:8443")?.identity, "rellm.org:8443")
        XCTAssertEqual(ServerEndpoint("backend.example:443")?.host, "backend.example:443", "an explicit port on a backend address is kept")
    }

    func testRejectsNonsense() {
        for bad in ["", "   ", "https://", "user@rellm.org", "https://user:pw@rellm.org", "rellm .org", "a..b",
            ".rellm.org", "rellm.org.", "rellm.org:notaport", "rellm.org:99999", "a:1:2", "exa_mple.com", "☃.example"]
        {
            XCTAssertNil(ServerEndpoint(bad), bad)
        }
    }

    func testMediaURLs() throws {
        let endpoint = try XCTUnwrap(ServerEndpoint("rellm.org"))
        XCTAssertEqual(endpoint.mediaURL(id: "abc-123", size: "large")?.absoluteString, "https://rellm.org/media/abc-123?size=large")
        XCTAssertEqual(endpoint.mediaURL(id: "abc")?.absoluteString, "https://rellm.org/media/abc")
        XCTAssertNil(endpoint.mediaURL(id: "../etc"))
        XCTAssertNil(endpoint.mediaURL(id: ""))
        XCTAssertEqual(endpoint.url(path: "events")?.absoluteString, "https://rellm.org/events")
    }
}
