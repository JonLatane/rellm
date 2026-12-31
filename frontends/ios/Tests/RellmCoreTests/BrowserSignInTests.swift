import SwiftProtobuf
import XCTest

@testable import RellmCore

/// `FederatedCrypto` against the Elm web app's own code: `webPayload` was made by `public/index.html`'s `federatedAuthEncrypt` algorithm
/// (WebCrypto, Node) -- the same vector the Android `FederatedCryptoTests` reads.
final class FederatedCryptoTests: XCTestCase {
    private let webPublicKey = "BPigieZHCj-fbhOjQPXNQp3ySUnq9xVIcebdmfiXAX7WOsipFmkotiEWVrFck5KllEFi0L8bXnrIEr2nPCY5iKg"
    private let webPrivateKey = "MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgmzWSFlNfHyDHrT4lmYObw4QH77votfDhHIM88zjCIQuhRANCAAT4oInmRwo_n24To0D1zUKd8klJ6vcVSHHm3Zn4lwF-1jrIqRZpKLYhFlaxXJOSpZRBYtC_G156yBK9pzwmOYio"
    private let webPlaintext = "{\"server\":\"bullcity.social\",\"refreshToken\":{\"token\":\"refresh-token-value\",\"expiresAt\":null},\"accessToken\":{\"token\":\"access-token-value\",\"expiresAt\":1790000000000}}"
    private let webPayload = "BCA_qfIwFZbaC1egfjqEdg2iJdAGoVXtSVn08Dv1Geqg6nZfKDmfZ_xVbBQVQlBpMGIquB0ng50y-El6KXBlxEI.weeZJOHXNQsxeMgn.sP_2G_DwanGptBwW3xNyrGV6whgTCI5e1wY0ioyr7k-sUiSHcV_BUaEwwAEPYeYOaI6sAeRh2Mwy8QV1gmggAc0ttJKNyQl7eqd0wPHCiR8o1lTZFpgvazM6H8Jxe3mpUP57yE-exzXwg5Ib2ChP1P8IpZz4suy9ioSbZChjClixe7cc6VupP41Xyg9Pxm48OdCRqcAWtUh85Tbxqdq_kk94fufygVfSECL9eQ2VP0Eguls"

    func testDecryptsWhatTheWebAppEncrypted() throws {
        XCTAssertEqual(try FederatedCrypto.decrypt(privateKey: webPrivateKey, encoded: webPayload), webPlaintext)
    }

    func testRoundTripsThroughItsOwnKeys() throws {
        let keys = FederatedCrypto.generateKeys()
        let payload = try FederatedCrypto.encrypt(publicKey: keys.publicKey, plaintext: "{\"server\":\"rellm.org\"}")
        XCTAssertEqual(try FederatedCrypto.decrypt(privateKey: keys.privateKey, encoded: payload), "{\"server\":\"rellm.org\"}")
        XCTAssertNotEqual(payload, try FederatedCrypto.encrypt(publicKey: keys.publicKey, plaintext: "{\"server\":\"rellm.org\"}"), "a fresh ephemeral key and IV every time")
        XCTAssertEqual(FederatedCrypto.decodeBase64URL(keys.publicKey)?.count, 65)
    }

    func testWhatTheAppEncryptsHasTheWebFormat() throws {
        let parts = try FederatedCrypto.encrypt(publicKey: webPublicKey, plaintext: "x").split(separator: ".").map(String.init)
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(FederatedCrypto.decodeBase64URL(parts[0])?.count, 65)
        XCTAssertEqual(FederatedCrypto.decodeBase64URL(parts[1])?.count, 12)
        XCTAssertEqual(try FederatedCrypto.decrypt(privateKey: webPrivateKey, encoded: FederatedCrypto.encrypt(publicKey: webPublicKey, plaintext: "x")), "x")
    }

    func testRefusesAPayloadForAnotherKeyOrAlteredOrMalformed() throws {
        let other = FederatedCrypto.generateKeys()
        XCTAssertThrowsError(try FederatedCrypto.decrypt(privateKey: other.privateKey, encoded: webPayload))
        let parts = webPayload.split(separator: ".").map(String.init)
        let sealed = parts[2]
        let flipped = String(sealed.dropLast(2)) + (sealed.hasSuffix("AA") ? "BB" : "AA")
        XCTAssertThrowsError(try FederatedCrypto.decrypt(privateKey: webPrivateKey, encoded: "\(parts[0]).\(parts[1]).\(flipped)"))
        XCTAssertThrowsError(try FederatedCrypto.decrypt(privateKey: webPrivateKey, encoded: "\(parts[0]).\(parts[1])"))
        XCTAssertThrowsError(try FederatedCrypto.decrypt(privateKey: webPrivateKey, encoded: "a.b.c"))
        XCTAssertThrowsError(try FederatedCrypto.decrypt(privateKey: webPrivateKey, encoded: ""))
    }
}

