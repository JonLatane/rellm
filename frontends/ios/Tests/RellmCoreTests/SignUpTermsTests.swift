import XCTest
@testable import RellmCore

final class SignUpTermsTests: XCTestCase {
    private func configuration(name: String, description: String, privacy: String, media: String) -> Rellm_ServerConfiguration {
        var configuration = Rellm_ServerConfiguration()
        configuration.serverInfo.name = name
        configuration.serverInfo.description_p = description
        configuration.serverInfo.privacyPolicy = privacy
        configuration.serverInfo.mediaPolicy = media
        return configuration
    }

    func testShowsDescriptionAndPoliciesInTheWebAppsOrder() {
        let terms = SignUpTerms(configuration: configuration(name: "Bull City", description: " Hello ", privacy: "Private.", media: "Media."), host: "bullcity.social")
        XCTAssertEqual(terms.serverName, "Bull City")
        XCTAssertEqual(terms.sections.map(\.title), ["", "Privacy Policy", "Media Policy"])
        XCTAssertEqual(terms.sections.map(\.markdown), ["Hello", "Private.", "Media."])
    }

    func testLeavesOutBlankSectionsAndFallsBackToTheHost() {
        let terms = SignUpTerms(configuration: configuration(name: "", description: "", privacy: "  \n", media: "Media."), host: "bullcity.social")
        XCTAssertEqual(terms.serverName, "bullcity.social")
        XCTAssertEqual(terms.sections.map(\.title), ["Media Policy"])
    }
}

final class PolicyUpdateTests: XCTestCase {
    private let account = RellmAccount(host: "bullcity.social", userId: "u1", username: "jon", refreshToken: "r")

    private func configuration() -> Rellm_ServerConfiguration {
        var configuration = Rellm_ServerConfiguration()
        configuration.serverInfo.privacyPolicy = "Private."
        configuration.serverInfo.privacyPolicyUpdatedAt.seconds = 10
        configuration.serverInfo.mediaPolicy = "Media."
        configuration.serverInfo.mediaPolicyUpdatedAt.seconds = 20
        return configuration
    }

    func testShowsOnlyThePendingPoliciesAndTheirVersions() throws {
        var pending = Rellm_PendingPolicies()
        pending.mediaPolicyUpdatedAt.seconds = 20
        let update = try XCTUnwrap(PolicyUpdate(account: account, pending: pending, configuration: configuration()))
        XCTAssertEqual(update.sections.map(\.title), ["Media Policy"])
        XCTAssertNil(update.privacyVersion)
        XCTAssertEqual(update.mediaVersion?.seconds, 20)
        XCTAssertEqual(update.serverName, "bullcity.social")
    }

    func testNothingPendingIsNoPrompt() {
        XCTAssertNil(PolicyUpdate(account: account, pending: Rellm_PendingPolicies(), configuration: configuration()))
    }
}
