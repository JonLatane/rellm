import XCTest

@testable import RellmCore

final class AccountsCardGeometryTests: XCTestCase {
    func testAWideWindowGetsTheFullCard() {
        XCTAssertEqual(AccountsCardGeometry.width(available: 1000), 400)
        XCTAssertEqual(AccountsCardGeometry.width(available: 400), 400)
    }

    /// The Duo's closed screen in portrait: 466 pt wide, 85 pt of it the side strip, 12 pt of margin each side.
    func testANarrowWindowGetsOnlyTheRoomItHas() {
        XCTAssertEqual(AccountsCardGeometry.width(available: 466 - 85 - 24), 357)
        XCTAssertEqual(AccountsCardGeometry.width(available: 369), 369)
    }

    func testNoRoomIsNoCardAndNeverNegative() {
        XCTAssertEqual(AccountsCardGeometry.width(available: 0), 0)
        XCTAssertEqual(AccountsCardGeometry.width(available: -20), 0)
    }

    func testAnUnboundedProposalFallsBackToTheMaximum() {
        XCTAssertEqual(AccountsCardGeometry.width(available: .infinity), 400)
        XCTAssertEqual(AccountsCardGeometry.width(available: .nan), 400)
    }
}
