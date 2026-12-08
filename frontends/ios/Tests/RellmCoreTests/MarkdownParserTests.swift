import XCTest

@testable import RellmCore

final class MarkdownParserTests: XCTestCase {
    private let parser = MarkdownParser(base: URL(string: "https://rellm.org"))

    private func parse(_ text: String) -> [RichBlock] { parser.parse(text) }

    func testParagraphsAndLineBreaksFollowGfmBreaksMode() {
        XCTAssertEqual(parse("one\ntwo\n\nthree"), [
            .paragraph([.text("one", []), .lineBreak, .text("two", [])]),
            .paragraph([.text("three", [])]),
        ])
    }

    func testHeadings() {
        XCTAssertEqual(parse("# Big\n## Smaller ##\n###### Tiny"), [
            .heading(level: 1, [.text("Big", [])]), .heading(level: 2, [.text("Smaller", [])]),
            .heading(level: 6, [.text("Tiny", [])]),
        ])
        // Seven hashes, or no space, is just text.
        XCTAssertEqual(parse("####### no").first?.plainText, "####### no")
        XCTAssertEqual(parse("#hashtag").first?.plainText, "#hashtag")
        XCTAssertEqual(parse("Setext\n=====\nSub\n---"), [
            .heading(level: 1, [.text("Setext", [])]), .heading(level: 2, [.text("Sub", [])]),
        ])
    }

    func testEmphasis() {
        XCTAssertEqual(parse("**bold** and *it* and ~~gone~~"), [.paragraph([
            .text("bold", .bold), .text(" and ", []), .text("it", .italic), .text(" and ", []), .text("gone", .strikethrough),
        ])])
        XCTAssertEqual(parse("***both***"), [.paragraph([.text("both", [.bold, .italic])])])
        XCTAssertEqual(parse("__bold__ _it_"), [.paragraph([.text("bold", .bold), .text(" ", []), .text("it", .italic)])])
        XCTAssertEqual(parse("**bold *nested* bold**"), [.paragraph([
            .text("bold ", .bold), .text("nested", [.bold, .italic]), .text(" bold", .bold),
        ])])
    }

    func testEmphasisNeedsToBeClosedAndHugTheText() {
        XCTAssertEqual(parse("2 * 3 * 4").first?.plainText, "2 * 3 * 4")
        XCTAssertEqual(parse("a **b").first?.plainText, "a **b")
        XCTAssertEqual(parse("snake_case_name").first, .paragraph([.text("snake_case_name", [])]))
        XCTAssertEqual(parse("price: 5*").first?.plainText, "price: 5*")
    }

    func testInlineCode() {
        XCTAssertEqual(parse("use `a*b*c` here"), [.paragraph([
            .text("use ", []), .text("a*b*c", .code), .text(" here", []),
        ])])
        XCTAssertEqual(parse("``tick ` inside``"), [.paragraph([.text("tick ` inside", .code)])])
    }

    func testCodeBlocks() {
        XCTAssertEqual(parse("```swift\nlet x = 1\n  indented\n```\nafter"), [
            .code(language: "swift", text: "let x = 1\n  indented"), .paragraph([.text("after", [])]),
        ])
        XCTAssertEqual(parse("~~~\nplain\n~~~"), [.code(language: nil, text: "plain")])
        // Unclosed fences run to the end.
        XCTAssertEqual(parse("```\nnever closed\nstill code"), [.code(language: nil, text: "never closed\nstill code")])
        XCTAssertEqual(parse("    indented\n    code"), [.code(language: nil, text: "indented\ncode")])
        // Markdown inside code is left alone.
        XCTAssertEqual(parse("```\n**not bold** <b>x</b>\n```"), [.code(language: nil, text: "**not bold** <b>x</b>")])
    }

    func testLinksAreOnlyWebLinks() {
        XCTAssertEqual(parse("[Rellm](https://rellm.org/about \"About\")"), [.paragraph([
            .link([.text("Rellm", [])], url: "https://rellm.org/about"),
        ])])
        // Dangerous schemes are shown as plain text, never linked.
        XCTAssertEqual(parse("[click](javascript:alert(1))"), [.paragraph([.text("click", [])])])
        XCTAssertEqual(parse("[x](data:text/html;base64,AAAA)"), [.paragraph([.text("x", [])])])
        XCTAssertEqual(parse("[mail](mailto:a@b.co)"), [.paragraph([.link([.text("mail", [])], url: "mailto:a@b.co")])])
        // A server-relative link resolves against the content's server.
        XCTAssertEqual(parse("[post](/post/abc)"), [.paragraph([.link([.text("post", [])], url: "https://rellm.org/post/abc")])])
        XCTAssertEqual(parse("[proto](//evil.example/x)"), [.paragraph([.text("proto", [])])])
    }

    func testImages() {
        XCTAssertEqual(parse("![A cat](/media/abc123)"), [.paragraph([.image(url: "https://rellm.org/media/abc123", alt: "A cat")])])
        XCTAssertEqual(parse("![x](javascript:alert(1))"), [.paragraph([.text("x", [])])])
    }

