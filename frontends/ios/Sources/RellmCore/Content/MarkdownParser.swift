import Foundation

/// A CommonMark/GFM-flavored Markdown parser for post content -- the subset people actually write in a social network
/// (headings, emphasis, links, images, lists, quotes, code, rules), matching the web app, which renders with `marked` in
/// `gfm` + `breaks` mode: a single newline is a line break. Like the web app, which lets `marked` pass HTML through
/// and sanitizes it, a small safe subset of raw HTML is read -- block HTML such as `<table>`, and inline `<a href>`,
/// `<b>`/`<strong>`, `<i>`/`<em>`, `<code>`, `<br>`, `<img>` -- through `HTMLContentParser`, which drops scripts, styles
/// and unknown tags (keeping their text). Only http(s)/mailto links survive, so nothing a stranger writes can do more
/// than show text, links and images.
struct MarkdownParser: Sendable {
    /// Where relative links and images (`/media/<id>`) resolve to: the server the content is from.
    var base: URL?
    /// Mastodon-style custom emoji, if the source has any.
    var emoji: [String: String] = [:]

    init(base: URL? = nil, emoji: [String: String] = [:]) {
        self.base = base
        self.emoji = emoji
    }

    func parse(_ source: String) -> [RichBlock] {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return blocks(Array(text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)), depth: 0)
    }

    // MARK: Blocks

    private static let maxDepth = 12

    private func blocks(_ lines: [String], depth: Int) -> [RichBlock] {
        var result: [RichBlock] = []
        var index = 0
        var paragraph: [String] = []
        let closes = HTMLCloseMap(lines)  // read lazily, once, only if an HTML table/list starts

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            result.append(.paragraph(inlines(paragraph.joined(separator: "\n"))))
            paragraph = []
        }

        while index < lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flushParagraph()
                index += 1
                continue
            }
            // Fenced code.
            if let fence = Self.fence(line) {
                flushParagraph()
                var code: [String] = []
                index += 1
                while index < lines.count, !Self.closesFence(lines[index], fence: fence) {
                    code.append(Self.removeIndent(lines[index], max: fence.indent))
                    index += 1
                }
                index += 1  // the closing fence (or past the end: an unclosed fence runs to the end)
                result.append(.code(language: fence.language, text: code.joined(separator: "\n")))
                continue
            }
            // Block-level HTML (a `<table>`, `<div>`...), read as HTML.
            if paragraph.isEmpty, let (html, next) = htmlBlock(lines, from: index, closes: closes) {
                result.append(contentsOf: html)
                index = next
                continue
            }
            // A GFM pipe table: a header row, then a `---|:---:` delimiter row.
            if paragraph.isEmpty, let (table, next) = pipeTable(lines, from: index) {
                result.append(table)
                index = next
                continue
            }
            // Indented code (not inside a paragraph).
            if paragraph.isEmpty, Self.isIndentedCode(line) {
                var code: [String] = []
                while index < lines.count, Self.isIndentedCode(lines[index]) || lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                    code.append(Self.removeIndent(lines[index], max: 4))
                    index += 1
                }
                while code.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { code.removeLast() }
                result.append(.code(language: nil, text: code.joined(separator: "\n")))
                continue
            }
            if let heading = Self.atxHeading(line) {
                flushParagraph()
                result.append(.heading(level: heading.level, inlines(heading.text)))
                index += 1
                continue
            }
            // Setext heading: a paragraph followed by === or ---.
            if !paragraph.isEmpty, let level = Self.setextLevel(line) {
                result.append(.heading(level: level, inlines(paragraph.joined(separator: "\n"))))
                paragraph = []
                index += 1
                continue
            }
            if Self.isRule(line) {
                flushParagraph()
                result.append(.rule)
                index += 1
                continue
            }
            if Self.isQuote(line), depth < Self.maxDepth {
                flushParagraph()
                var inner: [String] = []
                while index < lines.count {
                    let current = lines[index]
                    if Self.isQuote(current) {
                        inner.append(Self.stripQuote(current))
                    } else if !current.trimmingCharacters(in: .whitespaces).isEmpty, !inner.isEmpty,
                        !(inner.last ?? "").trimmingCharacters(in: .whitespaces).isEmpty, !Self.startsBlock(current)
                    {
                        inner.append(current)  // lazy continuation
                    } else {
                        break
                    }
                    index += 1
                }
                result.append(.quote(blocks(inner, depth: depth + 1)))
                continue
            }
            if let marker = Self.listMarker(line), depth < Self.maxDepth, paragraph.isEmpty || marker.canInterruptParagraph {
                flushParagraph()
                let (list, next) = parseList(lines, from: index, first: marker, depth: depth)
                result.append(list)
                index = next
                continue
            }
            paragraph.append(Self.removeIndent(line, max: 3))
            index += 1
        }
        flushParagraph()
        return result
    }

    // MARK: HTML blocks and tables

    /// Tags whose line starts a block of HTML (CommonMark's "type 6" set, minus the ones Markdown covers better).
    private static let htmlBlockTags: Set<String> = [
        "table", "div", "p", "center", "section", "article", "details", "summary", "figure", "figcaption", "aside",
        "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "pre", "ul", "ol", "dl", "hr", "header", "footer", "nav", "main",
    ]
    /// Of those, the ones that may contain blank lines (everything else ends at the first blank line, as in CommonMark).
    private static let htmlSpansBlankLines: Set<String> = ["table", "div", "center", "section", "article", "details", "figure", "ul", "ol", "dl", "blockquote", "pre"]

    /// Elements whose content is all markup, so a blank line followed by plain text means the element was left open.
    private static let htmlOnlyMarkupContinues: Set<String> = ["table", "ul", "ol", "dl"]

    private static func nextNonBlankStartsTag(_ lines: [String], after index: Int) -> Bool {
        var i = index + 1
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed.hasPrefix("<") }
            i += 1
        }
        return false
    }

    /// The HTML block starting at `start`, parsed to blocks, and the index after it -- nil if the line isn't one.
    private func htmlBlock(_ lines: [String], from start: Int, closes: HTMLCloseMap) -> ([RichBlock], Int)? {
        let first = lines[start]
        guard Self.indentWidth(first) <= 3 else { return nil }
        let trimmed = first.drop { $0 == " " }
        guard trimmed.first == "<", trimmed.count > 1 else { return nil }
        let name = String(trimmed.dropFirst().prefix { $0.isLetter || $0.isNumber }).lowercased()
        guard Self.htmlBlockTags.contains(name) else { return nil }
        // The tag must be a tag: `<p` followed by whitespace, `>` or `/` (not `<pre-x`, `<paragraph`).
        let after = trimmed.dropFirst(1 + name.count).first
        guard after == nil || after == " " || after == ">" || after == "/" || after == "\t" else { return nil }

        var collected: [String] = []
        var index = start
        let spansBlanks = Self.htmlSpansBlankLines.contains(name)
        // Only a table/list with no closing tag anywhere after it is "left open" (a blank line inside a cell or list item that
        // does close is just a blank line).
        let hasLaterClose = !Self.htmlOnlyMarkupContinues.contains(name) || closes.isClosed(name: name, openedOnLine: start)
        // How many `<name>` are open so far, kept as lines are added (re-reading everything collected at each line would make a
        // long block quadratic).
        var tracker = HTMLDepthTracker(name: name)
        while index < lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !spansBlanks || tracker.isBalanced { break }
                // A table or list that was never closed ends where its markup does: prose after a blank line is not part of it.
                if !hasLaterClose, !Self.nextNonBlankStartsTag(lines, after: index) { break }
                // Keep going through blank lines only while the element is still open.
                collected.append(line)
                index += 1
                continue
            }
            collected.append(line)
            if spansBlanks { tracker.add(line) }
            index += 1
            if spansBlanks, tracker.isBalanced { break }
        }
        let html = collected.joined(separator: "\n")
        return (HTMLContentParser(emoji: emoji, base: base).parse(html), index)
    }

    /// `| a | b |` / `|---|:-:|` / rows... (GFM). The header row's cells and the delimiter row's must be the same number.
    private func pipeTable(_ lines: [String], from start: Int) -> (RichBlock, Int)? {
        guard start + 1 < lines.count, Self.indentWidth(lines[start]) <= 3, lines[start].contains("|") else { return nil }
        let header = Self.splitRow(lines[start])
        guard let alignments = Self.delimiterRow(lines[start + 1]), alignments.count == header.count, !header.isEmpty,
              header.count <= RichTableLimits.maxColumns else { return nil }
        var rows: [[RichTableCell]] = [
            header.enumerated().map { RichTableCell(content: inlines($1), isHeader: true, alignment: alignments[$0]) }
        ]
        var index = start + 2
        while index < lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces).isEmpty || Self.startsBlock(line) { break }
            // Rows past the cap stay as the plain text they were written as.
            if rows.count >= RichTableLimits.maxRows { break }
            var cells = Self.splitRow(line)
            if cells.count > header.count { cells = Array(cells.prefix(header.count)) }
            while cells.count < header.count { cells.append("") }
            rows.append(cells.enumerated().map { RichTableCell(content: inlines($1), alignment: alignments[$0]) })
            index += 1
        }
        return (.table(rows: rows), index)
    }

    /// A table row's cells: split on unescaped `|` outside code spans, edge pipes dropped, each trimmed.
    static func splitRow(_ line: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var inCode = false
        var chars = Array(line.trimmingCharacters(in: .whitespaces))
        if chars.first == "|" { chars.removeFirst() }
        var i = 0
        var closedWithPipe = false
        while i < chars.count {
            let c = chars[i]
            closedWithPipe = false
            if c == "\\", i + 1 < chars.count, chars[i + 1] == "|" {
                current.append("|")
                i += 2
                continue
            }
            if c == "`" { inCode.toggle() }
            if c == "|", !inCode {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                closedWithPipe = true
            } else {
                current.append(c)
            }
            i += 1
        }
        if !closedWithPipe { cells.append(current.trimmingCharacters(in: .whitespaces)) }
        return cells
    }

    /// The alignments a delimiter row (`---`, `:--`, `:-:`, `--:`) gives its columns, nil if the line isn't one.
    static func delimiterRow(_ line: String) -> [RichTableCell.Alignment]? {
        guard line.contains("-"), line.contains("|") || line.trimmingCharacters(in: .whitespaces).hasPrefix(":") else { return nil }
        let cells = splitRow(line)
        guard !cells.isEmpty else { return nil }
        var result: [RichTableCell.Alignment] = []
        for cell in cells {
            let left = cell.hasPrefix(":")
            let right = cell.hasSuffix(":")
            let dashes = cell.dropFirst(left ? 1 : 0).dropLast(right ? 1 : 0)
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == "-" }) else { return nil }
            result.append(left && right ? .center : right ? .trailing : .leading)
        }
        return result
    }

    private func parseList(_ lines: [String], from start: Int, first: ListMarker, depth: Int) -> (RichBlock, Int) {
        var items: [[RichBlock]] = []
        var index = start
        var marker = first
        while true {
            // The item's lines: the rest of the marker line, then lines indented to its content column
            // (plus blank lines followed by more such lines).
            var itemLines = [marker.content]
            index += 1
            while index < lines.count {
                let line = lines[index]
                if line.trimmingCharacters(in: .whitespaces).isEmpty {
                    var peek = index + 1
                    while peek < lines.count, lines[peek].trimmingCharacters(in: .whitespaces).isEmpty { peek += 1 }
                    if peek < lines.count, Self.indentWidth(lines[peek]) >= marker.contentColumn {
                        itemLines.append(contentsOf: Array(repeating: "", count: peek - index))
                        index = peek
                        continue
                    }
                    break
                }
                if Self.indentWidth(line) >= marker.contentColumn {
                    itemLines.append(Self.removeIndent(line, max: marker.contentColumn))
                    index += 1
                } else if !Self.startsBlock(line), Self.listMarker(line) == nil,
                    !(itemLines.last ?? "").trimmingCharacters(in: .whitespaces).isEmpty
                {
                    itemLines.append(line)  // lazy continuation of the item's paragraph
                    index += 1
                } else {
                    break
                }
            }
            items.append(blocks(itemLines, depth: depth + 1))
            // Another item of the same list?
            guard index < lines.count, let next = Self.listMarker(lines[index]), next.ordered == first.ordered,
                next.bullet == first.bullet, Self.indentWidth(lines[index]) < marker.contentColumn
            else { break }
            marker = next
        }
        return (.list(ordered: first.ordered, start: first.number, items: items), index)
    }

    // MARK: Line classification

    struct Fence { var char: Character; var length: Int; var indent: Int; var language: String? }

    static func fence(_ line: String) -> Fence? {
        let indent = indentWidth(line)
        guard indent <= 3 else { return nil }
        let body = line.drop { $0 == " " }
        guard let char = body.first, char == "`" || char == "~" else { return nil }
        let run = body.prefix { $0 == char }
        guard run.count >= 3 else { return nil }
        let info = body.dropFirst(run.count).trimmingCharacters(in: .whitespaces)
        if char == "`", info.contains("`") { return nil }
        let language = info.split(separator: " ").first.map(String.init)
        return Fence(char: char, length: run.count, indent: indent, language: language)
    }

    static func closesFence(_ line: String, fence: Fence) -> Bool {
        guard indentWidth(line) <= 3 else { return false }
        let body = line.trimmingCharacters(in: .whitespaces)
        return body.count >= fence.length && body.allSatisfy { $0 == fence.char }
    }

    static func isIndentedCode(_ line: String) -> Bool {
        line.hasPrefix("    ") || line.hasPrefix("\t")
    }

    static func indentWidth(_ line: String) -> Int {
        var width = 0
        for char in line {
            if char == " " { width += 1 } else if char == "\t" { width += 4 - width % 4 } else { break }
        }
        return width
    }

    static func removeIndent(_ line: String, max: Int) -> String {
        var removed = 0
        var index = line.startIndex
        while index < line.endIndex, removed < max {
            if line[index] == " " { removed += 1 } else if line[index] == "\t" { removed += 4 - removed % 4 } else { break }
            index = line.index(after: index)
        }
        return String(line[index...])
    }

    static func atxHeading(_ line: String) -> (level: Int, text: String)? {
        guard indentWidth(line) <= 3 else { return nil }
        let body = line.drop { $0 == " " }
        let hashes = body.prefix { $0 == "#" }
        guard (1...6).contains(hashes.count) else { return nil }
        let rest = body.dropFirst(hashes.count)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        // An optional closing run of #s.
        if let closing = text.range(of: "\\s+#+$", options: .regularExpression) { text.removeSubrange(closing) }
        if text.allSatisfy({ $0 == "#" }) { text = "" }
        return (hashes.count, text)
    }

    static func setextLevel(_ line: String) -> Int? {
        guard indentWidth(line) <= 3 else { return nil }
        let body = line.trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty else { return nil }
        if body.allSatisfy({ $0 == "=" }) { return 1 }
        if body.allSatisfy({ $0 == "-" }) { return 2 }
        return nil
    }

    static func isRule(_ line: String) -> Bool {
        guard indentWidth(line) <= 3 else { return false }
        let body = line.filter { $0 != " " && $0 != "\t" }
        guard body.count >= 3, let first = body.first, first == "-" || first == "*" || first == "_" else { return false }
        return body.allSatisfy { $0 == first }
    }

    static func isQuote(_ line: String) -> Bool {
        indentWidth(line) <= 3 && line.drop { $0 == " " }.first == ">"
    }

    static func stripQuote(_ line: String) -> String {
        var rest = Substring(line.drop { $0 == " " })
        rest = rest.dropFirst()  // ">"
        if rest.first == " " { rest = rest.dropFirst() }
        return String(rest)
    }

    struct ListMarker {
        var ordered: Bool
        var bullet: Character
        var number: Int
        /// Text after the marker.
        var content: String
        /// Continuation lines must be indented at least this far.
        var contentColumn: Int
        var canInterruptParagraph: Bool
    }

    static func listMarker(_ line: String) -> ListMarker? {
        let indent = indentWidth(line)
        guard indent <= 3 else { return nil }
        let body = line.drop { $0 == " " }
        guard let first = body.first else { return nil }
        if first == "-" || first == "*" || first == "+" {
            let rest = body.dropFirst()
            guard rest.isEmpty || rest.first == " " || rest.first == "\t", !isRule(line) else { return nil }
            let content = rest.drop { $0 == " " }
            let spaces = rest.count - content.count
            // 5+ spaces after the marker means the content is an indented code block; keep the column at marker + 1.
            let padding = spaces >= 1 && spaces <= 4 ? spaces : 1
            return ListMarker(
                ordered: false, bullet: first, number: 1, content: String(content), contentColumn: indent + 1 + padding,
                canInterruptParagraph: !content.isEmpty)
        }
        let digits = body.prefix { $0.isASCII && $0.isNumber }
        guard (1...9).contains(digits.count) else { return nil }
        let afterDigits = body.dropFirst(digits.count)
        guard let delimiter = afterDigits.first, delimiter == "." || delimiter == ")" else { return nil }
        let rest = afterDigits.dropFirst()
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        let content = rest.drop { $0 == " " }
        let spaces = rest.count - content.count
        let padding = spaces >= 1 && spaces <= 4 ? spaces : 1
        let number = Int(digits) ?? 1
        return ListMarker(
            ordered: true, bullet: delimiter, number: number, content: String(content),
            contentColumn: indent + digits.count + 1 + padding, canInterruptParagraph: number == 1 && !content.isEmpty)
    }

    /// Whether a line begins a block of its own, so it ends a lazily-continued paragraph.
    static func startsBlock(_ line: String) -> Bool {
        fence(line) != nil || atxHeading(line) != nil || isRule(line) || isQuote(line) || listMarker(line)?.canInterruptParagraph == true
    }

    // MARK: Inline

    private func inlines(_ text: String) -> [RichInline] {
        InlineParser(markdown: self).parse(Array(text), style: [])
    }

    /// The inline grammar: code spans, escapes, `**bold**`, `*italic*`, `~~strike~~`, links, images, autolinks and hard
    /// line breaks, with bare URLs, mentions and emoji found in the remaining text.
    struct InlineParser {
        let markdown: MarkdownParser
        /// What inline HTML may cost one text: nesting depth, and the characters its closing-tag searches may scan in all (a
        /// run of unclosed tags would otherwise rescan the rest of the text once each). Past either, a tag stays as typed.
        private final class HTMLWork {
            var depth = 0
            var scanned = 0
            static let maxDepth = 16
            static let maxScanned = 200_000
        }
        private let work = HTMLWork()
        /// `<https://...>` autolinks: how far past a `<` to look for the `>` (a longer one is text, and a run of `<` would
        /// otherwise rescan far ahead once each).
        private static let maxAutolinkLength = 1024

        func parse(_ chars: [Character], style: RichStyle, insideLink: Bool = false) -> [RichInline] {
            var output: [RichInline] = []
            var buffer = ""
            var i = 0

            func flush() {
                guard !buffer.isEmpty else { return }
                if insideLink {
                    output.append(.text(buffer, style))
                } else {
                    output.append(contentsOf: Linkifier.apply(to: buffer, style: style, emoji: markdown.emoji))
                }
                buffer = ""
            }

            while i < chars.count {
                let c = chars[i]
                switch c {
                case "\\":
                    if i + 1 < chars.count, chars[i + 1] == "\n" {
                        flush()
                        output.append(.lineBreak)
                        i += 2
                    } else if i + 1 < chars.count, "\\`*_{}[]()#+-.!~<>|".contains(chars[i + 1]) {
                        buffer.append(chars[i + 1])
                        i += 2
                    } else {
                        buffer.append(c)
                        i += 1
                    }
                case "\n":
                    flush()
                    output.append(.lineBreak)
                    i += 1
                    // Leading spaces on the next line are not content.
                    while i < chars.count, chars[i] == " " { i += 1 }
                case "`":
                    let run = chars[i...].prefix { $0 == "`" }.count
                    if let close = Self.findBacktickClose(chars, from: i + run, run: run) {
                        flush()
                        var code = String(chars[(i + run)..<close]).replacingOccurrences(of: "\n", with: " ")
                        if code.count > 2, code.hasPrefix(" "), code.hasSuffix(" "), !code.allSatisfy({ $0 == " " }) {
                            code = String(code.dropFirst().dropLast())
                        }
                        output.append(.text(code, style.union(.code)))
                        i = close + run
                    } else {
                        buffer.append(contentsOf: String(repeating: "`", count: run))
                        i += run
                    }
                case "*", "_", "~":
                    if let (inner, next, added) = emphasis(chars, at: i), !(c == "~" && added != .strikethrough) {
                        flush()
                        output.append(contentsOf: parse(inner, style: style.union(added), insideLink: insideLink))
                        i = next
                    } else {
                        let run = chars[i...].prefix { $0 == c }.count
                        buffer.append(contentsOf: String(repeating: c, count: run))
                        i += run
                    }
                case "!":
                    if i + 1 < chars.count, chars[i + 1] == "[", let link = Self.parseLink(chars, at: i + 1) {
                        flush()
                        if let safe = LinkSafety.safeURL(link.url, relativeTo: markdown.base) {
                            output.append(.image(url: safe, alt: String(link.text)))
                        } else {
                            output.append(.text(String(link.text), style))
                        }
                        i = link.end
                    } else {
                        buffer.append(c)
                        i += 1
                    }
                case "[":
                    if !insideLink, let link = Self.parseLink(chars, at: i) {
                        flush()
                        if let safe = LinkSafety.safeURL(link.url, relativeTo: markdown.base) {
                            output.append(.link(parse(Array(link.text), style: style, insideLink: true), url: safe))
                        } else {
                            output.append(contentsOf: parse(Array(link.text), style: style, insideLink: insideLink))
                        }
                        i = link.end
                    } else {
                        buffer.append(c)
                        i += 1
                    }
                case "<":
                    if let (html, next) = htmlInline(chars, at: i, style: style, insideLink: insideLink) {
                        flush()
                        output.append(contentsOf: html)
                        i = next
                        continue
                    }
                    if !insideLink, let close = chars[i..<min(chars.count, i + Self.maxAutolinkLength)].firstIndex(of: ">"), close > i + 1 {
                        let inner = String(chars[(i + 1)..<close])
                        if !inner.contains(" "), (inner.hasPrefix("http://") || inner.hasPrefix("https://") || inner.hasPrefix("mailto:")),
                            let safe = LinkSafety.safeURL(inner)
                        {
                            flush()
                            output.append(.link([.text(inner, style)], url: safe))
                            i = close + 1
                            continue
                        }
                    }
                    buffer.append(c)
                    i += 1
                case " ":
                    // Two trailing spaces before a newline: the newline is already a line break; swallow the spaces.
                    var j = i
                    while j < chars.count, chars[j] == " " { j += 1 }
                    if j < chars.count, chars[j] == "\n", j - i >= 1 {
                        i = j
                    } else {
                        buffer.append(c)
                        i += 1
                    }
                default:
                    buffer.append(c)
                    i += 1
                }
            }
            flush()
            return output
        }

        /// Inline HTML at `start`: `<a href>..</a>`, `<b>`/`<strong>`, `<i>`/`<em>`, `<u>`, `<s>`/`<del>`, `<code>`, `<br>`,
        /// `<img>`; a stray closing tag of those is dropped. Anything else (`<span>`, `<script>`, a literal `<`) is nil, so
        /// the text stays as typed.
        private func htmlInline(_ chars: [Character], at start: Int, style: RichStyle, insideLink: Bool) -> ([RichInline], Int)? {
            guard start + 1 < chars.count, chars[start + 1].isLetter || chars[start + 1] == "/",
                let end = HTMLContentParser.tagEnd(chars, from: start + 1)
            else { return nil }
            guard let token = HTMLContentParser.tokenize(String(chars[start...end])).first else { return nil }
            let styles: [String: RichStyle] = [
                "b": .bold, "strong": .bold, "i": .italic, "em": .italic, "u": [], "s": .strikethrough, "del": .strikethrough,
                "strike": .strikethrough, "code": .code,
            ]
            switch token {
            case .close(let name):
                return styles[name] != nil || name == "a" ? ([], end + 1) : nil
            case .open(let name, let attributes, let selfClosing):
                if name == "br" { return ([.lineBreak], end + 1) }
                if name == "img" {
                    guard let src = attributes["src"], let safe = LinkSafety.safeURL(src, relativeTo: markdown.base) else { return ([], end + 1) }
                    return ([.image(url: safe, alt: attributes["alt"] ?? "")], end + 1)
                }
                guard !selfClosing, name == "a" || styles[name] != nil else { return nil }
                guard work.depth < HTMLWork.maxDepth, work.scanned < HTMLWork.maxScanned else { return nil }
                work.depth += 1
                defer { work.depth -= 1 }
                var budget = HTMLWork.maxScanned - work.scanned
                let close = Self.findClosingTag(name, in: chars, from: end + 1, budget: &budget)
                work.scanned = HTMLWork.maxScanned - max(budget, 0)
                // Search ran out of budget before finding the end: the tag stays as typed rather than taking the rest of the text.
                if close == nil, budget <= 0 { return nil }
                let inner = Array(chars[(end + 1)..<(close?.start ?? chars.count)])
                let next = close?.end ?? chars.count
                if name == "a" {
                    guard !insideLink else { return (parse(inner, style: style, insideLink: true), next) }
                    guard let safe = LinkSafety.safeURL(attributes["href"] ?? "", relativeTo: markdown.base) else {
                        return (parse(inner, style: style), next)
                    }
                    let children = parse(inner, style: style, insideLink: true)
                    return (children.isEmpty ? [] : [.link(children, url: safe)], next)
                }
                return (parse(inner, style: style.union(styles[name] ?? []), insideLink: insideLink), next)
            case .text:
                return nil
            }
        }

        private static let commentOpen = Array("<!--")

        /// The index after the `-->` ending a comment whose text starts at `from` (nil if it doesn't end within `limit`
        /// characters), and how far the search got.
        private static func commentEnd(_ chars: [Character], from: Int, limit: Int) -> (end: Int?, scannedTo: Int) {
            let stop = min(chars.count - 2, from + min(20_000, max(limit, 0)))
            var j = from
            while j < stop {
                if chars[j] == "-", chars[j + 1] == "-", chars[j + 2] == ">" { return (j + 3, j + 3) }
                j += 1
            }
            return (nil, max(stop, from))
        }

        /// The `</name>` closing the element whose content starts at `from`, honoring nested elements of the same name. Every
        /// character visited -- including the ones a failed tag scan looked at -- is charged to `budget`; when it runs out the
        /// search gives up (nil), so malformed markup can't make the work grow with the square of the text.
        static func findClosingTag(_ name: String, in chars: [Character], from: Int, budget: inout Int) -> (start: Int, end: Int)? {
            var depth = 1
            var i = from
            while i < chars.count, budget > 0 {
                if chars[i] == "<", chars[i...].starts(with: Self.commentOpen) {
                    // A comment is stepped over whole: a `</b>` inside it isn't a close. Unterminated, its `<` is just text. The
                    // stretch looked at is charged to the budget either way, and is never more than what is left of it.
                    let (close, scannedTo) = Self.commentEnd(chars, from: i + 4, limit: budget)
                    budget -= max(scannedTo - i, 1)
                    i = close ?? i + 1
                    continue
                }
                if chars[i] == "<", i + 1 < chars.count {
                    let end = HTMLContentParser.tagEnd(chars, from: i + 1)
                    budget -= (end ?? min(chars.count, i + 1 + HTMLContentParser.maxTagLength)) - i
                    if let end, let token = HTMLContentParser.tokenize(String(chars[i...end])).first {
                        // Only a tag the tokenizer recognizes at `i` is stepped over: a literal `<` (`1 < 2`) before a real
                        // closing tag is text, and the `>` that ends that tag is still ahead.
                        switch token {
                        case .open(let tag, _, let selfClosing):
                            if tag == name && !selfClosing { depth += 1 }
                            i = end + 1
                            budget -= 1
                            continue
                        case .close(let tag):
                            if tag == name {
                                depth -= 1
                                if depth == 0 { return (i, end + 1) }
                            }
                            i = end + 1
                            continue
                        case .text:
                            break
                        }
                    }
                }
                budget -= 1
                i += 1
            }
            return nil
        }

        /// `*x*`, `**x**`, `***x***`, `_x_`, `__x__`, `~~x~~` at `start`: the inner characters, the index after the closing
        /// delimiter, and the style added -- or nil if it isn't (validly) closed.
        private func emphasis(_ chars: [Character], at start: Int) -> ([Character], Int, RichStyle)? {
            let c = chars[start]
            let run = chars[start...].prefix { $0 == c }.count
            let width: Int
            let style: RichStyle
            switch (c, run) {
            case ("~", 2...): width = 2; style = .strikethrough
            case ("~", _): return nil
            case (_, 3...): width = 3; style = [.bold, .italic]
            case (_, 2): width = 2; style = .bold
            default: width = 1; style = .italic
            }
            let open = start + width
            guard open < chars.count, !chars[open].isWhitespace else { return nil }
            if c == "_", start > 0, chars[start - 1].isLetter || chars[start - 1].isNumber { return nil }
            var j = open
            while j < chars.count {
                if chars[j] == "\\" { j += 2; continue }
                if chars[j] == "`" {
                    let ticks = chars[j...].prefix { $0 == "`" }.count
                    if let close = Self.findBacktickClose(chars, from: j + ticks, run: ticks) { j = close + ticks; continue }
                }
                if chars[j] == c, j > open, !chars[j - 1].isWhitespace {
                    let closing = chars[j...].prefix { $0 == c }.count
                    if closing >= width {
                        // `_` closes only at a word boundary.
                        let after = j + width
                        if c == "_", after < chars.count, chars[after].isLetter || chars[after].isNumber {
                            j += closing
                            continue
                        }
                        return (Array(chars[open..<j]), after, style)
                    }
                    j += closing
                    continue
                }
                j += 1
            }
            return nil
        }

        static func findBacktickClose(_ chars: [Character], from: Int, run: Int) -> Int? {
            var j = from
            while j < chars.count {
                if chars[j] == "`" {
                    let ticks = chars[j...].prefix { $0 == "`" }.count
                    if ticks == run { return j }
                    j += ticks
                } else {
                    j += 1
                }
            }
            return nil
        }

        struct Link { var text: [Character]; var url: String; var end: Int }

        /// `[text](url "title")` starting at the `[`.
        static func parseLink(_ chars: [Character], at start: Int) -> Link? {
            var depth = 0
            var j = start
            while j < chars.count {
                if chars[j] == "\\" { j += 2; continue }
                if chars[j] == "[" { depth += 1 }
                if chars[j] == "]" {
                    depth -= 1
                    if depth == 0 { break }
                }
                j += 1
            }
            guard j < chars.count, j + 1 < chars.count, chars[j + 1] == "(" else { return nil }
            let text = Array(chars[(start + 1)..<j])
            var k = j + 2
            var parens = 1
            var destination = ""
            var inAngle = false
            while k < chars.count {
                let c = chars[k]
                if c == "\\" , k + 1 < chars.count { destination.append(chars[k + 1]); k += 2; continue }
                if c == "<", destination.isEmpty { inAngle = true; k += 1; continue }
                if c == ">", inAngle { inAngle = false; k += 1; continue }
                if !inAngle {
                    if c == "(" { parens += 1 } else if c == ")" {
                        parens -= 1
                        if parens == 0 { break }
                    }
                    if c == " " || c == "\n" { break }
                }
                destination.append(c)
                k += 1
            }
            // An optional "title" before the closing parenthesis.
            while k < chars.count, chars[k] == " " || chars[k] == "\n" { k += 1 }
            if k < chars.count, chars[k] == "\"" || chars[k] == "'" {
                let quote = chars[k]
                k += 1
                while k < chars.count, chars[k] != quote { k += 1 }
                k += 1
                while k < chars.count, chars[k] == " " { k += 1 }
            }
            guard k < chars.count, chars[k] == ")" else { return nil }
            return Link(text: text, url: destination, end: k + 1)
        }
    }
}


