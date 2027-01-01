import Foundation
import SwiftProtobuf

enum AccountError: Error, Equatable {
    case unknownAccount
    /// A two-phase (SMS/email) login or sign-up wants a code; the app only offers passwords.
    case verificationRequired
    case notSignedIn
    /// The session has ended: sign in again.
    case sessionEnded
    /// A browser sign-in's answer arrived but no sign-in is waiting for one (it was cancelled, or took too long).
    case noPendingSignIn
    /// The answer of a browser sign-in could not be used: it isn't for this app's key, or isn't from the server asked.
    case signInRefused
    /// The one-time key of a browser sign-in couldn't be saved, so its answer could never be read; nothing was started.
    case storageFailed
}

/// The Accounts panel's brain, minus any UI: signs accounts in and out, keeps their tokens fresh and persisted, and
/// runs authenticated calls (`perform`) that recover from an expired access token by themselves.
///
/// Token rules (the same the web app follows; see CLAUDE.md "Auth tokens"):
/// - a login yields a refresh token (kept) and a 15-minute access token (kept in memory *and* the store);
/// - an access token is refreshed with `AccessToken` shortly before it expires, or when a call fails with
///   `invalid_auth_token`, then the call is retried once;
/// - a refresh token the server returns from `AccessToken` is the *same* token with a later expiry: it is stored;
/// - `AccessToken` failing with `not_authorized` (and only that) means the session is over: the account is marked
///   `needsPassword`, never deleted, and the app asks for the password again. A network error changes nothing.
actor AccountService {
    /// Refresh this long before the access token's expiry, so a call that starts now doesn't expire mid-flight.
    static let refreshMargin: TimeInterval = 60

    private(set) var book = AccountBook()
    private let store: any SecretStore
    let rpc: RellmRPC
    /// Where a browser sign-in's one-time private key waits while the browser is away (`beginBrowserSignIn`): the Keychain, in the app.
    private let browserPending: (any SecretStore)?
    let mastodonAPI: MastodonAPI
    let blueskyAPI: BlueskyAPI
    let now: @Sendable () -> Date
    private let deviceName: String?
    /// Demo mode (`DemoAccounts`, the App Store screenshot job): the accounts are made-up and hold no real credentials, so nothing is ever
    /// sent for them -- every token request reads as "no session" -- and nothing marks them signed out.
    let isDemo: Bool
    /// One refresh at a time per account: concurrent callers wait for it and share its result.
    private var refreshes: [String: (approving: Bool, refreshToken: String, task: Task<String, Error>)] = [:]
    /// Mastodon and Bluesky refreshes in flight (`FederatedAccounts.swift`), by account *and* the refresh token being spent.
    var mastodonRefreshes: [String: Task<Void, Error>] = [:]
    var blueskyRefreshes: [String: Task<Void, Error>] = [:]
    /// What this launch has told each server about the push device (see `syncPush`).
    private(set) var pushRegistrations = PushRegistrations()
    /// This install's APNs token, once the app has one (set by `syncPush`).
    private(set) var pushDevice: PushDevice?
    /// Whether `pushDevice` came from Apple for this install (`rotatePushDevice`, `syncPush(device:)`) rather than only from what an
    /// earlier launch saved: the saved one is used to take registrations off a server, never to make new ones.
    private(set) var pushDeviceConfirmed = false
    /// Bumped when an account's push registration is torn down (sign-out), so a registration that was still in flight can't be
    /// recorded afterwards as if it stood: the same account signing back in would then skip registering.
    private var pushEpochs: [String: Int] = [:]
    /// The registration call being made for an account right now, so a sign-out can wait for it to finish (a server write still
    /// in flight would otherwise land *after* the unregister and recreate the row), and the accounts being signed out, which
    /// start no new registration.
    private var pushRegistering: [String: Task<Bool, Never>] = [:]
    private var pushSigningOut: Set<String> = []
    /// Device tokens still to come off a server (`PushRetirements`), saved through `pushRetirementsObserver` after every change.
    private(set) var pushRetirements = PushRetirements()
    private var pushRetirementsObserver: (@Sendable (PushRetirements) -> Void)?
    /// The background pass over `pushRetirements.removals` (never awaited by a sync: an unreachable server must not hold up the
    /// current registrations), and whether another pass was asked for while it ran.
    private var removalsTask: Task<Void, Never>?
    private var removalsAgain = false

    init(
        store: any SecretStore, browserPending: (any SecretStore)? = nil, rpc: RellmRPC = RellmRPC(), mastodon: MastodonAPI = MastodonAPI(), bluesky: BlueskyAPI = BlueskyAPI(),
        deviceName: String? = nil, demo: Bool = false, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.isDemo = demo
        self.store = store
        self.browserPending = browserPending
        self.rpc = rpc
        self.mastodonAPI = mastodon
        self.blueskyAPI = bluesky
        self.deviceName = deviceName
        self.now = now
    }

    var rpcClient: RellmRPC { rpc }
    /// A token this launch has from Apple (or none).
    func confirmPushDevice(_ device: PushDevice?) {
        pushDevice = device
        pushDeviceConfirmed = device != nil
    }
    /// The token an earlier launch saved, held (unconfirmed) until Apple answers.
    func setPushDevice(_ device: PushDevice?) {
        pushDevice = device
        pushDeviceConfirmed = false
    }
    /// Loads what an earlier launch saved, and has `observer` called with the whole record after each change (to save it again).
    func setPushRetirementsObserver(restoring saved: PushRetirements, _ observer: @escaping @Sendable (PushRetirements) -> Void) {
        pushRetirements.tokens.formUnion(saved.tokens)
        pushRetirements.removals.formUnion(saved.removals)
        pushRetirementsObserver = observer
        if saved != PushRetirements() { observer(pushRetirements) }
    }
    /// Queues `token` -- a device token this install no longer uses -- to come off every saved account's server, and saves the queue
    /// (even before the accounts are read: they are only looked at when the removals start). Idempotent.
    func retirePushToken(_ token: String) {
        guard token != pushDevice?.token, pushRetirements.tokens.insert(token).inserted else { return }
        pushRetirementsObserver?(pushRetirements)
    }

    /// A new APNs token has arrived: it becomes the current one *and* the previous token is queued for removal (and saved) in one step
    /// with no suspension between, so a sign-out starting at any moment sees either the old token still current or the new one with the
    /// old one queued -- never the new one alone.
    func rotatePushDevice(to device: PushDevice, retiring previous: String?) {
        pushDevice = device
        pushDeviceConfirmed = true
        if let previous, previous != device.token, pushRetirements.tokens.insert(previous).inserted {
            pushRetirementsObserver?(pushRetirements)
        }
    }
    func addPushRemoval(_ removal: PushRemoval) {
        guard pushRetirements.removals.insert(removal).inserted else { return }
        pushRetirementsObserver?(pushRetirements)
    }
    func dropPushRemoval(_ removal: PushRemoval) {
        guard pushRetirements.removals.remove(removal) != nil else { return }
        pushRetirementsObserver?(pushRetirements)
    }
    /// Turns each retired token -- recorded without regard to who was signed in -- into a removal per saved account (expired sessions
    /// included: they are asked once they sign in again). Not while the saved accounts couldn't be read: an unreadable book is not an
    /// empty one.
    func expandRetiredTokens() {
        guard !bookUnreadable, !pushRetirements.tokens.isEmpty else { return }
        for token in pushRetirements.tokens {
            for account in book.rellm { pushRetirements.removals.insert(PushRemoval(accountId: account.id, token: token)) }
        }
        pushRetirements.tokens = []
        pushRetirementsObserver?(pushRetirements)
    }
    /// Starts (or asks again for) the background pass that takes queued tokens off their servers.
    func startPushRemovals() {
        expandRetiredTokens()
        if removalsTask != nil {
            removalsAgain = true
            return
        }
        removalsTask = Task { await self.drainPushRemovals() }
    }
    /// Waits for the background pass to finish (tests; the app never needs to).
    func settlePushRemovals() async {
        while let task = removalsTask { await task.value }
    }
    private func drainPushRemovals() async {
        repeat {
            removalsAgain = false
            await runPushRemovals()
        } while removalsAgain
        removalsTask = nil
    }
    func notePushUnregistered(_ accountId: String) { pushRegistrations.didUnregister(accountId) }
    func notePushForgotten(_ accountId: String) {
        pushEpochs[accountId, default: 0] += 1
        pushRegistrations.forget(accountId)
    }
    func pushEpoch(_ accountId: String) -> Int { pushEpochs[accountId, default: 0] }
    func isPushSigningOut(_ accountId: String) -> Bool { pushSigningOut.contains(accountId) }
    func setPushRegistering(_ accountId: String, _ task: Task<Bool, Never>?) { pushRegistering[accountId] = task }
    /// Starts an account's push teardown (sign-out): no new registration begins, and one already on its way finishes first, so the
    /// unregister that follows is the last word on the server.
    func beginPushTeardown(_ accountId: String) async {
        pushSigningOut.insert(accountId)
        notePushForgotten(accountId)
        // (Waited for no longer than the cleanup budget: a registration stuck on a slow server or token refresh must not hold the sign-out
        // up before it even starts -- ending the session is what matters most. One that outlives the wait is the remaining gap: it can
        // reach the server after the unregister, but is never remembered here, `pushEpoch`.)
        if let inFlight = pushRegistering[accountId] { _ = await bounded(cleanupBudget) { await inFlight.value } }
    }
    func endPushTeardown(_ accountId: String) { pushSigningOut.remove(accountId) }
    /// Records a registration only if the account's push state is still the one it was made under.
    func notePushRegistered(_ accountId: String, _ device: PushDevice, session: String, epoch: Int) {
        guard pushEpoch(accountId) == epoch else { return }
        // (Only if the session is still the one it was made under: a sign-in during the call replaced it, and the next sync registers under the new one.)
        guard book.rellm.first(where: { $0.id == accountId })?.refreshToken == session else { return }
        pushRegistrations.didRegister(accountId, device, session: session)
    }

    // MARK: Persistence

    /// Reads the saved accounts. A damaged blob is treated as empty rather than crashing the app on launch.
    func load() {
        do {
            guard let data = try store.read() else {
                bookUnreadable = false
                return
            }
            var saved = try JSONDecoder().decode(AccountBook.self, from: data)
            saved.enforceOneAccountPerServer()
            book = saved
            bookUnreadable = false
        } catch {
            bookUnreadable = true
            // Secure storage is unavailable, or the saved book is damaged. Keep going with an empty book, but never write
            // over what is stored (it may be readable again later), and let the app say sign-ins won't last.
            storageProblem = true
            writesBlocked = true
        }
    }

    /// Secure storage couldn't be read or written: what is signed in now may not survive a relaunch. The Accounts panel says so.
    private(set) var storageProblem = false
    /// The saved accounts couldn't be *read* (as opposed to a later write failing): the book in memory is empty only because of that, so
    /// nothing that depends on knowing the accounts (queued push removals) is expanded or dropped from it.
    private(set) var bookUnreadable = false
    private var writesBlocked = false

    private func save() {
        guard !writesBlocked else { return }
        do {
            try store.write(try JSONEncoder().encode(book))
            storageProblem = false
        } catch {
            // The in-memory book is still right and the next change retries; the caller can't do more than tell the person.
            storageProblem = true
        }
    }

    func update(_ change: (inout AccountBook) -> Void) {
        change(&book)
        save()
    }

    // MARK: Rellm accounts

    /// Signs in with a username and password. A second account on a server is allowed; signing in again to one
    /// that is already there replaces its tokens. Either way the account signed in to is switched on, and the server's
    /// others off.
    @discardableResult
    func signIn(host: String, username: String, password: String) async throws -> RellmAccount {
        var login = Rellm_LoginRequest()
        var credentials = Rellm_UsernamePasswordLoginRequest()
        credentials.username = username
        credentials.password = password
        if let deviceName { credentials.deviceName = deviceName }
        login.usernamePassword = credentials
        let response: Rellm_RefreshTokenResponse = try await rpc.call("Login", login, on: try endpoint(host), approving: true)
        return try adopt(response, host: host)
    }

    /// Signs in with a one-time code texted or emailed to a verified contact method (`ContactSignIn.swift`): with no `code`
    /// the server sends one and this answers `.challenge`; repeated with the code, it signs in. `consent` is the form's
    /// "I agree to receive sign-in codes" box, sent on both phases.
    func signIn(host: String, contact: ContactLogin, code: String?, consent: Bool) async throws -> ContactSignInResult {
        let login = ContactAuth.loginRequest(contact, code: code, consent: consent, deviceName: deviceName)
        let response: Rellm_RefreshTokenResponse = try await rpc.call("Login", login, on: try endpoint(host), approving: true)
        if response.hasVerificationChallenge && response.refreshToken.token.isEmpty {
            return .challenge(VerificationChallenge(response.verificationChallenge))
        }
        return .signedIn(try adopt(response, host: host))
    }

    /// The ways a server lets people sign in (`ContactAuth.loginMethods`). Asked of a server the reader is signing in to,
    /// so like `Login` it is one approved call; a server that can't say offers the password alone.
    func loginMethods(host: String) async -> [ContactLoginMethod] {
        await discoveredLoginMethods(host: host) ?? [.password]
    }

    /// The same, but `nil` when the server couldn't be asked (a timeout, being cancelled): a caller that remembers the answer
    /// remembers only a real one, so the next look tries again.
    func discoveredLoginMethods(host: String) async -> [ContactLoginMethod]? {
        guard let endpoint = try? endpoint(host),
              let configuration: Rellm_ServerConfiguration = try? await rpc.call(
                "GetServerConfiguration", Google_Protobuf_Empty(), on: endpoint, approving: true),
              !Task.isCancelled
        else { return nil }
        return ContactAuth.loginMethods(features: configuration.authenticationFeatures, protocols: configuration.supportedContactProtocols)
    }

    /// What a new account on `host` agrees to. Asked of the server the reader is about to sign up on, so like `CreateAccount`
    /// it is one approved call; a server that can't say throws (no account without the terms).
    func signUpTerms(host: String) async throws -> SignUpTerms {
        let server = try endpoint(host)
        let configuration: Rellm_ServerConfiguration = try await rpc.call(
            "GetServerConfiguration", Google_Protobuf_Empty(), on: server, approving: true)
        return SignUpTerms(configuration: configuration, host: server.host)
    }

    @discardableResult
    func createAccount(host: String, username: String, password: String, accepting terms: SignUpTerms? = nil) async throws -> RellmAccount {
        var request = Rellm_CreateAccountRequest()
        request.username = username
        request.password = password
        if let deviceName { request.deviceName = deviceName }
        if let version = terms?.privacyVersion { request.acceptedPrivacyPolicyUpdatedAt = version }
        if let version = terms?.mediaVersion { request.acceptedMediaPolicyUpdatedAt = version }
        let response: Rellm_RefreshTokenResponse = try await rpc.call("CreateAccount", request, on: try endpoint(host), approving: true)
        return try adopt(response, host: host)
    }

    private func adopt(_ response: Rellm_RefreshTokenResponse, host: String) throws -> RellmAccount {
        if response.hasVerificationChallenge || response.refreshToken.token.isEmpty { throw AccountError.verificationRequired }
        let user = response.user
        var account = RellmAccount(
            host: host, userId: user.id, username: user.username,
            displayName: nonEmpty(user.realName),
            avatarMediaId: user.hasAvatar ? nonEmpty(user.avatar.id) : nil,
            refreshToken: response.refreshToken.token)
        if response.hasAccessToken {
            account.accessToken = response.accessToken.token
            account.accessTokenExpiresAt = response.accessToken.hasExpiresAt ? response.accessToken.expiresAt.date : nil
        }
        if let index = book.rellm.firstIndex(where: { $0.id == account.id }) {
            book.rellm[index] = account
        } else {
            book.rellm.append(account)
        }
        // Signing in switches the account on: its server with it (one a recommendation added switched off would otherwise
        // read nothing), and the server's other accounts off.
        book.setEnabled(true, accountId: account.id)
        save()
        return account
    }

    /// How long a session may go unused before `keepSessionsAlive` renews it.
    static let keepAliveInterval: TimeInterval = 24 * 60 * 60

    /// Renews every signed-in account's session that hasn't been for a day -- switched-off accounts too, which nothing else
    /// uses -- so none expires while the app is still in use: a Rellm access token is asked for (the server renews a
    /// refresh token that is close to expiring), a Bluesky session is refreshed, and so is a Mastodon account that was
    /// given a refresh token (the rest don't expire). Best effort: an unreachable server is asked again next time.
    func keepSessionsAlive() async {
        guard !isDemo else { return }
        let cutoff = now().addingTimeInterval(-Self.keepAliveInterval)
        // (An access token's expiry is just after it was issued.)
        let rellm = book.rellm.filter { !$0.needsPassword && ($0.accessTokenExpiresAt ?? .distantPast) < cutoff }.map(\.id)
        let mastodon = book.mastodon.filter { !$0.needsReauth && $0.refreshToken != nil && ($0.refreshedAt ?? .distantPast) < cutoff }
        let bluesky = book.bluesky.filter { !$0.needsReauth && ($0.refreshedAt ?? .distantPast) < cutoff }
        await withTaskGroup(of: Void.self) { group in
            for id in rellm { group.addTask { _ = try? await self.refresh(id) } }
            for account in mastodon { group.addTask { try? await self.refreshMastodon(account) } }
            for account in bluesky { group.addTask { try? await self.refreshBluesky(account) } }
        }
    }

    /// A usable access token for the account, refreshing it first if it is missing or about to expire.
    func accessToken(for accountId: String, approving: Bool = false) async throws -> String {
        guard let account = book.rellm.first(where: { $0.id == accountId }) else { throw AccountError.unknownAccount }
        if account.needsPassword || isDemo { throw AccountError.sessionEnded }
        if let token = account.accessToken, let expiry = account.accessTokenExpiresAt,
            expiry.timeIntervalSince(now()) > Self.refreshMargin
        {
            return token
        }
        return try await refresh(accountId, approving: approving)
    }

    func refresh(_ accountId: String, approving: Bool = false) async throws -> String {
        guard let account = book.rellm.first(where: { $0.id == accountId }) else { throw AccountError.unknownAccount }
        if isDemo { throw AccountError.sessionEnded }
        // (Shared only within one session: a refresh that is out for a *replaced* session -- a sign-in has since given the account new
        // credentials -- will be refused when it lands, so a request of the new session never joins it, nor takes its answer.)
        if let running = refreshes[accountId], running.refreshToken == account.refreshToken {
            // One refresh at a time per account. A request that needs approval (a sign-out) joins an ordinary one, but if that
            // one fails -- it may only have lacked the permission -- it asks again itself, once the first has been cleared.
            if !approving || running.approving { return try await running.task.value }
            if let token = try? await running.task.value { return token }
            // Clear the failed one ourselves if its owner hasn't yet (so this can't await the same failure again); a replacement
            // somebody else already installed is joined by the retry.
            if refreshes[accountId]?.task == running.task { refreshes[accountId] = nil }
            return try await refresh(accountId, approving: true)
        }
        let task = Task<String, Error> { try await self.refreshNow(account, approving: approving) }
        refreshes[accountId] = (approving, account.refreshToken, task)
        defer { if refreshes[accountId]?.task == task { refreshes[accountId] = nil } }
        return try await task.value
    }

    private func refreshNow(_ account: RellmAccount, approving: Bool) async throws -> String {
        var request = Rellm_AccessTokenRequest()
        request.refreshToken = account.refreshToken
        if let deviceName { request.deviceName = deviceName }
        do {
            let response: Rellm_AccessTokenResponse = try await rpc.call("AccessToken", request, on: try endpoint(account.host), approving: approving)
            // (Only into the session that asked: a sign-in that replaced the account meanwhile has its own credentials, which an
            // answer to the old refresh token must never overwrite.)
            guard let index = book.rellm.firstIndex(where: { $0.id == account.id && $0.refreshToken == account.refreshToken })
            else { throw AccountError.unknownAccount }
            book.rellm[index].accessToken = response.accessToken.token
            book.rellm[index].accessTokenExpiresAt = response.accessToken.hasExpiresAt ? response.accessToken.expiresAt.date : nil
            // A renewed refresh token (a sliding expiry) is returned only when there is one to store.
            if response.hasRefreshToken, !response.refreshToken.token.isEmpty {
                book.rellm[index].refreshToken = response.refreshToken.token
            }
            save()
            return response.accessToken.token
        } catch let error as RPCError where error.isSessionEnded {
            if let index = book.rellm.firstIndex(where: { $0.id == account.id && $0.refreshToken == account.refreshToken }) {
                book.rellm[index].needsPassword = true
                book.rellm[index].accessToken = nil
                book.rellm[index].accessTokenExpiresAt = nil
                save()
            }
            throw AccountError.sessionEnded
        }
    }

    /// Runs `body` with a valid access token for the account; if the server says the token is invalid anyway (it was
    /// revoked, or the clock is off), refreshes once and tries again.
    func perform<T: Sendable>(as accountId: String, _ body: @Sendable (String) async throws -> T) async throws -> T {
        let token = try await accessToken(for: accountId)
        do {
            return try await body(token)
        } catch let error as RPCError where error.isInvalidAuthToken {
            return try await body(try await refresh(accountId))
        }
    }

    /// The server turned a token down after a call had begun (a stream's own trailers can say so, past the point `perform` retries
    /// from): gets a fresh one now, so the next attempt doesn't send the same token again. Best effort.
    func refreshAfterRejection(_ accountId: String) async {
        _ = try? await refresh(accountId)
    }

    /// How long a sign-out spends taking this device's push tokens off the server (all passes together) before it ends the session
    /// regardless; every step is abandoned (not waited for) when the budget runs out.
    static let signOutCleanupBudget: TimeInterval = 8
    /// (Shortened by tests.)
    private var cleanupBudget = AccountService.signOutCleanupBudget
    private var tokenBudget = AccountService.signOutTokenBudget
    func setSignOutCleanupBudget(_ seconds: TimeInterval, tokenBudget: TimeInterval? = nil) {
        cleanupBudget = seconds
        if let tokenBudget { self.tokenBudget = tokenBudget }
    }
    /// How long a sign-out waits for a fresh access token for `DeleteRefreshTokens` before using the one it has.
    static let signOutTokenBudget: TimeInterval = 5

    /// Runs `work` and returns its result, or `nil` once `seconds` have passed -- at which point `work` is cancelled and *left behind*:
    /// a call stuck somewhere that ignores cancellation (a DNS lookup) can't hold the caller up past its deadline.
    private func bounded<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async -> T) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let race = FirstResult<T>(continuation)
            race.add(Task { race.finish(await work()) })
            race.add(Task {
                try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
                race.finish(nil)
            })
        }
    }

    /// One `UnregisterApnsDevice`, abandoned once `seconds` have passed.
    private func boundedUnregister(
        _ deviceToken: String, on endpoint: ServerEndpoint, accessToken: String, approving: Bool, within seconds: TimeInterval
    ) async -> Result<Void, Error> {
        let rpc = self.rpc
        let done = await bounded(seconds) { () -> Result<Void, Error> in
            var request = Rellm_UnregisterApnsDeviceRequest()
            request.deviceToken = deviceToken
            do {
                let _: Google_Protobuf_Empty = try await rpc.call(
                    "UnregisterApnsDevice", request, on: endpoint, accessToken: accessToken, approving: approving)
                return .success(())
            } catch { return .failure(error) }
        }
        return done ?? .failure(CancellationError())
    }

    /// Signs the account out of the server (best effort -- the refresh token is deleted there so a copy stops
    /// working) and forgets it here, whatever the server says. It ends the session it *started with*: a sign-in that replaces the
    /// account while the push cleanup runs is a newer session, which is neither revoked nor forgotten -- and no access token is ever
    /// used that isn't of the session being ended (each is checked when it arrives).
    func signOut(accountId: String) async {
        guard let account = book.rellm.first(where: { $0.id == accountId }) else { return }
        let sessionRefresh = account.refreshToken
        func stillThisSession() -> Bool { book.rellm.first(where: { $0.id == accountId })?.refreshToken == sessionRefresh }
        /// An access token for the account, only if it is (still) the session being ended's.
        func sessionToken(approving: Bool) async throws -> String {
            let token = try await accessToken(for: accountId, approving: approving)
            guard stillThisSession() else { throw AccountError.sessionEnded }
            return token
        }
        await beginPushTeardown(accountId)
        defer { endPushTeardown(accountId) }
        let started = now()  // one cleanup budget however many passes there are
        // The reader's own deliberate sign-out reaches the account's server whatever its approval (a paused private one too), for
        // this call only: the session must end there, not just here. The ordinary route is tried first (it keeps what is known
        // about the backend); only an attempt that never reached the server -- not one the server answered -- is repeated with
        // the one-call approval.
        if !account.needsPassword, stillThisSession(), let endpoint = try? endpoint(account.host) {
            for approving in [false, true] {
                do {
                    var token = try await sessionToken(approving: approving)
                    // This device stops getting the account's pushes (best effort: the session ending below does the same).
                    // Every token that may still be registered for it -- this install's first, then any a failed removal left queued --
                    // for as long as `signOutCleanupBudget` allows, since ending the session is what matters most.
                    expandRetiredTokens()
                    var tokens = Set(pushRetirements.removals.filter { $0.accountId == accountId }.map(\.token)).sorted()
                    if let device = pushDevice {
                        tokens.removeAll { $0 == device.token }
                        tokens.insert(device.token, at: 0)
                    }
                    var refreshedForCleanup = false
                    for deviceToken in tokens {
                        let remaining = cleanupBudget - now().timeIntervalSince(started)
                        if remaining <= 0 { break }
                        var result = await boundedUnregister(deviceToken, on: endpoint, accessToken: token, approving: approving, within: remaining)
                        // A rejected access token (one the client still thought good) is replaced once, and the call repeated.
                        if case .failure(let error) = result, (error as? RPCError)?.isInvalidAuthToken == true, !refreshedForCleanup,
                            stillThisSession() {
                            refreshedForCleanup = true
                            let left = cleanupBudget - now().timeIntervalSince(started)
                            if left > 0 {
                                let fresh = await bounded(left) { [self] in try? await self.refresh(accountId, approving: approving) }
                                if let fresh = fresh ?? nil, stillThisSession() {
                                    token = fresh
                                    let after = cleanupBudget - now().timeIntervalSince(started)
                                    if after > 0 {
                                        result = await boundedUnregister(deviceToken, on: endpoint, accessToken: token, approving: approving, within: after)
                                    }
                                }
                            }
                        }
                        if case .success = result { dropPushRemoval(PushRemoval(accountId: accountId, token: deviceToken)) }
                    }
                    // A token usable *now* (the cleanup may have used up the one it started with) -- of the session being ended, and not
                    // waited for past `signOutTokenBudget`: the one in hand is the fallback.
                    if stillThisSession() {
                        let fresh = await bounded(tokenBudget) { [self] in try? await self.accessToken(for: accountId, approving: approving) }
                        if let fresh = fresh ?? nil, stillThisSession() { token = fresh }
                    }
                    do {
                        let _: Google_Protobuf_Empty = try await rpc.call(
                            "DeleteRefreshTokens", Rellm_DeleteRefreshTokensRequest(), on: endpoint, accessToken: token, approving: approving)
                    } catch let error as RPCError where error.isInvalidAuthToken && stillThisSession() {
                        // (Not waited for past the token budget: a refresh stalled elsewhere can't hold the sign-out up either.)
                        // (What went wrong is kept: a route that failed is another pass's to try, with the one-call approval; only a session
                        // that really ended, or a refresh that ran out of time, ends it here.)
                        let replaced = await bounded(tokenBudget) { [self] () -> Result<String, Error> in
                            do { return .success(try await self.refresh(accountId, approving: approving)) } catch { return .failure(error) }
                        }
                        guard let outcome = replaced, stillThisSession() else { throw AccountError.sessionEnded }
                        let fresh = try outcome.get()
                        let _: Google_Protobuf_Empty = try await rpc.call(
                            "DeleteRefreshTokens", Rellm_DeleteRefreshTokensRequest(), on: endpoint, accessToken: fresh, approving: approving)
                    }
                    break
                } catch is RPCError {
                    break  // the server answered: asking again won't change it
                } catch AccountError.sessionEnded, AccountError.unknownAccount {
                    break
                } catch {
                    continue
                }
            }
        }
        // (Not a newer sign-in that took the account's place meanwhile.)
        guard stillThisSession() else { return }
        book.rellm.removeAll { $0.id == accountId }
        notePushForgotten(accountId)
        // (Removals the server never confirmed stay queued under the account's id: signing back in to it resumes them.)
        save()
    }

    // MARK: Other accounts and servers

    /// The profile editor saved a new name/username/picture: the stored account follows (see `AccountBook.updateRellmIdentity`).
    /// `session` is the refresh token the edit began under (`refreshToken(for:)`): if the account has signed in again since, the
    /// stored record belongs to the newer session and a response to the older one is dropped.
    func updateIdentity(accountId: String, session: String?, username: String, displayName: String?, avatarMediaId: String?) {
        guard let current = book.rellm.first(where: { $0.id == accountId }), current.refreshToken == session else { return }
        if book.updateRellmIdentity(accountId: accountId, username: username, displayName: displayName, avatarMediaId: avatarMediaId) { save() }
    }

    /// The refresh token of the account's current session (nil: no such account).
    func refreshToken(for accountId: String) -> String? { book.rellm.first(where: { $0.id == accountId })?.refreshToken }

    func setEnabled(_ enabled: Bool, accountId: String) {
        update { $0.setEnabled(enabled, accountId: accountId) }
    }

    /// Forgets a Rellm account whose user was just deleted (its sessions went with it, so there is nothing to sign out of).
    func forgetDeleted(accountId: String) {
        update { $0.rellm.removeAll { $0.id == accountId } }
        notePushForgotten(accountId)
    }

    /// Takes a Mastodon or Bluesky account off this device. (A Rellm account is signed out instead: `signOut`.)
    func remove(accountId: String) {
        update { book in
            book.mastodon.removeAll { $0.id == accountId }
            book.bluesky.removeAll { $0.id == accountId }
        }
    }

    /// The reader adding a server themself: that is approval, even for one a recommendation had added before.
    func addServer(_ host: String) {
        guard let endpoint = ServerEndpoint(host) else { return }
        update {
            if !$0.extraServers.contains(endpoint.host) { $0.extraServers.append(endpoint.host) }
            $0.autoAddedServers.removeAll { $0 == endpoint.host }
        }
    }

    /// Lists a server a login or sign-up just reached, without approving it: a recommended one keeps its mark, so it counts as
    /// approved only while an account is signed in there (`AccountBook.approvedRellmServers`).
    func rememberServer(_ host: String) {
        guard let endpoint = ServerEndpoint(host) else { return }
        update { if !$0.extraServers.contains(endpoint.host) { $0.extraServers.append(endpoint.host) } }
    }

    func endpoint(_ host: String) throws -> ServerEndpoint {
        guard let endpoint = ServerEndpoint(host) else { throw AccountError.unknownAccount }
        return endpoint
    }

    private func nonEmpty(_ text: String) -> String? { text.isEmpty ? nil : text }
}

