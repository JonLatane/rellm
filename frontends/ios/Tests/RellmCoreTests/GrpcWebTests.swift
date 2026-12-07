import XCTest

@testable import RellmCore

final class GrpcWebTests: XCTestCase {
    private func frame(flag: UInt8, _ payload: [UInt8]) -> [UInt8] {
        [flag, 0, 0, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)] + payload
    }

    func testEmptyRequestBodyIsAFiveByteFrame() {
        XCTAssertEqual([UInt8](GrpcWeb.requestBody(message: [])), [0, 0, 0, 0, 0])
    }

    func testRequestBodyCarriesLengthBigEndian() {
        let body = [UInt8](GrpcWeb.requestBody(message: [UInt8](repeating: 7, count: 258)))
        XCTAssertEqual(Array(body[0..<5]), [0, 0, 0, 1, 2])
        XCTAssertEqual(body.count, 263)
    }

    func testParsesDataFrameAndTrailers() throws {
        let trailers = Array("grpc-status: 0\r\ngrpc-message: ok\r\n".utf8)
        let body = Data(frame(flag: 0, [1, 2, 3]) + frame(flag: 0x80, trailers))
        let response = try GrpcWeb.parseResponseBody(body)
        XCTAssertEqual(response.messages, [[1, 2, 3]])
        XCTAssertEqual(response.status, 0)
        XCTAssertEqual(response.statusMessage, "ok")
    }

    func testTrailersOnlyErrorHasNoMessages() throws {
        let trailers = Array("Grpc-Status: 12\r\nGrpc-Message: unimplemented\r\n".utf8)
        let response = try GrpcWeb.parseResponseBody(Data(frame(flag: 0x80, trailers)))
        XCTAssertEqual(response.messages, [])
        XCTAssertEqual(response.status, 12)
    }

    func testTruncatedFrameThrows() {
        XCTAssertThrowsError(try GrpcWeb.parseResponseBody(Data([0, 0, 0, 0, 9, 1]))) {
            XCTAssertEqual($0 as? WireError, .truncated)
        }
        XCTAssertThrowsError(try GrpcWeb.parseResponseBody(Data([0, 0, 0]))) {
            XCTAssertEqual($0 as? WireError, .truncated)
        }
    }

    func testCompressedFrameIsRejected() {
        XCTAssertThrowsError(try GrpcWeb.parseResponseBody(Data(frame(flag: 1, [1])))) {
            XCTAssertEqual($0 as? WireError, .compressedFrame)
        }
    }
}
