import XCTest
@testable import RellmCore

final class FcmKeyFormTests: XCTestCase {
    private func stored() -> Rellm_ServerConfiguration {
        var fcm = Rellm_FcmConfig()
        fcm.serviceAccountSet = true
        fcm.projectID = "rellm-push"
        fcm.clientEmail = "push@rellm-push.iam.gserviceaccount.com"
        var configuration = Rellm_ServerConfiguration()
        configuration.fcmConfig = fcm
        return configuration
    }

    func testTheFormStartsFromTheStoredAccountWithTheFileBlank() {
        let form = FcmKeyForm(stored())
        XCTAssertEqual(form.serviceAccountJson, "")
        XCTAssertTrue(form.serviceAccountSet)
        XCTAssertEqual(form.summary, "push@rellm-push.iam.gserviceaccount.com (project rellm-push) — private key saved")
        XCTAssertFalse(form.canSave)
        XCTAssertEqual(FcmKeyForm(Rellm_ServerConfiguration()).summary, "")
    }

    func testAnUntouchedFormNeverSendsTheStoredAccountBack() {
        var configuration = stored()
        FcmKeyForm(stored()).apply(to: &configuration)
        XCTAssertFalse(configuration.hasFcmConfig)
    }

    func testATypedFileIsSentTrimmedAndNothingElse() {
        var form = FcmKeyForm(stored())
        form.serviceAccountJson = "  {\"type\":\"service_account\"}\n"
        var configuration = Rellm_ServerConfiguration()
        form.apply(to: &configuration)
        XCTAssertEqual(configuration.fcmConfig.serviceAccountJson, "{\"type\":\"service_account\"}")
        XCTAssertFalse(configuration.fcmConfig.clearServiceAccount_p)
        XCTAssertFalse(configuration.fcmConfig.serviceAccountSet)
        XCTAssertTrue(form.isConfirmed(by: stored()))
        XCTAssertFalse(form.isConfirmed(by: Rellm_ServerConfiguration()))
    }

    func testRemovalIsAnExplicitRequest() {
        var configuration = Rellm_ServerConfiguration()
        FcmKeyForm.applyRemoval(to: &configuration)
        XCTAssertTrue(configuration.fcmConfig.clearServiceAccount_p)
        XCTAssertEqual(configuration.fcmConfig.serviceAccountJson, "")
        XCTAssertFalse(FcmKeyForm.isRemovalConfirmed(by: stored()))
        XCTAssertTrue(FcmKeyForm.isRemovalConfirmed(by: Rellm_ServerConfiguration()))
    }

    func testAnEnvironmentOnlyServerSaysSo() {
        var fcm = Rellm_FcmConfig()
        fcm.usingEnvironment = true
        fcm.clientEmail = "env@p.iam"
        var configuration = Rellm_ServerConfiguration()
        configuration.fcmConfig = fcm
        let form = FcmKeyForm(configuration)
        XCTAssertTrue(form.usingEnvironment)
        XCTAssertFalse(form.serviceAccountSet)
        XCTAssertEqual(form.summary, "env@p.iam")
    }
}