/// The first of two racing results: whichever finishes first resumes the continuation, then every task in the race is cancelled.
private final class FirstResult<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?
    private var tasks: [Task<Void, Never>] = []
    init(_ continuation: CheckedContinuation<T?, Never>) { self.continuation = continuation }
    func add(_ task: Task<Void, Never>) { lock.withLock { tasks.append(task) } }
    func finish(_ value: T?) {
        let (taken, all) = lock.withLock { () -> (CheckedContinuation<T?, Never>?, [Task<Void, Never>]) in
            let taken = continuation
            continuation = nil
            return (taken, tasks)
        }
        guard let taken else { return }
        taken.resume(returning: value)
        for task in all { task.cancel() }
    }
}

// MARK: Sign-in through the server's own web page

/// A browser sign-in in progress: open `url` in the system browser; the app finishes it with the link the page returns.
struct BrowserSignInRequest: Equatable, Sendable {
    let server: String
    let url: URL
}

private struct PendingBrowserSignIn: Codable {
    var server: String
    var privateKey: String
    /// Nil only for one started before an update of the app brought one-time codes.
    var codeVerifier: String?
    var startedAt: Date
}

private struct FederatedToken: Decodable {
    var token: String
    var expiresAt: Double?
}

private struct FederatedTokens: Decodable {
    var server: String
    var refreshToken: FederatedToken
    var accessToken: FederatedToken
}