final class BrowserSignInLinkTests: XCTestCase {
    func testOnlyThisAppsOwnReturnLinkCounts() {
        func payload(_ link: String, host: String = "rellm.org") -> String? { BrowserSignInLink.payload(of: URL(string: link)!, host: host) }
        XCTAssertEqual(payload("https://rellm.org/auth/app/abc-D_1.e.f"), "abc-D_1.e.f")
        XCTAssertEqual(payload("https://www.rellm.org/auth/app/abc"), "abc")
        XCTAssertEqual(payload("https://localhost:8443/auth/app/abc", host: "localhost:8443"), "abc")
        XCTAssertNil(payload("https://other.example/auth/app/abc"), "another host")
        XCTAssertNil(payload("http://rellm.org/auth/app/abc"), "not https")
        XCTAssertNil(payload("https://rellm.org/auth/from/abc"), "another path")
        XCTAssertNil(payload("https://rellm.org/auth/app/"), "no payload")
        XCTAssertNil(payload("https://rellm.org/auth/app/a%20b"), "characters a payload never has")
        XCTAssertNil(payload("https://rellm.org:444/auth/app/abc"), "another port")
    }
}

final class BrowserSignInPayloadTests: XCTestCase {
    func testTellsACodeFromEncryptedTokens() {
        typealias Payload = BrowserSignInLink.Payload
        // What the web app makes (`FederatedAuthTests.elm`).
        XCTAssertEqual(Payload("a-b_c.YnVsbGNpdHkuc29jaWFsOjg0NDM"), .code("a-b_c", server: "bullcity.social:8443"))
        XCTAssertEqual(Payload("a.b.c"), .encrypted("a.b.c"))
        for malformed in ["", "a", ".", "a.", ".YQ", "a.*", "a.b.c.d"] { XCTAssertNil(Payload(malformed), malformed) }
    }
}

/// A server that answers with a one-time code (`RedeemSignInCode`).
final class BrowserSignInCodeTests: XCTestCase {
    private func service(_ pending: InMemorySecretStore, _ fake: FakeRellm) -> AccountService {
        AccountService(store: InMemorySecretStore(), browserPending: pending, rpc: RellmRPC(transport: fake), deviceName: "Test Phone")
    }

    private func challenge(of url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code_challenge" }?.value
    }

    private func payload(_ code: String, from server: String = "bullcity.social") -> String { "\(code).\(PKCE.base64URL(Array(server.utf8)))" }

    /// A server that made code `good` for the sign-in at `url`, as the real one judges it.
    private func answer(_ fake: FakeRellm, for url: URL) {
        let expected = challenge(of: url)
        fake.on("RedeemSignInCode") { call in
            let request = try Rellm_RedeemSignInCodeRequest(serializedBytes: call.body)
            guard request.code == "good", PKCE.challenge(for: request.codeVerifier) == expected else {
                return .failure(RPCError(code: RPCError.invalidArgument, message: "sign_in_code_invalid"))
            }
            var response = Rellm_RefreshTokenResponse()
            response.user.id = "u1"
            response.user.username = "jon"
            response.refreshToken.token = "refresh-1"
            response.accessToken.token = "access-1"
            let bytes: [UInt8] = try response.serializedBytes()
            return .success(bytes)
        }
    }

    private func assertRefused(_ accounts: AccountService, _ payload: String, line: UInt = #line) async {
        do { _ = try await accounts.finishBrowserSignIn(payload: payload); XCTFail("expected a refusal", line: line) } catch {
            XCTAssertEqual(error as? AccountError, .signInRefused, line: line)
        }
    }

    func testTheCodeIsTradedForASessionWithTheSecretTheLinkOnlyHashed() async throws {
        let pending = InMemorySecretStore()
        let fake = FakeRellm()
        let request = try await service(pending, fake).beginBrowserSignIn(server: "bullcity.social", returnHost: "rellm.org")
        XCTAssertEqual(challenge(of: request.url)?.count, 43)
        answer(fake, for: request.url)

        // A new service: the app was ended while the browser was open.
        let account = try await service(pending, fake).finishBrowserSignIn(payload: payload("good"))

        XCTAssertEqual(account.username, "jon")
        XCTAssertEqual(account.host, "bullcity.social")
        XCTAssertEqual(account.refreshToken, "refresh-1")
        let sent = try fake.calls("RedeemSignInCode").map { try Rellm_RedeemSignInCodeRequest(serializedBytes: $0.body) }
        XCTAssertEqual(sent.map(\.deviceName), ["Test Phone"])
        XCTAssertFalse(request.url.absoluteString.contains(sent[0].codeVerifier))
        XCTAssertNil(try pending.read(), "the secret is spent")
        do { _ = try await service(pending, fake).finishBrowserSignIn(payload: payload("good")); XCTFail() } catch {
            XCTAssertEqual(error as? AccountError, .noPendingSignIn)
        }
    }

