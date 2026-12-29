import XCTest
@testable import RellmCore

final class CalendarFillTests: XCTestCase {
    private let day: CGFloat = 48 * 24 + 20

    func testTheHoursTakeTheRestOfATallPage() {
        XCTAssertEqual(CalendarFill.hours(room: 1100, top: 300, strip: false, content: day), 788)
    }

    func testTheHoursAreNoTallerThanADay() {
        XCTAssertEqual(CalendarFill.hours(room: 3000, top: 300, strip: false, content: day), day)
    }

    func testTheHoursKeepTheirLeastSizeWhereThereIsNoRoom() {
        // Not measured yet, a calendar far down its page, a phone on its side, a very short page.
        XCTAssertEqual(CalendarFill.hours(room: 1100, top: nil, strip: false, content: day), 460)
        XCTAssertEqual(CalendarFill.hours(room: 1100, top: 2000, strip: false, content: day), 460)
        XCTAssertEqual(CalendarFill.hours(room: 380, top: 300, strip: false, content: day), 209, accuracy: 0.001)
        XCTAssertEqual(CalendarFill.hours(room: 200, top: 100, strip: false, content: day), 180)
    }

    func testAStripKeepsItsSize() {
        XCTAssertEqual(CalendarFill.hours(room: 1100, top: 100, strip: true, content: day), 300)
        XCTAssertEqual(CalendarFill.monthCell(weeks: 5, room: 1100, top: 100, strip: true), 74)
    }

    func testMonthsOfAnyLengthFillTheSameRoom() {
        for weeks in 4...6 {
            XCTAssertEqual(CalendarFill.monthCell(weeks: weeks, room: 1112, top: 200, strip: false) * CGFloat(weeks), 900, accuracy: 0.001)
        }
        XCTAssertEqual(CalendarFill.monthCell(weeks: 5, room: 600, top: 300, strip: false), 96)
    }

    func testATallerCellListsMoreEvents() {
        XCTAssertEqual(CalendarFill.chips(cellHeight: 74), 2)
        XCTAssertEqual(CalendarFill.chips(cellHeight: 96), 3)
        XCTAssertEqual(CalendarFill.chips(cellHeight: 160), 7)
    }
}
