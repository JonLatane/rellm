import XCTest

@testable import RellmCore

final class SettledMeasurementTests: XCTestCase {
    func testARoundingErrorIsNotAChange() {
        XCTAssertEqual(SettledMeasurement.settled(34, measured: 34.0000000000001), 34)
        XCTAssertEqual(SettledMeasurement.settled(34, measured: 33.9999999999999), 34)
        XCTAssertEqual(SettledMeasurement.settled(34, measured: 34.4), 34)
        XCTAssertEqual(SettledMeasurement.settled(0, measured: 34), 34)
        XCTAssertEqual(SettledMeasurement.settled(339, measured: 34), 34)
    }

    func testAReadingThatWaversNeverStopsSettling() {
        var held: CGFloat = 0
        var writes = 0
        for step in 0..<100 {
            let next = SettledMeasurement.settled(held, measured: step % 2 == 0 ? 634.5 : 634.4999999999999)
            if next != held { writes += 1 }
            held = next
        }
        XCTAssertEqual(writes, 1)
    }

    func testNamedMeasurementsAreHeldOneByOne() {
        let next = SettledMeasurement.settled(["a": 10, "b": 20, "gone": 5], measured: ["a": 10.1, "b": 25, "new": 7])
        XCTAssertEqual(next, ["a": 10, "b": 25, "new": 7])
    }

    func testFramesAreHeldUntilOneReallyMoves() {
        let held = [CGRect(x: 0, y: 0, width: 80, height: 190)]
        XCTAssertEqual(SettledMeasurement.settled(held, measured: [CGRect(x: 0, y: 0.0000001, width: 80, height: 190)]), held)
        let grown = [CGRect(x: 0, y: 0, width: 80, height: 248)]
        XCTAssertEqual(SettledMeasurement.settled(held, measured: grown), grown)
        XCTAssertEqual(SettledMeasurement.settled(held, measured: []), [])
    }
}
