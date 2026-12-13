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
/// left behind by a registration that was changed. Kept (and saved on the device, `AccountService.setPushRemovalsObserver`) until the
/// server confirms the removal, so a server that was unreachable -- or a launch that ended first -- is asked again at a later sync, and
/// never forgotten just because the *new* token registered fine.
struct PushRemoval: Hashable, Sendable, Codable {
    var accountId: String
    var token: String
}

/// What this launch has told each server about the device, so a sync only sends what changed.
struct PushRegistrations: Equatable, Sendable {
    private(set) var registered: [String: PushDevice] = [:]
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
                if registered[account.id] != device {
                    if let old = registered[account.id], old.token != device.token { actions.append(.replace(accountId: account.id, oldToken: old.token)) }
                    actions.append(.register(accountId: account.id))
                }
            } else if !off.contains(account.id) {
                actions.append(.unregister(accountId: account.id))
            }
        }
        return actions
    }

    mutating func didRegister(_ accountId: String, _ device: PushDevice) {
        registered[accountId] = device
        off.remove(accountId)
    }

    mutating func didUnregister(_ accountId: String) {
        registered[accountId] = nil
        off.insert(accountId)
    }

    /// An account that was signed out or removed.
    mutating func forget(_ accountId: String) {
        registered[accountId] = nil
        off.remove(accountId)
    }
}

extension AccountService {
    /// Registers `device` with every signed-in, switched-on Rellm account's server and unregisters it from the others (all of
    /// them when `enabled` is false). Best effort: a server that can't be reached is tried again at the next sync (an account
    /// change, or the next launch), and a failure never reaches the reader -- a missing push is not worth an error.
    /// `retiring` is the token an earlier launch registered, when Apple has since handed out a different one: it is queued
    /// (`pushRemovals`, saved by the app) to come off every signed-in account's server, and stays queued until a server confirms --
    /// whether or not the new token registers, and across launches -- so the old row doesn't keep being pushed to and never lingers.
    func syncPush(device: PushDevice?, enabled: Bool, retiring: PushDevice? = nil) async {
        setPushDevice(device)
        if let retiring { retirePushToken(retiring.token) }
        let actions = pushRegistrations.plan(accounts: book.rellm, device: device, enabled: enabled)
        // (A token that changed within this launch is retired like one an earlier launch left; both land in the same set, once.)
        for case .replace(let accountId, let old) in actions { addPushRemoval(PushRemoval(accountId: accountId, token: old)) }
        // Old tokens come off first, so a row that is no longer wanted stops being pushed to -- but a removal that fails never holds the
        // new registration back: it stays pending and is asked again at the next sync.
        await runPushRemovals()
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
                let registering = Task { await self.pushCall("RegisterApnsDevice", request, accountId: accountId) }
                setPushRegistering(accountId, registering)
                let done = await registering.value
                setPushRegistering(accountId, nil)
                if done { notePushRegistered(accountId, device, epoch: epoch) }
            case .replace:
                continue  // (queued above)
            case .unregister(let accountId):
                if await unregisterCall(token: device.token, accountId: accountId) { notePushUnregistered(accountId) }
            }
        }
    }

    /// Queues `token` -- a device token this install no longer uses -- to come off every signed-in account's server, and saves the queue.
    /// Idempotent: the same token asked twice is one removal per account.
    func retirePushToken(_ token: String) {
        guard token != pushDevice?.token else { return }
        for account in book.rellm where !account.needsPassword { addPushRemoval(PushRemoval(accountId: account.id, token: token)) }
    }

    /// Takes every queued token off its server, dropping each one only once that is confirmed. A removal for an account that is gone,
    /// or for the token now in use, is moot; one for an account whose session has ended waits (it can't be asked) for a sign-in.
    private func runPushRemovals() async {
        for removal in pushRemovals.sorted(by: { ($0.accountId, $0.token) < ($1.accountId, $1.token) }) {
            guard let account = book.rellm.first(where: { $0.id == removal.accountId }), removal.token != pushDevice?.token else {
                dropPushRemoval(removal)
                continue
            }
            if account.needsPassword || isPushSigningOut(account.id) { continue }
            if await unregisterCall(token: removal.token, accountId: account.id) { dropPushRemoval(removal) }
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
