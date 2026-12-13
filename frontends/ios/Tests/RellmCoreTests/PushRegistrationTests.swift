import SwiftProtobuf
import XCTest

@testable import RellmCore

final class PushPlanTests: XCTestCase {
    private let device = PushDevice(token: String(repeating: "ab", count: 32), bundleId: "org.rellm.app", sandbox: false)

    private func account(_ id: String, enabled: Bool = true, needsPassword: Bool = false) -> RellmAccount {
        var account = RellmAccount(host: "\(id).example", userId: id, username: id, refreshToken: "r")
        account.enabled = enabled
        account.needsPassword = needsPassword
        return account
    }

    func testTheTokenIsLowercaseHex() {
        let device = PushDevice(deviceToken: Data([0x00, 0xAB, 0x0F, 0xFF]), bundleId: "x", sandbox: true)
        XCTAssertEqual(device.token, "00ab0fff")
    }

    func testEverySwitchedOnSignedInAccountRegistersAndTheOthersUnregisterOnce() {
        var state = PushRegistrations()
        let accounts = [account("a"), account("b", enabled: false), account("c", needsPassword: true)]
        let first = state.plan(accounts: accounts, device: device, enabled: true)
        XCTAssertEqual(first, [.register(accountId: "rellm:a.example:a"), .unregister(accountId: "rellm:b.example:b")], "an ended session can't be reached")

        state.didRegister("rellm:a.example:a", device)
        state.didUnregister("rellm:b.example:b")
        XCTAssertEqual(state.plan(accounts: accounts, device: device, enabled: true), [], "nothing changed, nothing sent")
    }

    func testANewTokenRegistersAgainAndSwitchingAnAccountOnOrOffFollows() {
        var state = PushRegistrations()
        let a = account("a")
        state.didRegister(a.id, device)
        var renewed = device
        renewed.token = String(repeating: "cd", count: 32)
        XCTAssertEqual(
            state.plan(accounts: [a], device: renewed, enabled: true),
            [.replace(accountId: a.id, oldToken: device.token), .register(accountId: a.id)], "the old token comes off the server first")

        var off = a
        off.enabled = false
        XCTAssertEqual(state.plan(accounts: [off], device: device, enabled: true), [.unregister(accountId: a.id)])
        state.didUnregister(a.id)
        XCTAssertEqual(state.plan(accounts: [a], device: device, enabled: true), [.register(accountId: a.id)], "switched back on")
    }

    func testTurningNotificationsOffUnregistersEverythingAndNoDeviceDoesNothing() {
        var state = PushRegistrations()
        let a = account("a")
        state.didRegister(a.id, device)
        XCTAssertEqual(state.plan(accounts: [a], device: device, enabled: false), [.unregister(accountId: a.id)])
        XCTAssertEqual(state.plan(accounts: [a], device: nil, enabled: true), [], "no token yet (permission not given)")
    }
}

final class PushEnvironmentTests: XCTestCase {
    func testTheProfilesApsEnvironmentDecidesTheService() {
        func profile(_ environment: String) -> Data {
            Data("garbage<?xml?><plist><dict><key>Entitlements</key><dict><key>aps-environment</key>\n\t<string>\(environment)</string></dict></dict></plist>tail".utf8)
        }
        XCTAssertEqual(PushEnvironment.isSandbox(provisioningProfile: profile("development")), true)
        XCTAssertEqual(PushEnvironment.isSandbox(provisioningProfile: profile("production")), false)
        XCTAssertNil(PushEnvironment.isSandbox(provisioningProfile: profile("other")))
        XCTAssertNil(PushEnvironment.isSandbox(provisioningProfile: Data("<plist><dict></dict></plist>".utf8)))
    }
}

final class PushSyncTests: XCTestCase {
    private let device = PushDevice(token: String(repeating: "ab", count: 32), bundleId: "org.rellm.app", sandbox: true)

