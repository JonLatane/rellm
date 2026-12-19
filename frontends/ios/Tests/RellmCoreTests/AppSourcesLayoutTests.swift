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
    /// `import RellmCore`, `@testable import RellmCore`, `@available(iOS 17, *) public import RellmCore`,
    /// `import struct RellmCore.Color`, or one of several statements on a line (`import SwiftUI; import RellmCore`).
    /// A line that is only a `//` comment doesn't count, and neither does another module whose name starts the same.
    static func importsRellmCore(_ line: String) -> Bool {
        guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { return false }
        return line.split(separator: ";").contains { statementImportsRellmCore($0) }
    }

    /// One statement: any leading attributes (`@testable`, `@available(iOS 17, macOS 14, *)`, with balanced parentheses)
    /// and access levels, then `import`, then the module (after an optional kind such as `struct`).
    private static func statementImportsRellmCore(_ statement: Substring) -> Bool {
        let identifier: (Character) -> Bool = { $0.isLetter || $0.isNumber || $0 == "_" }
        let modifiers: Set<String> = ["public", "package", "internal", "private", "fileprivate"]
        var rest = statement
        while true {
            rest = rest.drop(while: { $0 == " " || $0 == "\t" })
            if rest.first == "@" {
                rest = rest.dropFirst().drop(while: identifier)
                if rest.first == "(" {
                    var depth = 0
                    var end = rest.endIndex
                    for index in rest.indices {
                        if rest[index] == "(" { depth += 1 } else if rest[index] == ")" { depth -= 1 }
                        if depth == 0 { end = rest.index(after: index); break }
                    }
                    rest = rest[end...]
                }
                continue
            }
            let word = rest.prefix(while: identifier)
            rest = rest.dropFirst(word.count)
            if word == "import" { break }
            guard modifiers.contains(String(word)) else { return false }
        }
        let words = rest.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard var module = words.first else { return false }
        let kinds: Set<String> = ["struct", "class", "enum", "protocol", "func", "var", "let", "typealias"]
        if kinds.contains(module), words.count > 1 { module = words[1] }
        return module.split(separator: ".").first.map(String.init) == "RellmCore"
    }

    func testTheImportMatcherSeesEverySpellingAndNothingElse() {
        for line in [
            "import RellmCore",
            "  import RellmCore  ",
            "@testable import RellmCore",
            "public import RellmCore",
            "@_exported import RellmCore",
            "@preconcurrency import RellmCore",
            "@available(iOS 17, macOS 14, *) import RellmCore",
            "@available(iOS 17, *) public import RellmCore",
            "import SwiftUI; import RellmCore",
            "import struct RellmCore.FeedPost",
            "import RellmCore.Color",
            "import RellmCore; import SwiftUI",
        ] {
            XCTAssertTrue(Self.importsRellmCore(line), "should match: \(line)")
        }
        for line in [
            "import SwiftUI",
            "import SwiftProtobuf",
            "@available(iOS 17, macOS 14, *) import SwiftUI",
            "print(\"import RellmCore\")",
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
