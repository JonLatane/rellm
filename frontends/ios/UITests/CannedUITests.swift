import XCTest

/// Goes through the app's screens on a made-up world served inside the app (`-RellmCannedServer 1`, `CannedServer`): signed-in
/// accounts, posts, events, messages, media, products and settings that are the same on every run. Nothing is sent anywhere, so
/// writing (a reply, a star, a save in a form) is safe. `SmokeTests` is the counterpart against a live server.
@MainActor
final class CannedUITests: XCTestCase {
    private var app: XCUIApplication!
    private var dumped = false

    private static let host = "canned.rellm.invalid"

    override func setUp() async throws {
        continueAfterFailure = true
        dumped = false
    }

    // MARK: Helpers

    private func launch(tab: String? = nil, route: String? = nil, flags: [String] = []) {
        app = XCUIApplication()
        var arguments = ["-RellmCannedServer", "1"]
        if let tab { arguments += ["-RellmScreenshotTab", tab] }
        if let route { arguments += ["-RellmCannedRoute", route.hasPrefix("rellm-profile:") ? route : "https://\(Self.host)\(route)"] }
        for flag in flags { arguments += ["-\(flag)", "1"] }
        app.launchArguments = arguments
        app.launch()
        // (A policy to accept covers the tabs.)
        let up = NSPredicate(format: "identifier BEGINSWITH 'tab-' OR label == 'Accept and Continue'")
        XCTAssertTrue(app.buttons.matching(up).firstMatch.waitForExistence(timeout: 60), "the splash never gave way to the app")
    }

