import XCTest

@testable import RellmCore

final class AboutRellmTests: XCTestCase {
    /// Every link of the blurb, as the app parses it on `server`'s About page.
    func testTheBlurbsLinks() {
        let blocks = MarkdownParser(base: URL(string: "https://bullcity.social/")).parse(AboutRellm.markdown)
        var urls: [String] = []
        func collect(_ inlines: [RichInline]) {
            for case .link(_, let url) in inlines { urls.append(url) }
        }
        for case .paragraph(let inlines) in blocks { collect(inlines) }
        let repo = "https://github.com/JonLatane/rellm"
        XCTAssertEqual(urls, [
            "https://rellm.org", "https://bullcity.social/docs",
            "\(repo)/tree/main/backend", "\(repo)/tree/main/frontends/elm-spa",
            "\(repo)/tree/main/frontends/ios", "\(repo)/tree/main/frontends/android", repo,
            "\(repo)#2-minute-startup-with-homebrew", "\(repo)#3-minute-startup-on-linux",
        ])
    }
}
