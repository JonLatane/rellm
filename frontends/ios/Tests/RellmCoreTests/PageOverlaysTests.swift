import XCTest

@testable import RellmCore

final class PageOverlaysTests: XCTestCase {
    private struct Item: Identifiable { let id: Int }

    private func tappedThrough(depth: Int = 0) -> PageOverlays<Item> {
        var overlays = PageOverlays<Item>()
        overlays.open(Item(id: 1))
        overlays.leave(1)
        overlays.pushing(tab: "events", depth: depth)
        return overlays
    }

    func testAnOverlayReturnsWhenItsPageIsBack() {
        var overlays = tappedThrough()
        XCTAssertFalse(overlays.isShowing)
        overlays.changed(tab: "events", depth: 1)
        overlays.changed(tab: "events", depth: 2)
        overlays.changed(tab: "events", depth: 1)
        XCTAssertFalse(overlays.isShowing)
        overlays.changed(tab: "events", depth: 0)
        XCTAssertTrue(overlays.isShowing)
        XCTAssertEqual(overlays.entries.map(\.id), [1])
    }

    func testAnotherTabsPagesDoNotBringItBack() {
        var overlays = tappedThrough()
        overlays.changed(tab: "home", depth: 0)
        overlays.removeShown()
        XCTAssertFalse(overlays.isShowing)
        XCTAssertEqual(overlays.entries.map(\.id), [1])
    }

    func testAnOverlayOpenedOnALaterPageLeavesTheFirstWaiting() {
        var overlays = tappedThrough()
        overlays.open(Item(id: 2))
        overlays.leave(2)
        overlays.pushing(tab: "events", depth: 1)
        overlays.changed(tab: "events", depth: 1)
        XCTAssertEqual(overlays.entries.filter { !$0.isCovered }.map(\.id), [2])
        overlays.close(2)
        overlays.changed(tab: "events", depth: 0)
        XCTAssertEqual(overlays.entries.filter { !$0.isCovered }.map(\.id), [1])
    }

    func testPoppingPastItsPageDropsIt() {
        var overlays = tappedThrough(depth: 2)
        overlays.changed(tab: "events", depth: 0)
        XCTAssertTrue(overlays.entries.isEmpty)
    }

    func testNothingToPushBringsItStraightBack() {
        var overlays = PageOverlays<Item>()
        overlays.open(Item(id: 1))
        overlays.leave(1)
        XCTAssertFalse(overlays.isShowing)
        overlays.stayed()
        XCTAssertTrue(overlays.isShowing)
    }

    func testResettingTheTabDropsIt() {
        var overlays = tappedThrough()
        overlays.reset(tab: "events")
        XCTAssertTrue(overlays.entries.isEmpty)
    }
}