/// Reads HTML a line at a time with the real tokenizer. A tag or comment still unfinished at the end of a line (judged with the
/// quote and comment rules the tokenizer uses: a `>` inside a quoted attribute doesn't end a tag, a `<!--` inside one doesn't
/// start a comment) is held back and read together with the next line, so the work stays linear in the text.
struct HTMLLineTokenizer {
    private var pending = ""
    /// The line a held-back tag or comment began on.
    private var pendingLine = 0

    /// The tokens `line` (number `index`) completes, each with the line its `<` was on -- a tag held over from earlier lines
    /// is credited to the line it began on.
    mutating func tokens(for line: String, index: Int) -> [(token: HTMLContentParser.Token, line: Int)] {
        let hadPending = !pending.isEmpty
        let heldLine = pendingLine
        let heldIsTag = hadPending && !pending.hasPrefix("<!--")
        let text = hadPending ? pending + "\n" + line : line
        pending = ""
        let chars = Array(text)
        var complete = text
        if let cut = Self.unfinishedStart(chars), chars.count - cut <= HTMLContentParser.maxTagLength * 4 {
            pending = String(chars[cut...])
            // `text` is the held lines then this one, so the unfinished construct's line is counted from where they began.
            pendingLine = (hadPending ? heldLine : index) + chars[..<cut].filter { $0 == "\n" }.count
            complete = String(chars[..<cut])
        }
        // A held-over tag is the first thing in the text (credited to the line it began on); a held-over comment makes no token.
        return HTMLContentParser.tokenize(complete).enumerated().map { offset, token in
            (token, offset == 0 && heldIsTag ? heldLine : index)
        }
    }

