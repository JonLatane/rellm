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

        state.didRegister("rellm:a.example:a", device, session: "r")
        state.didUnregister("rellm:b.example:b")
        XCTAssertEqual(state.plan(accounts: accounts, device: device, enabled: true), [], "nothing changed, nothing sent")
    }

    func testANewTokenRegistersAgainAndSwitchingAnAccountOnOrOffFollows() {
        var state = PushRegistrations()
        let a = account("a")
        state.didRegister(a.id, device, session: "r")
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

    func testASessionThatReplacesTheOneRegisteredRegistersAgainWithTheSameToken() {
        // The server drops a registration with the session that made it (a password reset, an expired session); signing in again is a new
        // session, and the same device token has to be registered under it.
        var state = PushRegistrations()
        let a = account("a")
        state.didRegister(a.id, device, session: "r")
        var signedInAgain = a
        signedInAgain.refreshToken = "r2"
        XCTAssertEqual(state.plan(accounts: [signedInAgain], device: device, enabled: true), [.register(accountId: a.id)])
        state.didRegister(a.id, device, session: "r2")
        XCTAssertEqual(state.plan(accounts: [signedInAgain], device: device, enabled: true), [], "registered under the new session")
    }

    func testTurningNotificationsOffUnregistersEverythingAndNoDeviceDoesNothing() {
        var state = PushRegistrations()
        let a = account("a")
        state.didRegister(a.id, device, session: "r")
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

    private func signedIn(
        _ fake: FakeRellm, store: SecretStore = InMemorySecretStore(), now: @escaping @Sendable () -> Date = { Date() }
    ) async throws -> (AccountService, [RellmAccount]) {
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
        fake.on("DeleteRefreshTokens") { _ in .success([]) }
        let accounts = AccountService(store: store, rpc: RellmRPC(transport: fake), deviceName: "Test Phone", now: now)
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
        await accounts.notePushRegistered(id, device, session: "r", epoch: epoch)
        let registrations = await accounts.pushRegistrations
        XCTAssertNil(registrations.registered[id], "a signed-back-in account must register again")
    }

    func testANewTokenTakesTheOldOneOffEveryAccountFirst() async throws {
        let fake = FakeRellm()
        let (accounts, _) = try await signedIn(fake)
        var old = device
        old.token = String(repeating: "cd", count: 32)
        await accounts.syncPush(device: device, enabled: true, retiring: old)
        // (The removals run in the background -- a sync never waits for them -- so wait for them before counting.)
        await accounts.settlePushRemovals()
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
        await accounts.setPushRetirementsObserver(restoring: PushRetirements()) { saved.set($0) }

        await accounts.syncPush(device: device, enabled: true, retiring: old)
        await accounts.settlePushRemovals()
        XCTAssertEqual(fake.calls("RegisterApnsDevice").count, 2, "the new token registers however the removal went")
        let pending = await accounts.pushRetirements
        XCTAssertEqual(pending.removals, Set(rellm.map { PushRemoval(accountId: $0.id, token: old.token) }), "both removals failed: both stay queued")
        XCTAssertTrue(pending.tokens.isEmpty)
        XCTAssertEqual(saved.value, pending, "and are saved for a later launch")

        // The same old token offered again (the saved-token path and an in-process replacement both name it) is not queued twice.
        await accounts.syncPush(device: device, enabled: true, retiring: old)
        await accounts.settlePushRemovals()
        XCTAssertEqual(fake.calls("UnregisterApnsDevice").count, 4, "each pending removal is asked once per sync")
        let still = await accounts.pushRetirements
        XCTAssertEqual(still, pending)

        failing.set(false)
        await accounts.syncPush(device: device, enabled: true)
        await accounts.settlePushRemovals()
        XCTAssertEqual(fake.calls("UnregisterApnsDevice").count, 6, "retried at the next sync, with no new token to prompt it")
        let left = await accounts.pushRetirements
        XCTAssertEqual(left, PushRetirements())
        XCTAssertEqual(saved.value, PushRetirements())

        await accounts.syncPush(device: device, enabled: true)
        await accounts.settlePushRemovals()
        XCTAssertEqual(fake.calls("UnregisterApnsDevice").count, 6, "a confirmed removal is never asked again")
    }

    func testARetiredTokenIsSavedBeforeAnyAccountIsKnownAndExpandsOnceTheyAre() async throws {
        let fake = FakeRellm()
        let accounts = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: fake), deviceName: "Test Phone")
        let saved = Saved()
        await accounts.setPushRetirementsObserver(restoring: PushRetirements()) { saved.set($0) }
        let oldToken = String(repeating: "cd", count: 32)
        await accounts.retirePushToken(oldToken)  // (the early APNs callback: nothing is signed in, or loaded, yet)
        XCTAssertEqual(saved.value.tokens, [oldToken], "saved at once, with no account to hang it on")
        let after = await accounts.pushRetirements
        XCTAssertEqual(after.tokens, [oldToken])
    }

    func testARemovalForAnAccountThatIsNotInTheBookStaysDormant() async throws {
        let fake = FakeRellm()
        let (accounts, _) = try await signedIn(fake)
        let oldToken = String(repeating: "ee", count: 32)
        let waiting = PushRemoval(accountId: "rellm:gone.example:x", token: oldToken)
        await accounts.setPushRetirementsObserver(restoring: PushRetirements(tokens: [], removals: [waiting])) { _ in }
        await accounts.syncPush(device: device, enabled: true)
        await accounts.settlePushRemovals()
        let left = await accounts.pushRetirements
        XCTAssertTrue(left.removals.contains(waiting), "nobody to ask as: it waits for that account to sign in again")
        XCTAssertEqual(fake.calls("UnregisterApnsDevice").count, 0)

        // ...but once that token is the one in use, there is nothing left to remove.
        var current = device
        current.token = oldToken
        await accounts.syncPush(device: current, enabled: true)
        await accounts.settlePushRemovals()
        let after = await accounts.pushRetirements
        XCTAssertFalse(after.removals.contains(waiting))
    }

    func testAFailedKeychainWriteStillLetsRetiredTokensExpandButAFailedReadDoesNot() async throws {
        // A book that was read, then a write that fails: the accounts in memory are the real ones.
        let store = ToggleStore()
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake, store: store)
        await accounts.load()
        store.failWrites = true
        await accounts.update { book in book.rellm[0].displayName = "renamed" }
        let problem = await accounts.storageProblem
        XCTAssertTrue(problem, "the write failed")
        let oldToken = String(repeating: "cd", count: 32)
        await accounts.retirePushToken(oldToken)
        await accounts.expandRetiredTokens()
        let expanded = await accounts.pushRetirements
        XCTAssertEqual(expanded.removals, Set(rellm.map { PushRemoval(accountId: $0.id, token: oldToken) }), "a read that worked is a book to expand against")

        // A book that could not be read is empty only by accident: nothing is expanded (and nothing dropped).
        let unreadable = ToggleStore()
        unreadable.failReads = true
        let blind = AccountService(store: unreadable, rpc: RellmRPC(transport: FakeRellm()), deviceName: "Test Phone")
        await blind.load()
        await blind.retirePushToken(oldToken)
        await blind.expandRetiredTokens()
        let kept = await blind.pushRetirements
        XCTAssertEqual(kept.tokens, [oldToken])
        XCTAssertTrue(kept.removals.isEmpty)
    }

    func testARotationIsOneStepSoASignOutNeverMissesTheOldToken() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        await accounts.syncPush(device: device, enabled: true)
        var renewed = device
        renewed.token = String(repeating: "cd", count: 32)
        await accounts.rotatePushDevice(to: renewed, retiring: device.token)
        let queued = await accounts.pushRetirements
        XCTAssertEqual(queued.tokens, [device.token], "the old token is queued in the same step the new one becomes current")

        fake.on("UnregisterApnsDevice") { _ in .success([]) }
        let before = fake.calls("UnregisterApnsDevice").count
        await accounts.signOut(accountId: rellm[0].id)
        let removed = fake.calls("UnregisterApnsDevice").dropFirst(before).compactMap {
            try? Rellm_UnregisterApnsDeviceRequest(serializedBytes: $0.body).deviceToken
        }
        XCTAssertEqual(Set(removed), [device.token, renewed.token], "both the old token and the new one came off the signed-out account")

        await accounts.rotatePushDevice(to: renewed, retiring: renewed.token)
        let again = await accounts.pushRetirements
        XCTAssertFalse(again.tokens.contains(renewed.token), "the token in use is never queued against itself")
    }

    func testARemovalThatFailedBeforeSignOutResumesWhenTheAccountSignsBackIn() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        let failing = Flag()
        failing.set(true)
        fake.on("UnregisterApnsDevice") { _ in failing.isSet ? .failure(RPCError(code: 14, message: "unavailable")) : .success([]) }
        let oldToken = String(repeating: "cd", count: 32)
        let removal = PushRemoval(accountId: rellm[0].id, token: oldToken)
        await accounts.addPushRemoval(removal)
        await accounts.signOut(accountId: rellm[0].id)
        let afterSignOut = await accounts.pushRetirements
        XCTAssertTrue(afterSignOut.removals.contains(removal), "the server never confirmed it: it stays queued under the account")

        failing.set(false)
        _ = try await accounts.signIn(host: "one.example", username: "a", password: "x")
        await accounts.syncPush(device: device, enabled: true)
        await accounts.settlePushRemovals()
        let done = await accounts.pushRetirements
        XCTAssertFalse(done.removals.contains(removal), "asked again after signing back in, and confirmed")
        let asked = fake.calls("UnregisterApnsDevice").compactMap { try? Rellm_UnregisterApnsDeviceRequest(serializedBytes: $0.body).deviceToken }
        XCTAssertTrue(asked.suffix(2).contains(oldToken))
    }

    func testASlowCleanupStopsAtItsBudgetAndTheSessionStillEndsWithAFreshToken() async throws {
        let fake = FakeRellm()
        let clock = PushClock(Date(timeIntervalSince1970: 1_000_000))
        fake.on("Login") { call in
            var response = Rellm_RefreshTokenResponse()
            response.refreshToken.token = "refresh"
            response.accessToken.token = "access-1"
            response.accessToken.expiresAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: clock.date.addingTimeInterval(900))
            let request = try Rellm_LoginRequest(serializedBytes: call.body)
            response.user.id = request.usernamePassword.username
            response.user.username = request.usernamePassword.username
            return .success(try response.serializedBytes())
        }
        fake.on("AccessToken") { _ in
            var response = Rellm_AccessTokenResponse()
            response.accessToken.token = "access-2"
            response.accessToken.expiresAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: clock.date.addingTimeInterval(900))
            return .success(try response.serializedBytes())
        }
        fake.on("DeleteRefreshTokens") { _ in .success([]) }
        // Each unregister "takes" 20 minutes: past the cleanup budget, and past the access token's life.
        fake.on("UnregisterApnsDevice") { _ in clock.advance(by: 1200); return .success([]) }
        let accounts = AccountService(
            store: InMemorySecretStore(), rpc: RellmRPC(transport: fake), deviceName: "Test Phone", now: { clock.date })
        let account = try await accounts.signIn(host: "one.example", username: "a", password: "x")
        for byte in ["aa", "bb", "cc"] {
            await accounts.addPushRemoval(PushRemoval(accountId: account.id, token: String(repeating: byte, count: 32)))
        }
        await accounts.signOut(accountId: account.id)
        XCTAssertEqual(fake.calls("UnregisterApnsDevice").count, 1, "the budget ran out after the first: the rest are left for a later sign-in")
        let delete = fake.calls("DeleteRefreshTokens")
        XCTAssertEqual(delete.count, 1, "the session still ended")
        XCTAssertEqual(delete[0].authorization, "access-2", "with a token that is still good, not the one the cleanup outlived")
        let left = await accounts.pushRetirements
        XCTAssertEqual(left.removals.count, 2)
    }

    func testAnExpiredAccountIsAskedToRemoveTheOldTokenOnceItSignsBackIn() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        let expiredId = rellm[0].id
        await accounts.update { book in book.rellm[book.rellm.firstIndex { $0.id == expiredId }!].needsPassword = true }
        let oldToken = String(repeating: "cd", count: 32)
        await accounts.retirePushToken(oldToken)
        await accounts.syncPush(device: device, enabled: true)
        await accounts.settlePushRemovals()
        let removed = fake.calls("UnregisterApnsDevice").map { try? Rellm_UnregisterApnsDeviceRequest(serializedBytes: $0.body).deviceToken }
        XCTAssertEqual(removed.count, 1, "only the account that can be asked")
        let waiting = await accounts.pushRetirements
        XCTAssertEqual(waiting.removals, [PushRemoval(accountId: rellm[0].id, token: oldToken)], "the expired account's removal waits")

        _ = try await accounts.signIn(host: "one.example", username: "a", password: "x")
        await accounts.syncPush(device: device, enabled: true)
        await accounts.settlePushRemovals()
        let left = await accounts.pushRetirements
        XCTAssertTrue(left.removals.isEmpty, "asked, and done, after the sign-in")
    }

    func testSigningOutAlsoTakesQueuedOldTokensOffBeforeTheSessionEnds() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        let order = Order()
        fake.on("UnregisterApnsDevice") { call in
            order.add("unregister:" + ((try? Rellm_UnregisterApnsDeviceRequest(serializedBytes: call.body).deviceToken.prefix(2)).map(String.init) ?? "?"))
            return .success([])
        }
        fake.on("DeleteRefreshTokens") { _ in order.add("delete"); return .success([]) }
        await accounts.syncPush(device: device, enabled: true)
        await accounts.settlePushRemovals()
        order.reset()
        await accounts.addPushRemoval(PushRemoval(accountId: rellm[0].id, token: String(repeating: "cd", count: 32)))
        await accounts.signOut(accountId: rellm[0].id)
        XCTAssertEqual(order.values.last, "delete")
        XCTAssertTrue(order.values.contains("unregister:cd"), "the queued old token came off")
        XCTAssertTrue(order.values.contains("unregister:ab"), "and the current one")
        let left = await accounts.pushRetirements
        XCTAssertTrue(left.removals.isEmpty)
    }

    func testASyncNeverWritesAnOlderTokenOverARotationAndAColdLaunchSyncKeepsTheSavedOne() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        var saved = device
        saved.token = String(repeating: "cd", count: 32)
        await accounts.setPushDevice(saved)  // (what the last launch left, before Apple answers)
        await accounts.syncPush(enabled: true)
        let held = await accounts.pushDevice
        XCTAssertEqual(held?.token, saved.token, "a sync before the new token arrives leaves the saved one in place")

        await accounts.rotatePushDevice(to: device, retiring: saved.token)
        await accounts.syncPush(enabled: true)
        let after = await accounts.pushDevice
        XCTAssertEqual(after?.token, device.token, "and one after the rotation uses -- never undoes -- the new token")

        await accounts.signOut(accountId: rellm[0].id)
        let removed = Set(fake.calls("UnregisterApnsDevice").compactMap { try? Rellm_UnregisterApnsDeviceRequest(serializedBytes: $0.body).deviceToken })
        XCTAssertTrue(removed.isSuperset(of: [saved.token, device.token]), "a sign-out takes off both")
    }

    func testTheLiveDevicesTokenIsTakenOffFirstWhenTheBudgetIsShort() async throws {
        let fake = FakeRellm()
        let clock = PushClock(Date(timeIntervalSince1970: 1_000_000))
        let (accounts, rellm) = try await signedIn(fake, now: { clock.date })
        await accounts.syncPush(device: device, enabled: true)  // device.token starts "ab..", sorting after "00.."
        await accounts.addPushRemoval(PushRemoval(accountId: rellm[0].id, token: String(repeating: "00", count: 32)))
        fake.on("UnregisterApnsDevice") { _ in clock.advance(by: 1200); return .success([]) }
        await accounts.signOut(accountId: rellm[0].id)
        let asked = fake.calls("UnregisterApnsDevice").compactMap { try? Rellm_UnregisterApnsDeviceRequest(serializedBytes: $0.body).deviceToken }
        XCTAssertEqual(asked, [device.token], "the budget went on the token that is really registered, not on an older one that sorts first")
    }

    func testARejectedAccessTokenIsReplacedForTheCleanupToo() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        await accounts.syncPush(device: device, enabled: true)
        fake.on("AccessToken") { _ in
            var response = Rellm_AccessTokenResponse()
            response.accessToken.token = "access-2"
            response.accessToken.expiresAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date().addingTimeInterval(900))
            return .success(try response.serializedBytes())
        }
        let rejected = Flag()
        fake.on("UnregisterApnsDevice") { call in
            if call.authorization == "access", !rejected.isSet {
                rejected.set(true)
                return .failure(RPCError(code: RPCError.unauthenticated, message: "invalid_auth_token"))
            }
            return .success([])
        }
        let before = fake.calls("UnregisterApnsDevice").count
        await accounts.signOut(accountId: rellm[0].id)
        let calls = fake.calls("UnregisterApnsDevice").dropFirst(before)
        XCTAssertEqual(calls.map(\.authorization), ["access", "access-2"], "rejected once, then repeated with a fresh token")
        let left = await accounts.pushRetirements
        XCTAssertTrue(left.removals.isEmpty)
    }

    func testASignInThatReplacesTheAccountDuringSignOutIsNeitherRevokedNorForgotten() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        let id = rellm[0].id
        let release = Flag()
        fake.on("UnregisterApnsDevice") { _ in
            while !release.isSet { Thread.sleep(forTimeInterval: 0.01) }
            return .success([])
        }
        await accounts.addPushRemoval(PushRemoval(accountId: id, token: String(repeating: "cd", count: 32)))
        let signingOut = Task { await accounts.signOut(accountId: id) }
        try await Task.sleep(for: .milliseconds(300))
        // (A login for the same account finishes while the cleanup is waiting on the server: its session is a newer one.)
        await accounts.update { book in
            book.rellm[book.rellm.firstIndex { $0.id == id }!].refreshToken = "newer-refresh"
            book.rellm[book.rellm.firstIndex { $0.id == id }!].accessToken = "newer-access"
        }
        release.set(true)
        await signingOut.value
        let delete = fake.calls("DeleteRefreshTokens")
        XCTAssertEqual(delete.count, 1)
        XCTAssertEqual(delete[0].authorization, "access", "the session being signed out was the one revoked, not the newer one")
        let book = await accounts.book
        XCTAssertEqual(book.rellm.first { $0.id == id }?.refreshToken, "newer-refresh", "the newer sign-in is still there")
    }

    func testATokenOnlyAnEarlierLaunchSavedIsNeverRegisteredButIsTakenOffAtSignOut() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        var saved = device
        saved.token = String(repeating: "cd", count: 32)
        await accounts.setPushDevice(saved)  // (a restored backup's token: maybe another phone's)
        await accounts.syncPush(enabled: true)
        XCTAssertEqual(fake.calls("RegisterApnsDevice").count, 0, "not registered before Apple confirms it for this install")

        await accounts.signOut(accountId: rellm[0].id)
        let asked = fake.calls("UnregisterApnsDevice").compactMap { try? Rellm_UnregisterApnsDeviceRequest(serializedBytes: $0.body).deviceToken }
        XCTAssertEqual(asked, [saved.token], "but a sign-out still takes it off the server, in case it was registered")

        // Once Apple has answered, it is the real thing.
        await accounts.rotatePushDevice(to: device, retiring: saved.token)
        _ = try await accounts.signIn(host: "one.example", username: "a", password: "x")
        await accounts.syncPush(enabled: true)
        let registered = fake.calls("RegisterApnsDevice").compactMap { try? Rellm_RegisterApnsDeviceRequest(serializedBytes: $0.body).deviceToken }
        XCTAssertTrue(registered.allSatisfy { $0 == device.token } && !registered.isEmpty)
    }

    func testOptingOutStillTakesTheSavedTokenOffBeforeAppleAnswers() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        var saved = device
        saved.token = String(repeating: "cd", count: 32)
        await accounts.setPushDevice(saved)
        await accounts.syncPush(enabled: false)
        let removed = fake.calls("UnregisterApnsDevice").compactMap { try? Rellm_UnregisterApnsDeviceRequest(serializedBytes: $0.body).deviceToken }
        XCTAssertEqual(removed.count, rellm.count, "every account's registration of the saved token came off")
        XCTAssertTrue(removed.allSatisfy { $0 == saved.token })
        XCTAssertEqual(fake.calls("RegisterApnsDevice").count, 0)
    }

    func testAnUnconfirmedTokenOnlyOptsOutPausedAccountsNeverEnabledOnes() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        await accounts.setEnabled(false, accountId: rellm[1].id)  // one account paused, one enabled
        var saved = device
        saved.token = String(repeating: "cd", count: 32)
        await accounts.setPushDevice(saved)
        await accounts.syncPush(enabled: true)
        XCTAssertEqual(fake.calls("RegisterApnsDevice").count, 0, "nothing is registered with a token Apple hasn't confirmed")
        let removed = fake.calls("UnregisterApnsDevice")
        XCTAssertEqual(removed.count, 1, "only the paused account's registration comes off; the enabled one is not turned into an opt-out")
        XCTAssertEqual(removed.first?.host?.contains(rellm[1].host), true)
    }

    func testARefreshAnsweredAfterANewerSignInNeverOverwritesIt() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        let id = rellm[0].id
        let release = Flag()
        fake.on("AccessToken") { _ in
            while !release.isSet { Thread.sleep(forTimeInterval: 0.01) }
            var response = Rellm_AccessTokenResponse()
            response.accessToken.token = "old-session-access"
            response.refreshToken.token = "old-session-renewed"
            return .success(try response.serializedBytes())
        }
        await accounts.update { book in
            book.rellm[book.rellm.firstIndex { $0.id == id }!].accessTokenExpiresAt = Date().addingTimeInterval(-10)
        }
        let refreshing = Task { try? await accounts.accessToken(for: id) }
        // (The old session's refresh really is out at the server before the new login lands.)
        for _ in 0..<500 where fake.calls("AccessToken").isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(fake.calls("AccessToken").count, 1, "the old session's refresh reached the server")
        await accounts.update { book in  // (a new login for the same account lands while the old session's refresh is out)
            book.rellm[book.rellm.firstIndex { $0.id == id }!].refreshToken = "newer-refresh"
            book.rellm[book.rellm.firstIndex { $0.id == id }!].accessToken = "newer-access"
        }
        release.set(true)
        _ = await refreshing.value
        let book = await accounts.book
        let kept = book.rellm.first { $0.id == id }
        XCTAssertEqual(kept?.refreshToken, "newer-refresh")
        XCTAssertEqual(kept?.accessToken, "newer-access")
    }

    func testARequestOfANewSessionNeverJoinsTheOldSessionsRefresh() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        let id = rellm[0].id
        let oldRefresh = rellm[0].refreshToken
        let release = Flag()
        fake.on("AccessToken") { call in
            var response = Rellm_AccessTokenResponse()
            if (try? Rellm_AccessTokenRequest(serializedBytes: call.body))?.refreshToken == oldRefresh {
                while !release.isSet { Thread.sleep(forTimeInterval: 0.01) }
                response.accessToken.token = "old-session-access"
            } else {
                response.accessToken.token = "new-session-access"
            }
            response.accessToken.expiresAt = .init(date: Date().addingTimeInterval(900))
            return .success(try response.serializedBytes())
        }
        // (Let go after a while whatever happens: a new session that joined the old refresh would wait for it, and must fail the
        // assertion below rather than hang the run.)
        let letGo = Task { try? await Task.sleep(for: .seconds(2)); release.set(true) }
        defer { letGo.cancel(); release.set(true) }
        let expired = Date().addingTimeInterval(-10)
        await accounts.update { book in book.rellm[book.rellm.firstIndex { $0.id == id }!].accessTokenExpiresAt = expired }
        let old = Task { try? await accounts.accessToken(for: id) }
        for _ in 0..<500 where fake.calls("AccessToken").isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        await accounts.update { book in  // (a new login for the same account lands while the old session's refresh is out)
            book.rellm[book.rellm.firstIndex { $0.id == id }!].refreshToken = "newer-refresh"
            book.rellm[book.rellm.firstIndex { $0.id == id }!].accessToken = nil
            book.rellm[book.rellm.firstIndex { $0.id == id }!].accessTokenExpiresAt = expired
        }
        let began = Date()
        let token = try await accounts.accessToken(for: id)
        XCTAssertLessThan(Date().timeIntervalSince(began), 1.5, "it did not wait for the old session's refresh")
        XCTAssertEqual(token, "new-session-access", "the new session got its own refresh, not the old one's answer or failure")
        release.set(true)
        _ = await old.value
        let kept = await accounts.book.rellm.first { $0.id == id }
        XCTAssertEqual(kept?.refreshToken, "newer-refresh")
        XCTAssertEqual(kept?.accessToken, "new-session-access")
    }

    func testAStalledRefreshCannotHoldUpSignOutAfterTheRevokeIsRejected() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        await accounts.setSignOutCleanupBudget(0.3, tokenBudget: 0.3)
        let release = Flag()
        fake.on("DeleteRefreshTokens") { _ in .failure(RPCError(code: RPCError.unauthenticated, message: "invalid_auth_token")) }
        fake.on("AccessToken") { _ in
            while !release.isSet { Thread.sleep(forTimeInterval: 0.01) }
            return .failure(RPCError(code: 14, message: "unavailable"))
        }
        // (Let go after a while whatever happens, so a sign-out that regresses to waiting for it fails the assertion below
        // instead of hanging the run.)
        let letGo = Task { try? await Task.sleep(for: .seconds(2)); release.set(true) }
        defer { letGo.cancel(); release.set(true) }
        let began = Date()
        await accounts.signOut(accountId: rellm[0].id)
        let took = Date().timeIntervalSince(began)
        XCTAssertLessThan(took, 1.5, "the refresh was waited for only as long as the token budget")
        let book = await accounts.book
        XCTAssertNil(book.rellm.first { $0.id == rellm[0].id }, "and the account was still forgotten here")
    }

    func testAHungCleanupCallCannotHoldUpEndingTheSession() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        await accounts.setSignOutCleanupBudget(0.3)
        let release = Flag()
        fake.on("UnregisterApnsDevice") { _ in
            while !release.isSet { Thread.sleep(forTimeInterval: 0.01) }  // (stuck somewhere that ignores cancellation)
            return .success([])
        }
        await accounts.addPushRemoval(PushRemoval(accountId: rellm[0].id, token: String(repeating: "cd", count: 32)))
        let began = Date()
        await accounts.signOut(accountId: rellm[0].id)
        let took = Date().timeIntervalSince(began)
        release.set(true)
        XCTAssertLessThan(took, 3, "the budget was 0.3 s: the stuck call was abandoned, not waited for")
        XCTAssertEqual(fake.calls("DeleteRefreshTokens").count, 1, "and the session still ended")
        let left = await accounts.pushRetirements
        XCTAssertEqual(left.removals.count, 1, "the unconfirmed removal stays queued")
    }

    func testAnUnreachableServersCleanupDoesNotHoldUpAHealthyAccountsRegistration() async throws {
        let fake = FakeRellm()
        let (accounts, rellm) = try await signedIn(fake)
        let release = Flag()
        let slowHost = rellm[0].host
        fake.on("UnregisterApnsDevice") { call in
            // (The first server hangs on its cleanup until the test lets go.)
            if call.host?.contains(slowHost) == true { while !release.isSet { Thread.sleep(forTimeInterval: 0.01) } }
            return .success([])
        }
        var retired = device
        retired.token = String(repeating: "cd", count: 32)
        let (old, pushDevice) = (retired, device)
        let sync = Task { await accounts.syncPush(device: pushDevice, enabled: true, retiring: old) }
        try await Task.sleep(for: .seconds(1))
        let registered = fake.calls("RegisterApnsDevice").count
        release.set(true)
        await sync.value
        await accounts.settlePushRemovals()
        XCTAssertEqual(registered, 2, "both accounts registered while the hung cleanup was still waiting")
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
        fake.on("DeleteRefreshTokens") { _ in order.add("delete"); return .success([]) }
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

    private final class Saved: @unchecked Sendable {
        private let lock = NSLock()
        private var stored = PushRetirements()
        func set(_ value: PushRetirements) { lock.withLock { stored = value } }
        var value: PushRetirements { lock.withLock { stored } }
    }

    private final class Order: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ item: String) { lock.withLock { items.append(item) } }
        func reset() { lock.withLock { items = [] } }
        var values: [String] { lock.withLock { items } }
    }

    private final class PushClock: @unchecked Sendable {
        private let lock = NSLock()
        private var current: Date
        init(_ date: Date) { current = date }
        var date: Date { lock.withLock { current } }
        func advance(by seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
    }

    private final class ToggleStore: SecretStore, @unchecked Sendable {
        private let lock = NSLock()
        private let inner = InMemorySecretStore()
        private var reads = false
        private var writes = false
        struct Failure: Error {}
        var failReads: Bool {
            get { lock.withLock { reads } }
            set { lock.withLock { reads = newValue } }
        }
        var failWrites: Bool {
            get { lock.withLock { writes } }
            set { lock.withLock { writes = newValue } }
        }
        func read() throws -> Data? {
            if failReads { throw Failure() }
            return try inner.read()
        }
        func write(_ data: Data?) throws {
            if failWrites { throw Failure() }
            try inner.write(data)
        }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set(_ newValue: Bool) { lock.withLock { value = newValue } }
    }
}
