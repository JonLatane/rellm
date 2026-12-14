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

    func testSavingUntouchedSendsNoApnsDataAtAll() {
        var configuration = stored()
        ApnsKeysForm(configuration).apply(to: &configuration)
        XCTAssertFalse(configuration.hasApnsConfig)
    }

    func testATypedKeyIsSentTrimmedForItsOwnSlotOnly() {
        var form = ApnsKeysForm(stored())
        form[.production].keyID = " PRODKEY001 "
        form[.production].privateKey = "  -----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----  \n"
        var configuration = Rellm_ServerConfiguration()
        form.apply(to: &configuration)
        XCTAssertEqual(configuration.apnsConfig.production.keyID, "PRODKEY001")
        XCTAssertEqual(configuration.apnsConfig.production.privateKey, "-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----")
        XCTAssertFalse(configuration.apnsConfig.hasShared)
        XCTAssertFalse(configuration.apnsConfig.hasSandbox)
    }

    func testASlotChangedToEntirelyBlankAsksForRemovalAndOthersAreLeftOut() {
        var form = ApnsKeysForm(stored())
        form[.sandbox].keyID = ""
        var configuration = Rellm_ServerConfiguration()
        form.apply(to: &configuration)
        XCTAssertTrue(configuration.apnsConfig.hasSandbox)
        XCTAssertEqual(configuration.apnsConfig.sandbox.keyID, "")
        XCTAssertEqual(configuration.apnsConfig.sandbox.teamID, "")
        XCTAssertEqual(configuration.apnsConfig.sandbox.privateKey, "")
        XCTAssertFalse(configuration.apnsConfig.hasShared || configuration.apnsConfig.hasProduction)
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

    func testASaveIsConfirmedOnlyByAnAnswerShowingWhatWasAsked() {
        var form = ApnsKeysForm(stored())
        form[.production].keyID = "PRODKEY001"
        form[.production].teamID = "TEAM123456"
        form[.production].privateKey = "pem"

        // A server that predates the setting answers without it.
        XCTAssertFalse(form.isConfirmed(by: Rellm_ServerConfiguration()))
        // A current server answers with the slot and says a key is stored.
        var answered = stored()
        var production = Rellm_ApnsKey()
        production.teamID = "TEAM123456"
        production.keyID = "PRODKEY001"
        production.privateKeySet = true
        answered.apnsConfig.production = production
        XCTAssertTrue(form.isConfirmed(by: answered))
        // The old key ID coming back (the server keeps a saved key's ID when no key was pasted) is no confirmation.
        var idOnly = ApnsKeysForm(stored())
        idOnly[.shared].keyID = "OTHERKEY01"
        XCTAssertFalse(idOnly.isConfirmed(by: stored()))
        // Nothing changed: nothing to confirm. Clearing a slot is confirmed by its absence, even when no config comes back at all.
        XCTAssertTrue(ApnsKeysForm(stored()).isConfirmed(by: Rellm_ServerConfiguration()))
        var cleared = ApnsKeysForm(stored())
        cleared[.sandbox] = .init()
        var withoutSandbox = stored()
        withoutSandbox.apnsConfig.clearSandbox()
        XCTAssertTrue(cleared.isConfirmed(by: withoutSandbox))
        XCTAssertFalse(cleared.isConfirmed(by: stored()))
    }
}
