import XCTest

@testable import RellmCore

final class ProtoWireTests: XCTestCase {
    func testReadsVarintStringAndNestedFields() throws {
        var reader = ProtoReader(PB.uint(1, 300) + PB.string(2, "héllo") + PB.bytes(3, PB.uint(1, 7)))
        XCTAssertEqual(try reader.next(), .init(number: 1, value: .varint(300)))
        let second = try XCTUnwrap(reader.next())
        XCTAssertEqual(second.value.string, "héllo")
        let third = try XCTUnwrap(reader.next())
        XCTAssertEqual(third.value.message, PB.uint(1, 7))
        XCTAssertNil(try reader.next())
    }

    func testSkipsFixedWidthFields() throws {
        var reader = ProtoReader(PB.tag(5, 5) + [1, 0, 0, 0] + PB.tag(6, 1) + [UInt8](repeating: 0xFF, count: 8) + PB.uint(7, 1))
        XCTAssertEqual(try reader.next(), .init(number: 5, value: .fixed32(1)))
        XCTAssertEqual(try reader.next(), .init(number: 6, value: .fixed64(UInt64.max)))
        XCTAssertEqual(try reader.next(), .init(number: 7, value: .varint(1)))
    }

    func testTruncatedLengthDelimitedFieldThrows() {
        var reader = ProtoReader([0x0A, 0x05, 0x61])  // claims 5 bytes, has 1
        XCTAssertThrowsError(try reader.next()) { XCTAssertEqual($0 as? WireError, .truncated) }
    }

    func testTruncatedVarintThrows() {
        var reader = ProtoReader([0x08, 0x80])
        XCTAssertThrowsError(try reader.next()) { XCTAssertEqual($0 as? WireError, .truncated) }
    }

    func testOverlongVarintThrows() {
        var reader = ProtoReader([0x08] + [UInt8](repeating: 0xFF, count: 11) + [0x01])
        XCTAssertThrowsError(try reader.next()) { XCTAssertEqual($0 as? WireError, .malformedVarint) }
    }

    func testGroupsAreUnsupported() {
        var reader = ProtoReader(PB.tag(1, 3))
        XCTAssertThrowsError(try reader.next()) { XCTAssertEqual($0 as? WireError, .unsupportedWireType(3)) }
    }

    func testHugeLengthDoesNotOverflow() {
        var reader = ProtoReader([0x0A] + PB.varint(UInt64.max))
        XCTAssertThrowsError(try reader.next()) { XCTAssertEqual($0 as? WireError, .truncated) }
    }
}
