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

    /// `docs/branding/brands.txt`: every brand's host, which each app takes as a place its sign-in form's saved logins may come from
    /// (`webcredentials:` entitlements, written by `scripts/generate.sh`). The Android app's `BrandListTests` checks the same file.
    private func listedBrands() throws -> [String: String] {
        let file = brandsDirectory
            .deletingLastPathComponent()  // frontends/ios
            .deletingLastPathComponent()  // frontends
            .deletingLastPathComponent()  // the repository
            .appendingPathComponent("docs/branding/brands.txt")
        var listed: [String: String] = [:]
        for line in try String(contentsOf: file, encoding: .utf8).split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("#") { continue }
            let parts = text.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            XCTAssertEqual(parts.count, 2, "brands.txt: '\(text)' must be '<brand> <host>'")
            if parts.count == 2 { listed[parts[0]] = parts[1] }
        }
        return listed
    }

    func testEveryBrandIsInTheSharedBrandListWithItsOwnHost() throws {
        let listed = try listedBrands()
        let brands = try FileManager.default.contentsOfDirectory(atPath: brandsDirectory.path).sorted()
        for brand in brands {
            let file = brandsDirectory.appendingPathComponent(brand).appendingPathComponent("brand.xcconfig")
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            let host = try XCTUnwrap(setting("BRAND_SERVER_HOST", in: try String(contentsOf: file, encoding: .utf8)))
            XCTAssertEqual(listed[brand], host, "docs/branding/brands.txt has no (or a different) host for '\(brand)'")
        }
        for brand in listed.keys {
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: brandsDirectory.appendingPathComponent(brand).appendingPathComponent("brand.xcconfig").path),
                "brands.txt lists '\(brand)', which has no Brands/\(brand)")
        }
        XCTAssertEqual(Set(listed.values).count, listed.count, "two brands share a host")
    }
}
