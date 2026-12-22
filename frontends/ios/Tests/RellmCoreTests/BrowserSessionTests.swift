import XCTest
@testable import RellmCore

final class BrowserSessionTests: XCTestCase {
    private func visit(_ s: inout BrowserSession, _ tab: String, _ url: String, _ title: String = "") {
        s.visit(tab: tab, url: url, title: title)
    }

    func testANewWindowNeverReusesTheOpenerTab() {
        var session = BrowserSession()
        let opener = session.selectedId
        let window = session.openWindow()
        XCTAssertNotEqual(window, opener)
        XCTAssertEqual(session.tabs.map(\.id), [opener, window])
        XCTAssertEqual(session.selectedId, window)
        // The window is a page already, so a link opened next gets its own tab.
        session.open(url: "https://a.example")
        XCTAssertEqual(session.tabs.count, 3)
    }

    func testOpenReusesAnUntouchedEmptyTab() {
        var s = BrowserSession()
        let first = s.selectedId
        XCTAssertEqual(s.open(url: "https://a.example"), first)
        XCTAssertEqual(s.tabs.count, 1)
        let second = s.open()
        XCTAssertEqual(s.tabs.map(\.id), [first, second])
        XCTAssertEqual(s.selectedId, second)
    }

    func testClosingSelectsTheNeighborAndNeverEmptiesTheRow() {
        var s = BrowserSession()
        let a = s.open(url: "https://a.example")
        let b = s.open(url: "https://b.example")
        let c = s.open(url: "https://c.example")
        s.select(b)
        s.close(b, keepsHistory: false)
        XCTAssertEqual(s.selectedId, c)
        s.close(c, keepsHistory: false)
        XCTAssertEqual(s.selectedId, a)
        s.close(a, keepsHistory: false)
        XCTAssertEqual(s.tabs.count, 1)
        XCTAssertNil(s.selected.url)
    }

    func testClosedTabsHistoryIsKeptOnlyWhenAsked() {
        var s = BrowserSession()
        let a = s.selectedId
        visit(&s, a, "https://a.example", "A")
        let b = s.open()
        visit(&s, b, "https://b.example", "B")
        s.close(a, keepsHistory: true)
        XCTAssertEqual(s.recentHistory.map(\.title), ["B", "A"])
        s.forgetClosedHistory()
        XCTAssertEqual(s.history.map(\.title), ["B"])
        s.close(b, keepsHistory: false)
        XCTAssertTrue(s.history.isEmpty)
    }

    func testReloadsAndLateTitlesDoNotAddVisits() {
        var s = BrowserSession()
        let a = s.selectedId
        visit(&s, a, "https://a.example")
        visit(&s, a, "https://a.example", "A")
        visit(&s, a, "https://a.example")
        XCTAssertEqual(s.history.map(\.title), ["A"])
        visit(&s, a, "about:blank")
        XCTAssertEqual(s.history.count, 1)
        XCTAssertEqual(s.selected.url, "https://a.example")
    }

    func testReordering() {
        var s = BrowserSession()
        let a = s.open(url: "https://a.example")
        let b = s.open(url: "https://b.example")
        let c = s.open(url: "https://c.example")
        s.move(c, onto: a)
        XCTAssertEqual(s.tabs.map(\.id), [c, a, b])
        s.move(c, by: 1)
        XCTAssertEqual(s.tabs.map(\.id), [a, c, b])
        s.move(a, by: -1)
        XCTAssertEqual(s.tabs.map(\.id), [a, c, b])
    }

    func testRoundTripsAndToleratesGarbage() {
        var s = BrowserSession()
        visit(&s, s.selectedId, "https://a.example", "A")
        XCTAssertEqual(BrowserSession.decode(s.encoded()), s)
        XCTAssertEqual(BrowserSession.decode(Data("nope".utf8)).tabs.count, 1)
    }

    func testAddresses() {
        XCTAssertEqual(BrowserAddress.url(for: " rellm.org "), "https://rellm.org")
        XCTAssertEqual(BrowserAddress.url(for: "rellm.org/about?x=1"), "https://rellm.org/about?x=1")
        XCTAssertEqual(BrowserAddress.url(for: "localhost:8000"), "https://localhost:8000")
        XCTAssertEqual(BrowserAddress.url(for: "http://a.example"), "http://a.example")
        XCTAssertEqual(BrowserAddress.url(for: "two words"), "https://duckduckgo.com/?q=two%20words")
        XCTAssertEqual(BrowserAddress.url(for: "3.14"), "https://duckduckgo.com/?q=3.14")
        XCTAssertEqual(BrowserAddress.url(for: "javascript:alert(1)"), "https://duckduckgo.com/?q=javascript%3Aalert%281%29")
        XCTAssertNil(BrowserAddress.url(for: "  "))
    }
}
