import XCTest
@testable import RellmCore

/// The same cases as Android's `VideoPullTests`.
final class VideoPullTests: XCTestCase {
    func testOnlyADownwardDragPulls() {
        XCTAssertTrue(VideoPull.begins(x: 5, y: 20))
        XCTAssertFalse(VideoPull.begins(x: 20, y: 20))
        XCTAssertFalse(VideoPull.begins(x: 0, y: -20))
    }

    func testItGoesToWhicheverEndIsCloser() {
        XCTAssertTrue(VideoPull.floats(dragged: 210, velocity: 0, height: 800))
        XCTAssertFalse(VideoPull.floats(dragged: 190, velocity: 0, height: 800))
        // A slow finger, either way, doesn't change which is closer.
        XCTAssertTrue(VideoPull.floats(dragged: 700, velocity: -200, height: 800))
        XCTAssertFalse(VideoPull.floats(dragged: 60, velocity: 200, height: 800))
        // On its side the screen is shorter, and so is halfway.
        XCTAssertTrue(VideoPull.floats(dragged: 110, velocity: 0, height: 400))
    }

    func testAFlickSaysWhichWay() {
        XCTAssertTrue(VideoPull.floats(dragged: 40, velocity: 900, height: 800))
        XCTAssertFalse(VideoPull.floats(dragged: 500, velocity: -900, height: 800))
    }

    func testWhatIsNoPullGoesBack() {
        XCTAssertFalse(VideoPull.floats(dragged: 0, velocity: 5000, height: 800))
        XCTAssertFalse(VideoPull.floats(dragged: -50, velocity: 5000, height: 800))
        XCTAssertFalse(VideoPull.floats(dragged: 200, velocity: 0, height: 0))
        XCTAssertTrue(VideoPull.floats(dragged: 300, velocity: .nan, height: 800), "no speed to go by: where it is decides")
    }

    func testItLandsInTheBottomRightWhereverTheFingerTookHold() {
        for anchor in [CGFloat(0), 0.3, 0.5, 1] {
            let shift = VideoPull.landing(anchorX: anchor, anchorY: anchor, width: 400, height: 800)
            // The right and bottom edges of the shrunken picture, on the view's own.
            XCTAssertEqual(anchor * 400 + (1 - anchor) * 400 * VideoPull.smallest + shift.width, 400, accuracy: 0.001)
            XCTAssertEqual(anchor * 800 + (1 - anchor) * 800 * VideoPull.smallest + shift.height, 800, accuracy: 0.001)
        }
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
