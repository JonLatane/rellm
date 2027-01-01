import XCTest

/// Opens the real app in a simulator and goes through its pages, so a screen that crashes or can't be reached fails CI. It runs on the
/// made-up accounts (`DemoAccounts`), for which nothing is sent to any server, and reads the brand's live server as the App Store
/// screenshot job does. What that server has to show changes, so these check the app's own controls, never content; with the server out
/// of reach the app falls back to its default tabs and they still hold.
@MainActor
final class SmokeTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
    }

    private func launch(_ arguments: [String] = ["-RellmScreenshotDemo", "1"]) {
        // The first launch asks to send notifications, over whatever is on screen.
        addUIInterruptionMonitor(withDescription: "A question from the system") { alert in
            for answer in ["Don’t Allow", "Don't Allow", "Allow"] where alert.buttons[answer].exists {
                alert.buttons[answer].tap()
                return true
            }
            return false
        }
        app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(tabs.firstMatch.waitForExistence(timeout: 60), "the splash never gave way to the tabs")
    }

    /// The tab bar's buttons (`TabStrip`).
    private var tabs: XCUIElementQuery { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-'")) }

    private func button(_ label: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 20), "missing: \(element)", file: file, line: line)
        element.tap()
    }

    private func openAccounts() {
        tap(button("Accounts"))
        XCTAssertTrue(button("Manage Sessions...").waitForExistence(timeout: 20))
    }

    /// Goes back from the pushed page.
    private func goBack() {
        tap(button("Back"))
        XCTAssertTrue(button("Back").waitForNonExistence(timeout: 10), "still on the pushed page")
    }

    func testEveryTabOpens() {
        launch()
        let identifiers = tabs.allElementsBoundByIndex.map(\.identifier)
        XCTAssertGreaterThan(identifiers.count, 1)
        for identifier in identifiers {
            let tab = app.buttons[identifier].firstMatch
            tap(tab)
            expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: tab)
            waitForExpectations(timeout: 10)
            // Its page, scrolled through.
            app.swipeUp()
            app.swipeDown()
        }
    }

    func testAccountsPanelAndItsSettings() {
        launch()
        openAccounts()
        XCTAssertTrue(app.descendants(matching: .any)["Demo"].exists, "the made-up accounts aren't labeled")
        tap(button("Settings"))
        XCTAssertTrue(app.staticTexts["In-App Browser"].firstMatch.waitForExistence(timeout: 10))
        tap(button("Accounts & Servers"))
        tap(button("Close"))
        XCTAssertTrue(button("Manage Sessions...").waitForNonExistence(timeout: 10))
    }

    func testSessionsAndServerInfo() {
        launch()
        openAccounts()
        tap(button("Manage Sessions..."))
        goBack()
        openAccounts()
        tap(app.buttons.matching(NSPredicate(format: "label ENDSWITH ' server info'")).firstMatch)
        goBack()
    }

    func testMessagesStarredAndTheComposer() {
        launch()
        for panel in ["Messages", "Starred"] {
            tap(button(panel))
            // (A tap on the button again closes it.)
            tap(button(panel))
        }
        tap(button("Create"))
        tap(button("New Post"))
        tap(button("Cancel"))
        XCTAssertTrue(tabs.firstMatch.waitForExistence(timeout: 10))
    }

    func testSignedOut() {
        launch([])
        tap(button("Login"))
        XCTAssertTrue(button("Settings").waitForExistence(timeout: 10))
        XCTAssertFalse(button("Manage Sessions...").exists)
    }
}
