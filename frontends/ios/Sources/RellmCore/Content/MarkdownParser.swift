import Foundation

/// A CommonMark/GFM-flavored Markdown parser for post content -- the subset people actually write in a social network
/// (headings, emphasis, links, images, lists, quotes, code, rules), matching the web app, which renders with `marked` in
/// `gfm` + `breaks` mode: a single newline is a line break. Raw HTML is never interpreted (it is shown as text), and
/// only http(s)/mailto links survive, so nothing a stranger writes can do more than show text, links and images.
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
                    if !insideLink, let close = chars[i...].firstIndex(of: ">"), close > i + 1 {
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
