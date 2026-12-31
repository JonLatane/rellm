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

    func testTheSameRowsInAnotherOrderOnlyMove() {
        let arrivals = Arrivals()
        arrivals.note(["a", "b"], at: 0)
        arrivals.note(["b", "a"], at: 1)
        XCTAssertFalse(arrivals.isArriving("a", at: 1))
    }
}
