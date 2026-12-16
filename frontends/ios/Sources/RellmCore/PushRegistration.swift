import Foundation
import SwiftProtobuf

// Push notifications: the device registers its Apple Push Notification service token with every Rellm server it is signed in to
// (`RegisterApnsDevice`), so a new message or fulfillment note reaches the phone while the app is closed -- the native
// counterpart of the web app's Web Push subscription. Which accounts are registered is decided here, as a pure plan.

/// This install's APNs registration: the token iOS handed the app, the app (the push's topic) and the environment it belongs to.
struct PushDevice: Equatable, Sendable, Codable {
    /// Lowercase hex, as `RegisterApnsDevice` takes it.
    var token: String
    var bundleId: String
    /// Whether the token came from Apple's sandbox service (a build run from Xcode) rather than production.
    var sandbox: Bool

    init(token: String, bundleId: String, sandbox: Bool) {
        self.token = token
        self.bundleId = bundleId
        self.sandbox = sandbox
    }

    init(deviceToken: Data, bundleId: String, sandbox: Bool) {
        self.init(token: deviceToken.map { String(format: "%02x", $0) }.joined(), bundleId: bundleId, sandbox: sandbox)
    }
}

enum PushAction: Equatable, Sendable {
    case register(accountId: String)
    case unregister(accountId: String)
    /// The account has this launch's earlier token registered, and the token has changed: take the old one off.
    case replace(accountId: String, oldToken: String)
}

/// Which Apple push service a build's token belongs to: the one its provisioning profile's `aps-environment` names (an Xcode run is
/// signed for `development`, the sandbox; TestFlight and the App Store carry no embedded profile and are production). The Swift
/// `DEBUG` flag says nothing of it -- a Release build run from Xcode still gets a development token.
enum PushEnvironment {
    /// `true` for the sandbox, `false` for production, `nil` when the profile doesn't say.
    static func isSandbox(provisioningProfile data: Data) -> Bool? {
        // (A profile is a signed blob with its property list inside as plain text.)
        let text = String(decoding: data, as: UTF8.self)
        guard let key = text.range(of: "<key>aps-environment</key>") else { return nil }
        let rest = text[key.upperBound...].prefix(120)
        guard let open = rest.range(of: "<string>"), let close = rest.range(of: "</string>"), open.upperBound <= close.lowerBound else { return nil }
        switch rest[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines) {
        case "development": return true
        case "production": return false
        default: return nil
        }
    }
}

/// A device token that must come off one account's server, and hasn't yet: an earlier launch's token Apple has since replaced, or one
/// left behind by a registration that was changed. Kept (and saved on the device, `AccountService.setPushRetirementsObserver`) until the
/// server confirms the removal, so a server that was unreachable -- or a launch that ended first -- is asked again at a later sync, and
/// never forgotten just because the *new* token registered fine.
struct PushRemoval: Hashable, Sendable, Codable {
    var accountId: String
    var token: String
}

/// What is still to come off servers, saved as one record: `tokens` are device tokens that were retired -- written the moment Apple handed
/// out a new one, before any account is known -- and `removals` the per-account work they expand to once the saved accounts are read.
struct PushRetirements: Codable, Equatable, Sendable {
    var tokens: Set<String> = []
    var removals: Set<PushRemoval> = []
}

/// What this launch has told each server about the device, so a sync only sends what changed.
struct PushRegistrations: Equatable, Sendable {
    private(set) var registered: [String: PushDevice] = [:]
    /// The session (the account's refresh token) each registration was made under. The server ties a registration to the session that made
    /// it and drops it when that session ends, so a new session -- the reader signed in again after a password reset or an expired session --
    /// has no registration until it makes one, even for the same device token.
    private(set) var sessions: [String: String] = [:]
    /// Accounts the server was told (or confirmed) it has no registration for.
    private(set) var off: Set<String> = []

