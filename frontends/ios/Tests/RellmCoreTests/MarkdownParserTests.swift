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

    func testOnlyASafeSubsetOfRawHtmlIsInterpreted() {
        // Scripts are never run (nor made into anything but text); formatting is read, attributes like `onerror` dropped,
        // and an image whose source isn't a web address or a path on the server is dropped.
        XCTAssertEqual(parse("<script>alert(1)</script>").first?.plainText, "<script>alert(1)</script>")
        XCTAssertEqual(parse("<b>hi</b> <img src=x onerror=y>"), [.paragraph([.text("hi", .bold), .text(" ", [])])])
        XCTAssertEqual(parse("<img src=\"https://x.example/a.png\" alt=\"A\" onerror=\"y\">"), [.paragraph([.image(url: "https://x.example/a.png", alt: "A")])])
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

    func testSparseTablesStayWithinTheCellBudget() {
        // A header far wider than the cap is not a table at all.
        let wide = "|" + String(repeating: "a|", count: 5000) + "\n|" + String(repeating: "-|", count: 5000) + "\n|x|"
        for block in parse(wide) { if case .table = block { XCTFail("an oversized pipe table must not render as a table") } }
        // Rows past the cap are left out of the grid, and the grid is never wider than the cap.
        let rows = (0..<1000).map { "|\($0)|" }.joined(separator: "\n")
        guard case .table(let grid)? = parse("|h|\n|-|\n" + rows).first else { return XCTFail("expected a table") }
        XCTAssertLessThanOrEqual(grid.count, RichTableLimits.maxRows)
        // HTML: many cells in one row and many rows are both cut.
        let html = "<table>" + (0..<1000).map { _ in "<tr>" + String(repeating: "<td>c", count: 1000) }.joined() + "</table>"
        guard case .table(let cut)? = parse(html).first else { return XCTFail("expected a table") }
        XCTAssertLessThanOrEqual(cut.count, RichTableLimits.maxRows)
        XCTAssertLessThanOrEqual(cut.map(\.count).max() ?? 0, RichTableLimits.maxColumns)
    }

    func testAnUnclosedTableDoesNotSwallowTheProseAfterIt() {
        let blocks = parse("<table>\n<tr><td>a</td><td>b</td></tr>\n\nStill talking about merch.\n\nMore words.")
        XCTAssertEqual(blocks.count, 3)
        guard case .table = blocks[0] else { return XCTFail("expected a table first") }
        XCTAssertEqual(blocks[1].plainText, "Still talking about merch.")
        // A blank line *inside* a table (rows follow) still continues it.
        guard case .table(let rows)? = parse("<table>\n<tr><td>a</td></tr>\n\n<tr><td>b</td></tr>\n</table>").first else { return XCTFail("expected a table") }
        XCTAssertEqual(rows.count, 2)
    }

    func testABlankLineInsideAClosedTableCellKeepsTheTableTogether() {
        let blocks = parse("<table>\n<tr><td>first paragraph\n\nsecond paragraph</td></tr>\n</table>\n\nafter")
        XCTAssertEqual(blocks.count, 2)
        guard case .table(let rows) = blocks[0] else { return XCTFail("expected a table, got \(blocks[0])") }
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(RichInline.plainText(rows[0][0].content).contains("second paragraph"))
    }

    func testALiteralLessThanInsideStyledTextDoesNotSwallowTheClose() {
        guard case .paragraph(let inlines)? = parse("<b>1 < 2</b> outside").first else { return XCTFail("expected a paragraph") }
        let outside = inlines.compactMap { inline -> RichStyle? in
            if case .text(let text, let style) = inline, text.contains("outside") { return style }
            return nil
        }
        XCTAssertEqual(outside.count, 1)
        XCTAssertFalse(outside[0].contains(.bold), "the text after </b> must not be bold")
    }

    func testUnclosedTablesRecoverEvenWhenALaterTableCloses() {
        // The first table is never closed (its blank line is followed by prose); the second one is closed on its own.
        let blocks = parse("<table>\n<tr><td>a</td></tr>\n\nprose between\n\n<table>\n<tr><td>b</td></tr>\n</table>")
        XCTAssertTrue(blocks.contains { $0.plainText == "prose between" }, "got \(blocks)")
    }

    func testManyUnclosedBlocksSeparatedByProseStayFast() {
        let text = (0..<3_000).map { _ in "<table>\n<tr><td>x</td></tr>\n\nprose" }.joined(separator: "\n\n")
        let started = Date()
        XCTAssertFalse(parse(text).isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    func testQuotedAnglesInsideATagDoNotConfuseBlockBoundaries() {
        // A `>` inside a quoted attribute on a multi-line opening tag doesn't end the tag.
        guard case .table(let rows)? = parse("<table title=\"a > b\"\n  class=\"x\">\n<tr><td>a</td></tr>\n</table>").first else {
            return XCTFail("expected a table")
        }
        XCTAssertEqual(rows.count, 1)
        // A `<!--` inside a quoted attribute isn't a comment: the closed table ends and the Markdown after it is Markdown.
        let blocks = parse("<table title=\"<!--\">\n<tr><td>a</td></tr>\n</table>\n\n**bold after**")
        XCTAssertEqual(blocks.count, 2)
        if case .paragraph(let inlines)? = blocks.last {
            XCTAssertTrue(inlines.contains { if case .text(_, let style) = $0 { return style.contains(.bold) } else { return false } })
        } else {
            XCTFail("expected a paragraph last, got \(blocks)")
        }
    }

    func testAMultilineOpeningTagStillKeepsABlankLineInsideItsCell() {
        // The `>` that ends the tag is on line 2; the table began on line 1, and its cell has a blank line in it.
        let blocks = parse("<table\n class=\"x\">\n<tr><td>first\n\nsecond</td></tr>\n</table>\n\nafter")
        guard case .table(let rows)? = blocks.first else { return XCTFail("expected a table, got \(blocks)") }
        XCTAssertTrue(RichInline.plainText(rows[0][0].content).contains("second"))
        XCTAssertEqual(blocks.count, 2)
    }

    func testAnUnclosedOuterTableIsNotRescuedByAClosedInnerOneOnTheSameLine() {
        let blocks = parse("<table><tr><td><table><tr><td>inner</td></tr></table>\n\nprose after the outer table")
        XCTAssertTrue(blocks.contains { $0.plainText == "prose after the outer table" }, "got \(blocks)")
    }

    func testALongUnclosedTableStillGivesUpItsProse() {
        let rows = (0..<600).map { "<tr><td>row \($0)</td></tr>" }.joined(separator: "\n")
        let blocks = parse("<table>\n\(rows)\n\nprose after a very long unclosed table")
        XCTAssertTrue(blocks.contains { $0.plainText == "prose after a very long unclosed table" }, "prose was swallowed")
    }

    func testUnfinishedCommentsInsideInlineTagsStayWithinTheBudget() {
        let started = Date()
        _ = parse("<b>" + String(repeating: "<!-- x ", count: 8_000) + "</b>")
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testATableWhoseOpeningTagSpansLinesIsStillATable() {
        guard case .table(let rows)? = parse("<table\n  class=\"merch\">\n<tr><td>a</td><td>b</td></tr>\n</table>").first else {
            return XCTFail("expected a table")
        }
        XCTAssertEqual(rows.first?.count, 2)
    }

    func testACommentWithAFakeCloseDoesNotChangeWhereBlocksEnd() {
        // Unclosed, and the only `</table>` is inside a comment: the prose after the blank line is still recovered.
        let blocks = parse("<table>\n<tr><td>a</td></tr>\n<!-- </table> -->\n\nprose after")
        XCTAssertTrue(blocks.contains { $0.plainText == "prose after" }, "got \(blocks)")
        // A comment spanning lines with a fake close inside a *closed* table keeps the table together.
        let closed = parse("<table>\n<tr><td>a\n\n<!--\n</table>\n-->\nmore</td></tr>\n</table>\n\nafter")
        guard case .table = closed.first else { return XCTFail("expected a table, got \(closed)") }
        XCTAssertEqual(closed.count, 2)
    }

    func testAFakeCloseInsideACommentDoesNotEndBold() {
        guard case .paragraph(let inlines)? = parse("<b>bold <!-- </b> --> still bold</b> plain").first else { return XCTFail("expected a paragraph") }
        let stillBold = inlines.contains { inline in
            if case .text(let text, let style) = inline, text.contains("still bold") { return style.contains(.bold) }
            return false
        }
        XCTAssertTrue(stillBold)
    }

    func testALongTableCellSpanningTheLookaheadWindowKeepsItsText() {
        let filler = (0..<500).map { "<tr><td>row \($0)</td></tr>" }.joined(separator: "\n")
        let blocks = parse("<table>\n<tr><td>first\n\nsecond paragraph of the cell</td></tr>\n\(filler)\n</table>")
        guard case .table(let rows)? = blocks.first else { return XCTFail("expected a table") }
        XCTAssertEqual(blocks.count, 1)
        XCTAssertTrue(RichInline.plainText(rows[0][0].content).contains("second paragraph"))
    }

    func testMalformedMarkupDoesNotScanQuadratically() {
        // Neither of these may take more than a moment: `<` with no `>` anywhere, and open tags with no close.
        for (label, text) in [
            ("bare <", String(repeating: "<", count: 30_000)),
            ("open quotes", String(repeating: "<a href=\"", count: 5_000)),
            ("unclosed pairs", String(repeating: "<b><i>", count: 10_000)),
        ] {
            let started = Date()
            _ = parse(text)
            let took = Date().timeIntervalSince(started)
            XCTAssertLessThan(took, 5, label)
        }
    }

    func testInlineHTMLNestingAndUnclosedTagsStayBounded() {
        // Hundreds of nested bold tags: parsed to a bounded depth, the rest left as typed -- and no crash.
        let deep = String(repeating: "<b>", count: 500) + "x" + String(repeating: "</b>", count: 500)
        XCTAssertFalse(parse(deep).isEmpty)
        // A long run of tags that never close must not rescan the text quadratically (this would take minutes).
        let unclosed = String(repeating: "<i>word ", count: 20_000)
        XCTAssertFalse(parse(unclosed).isEmpty)
    }

    func testInlineImagesKeepTheirURLsInParagraphs() {
        let blocks = parse("see <img src=\"https://example.com/a.png\" alt=\"A\"> here")
        guard case .paragraph(let inlines)? = blocks.first else { return XCTFail("expected a paragraph") }
        XCTAssertTrue(inlines.contains { if case .image(let url, let alt) = $0 { return url == "https://example.com/a.png" && alt == "A" } else { return false } })
    }

    func testHTMLTableRenders() {
        let html = """
            Intro

            <table>
              <thead><tr><th>Item</th><th align="right">Price</th></tr></thead>
              <tbody>
                <tr><td><a href="https://shop.example/tee">Tee</a></td><td>$20</td></tr>

                <tr><td>Hat</td><td><b>$15</b></td></tr>
              </tbody>
            </table>
            After
            """
        let blocks = parse(html)
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks[0].plainText, "Intro")
        XCTAssertEqual(blocks[2].plainText, "After")
        guard case .table(let rows) = blocks[1] else { return XCTFail("expected a table, got \(blocks[1])") }
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].map(\.isHeader), [true, true])
        XCTAssertEqual(rows[0][1].alignment, .trailing)
        XCTAssertEqual(rows[1][0].content, [.link([.text("Tee", [])], url: "https://shop.example/tee")])
        XCTAssertEqual(rows[2][1].content, [.text("$15", .bold)])
        XCTAssertEqual(blocks[1].plainText, "Item\tPrice\nTee\t$20\nHat\t$15")
    }

    func testHTMLTableToleratesOmittedCloseTagsAndNestedTables() {
        guard case .table(let rows)? = parse("<table><tr><td>a<td>b<tr><td>c<td><table><tr><td>deep</td></tr></table></table>").first else {
            return XCTFail("expected a table")
        }
        XCTAssertEqual(rows.map { $0.map { RichInline.plainText($0.content) } }, [["a", "b"], ["c", "deep"]])
    }

    func testHTMLTableNeverRunsScriptsOrUnsafeLinks() {
        let blocks = parse("<table><tr><td><script>alert(1)</script><a href=\"javascript:alert(2)\">click</a></td></tr></table>")
        guard case .table(let rows)? = blocks.first else { return XCTFail("expected a table") }
        XCTAssertEqual(rows[0][0].content, [.text("click", [])])
    }

    func testPipeTables() {
        let blocks = parse("| Name | Qty |\n|:--|--:|\n| **Tee** | 2 |\n| Hat |\n\nafter")
        guard case .table(let rows) = blocks[0] else { return XCTFail("expected a table") }
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].map(\.alignment), [.leading, .trailing])
        XCTAssertEqual(rows[1][0].content, [.text("Tee", .bold)])
        XCTAssertEqual(rows[2].map { RichInline.plainText($0.content) }, ["Hat", ""])
        XCTAssertEqual(blocks[1].plainText, "after")
        // A lone pipe row, or a rule under text, isn't a table.
        XCTAssertEqual(parse("a | b\n---").first, .heading(level: 2, [.text("a | b", [])]))
        XCTAssertEqual(parse("a | b").first?.plainText, "a | b")
    }

    func testInlineHTMLLinksAndFormatting() {
        XCTAssertEqual(parse("see <a href=\"https://x.example/a\">the <b>shop</b></a> now"), [.paragraph([
            .text("see ", []), .link([.text("the ", []), .text("shop", .bold)], url: "https://x.example/a"), .text(" now", []),
        ])])
        XCTAssertEqual(parse("a<br>b <i>it</i> <code>x</code>"), [.paragraph([
            .text("a", []), .lineBreak, .text("b ", []), .text("it", .italic), .text(" ", []), .text("x", .code),
        ])])
        // Relative links resolve against the server; unsafe ones keep only their text; autolinks still work.
        XCTAssertEqual(parse("<a href=\"/post/1\">p</a>"), [.paragraph([.link([.text("p", [])], url: "https://rellm.org/post/1")])])
        XCTAssertEqual(parse("<a href=\"javascript:x\">p</a>"), [.paragraph([.text("p", [])])])
        XCTAssertEqual(parse("<https://x.example>").first?.plainText, "https://x.example")
        // Unknown tags and plain comparisons stay as typed.
        XCTAssertEqual(parse("1 < 2 and <span>x</span>").first?.plainText, "1 < 2 and <span>x</span>")
    }

    /// `URL(string:)` re-encodes the `%` of an existing escape when the address also holds a non-ASCII character, so a
    /// shields.io badge written `🙏%20BUY%20ME` asked for -- and drew -- a label reading "%20BUY%20ME".
    func testImageURLsKeepTheirEscapesNextToNonASCIICharacters() {
        let badge = "https://img.shields.io/badge/🙏%20BUY%20ME%20A%20COFFEE%20☕-VENMO-blue?style=for-the-badge"
        let expected = "https://img.shields.io/badge/%F0%9F%99%8F%20BUY%20ME%20A%20COFFEE%20%E2%98%95-VENMO-blue?style=for-the-badge"
        XCTAssertEqual(parse("![x](\(badge))"), [.paragraph([.image(url: expected, alt: "x")])])
        XCTAssertEqual(parse("<img src=\"\(badge)\" alt=\"x\">"), [.paragraph([.image(url: expected, alt: "x")])])
        XCTAssertEqual(LinkSafety.safeURL(badge), expected)
        // Plain addresses are untouched, and a raw space or non-ASCII character is escaped once.
        XCTAssertEqual(LinkSafety.safeURL("https://x.example/a%20b?q=%E2%98%95"), "https://x.example/a%20b?q=%E2%98%95")
        XCTAssertEqual(LinkSafety.safeURL("https://x.example/é"), "https://x.example/%C3%A9")
        XCTAssertEqual(LinkSafety.safeURL("https://x.example/a b"), "https://x.example/a%20b")
        // A non-ASCII host is left for `URL(string:)` to turn into punycode; only what follows it is escaped.
        XCTAssertEqual(LinkSafety.safeURL("https://bücher.de/é%20x"), "https://xn--bcher-kva.de/%C3%A9%20x")
    }

    /// Badges written one to a line parse as images separated by a line break; the view lays each line out as its own row.
    func testLinesSplitAtLineBreaks() {
        let blocks = parse("![a](https://x.example/a.svg)\n![b](https://x.example/b.svg)")
        guard case .paragraph(let inlines)? = blocks.first else { return XCTFail("not a paragraph") }
        XCTAssertEqual(RichInline.lines(inlines), [
            [.image(url: "https://x.example/a.svg", alt: "a")],
            [.image(url: "https://x.example/b.svg", alt: "b")],
        ])
        XCTAssertEqual(RichInline.lines([.text("x", []), .image(url: "https://x.example/a.svg", alt: "")]).count, 1)
    }

    func testEmptyInput() {
        XCTAssertEqual(parse(""), [])
        XCTAssertEqual(parse("   \n\n  "), [])
    }
}

final class WithoutImagesTests: XCTestCase {
    func testImagesBecomeTheirAltTextEverywhere() {
        let blocks: [RichBlock] = [
            .image(url: "https://x.example/a.png", alt: "logo"),
            .image(url: "https://x.example/b.png", alt: ""),
            .paragraph([.text("hi ", RichStyle()), .image(url: "https://x.example/c.png", alt: "badge"), .link([.image(url: "https://x.example/d.png", alt: "d")], url: "https://y.example")]),
            .quote([.image(url: "https://x.example/e.png", alt: "e")]),
        ]
        XCTAssertEqual(blocks.withoutImages, [
            .paragraph([.text("logo", RichStyle())]),
            .paragraph([.text("hi ", RichStyle()), .text("badge", RichStyle()), .link([.text("d", RichStyle())], url: "https://y.example")]),
            .quote([.paragraph([.text("e", RichStyle())])]),
        ])
    }
}