    func testAnotherServersCodeIsRefusedWithoutSendingItTheSecret() async throws {
        let fake = FakeRellm()
        let accounts = service(InMemorySecretStore(), fake)
        let request = try await accounts.beginBrowserSignIn(server: "bullcity.social", returnHost: "rellm.org")
        answer(fake, for: request.url)
        await assertRefused(accounts, payload("good", from: "evil.example"))
        XCTAssertTrue(fake.calls("RedeemSignInCode").isEmpty)
    }

    func testARefusedCodeLeavesTheSignInWaiting() async throws {
        let fake = FakeRellm()
        let accounts = service(InMemorySecretStore(), fake)
        let request = try await accounts.beginBrowserSignIn(server: "bullcity.social", returnHost: "rellm.org")
        answer(fake, for: request.url)
        await assertRefused(accounts, payload("forged"))
        let account = try await accounts.finishBrowserSignIn(payload: payload("good"))
        XCTAssertEqual(account.username, "jon")
    }
}

/// A server from before one-time codes, which answers with encrypted tokens.
final class BrowserSignInServiceTests: XCTestCase {
    private func service(_ pending: InMemorySecretStore, _ fake: FakeRellm = FakeRellm(), now: @escaping @Sendable () -> Date = { Date() }) -> AccountService {
        AccountService(store: InMemorySecretStore(), browserPending: pending, rpc: RellmRPC(transport: fake), deviceName: "Test Phone", now: now)
    }

    private func answeringCurrentUser() -> FakeRellm {
        let fake = FakeRellm()
        var user = Rellm_User()
        user.id = "u1"
        user.username = "jon"
        user.realName = "Jon"
        let answer = user
        fake.on("GetCurrentUser") { _ in answer }
        return fake
    }

    private func publicKey(of url: URL) -> String {
        let text = url.absoluteString
        return String(text[text.range(of: "/auth/to/")!.upperBound...].prefix { $0 != "@" })
    }

    private func payload(for url: URL, server: String = "bullcity.social", refresh: String = "refresh-1", access: String = "access-1") throws -> String {
        try FederatedCrypto.encrypt(
            publicKey: publicKey(of: url),
            plaintext: "{\"server\":\"\(server)\",\"refreshToken\":{\"token\":\"\(refresh)\",\"expiresAt\":null},\"accessToken\":{\"token\":\"\(access)\",\"expiresAt\":1790000000000}}")
    }

    func testTheLinkNamesTheServersOwnSignInPageAndThisAppsHost() async throws {
        let request = try await service(InMemorySecretStore()).beginBrowserSignIn(server: " https://BullCity.Social/about ", returnHost: "rellm.org")
        XCTAssertEqual(request.server, "bullcity.social")
        XCTAssertTrue(request.url.absoluteString.hasPrefix("https://bullcity.social/auth/to/"), request.url.absoluteString)
        XCTAssertTrue(request.url.absoluteString.contains("@rellm.org?app=1&code_challenge="), request.url.absoluteString)
        XCTAssertEqual(publicKey(of: request.url).count, 87, "a raw P-256 point, base64url")
    }

    func testAKeyThatCannotBeSavedStopsTheSignInBeforeTheBrowserIsOpened() async {
        struct Broken: SecretStore {
            struct Failure: Error {}
            func read() throws -> Data? { nil }
            func write(_ data: Data?) throws { throw Failure() }
        }
        let accounts = AccountService(store: InMemorySecretStore(), browserPending: Broken(), rpc: RellmRPC(transport: FakeRellm()), deviceName: "Test Phone")
        do {
            _ = try await accounts.beginBrowserSignIn(server: "bullcity.social", returnHost: "rellm.org")
            XCTFail("expected storageFailed")
        } catch { XCTAssertEqual(error as? AccountError, .storageFailed) }
    }

    func testAnInvalidServerOrReturnHostIsRefused() async {
        let accounts = service(InMemorySecretStore())
        do { _ = try await accounts.beginBrowserSignIn(server: "not a host", returnHost: "rellm.org"); XCTFail() } catch { XCTAssertEqual(error as? AccountError, .unknownAccount) }
        do { _ = try await accounts.beginBrowserSignIn(server: "bullcity.social", returnHost: ""); XCTFail() } catch { XCTAssertEqual(error as? AccountError, .unknownAccount) }
    }

