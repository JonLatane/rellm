import XCTest

@testable import RellmCore

/// What the Sessions page says about the push notifications each session registered (the web and Android pages say the same words).
final class SessionPushTests: XCTestCase {
    func testEachChannelNamesWhereItDeliversWithoutAnySecret() {
        XCTAssertEqual(SessionPush(kind: .web, target: "fcm.googleapis.com").label, "Browser (fcm.googleapis.com)")
        XCTAssertEqual(SessionPush(kind: .apns, target: "org.rellm.app", sandbox: true).label, "iOS app (org.rellm.app, sandbox)")
        XCTAssertEqual(SessionPush(kind: .fcm, target: "org.rellm.android").label, "Android app (org.rellm.android)")
        XCTAssertEqual(SessionPush(kind: .web, target: " ").label, "Browser")
    }

    func testASessionWithNoRegistrationsShowsNothingAndSeveralShareOneLine() {
        XCTAssertNil(SessionPush.summary([]))
        XCTAssertEqual(
            SessionPush.summary([SessionPush(kind: .apns, target: "org.rellm.app"), SessionPush(kind: .fcm, target: "org.rellm.android")]),
            "Push notifications: iOS app (org.rellm.app); Android app (org.rellm.android)"
        )
    }

    func testTheSessionsListCarriesEachSessionsRegistrations() {
        var token = Rellm_RefreshTokenMetadata()
        token.id = 7
        var fcm = Rellm_SessionPushRegistration()
        fcm.channel = .fcm
        fcm.target = "org.rellm.android"
        var apns = Rellm_SessionPushRegistration()
        apns.channel = .apns
        apns.target = "org.rellm.app"
        apns.sandbox = true
        token.pushRegistrations = [fcm, apns]
        let item = SessionItem(token)
        XCTAssertEqual(item.push.map(\.kind), [.fcm, .apns])
        XCTAssertTrue(item.push[1].sandbox)
        XCTAssertTrue(SessionItem(Rellm_RefreshTokenMetadata()).push.isEmpty)
    }

    func testTheBinaryFormRoundTripsTheNewField() throws {
        var registration = Rellm_SessionPushRegistration()
        registration.channel = .web
        registration.target = "web.push.apple.com"
        var token = Rellm_RefreshTokenMetadata()
        token.id = 3
        token.pushRegistrations = [registration]
        let decoded = try Rellm_RefreshTokenMetadata(serializedBytes: try token.serializedData())
        XCTAssertEqual(decoded.pushRegistrations.first?.channel, .web)
        XCTAssertEqual(decoded.pushRegistrations.first?.target, "web.push.apple.com")
    }
}
