import XCTest

@testable import RellmCore

/// The brands in this repository (`Brands/*/brand.xcconfig`) against the app's own rules. `scripts/generate.sh` checks a
/// brand's host with a copy of `ServerEndpoint`'s; this keeps the brands we ship honest even if the two drift apart.
final class BrandConfigurationTests: XCTestCase {
    private var brandsDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // RellmCoreTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // frontends/ios
            .appendingPathComponent("Brands", isDirectory: true)
    }

    /// The value of an active `KEY = value` line (comments after `//` dropped), as generate.sh reads it.
    private func setting(_ key: String, in xcconfig: String) -> String? {
        for line in xcconfig.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard !text.hasPrefix("//"), let equals = text.firstIndex(of: "=") else { continue }
            guard text[..<equals].trimmingCharacters(in: .whitespaces) == key else { continue }
            var value = text[text.index(after: equals)...]
            if let comment = value.range(of: "//") { value = value[..<comment.lowerBound] }
            return value.trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    func testEveryBrandsServerHostIsOneTheAppAccepts() throws {
        let brands = try FileManager.default.contentsOfDirectory(atPath: brandsDirectory.path).sorted()
        XCTAssertFalse(brands.isEmpty, "no brands found in \(brandsDirectory.path)")
        for brand in brands {
            let file = brandsDirectory.appendingPathComponent(brand).appendingPathComponent("brand.xcconfig")
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            let xcconfig = try String(contentsOf: file, encoding: .utf8)
            let host = try XCTUnwrap(setting("BRAND_SERVER_HOST", in: xcconfig), "\(brand): no BRAND_SERVER_HOST")
            let endpoint = try XCTUnwrap(ServerEndpoint(host), "\(brand): ServerEndpoint rejects '\(host)'")
            XCTAssertEqual(endpoint.host, host.lowercased(), "\(brand): '\(host)' isn't a bare host")
        }
    }
}
