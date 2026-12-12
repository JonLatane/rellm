import Foundation
import SwiftProtobuf

// Push notifications: the device registers its Apple Push Notification service token with every Rellm server it is signed in to
// (`RegisterApnsDevice`), so a new message or fulfillment note reaches the phone while the app is closed -- the native
// counterpart of the web app's Web Push subscription. Which accounts are registered is decided here, as a pure plan.

/// This install's APNs registration: the token iOS handed the app, the app (the push's topic) and the environment it belongs to.
struct PushDevice: Equatable, Sendable {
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
                if registered[account.id] != device { actions.append(.register(accountId: account.id)) }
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
    func syncPush(device: PushDevice?, enabled: Bool) async {
        setPushDevice(device)
        for action in pushRegistrations.plan(accounts: book.rellm, device: device, enabled: enabled) {
            guard let device else { return }
            switch action {
            case .register(let accountId):
                var request = Rellm_RegisterApnsDeviceRequest()
                request.deviceToken = device.token
                request.bundleID = device.bundleId
                request.environment = device.sandbox ? .apnsSandbox : .apnsProduction
                if await pushCall("RegisterApnsDevice", request, accountId: accountId) { notePushRegistered(accountId, device) }
            case .unregister(let accountId):
                var request = Rellm_UnregisterApnsDeviceRequest()
                request.deviceToken = device.token
                if await pushCall("UnregisterApnsDevice", request, accountId: accountId) { notePushUnregistered(accountId) }
            }
        }
    }

    /// Tells the account's server this device no longer takes pushes for it (sign-out); best effort.
    func unregisterPush(device: PushDevice?, accountId: String) async {
        guard let device else { return }
        var request = Rellm_UnregisterApnsDeviceRequest()
        request.deviceToken = device.token
        _ = await pushCall("UnregisterApnsDevice", request, accountId: accountId)
        notePushForgotten(accountId)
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
