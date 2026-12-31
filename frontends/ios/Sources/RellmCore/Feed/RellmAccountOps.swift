import Foundation
import SwiftProtobuf

// The signed-in account's own settings: signed-in devices, verifying a phone or email, the password.

/// One device signed in to the account (a refresh token).
struct SessionItem: Identifiable, Equatable, Sendable {
    var id: UInt64
    var deviceName: String
    var isThisDevice: Bool
    /// Another app the reader let in (not one of the reader's own devices).
    var thirdParty: Bool
    var createdAt: Date?
    var lastActiveAt: Date?
    var expiresAt: Date?
    /// The push notifications this session registered (they end with it).
    var push: [SessionPush]

    init(_ token: Rellm_RefreshTokenMetadata) {
        id = token.id
        deviceName = token.hasDeviceName ? token.deviceName : ""
        isThisDevice = token.isThisDevice
        thirdParty = token.thirdParty
        createdAt = token.hasCreatedAt ? token.createdAt.date : nil
        lastActiveAt = token.hasLastActiveAt ? token.lastActiveAt.date : nil
        expiresAt = token.hasExpiresAt ? token.expiresAt.date : nil
        push = token.pushRegistrations.map(SessionPush.init)
    }

    /// Its name on screen.
    var shownName: String { deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Unnamed device" : deviceName }

    /// Whether it has not been active for a month (30 days). Never this device, nor one whose server doesn't say when it was last
    /// active: when it signed in says nothing about whether it is still in use.
    func isInactive(now: Date = Date()) -> Bool {
        guard !isThisDevice, let lastActiveAt else { return false }
        return now.timeIntervalSince(lastActiveAt) > 30 * 24 * 60 * 60
    }

    /// This device first, then the most recently active.
    static func ordered(_ items: [SessionItem]) -> [SessionItem] {
        items.sorted {
            if $0.isThisDevice != $1.isThisDevice { return $0.isThisDevice }
            return ($0.lastActiveAt ?? $0.createdAt ?? .distantPast) > ($1.lastActiveAt ?? $1.createdAt ?? .distantPast)
        }
    }
}

/// One account and its sessions, as an admin sees them (`GetAccountSessions`).
struct AccountSessionsItem: Identifiable, Equatable, Sendable {
    var author: FeedAuthor
    /// The latest of its sessions' last activity.
    var lastActiveAt: Date?
    /// Most recently active first.
    var sessions: [SessionItem]
    var id: String { author.id }
}

/// Every account with sessions on a server, most recently active first.
struct AccountSessionsListing: Equatable, Sendable {
    var accounts: [AccountSessionsItem]
    /// More accounts have sessions than were asked for (the least recently active are left out).
    var hasMore: Bool
}

/// What asking to change a password came to.
enum PasswordChangeOutcome: Equatable, Sendable {
    case changed
    /// The account has no password yet: a code was sent to a verified phone or email, and has to come back with it.
    case needsCode
    /// There is no verified phone or email to send the code to.
    case codeCouldNotBeSent
}

extension RellmDataSource {
    func sessions() async throws -> [SessionItem] {
        let response: Rellm_UserRefreshTokensResponse = try await call("GetCurrentUserRefreshTokens", Google_Protobuf_Empty())
        return SessionItem.ordered(response.refreshTokens.map(SessionItem.init))
    }

    /// Admins only: every account with sessions on the server and its sessions (read-only; the web app's `/sessions` Admin tab).
    /// `limit`: at most this many accounts (the server's default is 100, its maximum 500).
    func accountSessions(limit: UInt32 = 100) async throws -> AccountSessionsListing {
        var request = Rellm_GetAccountSessionsRequest()
        request.limit = limit
        let response: Rellm_GetAccountSessionsResponse = try await call("GetAccountSessions", request)
        let adapter = await adapter()
        return AccountSessionsListing(
            accounts: response.accounts.map { entry in
                AccountSessionsItem(
                    author: adapter.author(entry.user), lastActiveAt: entry.hasLastActiveAt ? entry.lastActiveAt.date : nil,
                    sessions: entry.sessions.map(SessionItem.init))
            },
            hasMore: response.hasMore_p)
    }

    /// Renames a device (`id` nil: this one).
    func renameSession(id: UInt64?, to name: String) async throws {
        var request = Rellm_UpdateRefreshTokenRequest()
        if let id { request.id = id }
        request.deviceName = name
        let _: Rellm_RefreshTokenMetadata = try await call("UpdateRefreshToken", request)
    }

    func signOutSession(id: UInt64) async throws {
        try await signOutSessions(ids: [id])
    }

    private func signOutSessions(ids: [UInt64]) async throws {
        var request = Rellm_DeleteRefreshTokensRequest()
        request.ids = ids
        let _: Google_Protobuf_Empty = try await call("DeleteRefreshTokens", request)
    }

    func signOutOtherSessions() async throws {
        var request = Rellm_DeleteRefreshTokensRequest()
        request.others = true
        let _: Google_Protobuf_Empty = try await call("DeleteRefreshTokens", request)
    }

    /// Signs out the devices not active for a month. The list is read again first, so it goes by what the server says now, not by one
    /// that may have been on screen for a while; a device that is already gone counts as signed out.
    func signOutInactiveSessions(now: Date = Date()) async throws {
        let ids = try await sessions().filter { $0.isInactive(now: now) }.map(\.id)
        // (No IDs at all would mean *this* session.)
        guard !ids.isEmpty else { return }
        do {
            try await signOutSessions(ids: ids)
        } catch let error as RPCError where error.code == RPCError.notFound {
            // Every one of them is gone already.
        }
    }

    /// Sends a code to the phone (`tel:`) or email (`mailto:`) saved on the profile.
    func startVerification(of value: String) async throws {
        var method = Rellm_ContactMethod()
        method.value = value
        let _: Rellm_ContactMethod = try await call("StartContactMethodVerification", method)
    }

    func verify(value: String, code: String) async throws {
        var request = Rellm_VerifyContactMethodRequest()
        request.value = value
        request.code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let _: Rellm_ContactMethod = try await call("VerifyContactMethod", request)
    }

    /// Sets a new password. An account that has one proves it with `current`; one that doesn't confirms a code sent to a
    /// verified contact (the first try, with no code, is what sends it).
    func changePassword(userId: String, current: String?, new: String, code: String?) async throws -> PasswordChangeOutcome {
        var request = Rellm_ResetPasswordRequest()
        request.userID = userId
        request.password = new
        if let current, !current.isEmpty { request.currentPassword = current }
        if let code, !code.isEmpty { request.verificationCode = code }
        do {
            let _: Google_Protobuf_Empty = try await call("ResetPassword", request)
            return .changed
        } catch let error as RPCError {
            switch error.message {
            case "verification_required": return .needsCode
            case "verification_could_not_be_sent": return .codeCouldNotBeSent
            default: throw error
            }
        }
    }

    /// Deletes the signed-in user's own account. The whole user is sent, as the web app does: a server from before only the ID
    /// was read refuses one with a blank username.
    func deleteAccount(userId: String) async throws {
        let user: Rellm_User = try await call("GetCurrentUser", Google_Protobuf_Empty())
        guard user.id == userId else { throw RPCError(code: RPCError.permissionDenied, message: nil) }
        let _: Google_Protobuf_Empty = try await call("DeleteUser", user)
    }
}