extension AccountService {
    /// How long a started browser sign-in waits for its answer.
    static let pendingSignInSeconds: TimeInterval = 15 * 60

    /// Starts signing in to `rawServer` through that server's own web page (`/auth/to`, the web app's "Sign in from <server>"): the person
    /// types their password into their own browser, at the server's real address, where a password manager matches it by host, and
    /// never into the app. `returnHost` is where the page sends the answer back to: this app's own host, whose `/auth/app/...` links the
    /// app claims. The link carries the hash of a fresh one-time secret (PKCE), which the page's one-time code will be good only with,
    /// and a one-time public key, for a server from before those codes. The secrets are kept (in the Keychain, in the app) until
    /// `finishBrowserSignIn`, for up to `pendingSignInSeconds`. Starting again replaces an earlier attempt.
    func beginBrowserSignIn(server rawServer: String, returnHost: String) throws -> BrowserSignInRequest {
        guard let server = ServerEndpoint(rawServer), let returnTo = ServerEndpoint(returnHost) else { throw AccountError.unknownAccount }
        let keys = FederatedCrypto.generateKeys()
        let pkce = PKCE.generate()
        let pending = PendingBrowserSignIn(server: server.host, privateKey: keys.privateKey, codeVerifier: pkce.verifier, startedAt: now())
        // The secrets must be safely stored *before* the browser is sent off, or the answer could never be used.
        do { try browserPending?.write(try JSONEncoder().encode(pending)) } catch { throw AccountError.storageFailed }
        guard let url = server.url(path: "/auth/to/\(keys.publicKey)@\(returnTo.host)?app=1&code_challenge=\(pkce.challenge)") else { throw AccountError.unknownAccount }
        return BrowserSignInRequest(server: server.host, url: url)
    }

