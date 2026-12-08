import XCTest

@testable import RellmCore

final class HTMLContentTests: XCTestCase {
    private func parse(_ html: String, emoji: [String: String] = [:]) -> [RichBlock] {
        HTMLContentParser(emoji: emoji, base: URL(string: "https://mastodon.example")).parse(html)
    }

    func testParagraphsAndBreaks() {
        XCTAssertEqual(parse("<p>One</p><p>Two<br>lines<br />here</p>"), [
            .paragraph([.text("One", [])]),
            .paragraph([.text("Two", []), .lineBreak, .text("lines", []), .lineBreak, .text("here", [])]),
        ])
    }

    func testEntitiesAreDecodedOnce() {
        XCTAssertEqual(parse("<p>Tom &amp; Jerry &lt;3 &#x1F600; &#128512; &amp;lt; &nbsp;x</p>").first?.plainText,
            "Tom & Jerry <3 \u{1F600} \u{1F600} &lt; \u{00A0}x")
        XCTAssertEqual(parse("<p>a &bogus; b &#99999999999; c</p>").first?.plainText, "a &bogus; b &#99999999999; c")
    }

    func testEmphasisAndCode() {
        XCTAssertEqual(parse("<p><strong>b</strong> <em>i</em> <del>s</del> <code>c</code></p>"), [.paragraph([
            .text("b", .bold), .text(" ", []), .text("i", .italic), .text(" ", []), .text("s", .strikethrough), .text(" ", []),
            .text("c", .code),
        ])])
    }

    func testMastodonLinkHidesTheInvisibleParts() {
        let html = #"<p><a href="https://example.com/a/very/long/path" rel="nofollow noopener" target="_blank"><span class="invisible">https://</span><span class="ellipsis">example.com/a/very</span><span class="invisible">/long/path</span></a></p>"#
        XCTAssertEqual(parse(html), [.paragraph([
            .link([.text("example.com/a/very", []), .text("\u{2026}", [])], url: "https://example.com/a/very/long/path"),
        ])])
    }

    func testMentionsAndHashtagsBecomeInAppLinks() {
        let html = #"<p><span class="h-card"><a href="https://mastodon.social/@jon" class="u-url mention">@<span>jon</span></a></span> hi <a href="https://mastodon.example/tags/rellm" class="mention hashtag" rel="tag">#<span>rellm</span></a></p>"#
        XCTAssertEqual(parse(html), [.paragraph([
            .mention(label: "@jon", profile: .mastodon(username: "jon", instance: "mastodon.social")),
            .text(" hi ", []), .hashtag("rellm"),
        ])])
        let alt = #"<p><a class="mention" href="https://pixelfed.example/users/ann">@ann</a></p>"#
        XCTAssertEqual(parse(alt), [.paragraph([.mention(label: "@ann", profile: .mastodon(username: "ann", instance: "pixelfed.example"))])])
    }

    func testPlainTextIsNotScannedForMentionsBecauseMastodonAlreadyLinkedThem() {
        XCTAssertEqual(parse("<p>mail me@example.com or @nobody</p>").first?.plainText, "mail me@example.com or @nobody")
        if case .paragraph(let inlines)? = parse("<p>@nobody</p>").first {
            XCTAssertEqual(inlines, [.text("@nobody", [])])
        } else {
            XCTFail()
        }
    }

    func testCustomEmoji() {
        XCTAssertEqual(parse("<p>hi :blobcat: and :nope:</p>", emoji: ["blobcat": "https://m/e/blobcat.png"]), [.paragraph([
            .text("hi ", []), .emoji(shortcode: "blobcat", url: "https://m/e/blobcat.png"), .text(" and :nope:", []),
        ])])
    }

    func testQuotesListsAndCode() {
        XCTAssertEqual(parse("<blockquote><p>q</p></blockquote><ul><li>a</li><li>b<ul><li>c</li></ul></li></ul><ol start=\"3\"><li>x</li></ol>"), [
            .quote([.paragraph([.text("q", [])])]),
            .list(ordered: false, start: 1, items: [
                [.paragraph([.text("a", [])])],
                [.paragraph([.text("b", [])]), .list(ordered: false, start: 1, items: [[.paragraph([.text("c", [])])]])],
            ]),
            .list(ordered: true, start: 3, items: [[.paragraph([.text("x", [])])]]),
        ])
        XCTAssertEqual(parse("<pre><code>line 1\nline 2 &lt;tag&gt;</code></pre>"), [.code(language: nil, text: "line 1\nline 2 <tag>")])
    }

    func testScriptsStylesAndEventHandlersAreDropped() {
        XCTAssertEqual(parse("<p>a<script>alert('x')</script>b<style>p{}</style>c</p>").first?.plainText, "abc")
        let html = #"<p onclick="evil()">x <a href="javascript:alert(1)">bad</a> <a href="data:text/html,x">bad2</a> <a href="https://ok.example">ok</a></p>"#
        XCTAssertEqual(parse(html), [.paragraph([
            .text("x ", []), .text("bad", []), .text(" ", []), .text("bad2", []), .text(" ", []),
            .link([.text("ok", [])], url: "https://ok.example"),
        ])])
    }

    func testMalformedHtmlDoesNotCrashOrLoseTheText() {
        XCTAssertEqual(parse("<p>unclosed <b>bold").first?.plainText, "unclosed bold")
        XCTAssertEqual(parse("1 < 2 and 3 > 2").first?.plainText, "1 < 2 and 3 > 2")
        XCTAssertEqual(parse("<p>a</b></i>b</p>").first?.plainText, "ab")
        XCTAssertEqual(parse("<<<>>><p"), parse("<<<>>><p"))
        XCTAssertEqual(parse(""), [])
        XCTAssertEqual(parse("plain text, no tags"), [.paragraph([.text("plain text, no tags", [])])])
        XCTAssertEqual(parse("<p a=\"unterminated>text</p>"), parse("<p a=\"unterminated>text</p>"))
    }

    func testDeeplyNestedMarkupTerminates() {
        let started = Date()
        _ = parse(String(repeating: "<blockquote>", count: 2000) + "x")
        _ = parse(String(repeating: "<ul><li>", count: 2000) + "x")
        _ = parse(String(repeating: "<span>", count: 20000) + "x")
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }
}
