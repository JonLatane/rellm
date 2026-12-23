import SwiftProtobuf
import XCTest

@testable import RellmCore

/// The text/email code sign-in: the web app's `ContactAuth` rules and the two-phase `Login` exchange.
final class ContactSignInTests: XCTestCase {
    func testLoginMethodsNeedTheFeatureAndAProvider() {
        XCTAssertEqual(ContactAuth.loginMethods(features: [], protocols: [.tel, .mailto]), [.password])
        XCTAssertEqual(ContactAuth.loginMethods(features: [.loginWithSms, .loginWithEmail], protocols: []), [.password])
        XCTAssertEqual(ContactAuth.loginMethods(features: [.loginWithSms], protocols: [.tel, .mailto]), [.password, .sms])
        XCTAssertEqual(ContactAuth.loginMethods(features: [.loginWithEmail, .loginWithSms], protocols: [.mailto, .tel]), [.password, .sms, .email])
    }

    func testPhoneAndEmailRules() {
        XCTAssertEqual(ContactAuth.normalizePhone(" tel:+1 (919) 555-1234 "), "+19195551234")
        XCTAssertTrue(ContactAuth.phoneLooksValid("+1 919.555.1234"))
        XCTAssertFalse(ContactAuth.phoneLooksValid("9195551234"))
        XCTAssertFalse(ContactAuth.phoneLooksValid("+0123456789"))
        XCTAssertFalse(ContactAuth.phoneLooksValid("+1234567"))
        XCTAssertEqual(ContactAuth.emailValue(" mailto:a@b.co "), "a@b.co")
        XCTAssertTrue(ContactAuth.emailLooksValid("a@b.co"))
        XCTAssertFalse(ContactAuth.emailLooksValid("a@b"))
        XCTAssertFalse(ContactAuth.emailLooksValid("a@.co"))
        XCTAssertFalse(ContactAuth.emailLooksValid("a b@c.co"))
        XCTAssertFalse(ContactAuth.emailLooksValid("a@b@c.co"))
    }

    func testSendingNeedsConsent() {
        XCTAssertFalse(ContactAuth.canSendCode(method: .sms, contact: "+19195551234", consent: false))
        XCTAssertTrue(ContactAuth.canSendCode(method: .sms, contact: "+19195551234", consent: true))
        XCTAssertFalse(ContactAuth.canSendCode(method: .email, contact: "+19195551234", consent: true))
        XCTAssertFalse(ContactAuth.canSendCode(method: .password, contact: "a@b.co", consent: true))
    }

    func testCodesAndCountdowns() {
        XCTAssertEqual(ContactAuth.sanitizeCode("12 34-5678"), "123456")
        XCTAssertTrue(ContactAuth.codeIsComplete("123456"))
        XCTAssertFalse(ContactAuth.codeIsComplete("12345"))
        XCTAssertEqual(ContactAuth.formatCountdown(581), "9:41")
        XCTAssertEqual(ContactAuth.formatCountdown(-3), "0:00")
        let now = Date(timeIntervalSince1970: 1000)
        let challenge = VerificationChallenge(
            sentTo: ["tel:+19195551234", "mailto:a@b.co"], expiresAt: now.addingTimeInterval(600), resendAvailableAt: now.addingTimeInterval(59.2))
        XCTAssertEqual(ContactAuth.sentToLabel(challenge.sentTo), "+19195551234 and a@b.co")
        XCTAssertEqual(ContactAuth.resendSecondsLeft(challenge, now: now), 60)
        XCTAssertEqual(ContactAuth.resendSecondsLeft(challenge, now: now.addingTimeInterval(120)), 0)
        XCTAssertEqual(ContactAuth.expiryNote(challenge, now: now), "Code expires in 10:00.")
        XCTAssertEqual(ContactAuth.expiryNote(challenge, now: now.addingTimeInterval(601)), "This code has expired. Send a new one.")
        XCTAssertNil(ContactAuth.expiryNote(VerificationChallenge(sentTo: []), now: now))
        XCTAssertNotNil(ContactAuth.friendlyMessage("incorrect_code"))
        XCTAssertNil(ContactAuth.friendlyMessage("invalid_credentials"))
    }