    /// The server a browser sign-in is waiting on (within `pendingSignInSeconds`), if any.
    func pendingBrowserSignInServer() -> String? { readPendingBrowser()?.server }

    private func readPendingBrowser() -> PendingBrowserSignIn? {
        guard let data = (try? browserPending?.read()) ?? nil, let pending = try? JSONDecoder().decode(PendingBrowserSignIn.self, from: data)
        else { return nil }
        let age = now().timeIntervalSince(pending.startedAt)
        return age >= 0 && age <= Self.pendingSignInSeconds ? pending : nil
    }

    /// Forgets a browser sign-in that was started (the person closed the page, or cancelled).
    func cancelBrowserSignIn() { try? browserPending?.write(nil) }

    /// Completes the sign-in from the link the server's page returned (`https://<this app's host>/auth/app/<payload>`), `payload` being
    /// the part after `/auth/app/` (`BrowserSignInLink.Payload`): checks it is from the server asked for, trades its one-time code there
    /// for a session, with the secret `beginBrowserSignIn` made, and adds the account. A payload that isn't this sign-in's -- one made
    /// for someone else, a stale tab's, a forged one -- is refused and leaves the waiting sign-in alone; so does a server that couldn't
    /// be reached, so the link can be tapped again.
    @discardableResult
    func finishBrowserSignIn(payload: String) async throws -> RellmAccount {
        guard let pending = readPendingBrowser() else {
            try? browserPending?.write(nil)
            throw AccountError.noPendingSignIn
        }
        switch BrowserSignInLink.Payload(payload) {
        case .code(let code, let server):
            guard let verifier = pending.codeVerifier else { throw AccountError.signInRefused }
            return try await redeemBrowserSignIn(code: code, from: server, verifier: verifier, pending: pending)
        case .encrypted(let encrypted):
            return try await finishBrowserSignIn(encrypted: encrypted, pending: pending)
        case nil:
            throw AccountError.signInRefused
        }
    }