    private func signedIn(_ fake: FakeRellm) async throws -> (AccountService, [RellmAccount]) {
        fake.on("Login") { call in
            var response = Rellm_RefreshTokenResponse()
            response.refreshToken.token = "refresh"
            response.accessToken.token = "access"
            response.accessToken.expiresAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date().addingTimeInterval(900))
            let request = try Rellm_LoginRequest(serializedBytes: call.body)
            response.user.id = request.usernamePassword.username
            response.user.username = request.usernamePassword.username
            return .success(try response.serializedBytes())
        }
        fake.on("RegisterApnsDevice") { _ in .success([]) }
        fake.on("UnregisterApnsDevice") { _ in .success([]) }
        fake.on("DeleteRefreshToken") { _ in .success([]) }
        let accounts = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: fake), deviceName: "Test Phone")
        _ = try await accounts.signIn(host: "one.example", username: "a", password: "x")
        _ = try await accounts.signIn(host: "two.example", username: "b", password: "x")
        return (accounts, await accounts.book.rellm)
    }

    func testRegisteringSendsTheTokenTopicAndEnvironmentAsTheAccount() async throws {
        let fake = FakeRellm()
        let (accounts, _) = try await signedIn(fake)
        await accounts.syncPush(device: device, enabled: true)

        let calls = fake.calls("RegisterApnsDevice")
        XCTAssertEqual(calls.count, 2, "one registration per signed-in account, each on its own server")
        let request = try Rellm_RegisterApnsDeviceRequest(serializedBytes: calls[0].body)
        XCTAssertEqual(request.deviceToken, device.token)
        XCTAssertEqual(request.bundleID, "org.rellm.app")
        XCTAssertEqual(request.environment, .apnsSandbox)
        XCTAssertEqual(calls[0].authorization, "access")

        await accounts.syncPush(device: device, enabled: true)
        XCTAssertEqual(fake.calls("RegisterApnsDevice").count, 2, "a second sync with nothing changed sends nothing")
    }

    func testASwitchedOffAccountIsUnregisteredAndTurningPushOffUnregistersTheRest() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        await accounts.syncPush(device: device, enabled: true)
        await accounts.setEnabled(false, accountId: rellm[1].id)
        await accounts.syncPush(device: device, enabled: true)
        XCTAssertEqual(fake.calls("UnregisterApnsDevice").count, 1)

        await accounts.syncPush(device: device, enabled: false)
        XCTAssertEqual(fake.calls("UnregisterApnsDevice").count, 2, "the one still registered; the other already was")
    }

    func testARegistrationFinishingAfterASignOutIsNotRemembered() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        let id = rellm[0].id
        let epoch = await accounts.pushEpoch(id)
        await accounts.signOut(accountId: id)
        // The registration that was in flight when the reader signed out lands late.
        await accounts.notePushRegistered(id, device, epoch: epoch)
        let registrations = await accounts.pushRegistrations
        XCTAssertNil(registrations.registered[id], "a signed-back-in account must register again")
    }

    func testANewTokenTakesTheOldOneOffEveryAccountFirst() async throws {
        let fake = FakeRellm()
        let (accounts, _) = try await signedIn(fake)
        var old = device
        old.token = String(repeating: "cd", count: 32)
        await accounts.syncPush(device: device, enabled: true, retiring: old)
        let removed = fake.calls("UnregisterApnsDevice").map { try? Rellm_UnregisterApnsDeviceRequest(serializedBytes: $0.body).deviceToken }
        XCTAssertEqual(removed.count, 2)
        XCTAssertTrue(removed.allSatisfy { $0 == old.token })
        XCTAssertEqual(fake.calls("RegisterApnsDevice").count, 2)
    }

    func testAFailedRemovalOfTheOldTokenIsRetriedLaterEvenThoughTheNewOneRegistered() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        var old = device
        old.token = String(repeating: "cd", count: 32)
        let failing = Flag()
        fake.on("UnregisterApnsDevice") { _ in failing.isSet ? .failure(RPCError(code: 14, message: "unavailable")) : .success([]) }
        failing.set(true)
        let saved = Saved()
        await accounts.setPushRemovalsObserver(restoring: []) { saved.set($0) }

        await accounts.syncPush(device: device, enabled: true, retiring: old)
        XCTAssertEqual(fake.calls("RegisterApnsDevice").count, 2, "the new token registers however the removal went")
        let pending = await accounts.pushRemovals
        XCTAssertEqual(pending, Set(rellm.map { PushRemoval(accountId: $0.id, token: old.token) }), "both removals failed: both stay queued")
        XCTAssertEqual(saved.value, pending, "and are saved for a later launch")

        // The same old token offered again (the saved-token path and an in-process replacement both name it) is not queued twice.
        await accounts.syncPush(device: device, enabled: true, retiring: old)
        XCTAssertEqual(fake.calls("UnregisterApnsDevice").count, 4, "each pending removal is asked once per sync")
        let still = await accounts.pushRemovals
        XCTAssertEqual(still, pending)

        failing.set(false)
        await accounts.syncPush(device: device, enabled: true)
        XCTAssertEqual(fake.calls("UnregisterApnsDevice").count, 6, "retried at the next sync, with no new token to prompt it")
        let left = await accounts.pushRemovals
        XCTAssertTrue(left.isEmpty)
        XCTAssertEqual(saved.value, [])

        await accounts.syncPush(device: device, enabled: true)
        XCTAssertEqual(fake.calls("UnregisterApnsDevice").count, 6, "a confirmed removal is never asked again")
    }

    func testRemovalsSavedByAnEarlierLaunchRunAtTheFirstSyncAndAMovedOnAccountIsDropped() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        let oldToken = String(repeating: "ee", count: 32)
        let gone = PushRemoval(accountId: "no-such-account", token: oldToken)
        await accounts.setPushRemovalsObserver(restoring: [PushRemoval(accountId: rellm[0].id, token: oldToken), gone]) { _ in }
        await accounts.syncPush(device: device, enabled: true)
        let removed = fake.calls("UnregisterApnsDevice")
        XCTAssertEqual(removed.count, 1, "only the account that is still signed in is asked")
        XCTAssertEqual(try Rellm_UnregisterApnsDeviceRequest(serializedBytes: removed[0].body).deviceToken, oldToken)
        let left = await accounts.pushRemovals
        XCTAssertTrue(left.isEmpty)
    }

    func testATokenThatComesBackIntoUseIsNoLongerQueuedForRemoval() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        await accounts.setPushRemovalsObserver(restoring: [PushRemoval(accountId: rellm[0].id, token: device.token)]) { _ in }
        await accounts.syncPush(device: device, enabled: true)
        XCTAssertEqual(fake.calls("UnregisterApnsDevice").count, 0, "removing the token in use would undo its own registration")
        let left = await accounts.pushRemovals
        XCTAssertTrue(left.isEmpty)
    }

    private final class Saved: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Set<PushRemoval> = []
        func set(_ value: Set<PushRemoval>) { lock.withLock { stored = value } }
        var value: Set<PushRemoval> { lock.withLock { stored } }
    }

    func testAFailedRegistrationIsRetriedAtTheNextSync() async throws {
        let fake = FakeRellm()
        let (accounts, _) = try await signedIn(fake)
        let failing = Flag()
        fake.on("RegisterApnsDevice") { _ in failing.isSet ? .failure(RPCError(code: 14, message: "unavailable")) : .success([]) }
        failing.set(true)
        await accounts.syncPush(device: device, enabled: true)
        failing.set(false)
        await accounts.syncPush(device: device, enabled: true)
        XCTAssertEqual(fake.calls("RegisterApnsDevice").count, 4, "two failed, then two that worked")
    }

    func testSigningOutUnregistersTheDeviceBeforeTheSessionEnds() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        let order = Order()
        fake.on("UnregisterApnsDevice") { _ in order.add("unregister"); return .success([]) }
        fake.on("DeleteRefreshToken") { _ in order.add("delete"); return .success([]) }
        await accounts.syncPush(device: device, enabled: true)
        await accounts.signOut(accountId: rellm[0].id)
        XCTAssertEqual(order.values, ["unregister", "delete"])
        let book = await accounts.book
        XCTAssertEqual(book.rellm.count, 1)
    }

    func testASignOutWaitsForARegistrationStillInFlightSoTheUnregisterIsTheLastWord() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        let order = Order()
        let started = Flag()
        fake.on("RegisterApnsDevice") { call in
            started.set(true)
            Thread.sleep(forTimeInterval: 0.4)  // the write is still on its way to the server
            order.add("register")
            return .success([])
        }
        fake.on("UnregisterApnsDevice") { _ in order.add("unregister"); return .success([]) }
        let pushDevice = device
        let sync = Task { await accounts.syncPush(device: pushDevice, enabled: true) }
        while !started.isSet { try await Task.sleep(for: .milliseconds(5)) }
        await accounts.signOut(accountId: rellm[0].id)
        await sync.value
        let values = order.values
        let first = try XCTUnwrap(values.firstIndex(of: "register"))
        let unregister = try XCTUnwrap(values.firstIndex(of: "unregister"))
        XCTAssertLessThan(first, unregister, "an unregister that overtook the registration would leave the row behind")
        // And once signing out, no new registration starts for that account.
        let registrations = await accounts.pushRegistrations
        XCTAssertNil(registrations.registered[rellm[0].id])
    }

    private final class Order: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ item: String) { lock.withLock { items.append(item) } }
        var values: [String] { lock.withLock { items } }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set(_ newValue: Bool) { lock.withLock { value = newValue } }
    }
}