    /// Phase one answers with the challenge and adds no account; phase two, with the code, signs in. Both carry the consent,
    /// the normalized number and the device name; only the second carries the code.
    func testTwoPhaseTextSignIn() async throws {
        let fake = FakeRellm()
        fake.on("Login") { (call: FakeRellm.Call) -> Rellm_RefreshTokenResponse in
            let request = try! Rellm_LoginRequest(serializedBytes: call.body)
            var response = Rellm_RefreshTokenResponse()
            if request.sms.hasCode {
                response.refreshToken.token = "refresh-sms"
                response.accessToken.token = "access-sms"
                response.user.id = "u7"
                response.user.username = "texter"
            } else {
                response.verificationChallenge.sentTo = ["tel:" + request.sms.phoneNumber]
            }
            return response
        }
        let accounts = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: fake), deviceName: "Test Phone")
        let phone = ContactAuth.normalizePhone("+1 (919) 555-1234")

        let first = try await accounts.signIn(host: "rellm.example", contact: .sms(phone), code: nil, consent: true)
        guard case .challenge(let challenge) = first else { return XCTFail("expected a challenge, got \(first)") }
        XCTAssertEqual(challenge.sentTo, ["tel:+19195551234"])
        let bookAfterFirst = await accounts.book
        XCTAssertTrue(bookAfterFirst.rellm.isEmpty)

        let second = try await accounts.signIn(host: "rellm.example", contact: .sms(phone), code: "123456", consent: true)
        guard case .signedIn(let account) = second else { return XCTFail("expected a sign-in, got \(second)") }
        XCTAssertEqual(account.username, "texter")
        XCTAssertEqual(account.refreshToken, "refresh-sms")
        let book = await accounts.book
        XCTAssertEqual(book.rellm.map(\.id), [account.id])

        let requests = try fake.calls("Login").map { try Rellm_LoginRequest(serializedBytes: $0.body) }
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.map(\.sms.phoneNumber), ["+19195551234", "+19195551234"])
        XCTAssertEqual(requests.map(\.sms.consentToContact), [true, true])
        XCTAssertEqual(requests.map(\.sms.deviceName), ["Test Phone", "Test Phone"])
        XCTAssertEqual(requests.map(\.sms.hasCode), [false, true])
        XCTAssertEqual(requests[1].sms.code, "123456")
    }

    func testEmailSignInRequestShape() {
        let request = ContactAuth.loginRequest(.email("a@b.co"), code: "", consent: false, deviceName: nil)
        XCTAssertEqual(request.email.email, "a@b.co")
        XCTAssertFalse(request.email.hasCode)
        XCTAssertFalse(request.email.hasDeviceName)
        XCTAssertFalse(request.email.consentToContact)
    }

    func testLoginMethodsAskTheServerAndFallBackToPassword() async {
        let fake = FakeRellm()
        let accounts = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: fake), deviceName: nil)
        let before = await accounts.loginMethods(host: "rellm.example")
        XCTAssertEqual(before, [.password])
        fake.on("GetServerConfiguration") { (_: FakeRellm.Call) -> Rellm_ServerConfiguration in
            var configuration = Rellm_ServerConfiguration()
            configuration.authenticationFeatures = [.loginWithPassword, .loginWithEmail]
            configuration.supportedContactProtocols = [.mailto]
            return configuration
        }
        let after = await accounts.loginMethods(host: "rellm.example")
        XCTAssertEqual(after, [.password, .email])
    }
}

/// The admin's list of every account's sessions (`GetAccountSessions`).
final class AccountSessionsTests: XCTestCase {
    func testAdminListingIsReadAsTheAdmin() async throws {
        let fake = FakeRellm()
        fake.on("GetAccountSessions") { (call: FakeRellm.Call) -> Rellm_GetAccountSessionsResponse in
            let request = try! Rellm_GetAccountSessionsRequest(serializedBytes: call.body)
            var response = Rellm_GetAccountSessionsResponse()
            var entry = Rellm_AccountSessions()
            entry.user.userID = "u9"
            entry.user.username = "someone"
            entry.lastActiveAt = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 500))
            var device = Rellm_RefreshTokenMetadata()
            device.id = 4
            device.deviceName = "Firefox 127 on Android 14"
            entry.sessions = [device]
            response.accounts = [entry]
            response.hasMore_p = request.limit < 2
            return response
        }
        let accounts = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: fake), deviceName: nil)
        var admin = RellmAccount(host: "rellm.example", userId: "a1", username: "admin", displayName: nil, avatarMediaId: nil, refreshToken: "r")
        admin.accessToken = "admin-token"
        admin.accessTokenExpiresAt = Date().addingTimeInterval(600)
        let added = admin
        await accounts.update { $0.rellm = [added] }
        let data = RellmDataSource(endpoint: ServerEndpoint("rellm.example")!, rpc: RellmRPC(transport: fake), accounts: accounts, accountId: admin.id)

        let listing = try await data.accountSessions(limit: 1)
        XCTAssertTrue(listing.hasMore)
        XCTAssertEqual(listing.accounts.map(\.author.id), ["u9"])
        XCTAssertEqual(listing.accounts.first?.author.handle, "@someone@rellm.example")
        XCTAssertEqual(listing.accounts.first?.lastActiveAt, Date(timeIntervalSince1970: 500))
        XCTAssertEqual(listing.accounts.first?.sessions.map(\.deviceName), ["Firefox 127 on Android 14"])
        XCTAssertEqual(fake.calls("GetAccountSessions").map(\.authorization), ["admin-token"])
    }
}

final class PasswordSignInTests: XCTestCase {
    func testOnlyTheAppsOwnServerIsOfferedAPassword() {
        XCTAssertTrue(PasswordSignIn.isOffered(server: "rellm.org", ownHost: "rellm.org", otherHostsAllowed: false))
        XCTAssertTrue(PasswordSignIn.isOffered(server: "Rellm.org", ownHost: "rellm.org", otherHostsAllowed: false))
        XCTAssertFalse(PasswordSignIn.isOffered(server: "oakcity.social", ownHost: "rellm.org", otherHostsAllowed: false))
        XCTAssertFalse(PasswordSignIn.isOffered(server: "rellm.org.example.com", ownHost: "rellm.org", otherHostsAllowed: false))
    }

    func testTheDebugSwitchOffersItEverywhere() {
        XCTAssertTrue(PasswordSignIn.isOffered(server: "oakcity.social", ownHost: "rellm.org", otherHostsAllowed: true))
    }
}