    /// What to do so exactly the signed-in, switched-on accounts are registered with `device` (`enabled`: the reader's
    /// notification setting). A switched-off account is unregistered too -- it stays signed in, but must not notify -- once per
    /// launch, since an earlier launch may have registered it. An account whose session has ended can't be reached.
    func plan(accounts: [RellmAccount], device: PushDevice?, enabled: Bool) -> [PushAction] {
        guard let device else { return [] }
        var actions: [PushAction] = []
        for account in accounts where !account.needsPassword {
            if enabled && account.enabled {
                if registered[account.id] != device || sessions[account.id] != account.refreshToken {
                    if let old = registered[account.id], old.token != device.token { actions.append(.replace(accountId: account.id, oldToken: old.token)) }
                    actions.append(.register(accountId: account.id))
                }
            } else if !off.contains(account.id) {
                actions.append(.unregister(accountId: account.id))
            }
        }
        return actions
    }

    mutating func didRegister(_ accountId: String, _ device: PushDevice, session: String) {
        registered[accountId] = device
        sessions[accountId] = session
        off.remove(accountId)
    }

    mutating func didUnregister(_ accountId: String) {
        registered[accountId] = nil
        sessions[accountId] = nil
        off.insert(accountId)
    }

    /// An account that was signed out or removed.
    mutating func forget(_ accountId: String) {
        registered[accountId] = nil
        sessions[accountId] = nil
        off.remove(accountId)
    }
}

extension AccountService {
    /// Registers `device` with every signed-in, switched-on Rellm account's server and unregisters it from the others (all of
    /// them when `enabled` is false). Best effort: a server that can't be reached is tried again at the next sync (an account
    /// change, or the next launch), and a failure never reaches the reader -- a missing push is not worth an error.
    /// `retiring` is the token an earlier launch registered, when Apple has since handed out a different one: it is queued
    /// (`pushRetirements`, saved by the app) to come off every saved account's server, and stays queued until a server confirms --
    /// whether or not the new token registers, and across launches -- so the old row doesn't keep being pushed to and never lingers.
    /// The removals run in the background (`startPushRemovals`, one account's after another, accounts side by side): a server that
    /// can't be reached never holds up another's registration or opt-out.
    /// Syncs with the token this service holds -- the one source of truth for the current device, which only
    /// `rotatePushDevice`/`setPushDevice` change, so a sync that began before a rotation can't write the old token back over it.
    /// A token only an earlier launch saved (not yet confirmed by Apple for *this* install -- a restored backup may be a different
    /// phone) is never registered with a server, only taken off one.
    func syncPush(enabled: Bool) async {
        // (Opting out still takes the saved token off the servers; only making registrations waits for Apple.)
        await runPushSync(device: pushDevice, enabled: enabled, retiring: nil, mayRegister: pushDeviceConfirmed)
    }

    func syncPush(device: PushDevice?, enabled: Bool, retiring: PushDevice? = nil) async {
        confirmPushDevice(device)
        await runPushSync(device: device, enabled: enabled, retiring: retiring)
    }

    private func runPushSync(device: PushDevice?, enabled: Bool, retiring: PushDevice?, mayRegister: Bool = true) async {
        if let retiring { retirePushToken(retiring.token) }
        var actions = pushRegistrations.plan(accounts: book.rellm, device: device, enabled: enabled)
        if !mayRegister {
            actions.removeAll { if case .unregister = $0 { return false } else { return true } }
        }
        // (A token that changed within this launch is retired like one an earlier launch left; both land in the same set, once.)
        for case .replace(let accountId, let old) in actions { addPushRemoval(PushRemoval(accountId: accountId, token: old)) }
        // (A removal that fails stays pending and is asked again at the next sync; none of it is waited for here.)
        startPushRemovals()
        for action in actions {
            guard let device else { return }
            switch action {
            case .register(let accountId):
                var request = Rellm_RegisterApnsDeviceRequest()
                request.deviceToken = device.token
                request.bundleID = device.bundleId
                request.environment = device.sandbox ? .apnsSandbox : .apnsProduction
                // (Not for an account being signed out; and a sign-out waits for this call, `beginPushTeardown`.)
                guard !isPushSigningOut(accountId) else { continue }
                let epoch = pushEpoch(accountId)
                // (The session the call is made under, read before it: a sign-in that replaces it meanwhile must not be taken for registered.)
                guard let session = book.rellm.first(where: { $0.id == accountId })?.refreshToken else { continue }
                let registering = Task { await self.pushCall("RegisterApnsDevice", request, accountId: accountId) }
                setPushRegistering(accountId, registering)
                let done = await registering.value
                setPushRegistering(accountId, nil)
                if done { notePushRegistered(accountId, device, session: session, epoch: epoch) }
            case .replace:
                continue  // (queued above)
            case .unregister(let accountId):
                if await unregisterCall(token: device.token, accountId: accountId) { notePushUnregistered(accountId) }
            }
        }
    }

