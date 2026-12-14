import XCTest
@testable import RellmCore

final class ApnsKeysFormTests: XCTestCase {
    private func stored() -> Rellm_ServerConfiguration {
        var shared = Rellm_ApnsKey()
        shared.teamID = "TEAM123456"
        shared.keyID = "SHAREDKEY1"
        shared.privateKeySet = true
        var sandbox = Rellm_ApnsKey()
        sandbox.keyID = "SANDBOXKEY"
        sandbox.privateKeySet = true
        var apns = Rellm_ApnsConfig()
        apns.shared = shared
        apns.sandbox = sandbox
        var configuration = Rellm_ServerConfiguration()
        configuration.apnsConfig = apns
        return configuration
    }

    func testTheFormStartsFromTheStoredIDsWithEveryPrivateKeyBlank() {
        let form = ApnsKeysForm(stored())
        XCTAssertEqual(form.shared, .init(teamID: "TEAM123456", keyID: "SHAREDKEY1", privateKey: "", privateKeySet: true))
        XCTAssertEqual(form.production, .init())
        XCTAssertEqual(form.sandbox, .init(teamID: "", keyID: "SANDBOXKEY", privateKey: "", privateKeySet: true))
        XCTAssertFalse(form.usingEnvironment)
    }

    func testAServerWithNothingSavedReportsItsEnvironmentVariables() {
        var apns = Rellm_ApnsConfig()
        apns.usingEnvironment = true
        var configuration = Rellm_ServerConfiguration()
        configuration.apnsConfig = apns
        let form = ApnsKeysForm(configuration)
        XCTAssertTrue(form.usingEnvironment)
        XCTAssertEqual(form.shared, .init())
        XCTAssertEqual(ApnsKeysForm(Rellm_ServerConfiguration()), ApnsKeysForm())
    }

    func testSavingUntouchedSendsTheIDsAndABlankKeySoTheServerKeepsIt() {
        var configuration = stored()
        ApnsKeysForm(configuration).apply(to: &configuration)
        XCTAssertEqual(configuration.apnsConfig.shared.keyID, "SHAREDKEY1")
        XCTAssertEqual(configuration.apnsConfig.shared.privateKey, "")
        XCTAssertFalse(configuration.apnsConfig.shared.privateKeySet)
    }

    func testATypedKeyIsSentTrimmedToItsOwnSlotOnly() {
        var form = ApnsKeysForm(stored())
        form[.production].keyID = " PRODKEY001 "
        form[.production].privateKey = "  -----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----  \n"
        var configuration = Rellm_ServerConfiguration()
        form.apply(to: &configuration)
        XCTAssertEqual(configuration.apnsConfig.production.keyID, "PRODKEY001")
        XCTAssertEqual(configuration.apnsConfig.production.privateKey, "-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----")
        XCTAssertEqual(configuration.apnsConfig.shared.privateKey, "")
    }

    func testEverySlotIsAlwaysSentSoAnEntirelyBlankOneAsksForRemoval() {
        var form = ApnsKeysForm(stored())
        form[.sandbox].keyID = ""
        var configuration = Rellm_ServerConfiguration()
        form.apply(to: &configuration)
        XCTAssertTrue(configuration.apnsConfig.hasShared && configuration.apnsConfig.hasProduction && configuration.apnsConfig.hasSandbox)
        XCTAssertEqual(configuration.apnsConfig.sandbox.keyID, "")
        XCTAssertEqual(configuration.apnsConfig.sandbox.teamID, "")
        XCTAssertEqual(configuration.apnsConfig.sandbox.privateKey, "")
    }

    func testTheFormKnowsWhenItDiffersAndHowToSummarizeASlot() {
        let original = ApnsKeysForm(stored())
        var edited = original
        XCTAssertFalse(edited.differs(from: original))
        edited[.shared].privateKey = "x"
        XCTAssertTrue(edited.differs(from: original))
        XCTAssertEqual(original.shared.summary, "SHAREDKEY1 (team TEAM123456) — private key saved")
        XCTAssertEqual(original.sandbox.summary, "SANDBOXKEY — private key saved")
        XCTAssertEqual(ApnsKeysForm.SlotForm(teamID: "TEAM123456").summary, "Team TEAM123456")
        XCTAssertEqual(ApnsKeysForm.SlotForm().summary, "")
    }
}