    private func redeemBrowserSignIn(code: String, from server: String, verifier: String, pending: PendingBrowserSignIn) async throws -> RellmAccount {
        // The secret goes only to the server the reader asked for: another one's code, relayed by it, would be a sign-in for it to take.
        guard let host = ServerEndpoint(server)?.host, host == pending.server else { throw AccountError.signInRefused }
        var request = Rellm_RedeemSignInCodeRequest()
        request.code = code
        request.codeVerifier = verifier
        if let deviceName { request.deviceName = deviceName }
        let response: Rellm_RefreshTokenResponse
        do {
            response = try await rpc.call("RedeemSignInCode", request, on: try endpoint(host), approving: true)
        } catch let error as RPCError where error.message == "sign_in_code_invalid" {
            throw AccountError.signInRefused
        }
        // Used up -- unless the reader has started another one meanwhile, which is still waiting.
        if readPendingBrowser()?.codeVerifier == verifier { try? browserPending?.write(nil) }
        return try adopt(response, host: host)
    }

    /// The answer of a server from before one-time codes: its page made the session, and handed over the tokens encrypted to the one-time
    /// key. Who signed in is read from the server itself (`GetCurrentUser`).
    private func finishBrowserSignIn(encrypted: String, pending: PendingBrowserSignIn) async throws -> RellmAccount {
        let tokens: FederatedTokens
        do {
            let text = try FederatedCrypto.decrypt(privateKey: pending.privateKey, encoded: encrypted)
            tokens = try JSONDecoder().decode(FederatedTokens.self, from: Data(text.utf8))
        } catch { throw AccountError.signInRefused }
        // The key is spent from here on, whatever happens next.
        try? browserPending?.write(nil)
        guard let host = ServerEndpoint(tokens.server)?.host, host == pending.server,
            !tokens.refreshToken.token.isEmpty, !tokens.accessToken.token.isEmpty
        else { throw AccountError.signInRefused }
        let user: Rellm_User = try await rpc.call(
            "GetCurrentUser", Google_Protobuf_Empty(), on: try endpoint(host), accessToken: tokens.accessToken.token, approving: true)
        func expirable(_ token: FederatedToken) -> Rellm_ExpirableToken {
            var result = Rellm_ExpirableToken()
            result.token = token.token
            if let millis = token.expiresAt { result.expiresAt = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: millis / 1000)) }
            return result
        }
        var response = Rellm_RefreshTokenResponse()
        response.user = user
        response.refreshToken = expirable(tokens.refreshToken)
        response.accessToken = expirable(tokens.accessToken)
        return try adopt(response, host: host)
    }
}