    /// One pass over the queued removals: each account's in turn, the accounts side by side. A removal is dropped only once its server
    /// confirms it (or it has become moot: the token is the one in use again; an account that is signed out keeps its removals until it signs in again); one for an account whose
    /// session has ended waits for a sign-in.
    func runPushRemovals() async {
        let byAccount = Dictionary(grouping: pushRetirements.removals, by: \.accountId)
        await withTaskGroup(of: Void.self) { group in
            for (accountId, removals) in byAccount {
                group.addTask { await self.runPushRemovals(removals.sorted { $0.token < $1.token }, accountId: accountId) }
            }
        }
    }

    private func runPushRemovals(_ removals: [PushRemoval], accountId: String) async {
        for removal in removals {
            guard pushRetirements.removals.contains(removal) else { continue }  // (taken off meanwhile: a sign-out did it)
            // (The token now in use is no longer to be removed. An account that isn't in the book -- signed out, or its book not read --
            // keeps its entries dormant: signing back in to it resumes them, and nothing credential-like is kept for it meanwhile.)
            if pushDeviceConfirmed, removal.token == pushDevice?.token {
                dropPushRemoval(removal)
                continue
            }
            guard let account = book.rellm.first(where: { $0.id == accountId }) else { continue }
            if account.needsPassword || isPushSigningOut(accountId) { continue }
            if await unregisterCall(token: removal.token, accountId: accountId) { dropPushRemoval(removal) }
        }
    }

    /// Tells the account's server this device no longer takes pushes for it (sign-out); best effort.
    func unregisterPush(device: PushDevice?, accountId: String) async {
        await beginPushTeardown(accountId)
        defer { endPushTeardown(accountId) }
        guard let device else { return }
        _ = await unregisterCall(token: device.token, accountId: accountId)
    }

    /// Takes a device token off an account's server. Removing a registration only ever *stops* notifications, so -- like a deliberate
    /// sign-out -- it reaches the server whatever its approval (a private server the reader switched off included), for this call
    /// only: the ordinary route is tried first, and only an attempt that never reached the server is repeated with the approval.
    private func unregisterCall(token: String, accountId: String) async -> Bool {
        guard let host = book.rellm.first(where: { $0.id == accountId })?.host, let endpoint = try? endpoint(host) else { return false }
        var request = Rellm_UnregisterApnsDeviceRequest()
        request.deviceToken = token
        let rpc = rpcClient
        for approving in [false, true] {
            do {
                let access = try await accessToken(for: accountId, approving: approving)
                do {
                    let _: Google_Protobuf_Empty = try await rpc.call("UnregisterApnsDevice", request, on: endpoint, accessToken: access, approving: approving)
                } catch let error as RPCError where error.isInvalidAuthToken {
                    // The server refused a token this side still thought good: one fresh token, as every other call does.
                    let fresh = try await refresh(accountId, approving: approving)
                    let _: Google_Protobuf_Empty = try await rpc.call("UnregisterApnsDevice", request, on: endpoint, accessToken: fresh, approving: approving)
                }
                return true
            } catch is RPCError {
                return false  // the server answered
            } catch AccountError.sessionEnded, AccountError.unknownAccount {
                return false
            } catch {
                continue
            }
        }
        return false
    }

    private func pushCall<M: SwiftProtobuf.Message>(_ method: String, _ request: M, accountId: String) async -> Bool {
        guard let host = book.rellm.first(where: { $0.id == accountId })?.host, let endpoint = try? endpoint(host) else { return false }
        let rpc = rpcClient
        do {
            let _: Google_Protobuf_Empty = try await perform(as: accountId) { token in
                try await rpc.call(method, request, on: endpoint, accessToken: token)
            }
            return true
        } catch {
            return false
        }
    }
}
