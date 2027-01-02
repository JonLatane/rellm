import SwiftProtobuf
import XCTest

@testable import RellmCore

final class PolicyPromptTests: XCTestCase {
    private let stamp = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 1000))

    private func configuration(privacy: String = "Privacy text", media: String = "  ", name: String = "") -> Rellm_ServerConfiguration {
        var configuration = Rellm_ServerConfiguration()
        configuration.serverInfo.name = name
        configuration.serverInfo.privacyPolicy = privacy
        configuration.serverInfo.mediaPolicy = media
        configuration.serverInfo.privacyPolicyUpdatedAt = stamp
        configuration.serverInfo.mediaPolicyUpdatedAt = stamp
        return configuration
    }

    private var pending: Rellm_PendingPolicies {
        var pending = Rellm_PendingPolicies()
        pending.privacyPolicyUpdatedAt = stamp
        pending.mediaPolicyUpdatedAt = stamp
        return pending
    }

    private let account = RellmAccount(host: "rellm.org", userId: "u1", username: "ann", refreshToken: "r", accessToken: "a", accessTokenExpiresAt: Date.distantFuture)

    func testOnlyTheChangedPoliciesWithWordsAreShown() {
        let update = PolicyUpdate(account: account, pending: pending, configuration: configuration(media: " "))
        XCTAssertEqual(update?.sections.map(\.title), ["Privacy Policy"])
        XCTAssertEqual(update?.serverName, "rellm.org")
        XCTAssertEqual(update?.id, account.id)
        let both = PolicyUpdate(account: account, pending: pending, configuration: configuration(media: " Media ", name: "Rellm"))
        XCTAssertEqual(both?.sections.map(\.markdown), ["Privacy text", "Media"])
        XCTAssertEqual(both?.serverName, "Rellm")
        XCTAssertNil(PolicyUpdate(account: account, pending: Rellm_PendingPolicies(), configuration: configuration()))
        XCTAssertNil(PolicyUpdate(account: account, pending: pending, configuration: configuration(privacy: "", media: "")))
    }

    private func service(_ fake: FakeRellm, enabled: Bool = true) async -> AccountService {
        let accounts = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: fake))
        var account = account
        account.enabled = enabled
        let added = account
        await accounts.update { $0.rellm = [added] }
        return accounts
    }

    private func server(pending: Bool) -> FakeRellm {
        let fake = FakeRellm()
        let waiting = self.pending
        let configuration = configuration()
        fake.on("GetCurrentUser") { _ in
            var user = Rellm_User()
            user.id = "u1"
            if pending { user.pendingPolicies = waiting }
            return user
        }
        fake.on("GetServerConfiguration") { _ in configuration }
        fake.on("AcceptPolicies") { _ in Rellm_User() }
        return fake
    }

    func testTheFirstSignedInAccountWithSomethingPendingIsAskedAndAcceptanceNamesTheVersions() async throws {
        let fake = server(pending: true)
        let accounts = await service(fake)
        let found = await accounts.pendingPolicyUpdate()
        let update = try XCTUnwrap(found)
        XCTAssertEqual(update.username, "ann")
        try await accounts.acceptPolicies(update)
        let sent = try Rellm_AcceptPoliciesRequest(serializedBytes: fake.calls("AcceptPolicies")[0].body)
        XCTAssertEqual(sent.privacyPolicyUpdatedAt, stamp)
    }

    func testNothingPendingOrNoEnabledAccountAsksNothing() async throws {
        let quiet = server(pending: false)
        let none = await service(quiet).pendingPolicyUpdate()
        XCTAssertNil(none)
        XCTAssertTrue(quiet.calls("GetServerConfiguration").isEmpty)
        let off = server(pending: true)
        let switchedOff = await service(off, enabled: false).pendingPolicyUpdate()
        XCTAssertNil(switchedOff)
        XCTAssertTrue(off.calls("GetCurrentUser").isEmpty)
    }

    func testAnUnknownAccountIsRefused() async throws {
        let accounts = await service(server(pending: true))
        do {
            _ = try await accounts.policyUpdate(accountId: "nope")
            XCTFail("expected a refusal")
        } catch AccountError.unknownAccount {}
        var update = try XCTUnwrap(PolicyUpdate(account: account, pending: pending, configuration: configuration()))
        update.accountId = "nope"
        do {
            try await accounts.acceptPolicies(update)
            XCTFail("expected a refusal")
        } catch AccountError.unknownAccount {}
    }
}
