import XCTest

@testable import RellmCore

final class PreviewRowGeometryTests: XCTestCase {
    /// Where SwiftUI puts the scroll offset for card `index` with `scrollPosition(id:anchor:)`.
    private func offset(_ row: PreviewRowGeometry, card index: Int) -> CGFloat {
        let cardLeft = row.leading + CGFloat(index) * row.stride
        return cardLeft + row.anchor * row.cardWidth - row.anchor * row.width
    }

    func testASingleEventRestsInTheMiddleAtAnyWidth() {
        for width: CGFloat in [360, 466, 669, 871, 1366] {
            let row = PreviewRowGeometry(width: width, cardWidth: min(width - 56, 380), startsAtLeading: false)
            XCTAssertEqual(row.leading + row.cardWidth / 2, width / 2, accuracy: 0.001)
            for index in 0..<11 {
                XCTAssertEqual(offset(row, card: index), CGFloat(index) * row.stride, accuracy: 0.001)
            }
        }
    }

    func testAGroupRestsAtTheLeftEdge() {
        let row = PreviewRowGeometry(width: 871, cardWidth: 380, startsAtLeading: true)
        XCTAssertEqual(row.leading, 16)
        XCTAssertEqual(offset(row, card: 3), 3 * row.stride, accuracy: 0.001)
    }

    /// The row's content is just long enough for the last card to come to rest where the others do.
    func testTheLastCardCanRestToo() {
        for startsAtLeading in [false, true] {
            let row = PreviewRowGeometry(width: 871, cardWidth: 380, startsAtLeading: startsAtLeading)
            let content = row.leading + 5 * row.cardWidth + 4 * PreviewRowGeometry.spacing + row.trailing
            XCTAssertEqual(content - row.width, 4 * row.stride, accuracy: 0.001)
        }
    }

    func testAScrollSettlesOnACard() {
        let row = PreviewRowGeometry(width: 871, cardWidth: 380, startsAtLeading: false)
        XCTAssertEqual(row.restingOffset(for: 500, count: 11), row.stride)
        XCTAssertEqual(row.restingOffset(for: 700, count: 11), 2 * row.stride)
        XCTAssertEqual(row.restingOffset(for: -80, count: 11), 0)
        XCTAssertEqual(row.restingOffset(for: 9000, count: 11), 10 * row.stride)
        XCTAssertEqual(row.restingOffset(for: 500, count: 0), 0)
    }

    func testAFlickMovesOneCardWhereItIsLimited() {
        let row = PreviewRowGeometry(width: 466, cardWidth: 380, startsAtLeading: false)
        XCTAssertEqual(row.restingOffset(for: 3000, count: 11, from: 2 * row.stride), 3 * row.stride)
        XCTAssertEqual(row.restingOffset(for: 0, count: 11, from: 2 * row.stride), row.stride)
    }
}