    /// Nothing is half-read.
    var isIdle: Bool { pending.isEmpty }

    /// Where a tag or comment that doesn't end within `chars` begins, if there is one.
    static func unfinishedStart(_ chars: [Character]) -> Int? {
        var i = 0
        let n = chars.count
        while i < n {
            guard chars[i] == "<" else {
                i += 1
                continue
            }
            if i + 3 < n, chars[i + 1] == "!", chars[i + 2] == "-", chars[i + 3] == "-" {
                var j = i + 4
                var closed = false
                while j + 2 < n {
                    if chars[j] == "-", chars[j + 1] == "-", chars[j + 2] == ">" {
                        closed = true
                        break
                    }
                    j += 1
                }
                // `<!-->`-style edge cases aside, an unterminated comment is unfinished.
                if !closed { return i }
                i = j + 3
                continue
            }
            guard i + 1 < n, chars[i + 1].isLetter || chars[i + 1] == "/" || chars[i + 1] == "!" || chars[i + 1] == "?" else {
                i += 1  // a literal `<`
                continue
            }
            var j = i + 1
            var quote: Character?
            var ended = false
            while j < n {
                let c = chars[j]
                if let q = quote {
                    if c == q { quote = nil }
                } else if c == "\"" || c == "'" {
                    quote = c
                } else if c == ">" {
                    ended = true
                    break
                }
                j += 1
            }
            if !ended { return i }
            i = j + 1
        }
        return nil
    }
}

