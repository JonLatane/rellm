import XCTest
@testable import RellmCore

final class ArrivalsTests: XCTestCase {
    func testAListOpenedWithItsRowsLoadedShowsThemInPlace() {
        let arrivals = Arrivals()
        arrivals.note(["a", "b"], at: 0)
        XCTAssertFalse(arrivals.isArriving("a", at: 0))
    }

    func testRowsLoadedLaterAnimateInButNotWhenTheyAreScrolledToAfterwards() {
        let arrivals = Arrivals()
        arrivals.note([], at: 0)
        arrivals.note(["a", "b"], at: 10)
        // (Drawing the list again with the same rows changes nothing.)
        arrivals.note(["a", "b"], at: 10.1)
        XCTAssertTrue(arrivals.isArriving("a", at: 10.1))
        XCTAssertFalse(arrivals.isArriving("b", at: 11))
        // The next page: only what is new in it.
        arrivals.note(["a", "b", "c"], at: 20)
        XCTAssertFalse(arrivals.isArriving("a", at: 20))
        XCTAssertTrue(arrivals.isArriving("c", at: 20))
    }

    func testARowThatComesBackAnimatesInAgain() {
        let arrivals = Arrivals()
        arrivals.note(["a", "b"], at: 0)
        arrivals.note(["b"], at: 1)
        arrivals.note(["a", "b"], at: 2)
        XCTAssertTrue(arrivals.isArriving("a", at: 2))
        XCTAssertFalse(arrivals.isArriving("b", at: 2))
    }

    func testAnotherListStartsWithWhatIsThere() {
        let arrivals = Arrivals()
        arrivals.note([], of: "grid", at: 0)
        arrivals.note(["a"], of: "grid", at: 1)
        XCTAssertTrue(arrivals.isArriving("a", at: 1.1))
        arrivals.note(["a"], of: "row", at: 1.2)
        XCTAssertFalse(arrivals.isArriving("a", at: 1.2))
        // Back to the first, with what was loaded meanwhile: at once, too.
        arrivals.note(["a", "b"], of: "grid", at: 5)
        XCTAssertFalse(arrivals.isArriving("b", at: 5))
        arrivals.note(["a", "b", "c"], of: "grid", at: 6)
        XCTAssertTrue(arrivals.isArriving("c", at: 6))
    }

    func testTheSameRowsInAnotherOrderOnlyMove() {
        let arrivals = Arrivals()
        arrivals.note(["a", "b"], at: 0)
        arrivals.note(["b", "a"], at: 1)
        XCTAssertFalse(arrivals.isArriving("a", at: 1))
    }
}
