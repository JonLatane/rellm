import XCTest
@testable import RellmCore

/// The same cases as Android's `VideoPullTests`.
final class VideoPullTests: XCTestCase {
    func testOnlyADownwardDragPulls() {
        XCTAssertTrue(VideoPull.begins(x: 5, y: 20))
        XCTAssertFalse(VideoPull.begins(x: 20, y: 20))
        XCTAssertFalse(VideoPull.begins(x: 0, y: -20))
    }

    func testItFloatsPastADistanceOrOnAFlick() {
        XCTAssertTrue(VideoPull.floats(dragged: 120, velocity: 0))
        XCTAssertFalse(VideoPull.floats(dragged: 60, velocity: 0))
        XCTAssertTrue(VideoPull.floats(dragged: 40, velocity: 900))
    }

    func testAPullOnItsWayBackUpIsTakenBack() {
        XCTAssertFalse(VideoPull.floats(dragged: 200, velocity: -900))
        XCTAssertFalse(VideoPull.floats(dragged: 180, velocity: -200))
        XCTAssertFalse(VideoPull.floats(dragged: 700, velocity: -60))
        XCTAssertTrue(VideoPull.floats(dragged: 180, velocity: -20))
        XCTAssertFalse(VideoPull.floats(dragged: 0, velocity: 5000))
        XCTAssertFalse(VideoPull.floats(dragged: -50, velocity: 5000))
        XCTAssertFalse(VideoPull.floats(dragged: 200, velocity: .nan))
    }

    func testTheVideoShrinksAndTheBlackFadesWithTheFinger() {
        XCTAssertEqual(VideoPull.scale(dragged: 0, height: 800), 1)
        XCTAssertEqual(VideoPull.scale(dragged: -40, height: 800), 1)
        XCTAssertEqual(VideoPull.scale(dragged: 400, height: 800), 0.725, accuracy: 0.0001)
        XCTAssertEqual(VideoPull.scale(dragged: 5000, height: 800), VideoPull.smallest, accuracy: 0.0001)
        XCTAssertEqual(VideoPull.scale(dragged: 100, height: 0), 1)
        XCTAssertEqual(VideoPull.backdrop(dragged: 0), 1)
        XCTAssertEqual(VideoPull.backdrop(dragged: 150), 0.5, accuracy: 0.0001)
        XCTAssertEqual(VideoPull.backdrop(dragged: 900), 0)
    }
}