/// How many `<name>` elements are open, as lines of an HTML block are added one at a time.
struct HTMLDepthTracker {
    let name: String
    private(set) var depth = 0
    private var reader = HTMLLineTokenizer()
    private var lineNumber = 0

    init(name: String) { self.name = name }

    /// Every opened element is closed and nothing is half-read.
    var isBalanced: Bool { depth <= 0 && reader.isIdle }

    mutating func add(_ line: String) {
        for (token, _) in reader.tokens(for: line, index: lineNumber) {
            switch token {
            case .open(let tag, _, let selfClosing) where tag == name && !selfClosing: depth += 1
            case .close(let tag) where tag == name: depth -= 1
            default: break
            }
        }
        lineNumber += 1
    }
}

/// Which `<table>`/`<ul>`/`<ol>`/`<dl>` opened on a line is closed somewhere later in the text -- worked out for the whole text in
/// one pass (opens and closes of each name matched like brackets), the first time it is asked, so a document of many tables costs
/// one read, not one per table, and a long block is judged by what it really does rather than by how far a lookahead reached.
final class HTMLCloseMap {
    private let lines: [String]
    private var matched: Matches?

    private struct Matches {
        /// For each name and line: the opener that is first among that name's tags beginning on the line.
        var firstOpener: [String: [Int: Int]] = [:]
        var closedOpeners: Set<Int> = []
    }

