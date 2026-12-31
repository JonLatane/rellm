import XCTest
@testable import RellmCore

final class VideoShapeTests: XCTestCase {
    func testAShapeIsTheVideosOwnUnlessItIsNone() {
        XCTAssertEqual(VideoShape.ratio(1080, over: 1920), 0.5625)
        XCTAssertEqual(VideoShape.ratio(2.39), 2.39)
        XCTAssertNil(VideoShape.ratio(nil))
        XCTAssertNil(VideoShape.ratio(0))
        XCTAssertNil(VideoShape.ratio(640, over: 0))
        XCTAssertNil(VideoShape.ratio(.nan))
        XCTAssertNil(VideoShape.ratio(.infinity))
        XCTAssertEqual(VideoShape.ratio(100), 4)
        XCTAssertEqual(VideoShape.ratio(0.01), 0.3)
    }

    func testOnlyAVideoTallerThanThePageIsCutDown() {
        XCTAssertEqual(VideoShape.height(width: 360, ratio: 0.5625, room: 700), 640)
        XCTAssertEqual(VideoShape.height(width: 360, ratio: 0.5625, room: 500), 500)
        XCTAssertEqual(VideoShape.height(width: 360, ratio: 0.5625, room: 0), 640)
        XCTAssertEqual(VideoShape.height(width: 360, ratio: 0.5625, room: 90), 200)
    }

    func testCardsFillTheShortestColumnAndStayThere() {
        let ratios: [Double?] = [0.5, nil, 2, 2, 1]
        let first = VideoShape.columns(of: ratios, count: 2, width: 200, room: 0)
        XCTAssertEqual(first, [[0, 4], [1, 2, 3]])
        let more = VideoShape.columns(of: ratios + [1.5, 0.6], count: 2, width: 200, room: 0)
        for (before, after) in zip(first, more) { XCTAssertEqual(Array(after.prefix(before.count)), before) }
        XCTAssertEqual(VideoShape.columns(of: ratios, count: 1, width: 200, room: 0), [[0, 1, 2, 3, 4]])
        XCTAssertEqual(VideoShape.columns(of: [], count: 3, width: 200, room: 0), [[], [], []])
    }

    func testAsManyColumnsAsFit() {
        XCTAssertEqual(VideoShape.columnCount(in: 366, minimum: 220, spacing: 12), 1)
        XCTAssertEqual(VideoShape.columnCount(in: 452, minimum: 220, spacing: 12), 2)
        XCTAssertEqual(VideoShape.columnCount(in: 0, minimum: 220, spacing: 12), 1)
    }
}
