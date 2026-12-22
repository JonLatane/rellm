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