    func testBareUrlsAndAutolinks() {
        XCTAssertEqual(parse("see https://example.com/a_(b)."), [.paragraph([
            .text("see ", []), .link([.text("https://example.com/a_(b)", [])], url: "https://example.com/a_(b)"), .text(".", []),
        ])])
        XCTAssertEqual(parse("<https://example.com>"), [.paragraph([
            .link([.text("https://example.com", [])], url: "https://example.com"),
        ])])
        // Not inside code.
        XCTAssertEqual(parse("`https://example.com`"), [.paragraph([.text("https://example.com", .code)])])
    }

    func testBlockquotesAndLists() {
        XCTAssertEqual(parse("> quoted\n> more\nlazy"), [.quote([.paragraph([
            .text("quoted", []), .lineBreak, .text("more", []), .lineBreak, .text("lazy", []),
        ])])])
        XCTAssertEqual(parse("- a\n- b\n  - nested\n- c"), [.list(ordered: false, start: 1, items: [
            [.paragraph([.text("a", [])])],
            [.paragraph([.text("b", [])]), .list(ordered: false, start: 1, items: [[.paragraph([.text("nested", [])])]])],
            [.paragraph([.text("c", [])])],
        ])])
        XCTAssertEqual(parse("3. three\n4. four"), [.list(ordered: true, start: 3, items: [
            [.paragraph([.text("three", [])])], [.paragraph([.text("four", [])])],
        ])])
        // `- - -` is a rule, not a list.
        XCTAssertEqual(parse("a\n\n- - -\n\nb").count, 3)
        XCTAssertEqual(parse("---"), [.rule])
    }

    func testAListCanInterruptAParagraphButANumberOtherThanOneCannot() {
        XCTAssertEqual(parse("intro\n- a\n- b").count, 2)
        XCTAssertEqual(parse("in 2024.\n2020. was a year").count, 1)
    }

    func testRawHtmlIsShownAsTextNotInterpreted() {
        XCTAssertEqual(parse("<script>alert(1)</script>").first?.plainText, "<script>alert(1)</script>")
        XCTAssertEqual(parse("<b>hi</b> <img src=x onerror=y>").first?.plainText, "<b>hi</b> <img src=x onerror=y>")
    }

    func testEscapes() {
        XCTAssertEqual(parse("\\*not italic\\*").first?.plainText, "*not italic*")
        XCTAssertEqual(parse("a \\# b").first?.plainText, "a # b")
    }

    func testMentionsBecomeProfileLinksLikeTheWebApp() {
        XCTAssertEqual(parse("hi @jon and @jon@rellm.org and @rellm.org/jon and @alice.bsky.social"), [.paragraph([
            .text("hi ", []), .mention(label: "@jon", profile: .rellm(username: "jon", host: nil)), .text(" and ", []),
            .mention(label: "@jon@rellm.org", profile: .rellm(username: "jon", host: "rellm.org")), .text(" and ", []),
            .mention(label: "@rellm.org/jon", profile: .rellm(username: "jon", host: "rellm.org")), .text(" and ", []),
            .mention(label: "@alice.bsky.social", profile: .bluesky(handle: "alice.bsky.social")),
        ])])
        // An email address is not a mention, and neither is anything inside code.
        XCTAssertEqual(parse("mail me@example.com").first?.plainText, "mail me@example.com")
        XCTAssertEqual(parse("`@jon`"), [.paragraph([.text("@jon", .code)])])
        // Trailing punctuation isn't part of the name.
        XCTAssertEqual(parse("thanks @jon."), [.paragraph([
            .text("thanks ", []), .mention(label: "@jon", profile: .rellm(username: "jon", host: nil)), .text(".", []),
        ])])
    }

    func testMentionsAreNotFoundInsideLinks() {
        XCTAssertEqual(parse("[@jon](https://example.com)"), [.paragraph([
            .link([.text("@jon", [])], url: "https://example.com"),
        ])])
    }

    func testEmojiShortcodesOnlyWhenTheSourceHasThem() {
        let withEmoji = MarkdownParser(emoji: ["blobcat": "https://x/blobcat.png"])
        XCTAssertEqual(withEmoji.parse("hi :blobcat: :unknown:"), [.paragraph([
            .text("hi ", []), .emoji(shortcode: "blobcat", url: "https://x/blobcat.png"), .text(" :unknown:", []),
        ])])
        XCTAssertEqual(parse("hi :blobcat:"), [.paragraph([.text("hi :blobcat:", [])])])
    }

    func testPathologicalInputsTerminateQuickly() {
        let started = Date()
        _ = parse(String(repeating: "*a ", count: 3000))
        _ = parse(String(repeating: "[", count: 3000))
        _ = parse(String(repeating: "> ", count: 200) + "x")
        _ = parse(String(repeating: "- ", count: 200) + "x")
        _ = parse(String(repeating: "`", count: 3001))
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    func testEmptyInput() {
        XCTAssertEqual(parse(""), [])
        XCTAssertEqual(parse("   \n\n  "), [])
    }
}