    func testTheReturnedLinkSignsInAsWhoeverTheServerSaysAndSurvivesTheProcessBeingEnded() async throws {
        let pending = InMemorySecretStore()
        let request = try await service(pending).beginBrowserSignIn(server: "bullcity.social", returnHost: "rellm.org")
        let reborn = service(pending, answeringCurrentUser())
        let waitingOn = await reborn.pendingBrowserSignInServer()
        XCTAssertEqual(waitingOn, "bullcity.social")
        let fake = answeringCurrentUser()
        let account = try await service(pending, fake).finishBrowserSignIn(payload: try payload(for: request.url))
        XCTAssertEqual(account.username, "jon")
        XCTAssertEqual(account.host, "bullcity.social")
        XCTAssertEqual(account.refreshToken, "refresh-1")
        XCTAssertEqual(account.accessToken, "access-1")
        XCTAssertEqual(account.accessTokenExpiresAt, Date(timeIntervalSince1970: 1_790_000_000))
        XCTAssertEqual(fake.calls("GetCurrentUser").map(\.authorization), ["access-1"], "who signed in is read from the server itself")
        XCTAssertNil(try pending.read(), "the one-time key is spent")
    }

    func testALinkCanBeUsedOnlyOnce() async throws {
        let accounts = service(InMemorySecretStore(), answeringCurrentUser())
        let request = try await accounts.beginBrowserSignIn(server: "bullcity.social", returnHost: "rellm.org")
        let link = try payload(for: request.url)
        _ = try await accounts.finishBrowserSignIn(payload: link)
        do { _ = try await accounts.finishBrowserSignIn(payload: link); XCTFail() } catch { XCTAssertEqual(error as? AccountError, .noPendingSignIn) }
    }

    func testALinkForAnotherKeyIsRefusedAndLeavesTheSignInWaiting() async throws {
        let pending = InMemorySecretStore()
        let accounts = service(pending, answeringCurrentUser())
        let request = try await accounts.beginBrowserSignIn(server: "bullcity.social", returnHost: "rellm.org")
        let foreign = try FederatedCrypto.encrypt(publicKey: FederatedCrypto.generateKeys().publicKey, plaintext: "{\"server\":\"bullcity.social\"}")
        do { _ = try await accounts.finishBrowserSignIn(payload: foreign); XCTFail() } catch { XCTAssertEqual(error as? AccountError, .signInRefused) }
        do { _ = try await accounts.finishBrowserSignIn(payload: "garbage"); XCTFail() } catch { XCTAssertEqual(error as? AccountError, .signInRefused) }
        XCTAssertNotNil(try pending.read())
        let account = try await accounts.finishBrowserSignIn(payload: try payload(for: request.url))
        XCTAssertEqual(account.username, "jon")
    }

    func testALinkFromAnotherServerThanTheOneAskedForIsRefused() async throws {
        let accounts = service(InMemorySecretStore(), answeringCurrentUser())
        let request = try await accounts.beginBrowserSignIn(server: "bullcity.social", returnHost: "rellm.org")
        do { _ = try await accounts.finishBrowserSignIn(payload: try payload(for: request.url, server: "evil.example")); XCTFail() } catch {
            XCTAssertEqual(error as? AccountError, .signInRefused)
        }
        let book = await accounts.book
        XCTAssertTrue(book.rellm.isEmpty)
    }

    func testASignInThatWasNotStartedHereOrHasExpiredIsRefused() async throws {
        final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1000) }
        let clock = Clock()
        let accounts = service(InMemorySecretStore(), answeringCurrentUser()) { clock.now }
        do { _ = try await accounts.finishBrowserSignIn(payload: "a.b.c"); XCTFail() } catch { XCTAssertEqual(error as? AccountError, .noPendingSignIn) }
        let request = try await accounts.beginBrowserSignIn(server: "bullcity.social", returnHost: "rellm.org")
        clock.now = clock.now.addingTimeInterval(AccountService.pendingSignInSeconds + 1)
        let waitingOn = await accounts.pendingBrowserSignInServer()
        XCTAssertNil(waitingOn)
        do { _ = try await accounts.finishBrowserSignIn(payload: try payload(for: request.url)); XCTFail() } catch {
            XCTAssertEqual(error as? AccountError, .noPendingSignIn)
        }
    }

    func testCancellingForgetsTheKey() async throws {
        let pending = InMemorySecretStore()
        let accounts = service(pending)
        _ = try await accounts.beginBrowserSignIn(server: "bullcity.social", returnHost: "rellm.org")
        await accounts.cancelBrowserSignIn()
        XCTAssertNil(try pending.read())
        let waitingOn = await accounts.pendingBrowserSignInServer()
        XCTAssertNil(waitingOn)
    }
}
