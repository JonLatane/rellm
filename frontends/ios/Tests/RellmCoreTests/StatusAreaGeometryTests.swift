import XCTest
@testable import RellmCore

final class StatusAreaGeometryTests: XCTestCase {
    func testNothingReportedIsNil() {
        XCTAssertNil(StatusAreaGeometry.extent(statusBar: .zero, occlusions: []))
    }

    func testTheStatusBarAloneIsItsLowerEdge() {
        XCTAssertEqual(StatusAreaGeometry.extent(statusBar: CGRect(x: 380, y: 0, width: 86, height: 190), occlusions: []), 190)
    }

    func testARegionHangingFromTheTopThatReachesFurtherWins() {
        let bar = CGRect(x: 380, y: 0, width: 86, height: 190)
        let region = CGRect(x: 380, y: 10, width: 86, height: 240)
        XCTAssertEqual(StatusAreaGeometry.extent(statusBar: bar, occlusions: [region]), 250)
    }

    func testARegionThatReachesLessLeavesTheStatusBar() {
        let bar = CGRect(x: 380, y: 0, width: 86, height: 190)
        XCTAssertEqual(StatusAreaGeometry.extent(statusBar: bar, occlusions: [CGRect(x: 380, y: 0, width: 86, height: 60)]), 190)
    }

    func testACameraAtTheBottomOfTheStripIsNotAStatusArea() {
        let camera = CGRect(x: 380, y: 560, width: 86, height: 100)
        XCTAssertNil(StatusAreaGeometry.extent(statusBar: .zero, occlusions: [camera]))
    }

    func testEmptyRegionsAreIgnored() {
        XCTAssertNil(StatusAreaGeometry.extent(statusBar: .zero, occlusions: [CGRect(x: 0, y: 0, width: 0, height: 300)]))
    }

    func testAReadingBeyondAStatusAreaIsRefused() {
        XCTAssertNil(StatusAreaGeometry.extent(statusBar: CGRect(x: 0, y: 0, width: 86, height: 500), occlusions: []))
    }

    func testAnOversizedRegionDoesNotDiscardTheStatusBar() {
        let bar = CGRect(x: 0, y: 0, width: 86, height: 190)
        let tall = CGRect(x: 380, y: 0, width: 86, height: 700)
        XCTAssertEqual(StatusAreaGeometry.extent(statusBar: bar, occlusions: [tall]), 190)
    }

    func testTopRegionsKeepsOnlyThoseHangingFromTheTop() {
        let top = CGRect(x: 380, y: 0, width: 86, height: 240)
        let camera = CGRect(x: 380, y: 560, width: 86, height: 100)
        XCTAssertEqual(StatusAreaGeometry.topRegions([camera, top]), [top])
    }

    func testATopStripReachesInFromTheTrailingEdge() {
        let wide = CGRect(x: 0, y: 0, width: 669, height: 62)
        let pill = CGRect(x: 578, y: 30, width: 68, height: 37)
        let clock = CGRect(x: 464, y: 22, width: 54, height: 52)
        XCTAssertEqual(StatusAreaGeometry.trailingReach(screenWidth: 669, statusBar: wide, occlusions: [pill, clock]), 205)
        XCTAssertEqual(StatusAreaGeometry.trailingReach(screenWidth: 669, statusBar: CGRect(x: 540, y: 0, width: 129, height: 62), occlusions: []), 129)
    }

    func testAFullWidthBarOrARegionOffTheTrailingHalfSaysNothing() {
        let wide = CGRect(x: 0, y: 0, width: 669, height: 62)
        let camera = CGRect(x: 40, y: 10, width: 30, height: 30)
        XCTAssertNil(StatusAreaGeometry.trailingReach(screenWidth: 669, statusBar: wide, occlusions: [camera]))
    }

    func testTheTrailingReserve() {
        XCTAssertEqual(StatusAreaGeometry.trailingReserve(nil, floor: 120, worst: 210, margin: 8), 210)
        XCTAssertEqual(StatusAreaGeometry.trailingReserve(90, floor: 120, worst: 210, margin: 8), 120)
        XCTAssertEqual(StatusAreaGeometry.trailingReserve(205, floor: 120, worst: 210, margin: 8), 213)
    }
}
