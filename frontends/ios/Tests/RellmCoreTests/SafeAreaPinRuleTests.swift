import XCTest
@testable import RellmCore

final class SafeAreaPinRuleTests: XCTestCase {
    /// Runs the pin on a page overhanging the window by 59 pt, each reading current or from before the last change (`isStale`, by the
    /// number of the reading), until a reading asks for no change, `allowed` says no, or `upTo` changes were made.
    private func changes(upTo: Int, isStale: (Int) -> Bool, allowed: () -> Bool = { true }) -> Int {
        var added = 0.0
        var before = 0.0
        var count = 0
        while count < upTo {
            let read = 59 + (isStale(count) ? before : added)
            guard let next = SafeAreaPinRule.correction(added: added, inset: read, width: 402), allowed() else { break }
            (before, added) = (added, next)
            count += 1
        }
        return count
    }

    func testAnUpToDateReadingSettlesInOneChange() {
        XCTAssertEqual(SafeAreaPinRule.correction(added: 0, inset: 59, width: 402), -59)
        XCTAssertNil(SafeAreaPinRule.correction(added: -59, inset: 0, width: 402))
        XCTAssertEqual(changes(upTo: 1000, isStale: { _ in false }), 1)
    }

    func testReadingsThatAreAllOneChangeOldStillSettle() {
        XCTAssertEqual(changes(upTo: 1000, isStale: { _ in true }), 2)
    }

    func testCurrentAndOldReadingsInTurnNeverSettleAndTheBudgetEndsIt() {
        XCTAssertEqual(changes(upTo: 1000, isStale: { $0 % 2 == 1 }), 1000)
        var budget = LayoutChangeBudget(limit: 4)
        XCTAssertEqual(changes(upTo: 1000, isStale: { $0 % 2 == 1 }, allowed: { budget.spend() }), 4)
    }

    func testARefusedChangeIsTriedOnceMoreAfterTheTurn() {
        var budget = LayoutChangeBudget(limit: 2)
        XCTAssertTrue(budget.isFresh)
        XCTAssertTrue(budget.spend())
        XCTAssertFalse(budget.isFresh)
        XCTAssertFalse(budget.turnEnded(), "nothing was refused")
        for _ in 0..<2 { XCTAssertTrue(budget.spend()) }
        XCTAssertFalse(budget.spend())
        XCTAssertTrue(budget.turnEnded())
        // The retry runs out too: no second one.
        for _ in 0..<2 { XCTAssertTrue(budget.spend()) }
        XCTAssertFalse(budget.spend())
        XCTAssertFalse(budget.turnEnded())
        // A later layout starts afresh.
        XCTAssertTrue(budget.spend())
    }
}
