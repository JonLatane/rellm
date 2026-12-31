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

    func testItDriftsOnALittleTheWayItWasGoing() {
        XCTAssertEqual(VideoPull.coast(velocity: 500), 30, accuracy: 0.001)
        XCTAssertEqual(VideoPull.coast(velocity: 9000), 40)
        XCTAssertEqual(VideoPull.coast(velocity: -500), 0)
        XCTAssertEqual(VideoPull.coast(velocity: .nan), 0)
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

    func testAVideoGrowsFromExactlyOverItsTile() throws {
        // A 16:9 tile the width of a 400-point screen, less margins.
        let wide = try XCTUnwrap(VideoExpansion.place(
            tileX: 20, tileY: 100, tileWidth: 320, tileHeight: 180, screenX: 0, screenY: 0, screenWidth: 400, screenHeight: 800, aspect: 16.0 / 9))
        XCTAssertEqual(wide.scale, 0.8, accuracy: 0.0001)
        XCTAssertEqual(wide.x, -20, accuracy: 0.0001)
        XCTAssertEqual(wide.y, -210, accuracy: 0.0001)
        // A tall video in a wide tile: its height is what fits, in the tile and on the screen.
        let tall = try XCTUnwrap(VideoExpansion.place(
            tileX: 0, tileY: 0, tileWidth: 320, tileHeight: 180, screenX: 0, screenY: 0, screenWidth: 400, screenHeight: 800, aspect: 0.5))
        XCTAssertEqual(tall.scale, 180.0 / 800, accuracy: 0.0001)
        XCTAssertNil(VideoExpansion.place(
            tileX: 0, tileY: 0, tileWidth: 0, tileHeight: 180, screenX: 0, screenY: 0, screenWidth: 400, screenHeight: 800, aspect: 1))
        XCTAssertNil(VideoExpansion.place(
            tileX: 0, tileY: 0, tileWidth: 10, tileHeight: 10, screenX: 0, screenY: 0, screenWidth: 400, screenHeight: 800, aspect: .nan))
    }

    func testABarIsOverThePictureOnlyWhereItReachesThatHigh() {
        // An iPhone held upright: a wide video is far below the bar, one filmed upright (nearly as tall as the screen) isn't.
        XCTAssertFalse(VideoScreen.isCovered(top: 107, width: 402, height: 874, aspect: 16.0 / 9))
        XCTAssertTrue(VideoScreen.isCovered(top: 107, width: 402, height: 874, aspect: 9.0 / 16))
        // On its side, a wide video fills the height.
        XCTAssertTrue(VideoScreen.isCovered(top: 48, width: 874, height: 402, aspect: 16.0 / 9))
        // The iPhone Duo on its side, closed and open.
        XCTAssertTrue(VideoScreen.isCovered(top: 48, width: 678, height: 466, aspect: 16.0 / 9))
        XCTAssertFalse(VideoScreen.isCovered(top: 48, width: 951, height: 669, aspect: 16.0 / 9))
        // Nothing known.
        XCTAssertFalse(VideoScreen.isCovered(top: 48, width: 0, height: 0, aspect: 1))
        XCTAssertFalse(VideoScreen.isCovered(top: 48, width: 400, height: 800, aspect: .nan))
    }
}
