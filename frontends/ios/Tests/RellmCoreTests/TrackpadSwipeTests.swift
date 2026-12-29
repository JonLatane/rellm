import XCTest
@testable import RellmCore

final class TrackpadSwipeTests: XCTestCase {
    func testAWideWindowNeedsNoLongerASwipe() {
        XCTAssertEqual(TrackpadSwipe.page(translation: -320, velocity: 0, width: 1800), 1)
        XCTAssertEqual(TrackpadSwipe.page(translation: 320, velocity: 0, width: 1800), -1)
        XCTAssertEqual(TrackpadSwipe.page(translation: -200, velocity: 0, width: 1800), 0)
    }

    func testANarrowPageTurnsAtHalfItsWidth() {
        XCTAssertEqual(TrackpadSwipe.page(translation: -210, velocity: 0, width: 400), 1)
        XCTAssertEqual(TrackpadSwipe.page(translation: -190, velocity: 0, width: 400), 0)
    }

    func testAFlickCountsAndAFlickBackCancels() {
        XCTAssertEqual(TrackpadSwipe.page(translation: -120, velocity: -2500, width: 1800), 1)
        XCTAssertEqual(TrackpadSwipe.page(translation: -320, velocity: 1000, width: 1800), 0)
        XCTAssertEqual(TrackpadSwipe.page(translation: -320, velocity: 0, width: 0), 0)
    }
}
