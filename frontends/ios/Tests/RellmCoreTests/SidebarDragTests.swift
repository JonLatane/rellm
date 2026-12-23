import XCTest
@testable import RellmCore

/// The same cases as Android's `SidebarDragTests` (whose `draggable` mirrors the swipe itself, `reverseDirection`).
final class SidebarDragTests: XCTestCase {
    func testTheSidebarFollowsTheFinger() {
        XCTAssertEqual(SidebarDrag.openness(expanded: false, dragged: 0, travel: 200), 0)
        XCTAssertEqual(SidebarDrag.openness(expanded: false, dragged: 50, travel: 200), 0.25)
        XCTAssertEqual(SidebarDrag.openness(expanded: true, dragged: -50, travel: 200), 0.75)
        XCTAssertEqual(SidebarDrag.openness(expanded: true, dragged: 0, travel: 200), 1)
    }

    func testItResistsPastOpenAndNeverFoldsPastItsIcons() {
        XCTAssertEqual(SidebarDrag.openness(expanded: false, dragged: -80, travel: 200), 0)
        XCTAssertEqual(SidebarDrag.openness(expanded: true, dragged: -900, travel: 200), 0)
        let a = SidebarDrag.openness(expanded: true, dragged: 40, travel: 200)
        let b = SidebarDrag.openness(expanded: true, dragged: 4000, travel: 200)
        XCTAssertGreaterThan(a, 1)
        XCTAssertGreaterThan(b, a)
        XCTAssertLessThan(b, 1 + SidebarDrag.stretch)
    }

    func testItSettlesOnTheNearerEndUnlessFlicked() {
        XCTAssertTrue(SidebarDrag.opens(openness: 0.6, velocity: 0, travel: 200))
        XCTAssertFalse(SidebarDrag.opens(openness: 0.4, velocity: 0, travel: 200))
        XCTAssertTrue(SidebarDrag.opens(openness: 0.2, velocity: 800, travel: 200))
        XCTAssertFalse(SidebarDrag.opens(openness: 0.8, velocity: -800, travel: 200))
    }

    func testInARightToLeftLayoutItOpensToTheLeft() {
        XCTAssertEqual(SidebarDrag.towardsOpen(50, rightToLeft: false), 50)
        XCTAssertEqual(SidebarDrag.towardsOpen(-50, rightToLeft: true), 50)
        let dragged = SidebarDrag.towardsOpen(-50, rightToLeft: true)
        XCTAssertEqual(SidebarDrag.openness(expanded: false, dragged: dragged, travel: 200), 0.25)
        XCTAssertFalse(SidebarDrag.opens(openness: 0.8, velocity: SidebarDrag.towardsOpen(800, rightToLeft: true), travel: 200))
    }

    func testNonsenseLeavesItWhereItWas() {
        XCTAssertEqual(SidebarDrag.openness(expanded: true, dragged: .nan, travel: 200), 1)
        XCTAssertEqual(SidebarDrag.openness(expanded: false, dragged: 10, travel: 0), 0)
        XCTAssertTrue(SidebarDrag.opens(openness: 1, velocity: .nan, travel: 200))
    }
}