    /// A button by its label (never a tab of the bar, which can share its name with a page's button).
    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ AND NOT identifier BEGINSWITH 'tab-'", label)).firstMatch
    }

    private func button(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND NOT identifier BEGINSWITH 'tab-'", text)).firstMatch
    }

    private func text(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func missing(_ what: String, _ file: StaticString, _ line: UInt) {
        var message = "missing: \(what)"
        if !dumped {
            dumped = true
            message += "\n" + String(app.debugDescription.prefix(12_000))
        }
        XCTFail(message, file: file, line: line)
    }

    @discardableResult
    private func see(_ what: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        if text(what).waitForExistence(timeout: 20) { return true }
        missing(what, file, line)
        return false
    }

    /// Scrolls the page until `element` can be tapped (a few screens at most).
    private func reveal(_ element: XCUIElement) {
        var swipes = 0
        while swipes < 6, !(element.exists && element.isHittable) {
            app.swipeUp()
            swipes += 1
        }
    }

    @discardableResult
    private func tap(_ element: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        if !element.waitForExistence(timeout: 15) { reveal(element) }
        guard element.exists else {
            missing(name, file, line)
            return false
        }
        if !element.isHittable { reveal(element) }
        guard element.isHittable else {
            missing("\(name) (not hittable)", file, line)
            return false
        }
        element.tap()
        return true
    }

    @discardableResult
    private func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        tap(button(label), "button \(label)", file: file, line: line)
    }

    /// Taps what may or may not be there: a control whose presence depends on the screen's size or on what has loaded.
    @discardableResult
    private func tapIfThere(_ element: XCUIElement, timeout: TimeInterval = 3) -> Bool {
        guard element.waitForExistence(timeout: timeout), element.isHittable else { return false }
        element.tap()
        return true
    }

    private func back(file: StaticString = #filePath, line: UInt = #line) {
        tap("Back", file: file, line: line)
    }

    private func scrollThrough(_ times: Int = 3) {
        for _ in 0..<times { app.swipeUp() }
        for _ in 0..<times { app.swipeDown() }
    }

    private func type(into field: XCUIElement, _ words: String, _ name: String) {
        if tap(field, name) { field.typeText(words) }
    }

    // MARK: Feeds

    func testHomeAndPostsFeeds() {
        launch()
        see("Canned pinned notice")
        scrollThrough(4)
        tap(app.buttons["tab-tab:/posts"].firstMatch, "the Posts tab")
        see("Canned hello")
        tapIfThere(button(containing: "star"))
        tapIfThere(button("Save"))
        scrollThrough(5)
        let search = app.textFields.firstMatch
        type(into: search, "canned", "the search field")
        tapIfThere(button("Clear search"))
        tapIfThere(button(containing: "Subscribe"))
    }

    func testPostPageReplyAndManage() {
        launch(route: "/post/p1")
        see("The first reply.")
        scrollThrough(1)
        tapIfThere(button(containing: "Star"))
        tapIfThere(button("Save"))
        if tap("Reply") {
            type(into: app.textViews.firstMatch, "A canned answer", "the reply's text")
            tap("Cancel")
        }
        for (item, done) in [("Edit", "Cancel"), ("Edit Tags", "Cancel")] {
            if tap("Manage"), tap(item) { tapIfThere(button(done), timeout: 10) }
        }
        if tap("Manage") {
            if tap("Delete") { tapIfThere(button("Cancel"), timeout: 10) }
        }
    }

    func testMediaInAPost() {
        launch(route: "/post/p2")
        see("A video and a sound.")
        if tapIfThere(button(containing: "Play video"), timeout: 15) {
            tapIfThere(button("Pause"), timeout: 10)
            tapIfThere(button("Play"))
            tapIfThere(button("Queue"))
            tapIfThere(button("Done"))
            if tapIfThere(button("Full screen")) {
                tapIfThere(button("Queue"))
                tapIfThere(button("Done"))
                tapIfThere(button("Close"), timeout: 10)
            }
        }
        if tapIfThere(button(containing: "Play audio"), timeout: 10) {
            tapIfThere(button("Pause"), timeout: 10)
            tapIfThere(button("Play"))
            tapIfThere(button("Next"))
            tapIfThere(button("Previous"))
            tapIfThere(button("Queue"))
            tapIfThere(button("Done"))
            tapIfThere(button("Stop, clear the queue and close the player"))
        }
        if tapIfThere(button("A test pattern")) {
            app.swipeLeft()
            tapIfThere(button("Details"))
            tapIfThere(button("Close"), timeout: 10)
        }
    }

    // MARK: Events

    func testEventsCalendarAndLayouts() {
        launch(tab: "events")
        see("Canned picnic")
        for span in ["Week", "Day", "Month"] {
            tap(span)
            tapIfThere(button(containing: "Next "))
            tapIfThere(button(containing: "Previous "))
            tapIfThere(button("Today"))
            app.swipeLeft()
            app.swipeRight()
        }
        tapIfThere(button("Week"))
        if tapIfThere(button(containing: "events"), timeout: 5) || tapIfThere(text("Canned stand-up")) {
            tapIfThere(button("Next event"))
            tapIfThere(button("Previous event"))
            tapIfThere(button("Close"))
        }
        tapIfThere(button("Month"))
        if tapIfThere(text("Canned meetup")) {
            tapIfThere(button("Next event"))
            tapIfThere(button("Close"))
        }
        for layout in ["List", "Grid", "Row", "Calendar"] {
            tap(layout)
            scrollThrough(2)
        }
        tap("List")
        type(into: app.textFields.firstMatch, "picnic", "the search field")
        tapIfThere(button("Clear search"))
    }

    func testEventPageAndItsSheets() {
        launch(route: "/event/e1")
        see("Canned picnic")
        see("3 occasions")
        scrollThrough(3)
        for item in ["Edit Event", "Time & Place", "RSVP Settings", "Add More"] {
            if tap("Manage"), tap(item) { tapIfThere(button("Cancel"), timeout: 10) }
        }
        for item in ["Delete Occasion", "Delete Event"] {
            if tap("Manage"), tap(item) { tapIfThere(button("Cancel"), timeout: 10) }
        }
        tapIfThere(button(containing: "Remove my RSVP"))
        tapIfThere(button("Save"))
    }

    // MARK: People and profiles

    func testPeopleProfilesAndFollowers() {
        launch(tab: "people")
        see("Riley Rivers")
        if tap(text("Riley Rivers"), "Riley's row") {
            see("riley")
            scrollThrough(3)
            if tapIfThere(button(containing: "Followers"), timeout: 10) {
                see("Riley Rivers")
                back()
            }
            if tapIfThere(button(containing: "Following"), timeout: 5) { tapIfThere(button("Back")) }
            tapIfThere(button("Message"))
            tapIfThere(button("Cancel"))
            back()
        }
        type(into: app.textFields.firstMatch, "riley", "the search field")
    }

    func testOwnProfileAndEditing() {
        launch(route: "rellm-profile:?kind=rellm&user=casey&host=\(Self.host)")
        see("Casey Canned")
        if tapIfThere(button(containing: "Follow Requests"), timeout: 15) {
            tapIfThere(button("Approve"), timeout: 10)
            back()
        }
        if tapIfThere(button("Edit Federated Profiles")) { tapIfThere(button("Done")) }
        if tap("Edit Profile") {
            scrollThrough(4)
            if tapIfThere(button("Choose from My Media")) { tapIfThere(button("Cancel"), timeout: 10) }
            if tapIfThere(button("Change Password")) { tapIfThere(button("Cancel")) }
            if tapIfThere(button("Delete Account")) { tapIfThere(button("Cancel"), timeout: 10) }
            tapIfThere(button("Save"))
        }
    }

    // MARK: Messages

    func testMessagesThreadsTagsAndOrders() {
        launch(route: "/messages")
        see("Canned plans")
        if tap(text("Riley Rivers"), "the conversation with Riley") {
            see("canned picnic")
            let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
            type(into: field, "Yes!", "the reply box")
            tapIfThere(button("Send"))
            back()
        }
        if tapIfThere(button("New message")) { tapIfThere(button("Cancel"), timeout: 10) }
        if tap(button(containing: "Tags"), "the Tags tab") {
            tapIfThere(button("View post"))
            tapIfThere(button("Back"))
            tapIfThere(button("Approve"))
        }
        for tab in ["Subscriptions", "Fulfillment"] {
            if tap(button(containing: tab), "the \(tab) tab"), tapIfThere(text("Canned Club"), timeout: 10) {
                let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
                type(into: field, "A canned note", "the note box")
                tapIfThere(button("Send note"))
                tapIfThere(button("Back"))
            }
        }
    }

    func testMessagesAndStarredPanels() {
        launch(tab: "posts")
        see("Canned hello")
        tapIfThere(button(containing: "Star,"))
        tapIfThere(button("Save"))
        if tap("Messages") {
            see("Canned plans")
            tapIfThere(text("Riley Rivers"))
            tapIfThere(button("Open Messages as a page"), timeout: 10)
            tapIfThere(button("Back"))
        }
        launch(tab: "posts")
        if tap("Starred") {
            for tab in ["Saved", "Server"] {
                tapIfThere(button(containing: tab))
                scrollThrough(1)
            }
            tapIfThere(button("Open Starred as a page"), timeout: 10)
            scrollThrough(2)
        }
    }

    // MARK: Media

    func testMediaPages() {
        for tab in ["video", "audio", "images", "media"] {
            launch(tab: tab)
            see("Canned")
            scrollThrough(3)
            if tapIfThere(button("More"), timeout: 10) {
                if tapIfThere(button("Edit Details")) {
                    scrollThrough(2)
                    tapIfThere(button("Cancel"), timeout: 10)
                    tapIfThere(button("Discard Changes"))
                } else {
                    tapIfThere(button("Copy Link"))
                }
            }
            if tapIfThere(button(containing: "Play video"), timeout: 5) {
                tapIfThere(button("Pause"), timeout: 10)
                tapIfThere(button("Full screen"))
                tapIfThere(button("Close"), timeout: 10)
            }
            if tapIfThere(button(containing: "Play audio"), timeout: 5) {
                tapIfThere(button("Queue"), timeout: 10)
                tapIfThere(button("Done"))
            }
            if tapIfThere(button(containing: "Canned photo")) || tapIfThere(app.images.matching(NSPredicate(format: "label CONTAINS 'Canned'")).firstMatch) {
                app.swipeLeft()
                tapIfThere(button("Details"))
                tapIfThere(button("Close"), timeout: 10)
            }
        }
    }

    func testMyMedia() {
        launch()
        if tap("Accounts"), tap(button(containing: "My Media"), "My Media") {
            see("Canned photo")
            for kind in ["Video", "Audio", "Images", "All"] { tapIfThere(button(kind)) }
            for tab in ["Starred", "Saved", "My Media"] {
                tapIfThere(button(tab))
                scrollThrough(1)
            }
        }
    }

    // MARK: Market

    func testMarketAndItsAdministration() {
        launch(tab: "market")
        see("Canned Club")
        scrollThrough(4)
        if tapIfThere(button(containing: "New Product"), timeout: 5) { tapIfThere(button("Cancel"), timeout: 10) }
        if tapIfThere(button("Edit")) { tapIfThere(button("Cancel"), timeout: 10) }
        if tapIfThere(button("Set App Store Price")) { tapIfThere(button("Cancel")) }
        tapIfThere(button("Refresh App Store Status"))
        if tapIfThere(button("Connect to App Store Connect")) { scrollThrough(1) }
    }

    // MARK: Server settings

    func testEveryServerSettingsForm() {
        launch(route: "/post/p1")
        tap("Back")
        guard tap("Accounts"), tap(button(containing: "Canned Commons server info"), "the server's info button") else { return }
        see("Theme and navigation")
        let forms = [
            "About", "Theme and navigation", "People", "Groups", "Posts", "Events", "Media", "Search", "Permissions", "Sign-in and contact",
            "Market and payments", "Federation", "CDN", "Cluster", "Status",
        ]
        for form in forms {
            guard tap(form) else { continue }
            scrollThrough(form == "Sign-in and contact" || form == "Theme and navigation" ? 5 : 2)
            if form == "Theme and navigation" {
                if tapIfThere(button("Add Tab")) { tapIfThere(button("A post")) }
            }
            back()
        }
    }

    func testServerInfoForSomeoneWhoIsNotAnAdmin() {
        launch(flags: ["RellmCannedSignedOut"])
        guard tap("Login"), tap(button(containing: "server info"), "the server's info button") else { return }
        see("Canned Commons")
        scrollThrough(8)
    }

    // MARK: Accounts

    func testAccountsPanelSettingsAndSessions() {
        launch()
        guard tap("Accounts") else { return }
        see("casey")
        tapIfThere(button("View Profile"))
        tap("Settings")
        scrollThrough(3)
        if tapIfThere(button("Debug")) {
            scrollThrough(2)
            for name in ["Show Posts linked to Custom Tabs", "Detect Live Activities", "Live Activity Guides"] {
                tapIfThere(app.switches[name].firstMatch)
            }
        }
        tapIfThere(button("Accounts & Servers"))
        if tap(button(containing: "Manage Sessions"), "Manage Sessions...") {
            see("Canned Laptop")
            scrollThrough(1)
            if tapIfThere(button("Rename")) { tapIfThere(button("Cancel")) }
            if tapIfThere(button("Pause refreshing")) { tapIfThere(button("Resume refreshing")) }
            if tapIfThere(button("Admin")) {
                see("Riley Rivers")
                tapIfThere(text("Riley Rivers"))
                scrollThrough(1)
            }
        }
    }

    func testAddingAnAccountAndCreatingOne() {
        launch(flags: ["RellmCannedSignedOut"])
        guard tap("Login") else { return }
        tapIfThere(button(containing: "Add Account"))
        for field in app.textFields.allElementsBoundByIndex.prefix(2) where field.isHittable { field.tap() }
        for method in ["Text message", "Email", "Password"] { tapIfThere(button(method)) }
        type(into: app.textFields["Username"].firstMatch, "casey", "the username")
        type(into: app.secureTextFields["Password"].firstMatch, "patterns123", "the password")
        if tapIfThere(button("Create Account")) {
            see("Privacy")
            tapIfThere(button("Cancel"))
        }
        tapIfThere(button("Mastodon"))
        tapIfThere(button("Bluesky"))
        tapIfThere(button("Rellm"))
    }

    func testAChangedPolicyIsPutToTheReader() {
        launch(flags: ["RellmCannedPolicy"])
        see("Privacy Policy")
        scrollThrough(2)
        if tap("Accept and Continue") {
            XCTAssertTrue(button("Accept and Continue").waitForNonExistence(timeout: 15))
        }
    }

    // MARK: Federated networks and the browser

    func testMastodonAndBlueskyPosts() {
        launch(tab: "posts")
        see("Canned hello")
        for words in ["A plain canned toot", "A plain canned skeet"] {
            if !text(words).exists { reveal(text(words)) }
            if tapIfThere(text(words)) {
                scrollThrough(2)
                tapIfThere(button("Back"))
            }
        }
    }

    func testTheInAppBrowser() {
        launch(flags: ["RellmCannedBrowser"])
        guard tap("Browser") else { return }
        type(into: app.textFields.firstMatch, "canned.rellm.invalid/page\n", "the address field")
        tapIfThere(button(containing: "New Tab"))
        tapIfThere(button("Close Tab"))
        if tapIfThere(button("History")) { tapIfThere(button("Done")) }
    }
}
