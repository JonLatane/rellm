import SwiftProtobuf
import XCTest

@testable import RellmCore

/// Managing a switched-off account's own devices (the Sessions page lists them): that account may act for this, and only this.
final class SwitchedOffSessionsTests: XCTestCase {
    private let endpoint = ServerEndpoint("rellm.org")!

    private func harness(enabled: Bool) async -> (FakeRellm, RellmDataSource, RellmAccount) {
        let fake = FakeRellm()
        let rpc = RellmRPC(transport: fake)
        let accounts = AccountService(store: InMemorySecretStore(), rpc: rpc)
        var me = RellmAccount(host: "rellm.org", userId: "u1", username: "me", refreshToken: "r", accessToken: "t")
        me.accessTokenExpiresAt = Date().addingTimeInterval(3600)
        me.enabled = enabled
        await accounts.update { $0.rellm = [me] }
        fake.on("GetCurrentUserRefreshTokens", reply: { _ in Rellm_UserRefreshTokensResponse() })
        return (fake, RellmDataSource(endpoint: endpoint, rpc: rpc, accounts: accounts, accountId: me.id), me)
    }

    func testASwitchedOffAccountIsNotUsedUnlessTheCallerAsksForIt() async {
        let (_, data, _) = await harness(enabled: false)
        let active = await data.activeAccount()
        XCTAssertNil(active, "browsing never acts as a switched-off account")
        do {
            _ = try await data.sessions()
            XCTFail("a pinned, switched-off account is refused")
        } catch AccountError.sessionEnded {
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testDeviceManagementActsAsTheSwitchedOffAccount() async throws {
        let (fake, base, me) = await harness(enabled: false)
        var data = base
        data.includesSwitchedOff = true
        let active = await data.activeAccount()
        XCTAssertEqual(active?.id, me.id)
        _ = try await data.sessions()
        XCTAssertEqual(fake.calls("GetCurrentUserRefreshTokens").count, 1)
    }

    func testTheOptInNeverLetsAnotherAccountOrAnEndedSessionStandIn() async {
        let (_, base, me) = await harness(enabled: false)
        var other = base
        other.includesSwitchedOff = true
        other.accountId = "someone-else"
        let none = await other.activeAccount()
        XCTAssertNil(none)

        let (_, ended, account) = await harness(enabled: false)
        var data = ended
        data.includesSwitchedOff = true
        await data.accounts.update { book in
            if let i = book.rellm.firstIndex(where: { $0.id == account.id }) { book.rellm[i].needsPassword = true }
        }
        let gone = await data.activeAccount()
        XCTAssertNil(gone)
        _ = me
    }
}

/// How the backend says "not allowed": `GetAccountSessions` answers `InvalidArgument` / `permission_ADMIN_required`.
final class PermissionDenialTests: XCTestCase {
    func testTheBackendsAdminDenialCounts() {
        XCTAssertTrue(RPCError(code: RPCError.invalidArgument, message: "permission_ADMIN_required").isPermissionDenial)
        XCTAssertTrue(RPCError(code: RPCError.invalidArgument, message: "group_permission_MODERATE_USERS_required").isPermissionDenial)
        XCTAssertTrue(RPCError(code: RPCError.permissionDenied, message: nil).isPermissionDenial)
    }

    func testOtherFailuresDoNot() {
        XCTAssertFalse(RPCError(code: RPCError.invalidArgument, message: "invalid_username").isPermissionDenial)
        XCTAssertFalse(RPCError(code: RPCError.unauthenticated, message: "invalid_auth_token").isPermissionDenial)
        XCTAssertFalse(RPCError(code: RPCError.invalidArgument, message: nil).isPermissionDenial)
    }
}
