import XCTest

@testable import RellmCore

/// Decodes bytes produced by real `protoc` from the repo's actual `protos/server_configuration.proto`, so the field
/// numbers the decoder hard-codes are checked against the contract itself -- not against this suite's own encoder.
///
/// Regenerate the fixture after a change to the relevant messages:
///
///     cd protos && protoc -I . --encode=rellm.ServerConfiguration server_configuration.proto \
///       < ../frontends/ios/Tests/RellmCoreTests/server_configuration.textproto | base64 -w0
final class RealProtocFixtureTests: XCTestCase {
    static let fixtureBase64 =
        "CmoKEEJ1bGwgQ2l0eSBTb2NpYWwSA0JDUxoaQSBzb2NpYWwgbmV0d29yayDDvG7Dr2NvZGUiB2lnbm9yZWQqGQoIc3EtbGlnaHQSB3NxLWRhcmsaBHdpZGUwAzoNCLPMyPgPENDH/wcYBUgBUgEUmgFJCgIIChIUCApSBPCfjqpiBEdpZ3NqBGdpZ3MSFhIEcHExMloEaWMtMWoId2VkZGluZ3MSBxgBagNqb24SCggQagZtYXJrZXQYAg=="

    func testDecodesAServerConfigurationEncodedByProtoc() throws {
        let data = try XCTUnwrap(Data(base64Encoded: Self.fixtureBase64))
        let branding = try ServerBranding.decode(serverConfiguration: [UInt8](data))

        XCTAssertEqual(branding.name, "Bull City Social")
        XCTAssertEqual(branding.shortName, "BCS")
        XCTAssertEqual(branding.description, "A social network ünïcode")
        XCTAssertEqual(branding.logo.squareMediaId, "sq-light")
        XCTAssertEqual(branding.logo.squareMediaIdDark, "sq-dark")
        XCTAssertEqual(branding.logo.wideMediaId, "wide")
        XCTAssertEqual(branding.primaryColor, 4_279_379_507)
        XCTAssertEqual(branding.primary.hex, "#" + String(format: "%06x", 4_279_379_507 & 0xFFFFFF))
        XCTAssertEqual(branding.navigationColor, 16_770_000)

        let tabs = branding.tabs.effectiveTabs
        XCTAssertEqual(tabs.map(\.webPath), ["/gigs", "/weddings", "/jon", "/market"])
        XCTAssertEqual(tabs[0].target, .page(.events))
        XCTAssertEqual(tabs[0].emoji, "🎪")
        XCTAssertEqual(tabs[0].resolvedTitle, "Gigs")
        XCTAssertEqual(tabs[1].target, .post("pq12"))
        XCTAssertEqual(tabs[1].iconMediaId, "ic-1")
        XCTAssertEqual(tabs[2].target, .profile)
        XCTAssertEqual(tabs[3].target, .page(.market))
    }
}
