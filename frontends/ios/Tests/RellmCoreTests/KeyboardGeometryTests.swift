import XCTest

@testable import RellmCore

final class KeyboardGeometryTests: XCTestCase {
    func testARoundingErrorIsNotAChange() {
        XCTAssertEqual(KeyboardGeometry.settled(34, measured: 34.0000000000001), 34)
        XCTAssertEqual(KeyboardGeometry.settled(34, measured: 33.9999999999999), 34)
        XCTAssertEqual(KeyboardGeometry.settled(34, measured: 34.4), 34)
        XCTAssertEqual(KeyboardGeometry.settled(0, measured: 34), 34)
        XCTAssertEqual(KeyboardGeometry.settled(339, measured: 34), 34)
    }

    private let screen = CGRect(x: 0, y: 0, width: 834, height: 1194)

    func testADockedKeyboardCoversItsOwnHeightOfAFullScreenWindow() {
        let keyboard = CGRect(x: 0, y: 739, width: 834, height: 455)
        XCTAssertEqual(KeyboardGeometry.coverage(keyboard: keyboard, window: screen, screen: screen), 455)
    }

    func testAKeyboardNotQuiteFlushWithTheScreenEdgeStillCounts() {
        let keyboard = CGRect(x: 0, y: 739, width: 834, height: 440)
        XCTAssertEqual(KeyboardGeometry.coverage(keyboard: keyboard, window: screen, screen: screen), 455)
    }

    func testAFloatingKeyboardCoversNothing() {
        let keyboard = CGRect(x: 200, y: 600, width: 320, height: 260)
        XCTAssertEqual(KeyboardGeometry.coverage(keyboard: keyboard, window: screen, screen: screen), 0)
    }

    func testAHiddenKeyboardCoversNothing() {
        let keyboard = CGRect(x: 0, y: 1194, width: 834, height: 0)
        XCTAssertEqual(KeyboardGeometry.coverage(keyboard: keyboard, window: screen, screen: screen), 0)
    }

    func testOnlyTheOverlapWithAWindowedAppCounts() {
        // A window covering the top 900 pt of the screen: the keyboard (from 739) overlaps its bottom 161 pt.
        let window = CGRect(x: 0, y: 0, width: 834, height: 900)
        let keyboard = CGRect(x: 0, y: 739, width: 834, height: 455)
        XCTAssertEqual(KeyboardGeometry.coverage(keyboard: keyboard, window: window, screen: screen), 161)
    }

    func testAKeyboardBelowTheWindowCoversNothing() {
        let window = CGRect(x: 0, y: 0, width: 834, height: 600)
        let keyboard = CGRect(x: 0, y: 739, width: 834, height: 455)
        XCTAssertEqual(KeyboardGeometry.coverage(keyboard: keyboard, window: window, screen: screen), 0)
    }
}