    init(_ lines: [String]) { self.lines = lines }

    /// Whether the first `<name>` that begins on `line` is closed later.
    func isClosed(name: String, openedOnLine line: Int) -> Bool {
        if matched == nil { matched = Self.matchAll(lines) }
        guard let opener = matched?.firstOpener[name]?[line] else { return false }
        return matched?.closedOpeners.contains(opener) ?? false
    }

    private static let tracked: Set<String> = ["table", "ul", "ol", "dl"]

    private static func matchAll(_ lines: [String]) -> Matches {
        var reader = HTMLLineTokenizer()
        var result = Matches()
        var open: [String: [Int]] = [:]
        var nextId = 0
        for (index, line) in lines.enumerated() {
            for (token, startLine) in reader.tokens(for: line, index: index) {
                switch token {
                case .open(let tag, _, let selfClosing) where tracked.contains(tag) && !selfClosing:
                    let id = nextId
                    nextId += 1
                    open[tag, default: []].append(id)
                    // The first opener of this name that began on its line is the one a block starting there is.
                    if result.firstOpener[tag]?[startLine] == nil { result.firstOpener[tag, default: [:]][startLine] = id }
                case .close(let tag) where tracked.contains(tag):
                    if let opener = open[tag]?.popLast() { result.closedOpeners.insert(opener) }
                default: break
                }
            }
        }
        return result
    }
}
