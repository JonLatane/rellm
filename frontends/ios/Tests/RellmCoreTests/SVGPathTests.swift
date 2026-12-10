import XCTest

@testable import RellmCore

final class SVGPathTests: XCTestCase {
    func testReadsAbsoluteAndRelativeCommands() {
        let commands = SVGPath.parse("M10 20 l5 5 H30 v-5 c1 1 2 2 3 3 Z")
        XCTAssertEqual(commands, [
            .move(x: 10, y: 20), .line(x: 15, y: 25), .line(x: 30, y: 25), .line(x: 30, y: 20),
            .curve(x1: 31, y1: 21, x2: 32, y2: 22, x: 33, y: 23), .close,
        ])
    }

    func testNumbersRunTogetherAsSvgWritesThem() {
        XCTAssertEqual(SVGPath.parse("M.5.25L-1-2"), [.move(x: 0.5, y: 0.25), .line(x: -1, y: -2)])
        XCTAssertEqual(SVGPath.parse("M0 0 1 1 2 2"), [.move(x: 0, y: 0), .line(x: 1, y: 1), .line(x: 2, y: 2)], "pairs after a move are lines")
    }

    func testAnUnknownCommandIsRefused() {
        XCTAssertNil(SVGPath.parse("M0 0 Q1 1 2 2"))
        XCTAssertNil(SVGPath.parse("L1"))
    }

    func testTheButterflyIsReadAndStaysInsideItsBox() throws {
        let commands = try XCTUnwrap(SVGPath.parse(NetworkMark.butterflyPath))
        XCTAssertEqual(commands.first, .move(x: 12, y: 10.8))
        XCTAssertEqual(commands.last, .close)
        var xs: [Double] = [], ys: [Double] = []
        for command in commands {
            switch command {
            case .move(let x, let y), .line(let x, let y): xs.append(x); ys.append(y)
            case .curve(_, _, _, _, let x, let y): xs.append(x); ys.append(y)
            case .close: break
            }
        }
        XCTAssertGreaterThanOrEqual(xs.min()!, -0.5)
        XCTAssertLessThanOrEqual(xs.max()!, NetworkMark.butterflySize + 0.5)
        XCTAssertGreaterThanOrEqual(ys.min()!, -0.5)
        XCTAssertLessThanOrEqual(ys.max()!, NetworkMark.butterflySize + 0.5)
        XCTAssertGreaterThanOrEqual(commands.count, 15)
    }

    func testNumbersAfterAClosedPathAreRefusedAndRepeatsAreAccepted() {
        XCTAssertNil(SVGPath.parse("M0 0 L1 1 Z 5 5"))
        // Numbers left over repeat the command: "L1 1 2 2" is two lines.
        XCTAssertEqual(SVGPath.parse("M0 0 L1 1 2 2")?.count, 3)
    }
}
