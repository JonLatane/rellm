import Foundation
import SwiftProtobuf

/// Policies a signed-in account has yet to accept (`User.pending_policies`): what changed on its server since it last did.
/// (The Android twin is `PolicyUpdate`.)
public struct PolicyUpdate: Equatable, Sendable, Identifiable {
    public var accountId: String
    public var host: String
    public var username: String
    public var serverName: String
    public var sections: [SignUpTerms.Section]
    var privacyVersion: Google_Protobuf_Timestamp?
    var mediaVersion: Google_Protobuf_Timestamp?

    public var id: String { accountId }

    init?(account: RellmAccount, pending: Rellm_PendingPolicies, configuration: Rellm_ServerConfiguration) {
        let info = configuration.serverInfo
        accountId = account.id
        host = account.host
        username = account.username
        serverName = info.name.isEmpty ? account.host : info.name
        sections = []
        if pending.hasPrivacyPolicyUpdatedAt, info.hasPrivacyPolicyUpdatedAt {
            privacyVersion = info.privacyPolicyUpdatedAt
            sections.append(.init(title: "Privacy Policy", markdown: info.privacyPolicy.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        if pending.hasMediaPolicyUpdatedAt, info.hasMediaPolicyUpdatedAt {
            mediaVersion = info.mediaPolicyUpdatedAt
            sections.append(.init(title: "Media Policy", markdown: info.mediaPolicy.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        sections.removeAll { $0.markdown.isEmpty }
        if sections.isEmpty { return nil }
    }
}

extension AccountService {
    /// What this account has to accept, `nil` when nothing.
    func policyUpdate(accountId: String) async throws -> PolicyUpdate? {
        guard let account = book.rellm.first(where: { $0.id == accountId }) else { throw AccountError.unknownAccount }
        let server = try endpoint(account.host)
        let rpc = self.rpc
        let user: Rellm_User = try await perform(as: accountId) { token in
            try await rpc.call("GetCurrentUser", Google_Protobuf_Empty(), on: server, accessToken: token)
        }
        guard user.hasPendingPolicies else { return nil }
        let configuration: Rellm_ServerConfiguration = try await rpc.call("GetServerConfiguration", Google_Protobuf_Empty(), on: server)
        return PolicyUpdate(account: account, pending: user.pendingPolicies, configuration: configuration)
    }

    /// The first signed-in, switched-on account with something to accept. A server that can't be asked is skipped.
    func pendingPolicyUpdate() async -> PolicyUpdate? {
        if isDemo { return nil }
        for account in book.rellm where account.enabled && !account.needsPassword {
            if let update = try? await policyUpdate(accountId: account.id) { return update }
        }
        return nil
    }

    /// Accepts the versions `update` showed. `policy_changed` (changed again meanwhile) is thrown like any other refusal.
    func acceptPolicies(_ update: PolicyUpdate) async throws {
        guard let account = book.rellm.first(where: { $0.id == update.accountId }) else { throw AccountError.unknownAccount }
        let server = try endpoint(account.host)
        var request = Rellm_AcceptPoliciesRequest()
        if let version = update.privacyVersion { request.privacyPolicyUpdatedAt = version }
        if let version = update.mediaVersion { request.mediaPolicyUpdatedAt = version }
        let message = request
        let rpc = self.rpc
        let _: Rellm_User = try await perform(as: update.accountId) { token in
            try await rpc.call("AcceptPolicies", message, on: server, accessToken: token)
        }
    }
}
