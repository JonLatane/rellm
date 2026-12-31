import XCTest

@testable import RellmCore

final class SignOutQuestionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 100 * 86_400)

    private func session(_ id: UInt64, daysAgo: Double, thisDevice: Bool = false, name: String = "Phone") -> SessionItem {
        var token = Rellm_RefreshTokenMetadata()
        token.id = id
        token.deviceName = name
        token.isThisDevice = thisDevice
        token.lastActiveAt = .init(date: now.addingTimeInterval(-daysAgo * 86_400))
        return SessionItem(token)
    }

    private func rows(_ items: [SessionItem]) -> [String] { SessionListRow.rows(items, now: now).map(\.id) }

    func testThisDeviceIsFirstAndEachButtonStandsAboveWhatItSignsOut() {
        XCTAssertEqual(
            rows([session(1, daysAgo: 60), session(2, daysAgo: 1), session(3, daysAgo: 90, thisDevice: true), session(4, daysAgo: 45), session(5, daysAgo: 2)]),
            ["session-3", "sign-out-everywhere-else", "session-2", "session-5", "sign-out-inactive", "session-4", "session-1"])
    }

    func testAButtonWithNothingToDoIsNotThere() {
        XCTAssertEqual(rows([session(1, daysAgo: 0, thisDevice: true), session(2, daysAgo: 1)]), ["session-1", "sign-out-everywhere-else", "session-2"])
        XCTAssertEqual(rows([session(1, daysAgo: 60, thisDevice: true)]), ["session-1"])
        XCTAssertEqual(rows([]), [])
    }

    /// The web app's `SignOutTests` and Android's `SignOutQuestionTests` expect the same words: change them in all three or in none.
    func testTheQuestionsAreTheOnesTheOtherClientsAsk() {
        let account = "jon@rellm.org"
        let one = SignOutQuestion(.session(session(1, daysAgo: 1)), account: account)
        XCTAssertEqual([one.heading, one.message, one.action], ["Sign Out “Phone”?", "It will need to sign in again to use jon@rellm.org.", "Sign Out"])
        XCTAssertEqual(SignOutQuestion(.session(session(1, daysAgo: 1, name: " ")), account: account).heading, "Sign Out “Unnamed device”?")
        let others = SignOutQuestion(.signOutEverywhereElse, account: account)
        XCTAssertEqual([others.heading, others.message], ["Sign Out Everywhere Else?", "Every device but this one will need to sign in again to use jon@rellm.org."])
        let inactive = SignOutQuestion(.signOutInactive, account: account)
        XCTAssertEqual(
            [inactive.heading, inactive.message],
            ["Sign Out Sessions Inactive For A Month?", "Devices that haven’t used jon@rellm.org for a month will need to sign in again."])
        let whole = SignOutQuestion(account: account)
        XCTAssertEqual([whole.heading, whole.message], ["Sign Out?", "Sign out of jon@rellm.org on this device? You’ll need to sign in again to use it."])
        let disconnect = SignOutQuestion(disconnecting: "@jon.example")
        XCTAssertEqual(
            [disconnect.heading, disconnect.message, disconnect.action],
            ["Disconnect?", "Disconnect @jon.example from this device? You’ll need to connect it again to use it.", "Disconnect"])
    }
}
