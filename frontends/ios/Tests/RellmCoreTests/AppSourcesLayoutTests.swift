import XCTest

/// Rules about how the app target's sources (`Sources/RellmApp`) relate to `RellmCore` that the compiler only enforces in an
/// Xcode build -- which CI runs on macOS, not in this package's `swift test` (the app needs SwiftUI/UIKit, so Linux can't
/// compile it). They are plain text, so they are checked here, where Linux sees them too.
///
/// The Xcode project (`project.yml`) compiles `Sources/RellmCore` straight into the app target, so there is no `RellmCore`
/// *module* inside the app: an app file saying `import RellmCore` fails every brand's build with "Unable to resolve module
/// dependency", yet passes this package's own build (where the module exists). It did once (#332).
final class AppSourcesLayoutTests: XCTestCase {
    private var appSources: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // RellmCoreTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // frontends/ios
            .appendingPathComponent("Sources", isDirectory: true)
            .appendingPathComponent("RellmApp", isDirectory: true)
    }

    /// Whether one line of Swift is an import of the `RellmCore` module (or something in it), in any of its spellings:
    /// `import RellmCore`, `@testable import RellmCore`, `public import RellmCore`, `import struct RellmCore.Color`.
    /// Lines that are only a `//` comment don't count, and neither does another module whose name starts the same.
    static func importsRellmCore(_ line: String) -> Bool {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard !text.hasPrefix("//") else { return false }
        let words = text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == ";" }).map(String.init)
        // An import may have attributes and an access level before it (`@testable`, `public`, `internal`, ...).
        guard let at = words.firstIndex(of: "import"), at <= 3, at + 1 < words.count else { return false }
        var module = words[at + 1]
        let kinds: Set<String> = ["struct", "class", "enum", "protocol", "func", "var", "let", "typealias"]
        if kinds.contains(module), at + 2 < words.count { module = words[at + 2] }
        return module.split(separator: ".").first.map(String.init) == "RellmCore"
    }

    func testTheImportMatcherSeesEverySpellingAndNothingElse() {
        for line in [
            "import RellmCore",
            "  import RellmCore  ",
            "@testable import RellmCore",
            "public import RellmCore",
            "@_exported import RellmCore",
            "import struct RellmCore.FeedPost",
            "import RellmCore.Color",
            "import RellmCore; import SwiftUI",
        ] {
            XCTAssertTrue(Self.importsRellmCore(line), "should match: \(line)")
        }
        for line in [
            "import SwiftUI",
            "import SwiftProtobuf",
            "import RellmCoreExtras",
            "// import RellmCore",
            "/// import RellmCore is not allowed here",
            "let importRellmCore = true",
            "    return RellmCore.version",
            "",
        ] {
            XCTAssertFalse(Self.importsRellmCore(line), "should not match: \(line)")
        }
    }

    func testNoAppFileImportsRellmCore() throws {
        var files: [String] = []
        let enumerator = FileManager.default.enumerator(atPath: appSources.path)
        while let path = enumerator?.nextObject() as? String {
            if path.hasSuffix(".swift") { files.append(path) }
        }
        // A wrong path would scan nothing and pass; there are dozens of app files.
        XCTAssertGreaterThan(files.count, 20, "found too few app sources under \(appSources.path)")

        var offenders: [String] = []
        for path in files.sorted() {
            let source = try String(contentsOf: appSources.appendingPathComponent(path), encoding: .utf8)
            for (number, line) in source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated()
            where Self.importsRellmCore(String(line)) {
                offenders.append("\(path):\(number + 1)")
            }
        }
        XCTAssertTrue(
            offenders.isEmpty,
            "app files must not `import RellmCore` -- the Xcode project compiles Sources/RellmCore into the app target, so "
                + "there is no such module there (drop the import; its types are already visible): \(offenders.joined(separator: ", "))")
    }
}
