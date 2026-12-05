import XCTest

@testable import RellmCore

final class WebNavigationPolicyTests: XCTestCase {
    private let policy = WebNavigationPolicy(endpoint: ServerEndpoint("rellm.org")!, backendHost: "backend.rellm.org")

    private func decision(_ string: String) -> WebNavigationPolicy.Decision {
        policy.decision(for: URL(string: string)!)
    }

    func testOwnHostsStayInApp() {
        XCTAssertEqual(decision("https://rellm.org/events"), .inApp)
        XCTAssertEqual(decision("https://REL LM.org/".replacingOccurrences(of: " ", with: "")), .inApp)
        XCTAssertEqual(decision("https://backend.rellm.org/media/1"), .inApp)
        XCTAssertEqual(decision("about:blank"), .inApp)
    }

    func testOtherHostsAndSchemesLeave() {
        XCTAssertEqual(decision("https://example.com/"), .external)
        XCTAssertEqual(decision("https://jon.rellm.org/"), .external)  // a subdomain is a different site
        XCTAssertEqual(decision("https://rellm.org.evil.example/"), .external)
        XCTAssertEqual(decision("mailto:a@b.c"), .external)
        XCTAssertEqual(decision("tel:123"), .external)
        XCTAssertEqual(decision("itms-apps://apps.apple.com/x"), .external)
        XCTAssertEqual(decision("javascript:alert(1)"), .block)
    }

    func testPortIsIgnoredWhenComparingHosts() {
        let local = WebNavigationPolicy(endpoint: ServerEndpoint("localhost:8080")!)
        XCTAssertEqual(local.decision(for: URL(string: "https://localhost:8080/x")!), .inApp)
        XCTAssertEqual(local.decision(for: URL(string: "https://localhost:9000/x")!), .inApp)
    }
}
