import Foundation

/// Mastodon's `content` is server-sanitized HTML (`<p>`, `<br>`, `<a>`, `<span>`, lists, quotes, code, emphasis).
/// This reads that subset into `RichBlock`s -- tolerantly, since it comes from other servers: unknown tags are dropped
/// (their text kept), `<script>`/`<style>` contents are dropped entirely, only http(s)/mailto links survive, and
/// custom emoji (`:shortcode:`) become inline images.
struct HTMLContentParser: Sendable {
    var emoji: [String: String] = [:]
    var base: URL?

    init(emoji: [String: String] = [:], base: URL? = nil) {
        self.emoji = emoji
        self.base = base
    }

    func parse(_ html: String) -> [RichBlock] {
        var reader = TokenReader(Self.tokenize(html))
        var builder = Builder(parser: self)
        builder.consume(&reader, until: nil)
        return builder.finish()
    }

    // MARK: Tokens

    enum Token: Equatable {
        case text(String)
        case open(name: String, attributes: [String: String], selfClosing: Bool)
        case close(String)
    }

    struct TokenReader {
        var tokens: [Token]
        var position = 0
        /// How many elements deep the builder currently is; past `maxDepth` the markup is flattened rather than
        /// recursed into, so hostile nesting can't overflow the stack.
        var depth = 0
        init(_ tokens: [Token]) { self.tokens = tokens }
        var isAtEnd: Bool { position >= tokens.count }
        mutating func next() -> Token? {
            guard position < tokens.count else { return nil }
            defer { position += 1 }
            return tokens[position]
        }
        func peek() -> Token? { position < tokens.count ? tokens[position] : nil }
    }

    private static let voidTags: Set<String> = ["br", "img", "hr", "wbr", "meta", "link", "input"]
    private static let rawTextTags: Set<String> = ["script", "style"]

    static func tokenize(_ html: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(html)
        var i = 0
        var text = ""
        func flush() {
            if !text.isEmpty { tokens.append(.text(decodeEntities(text))); text = "" }
        }
        while i < chars.count {
            guard chars[i] == "<" else { text.append(chars[i]); i += 1; continue }
            // Comment.
            if chars[i...].starts(with: Array("<!--")) {
                if let end = find(Array("-->"), in: chars, from: i + 4) { i = end + 3 } else { i = chars.count }
                continue
            }
            // A tag needs a letter (or `/` and a letter) after `<`; otherwise it is a literal `<`.
            let next = i + 1 < chars.count ? chars[i + 1] : " "
            let isClose = next == "/"
            let nameStart = isClose ? i + 2 : i + 1
            guard nameStart < chars.count, chars[nameStart].isLetter, let end = tagEnd(chars, from: nameStart) else {
                text.append("<")
                i += 1
                continue
            }
            flush()
            let inner = String(chars[nameStart..<end])
            let name = String(inner.prefix { !$0.isWhitespace && $0 != "/" && $0 != ">" }).lowercased()
            i = end + 1
            if isClose {
                tokens.append(.close(name))
                continue
            }
            let selfClosing = inner.hasSuffix("/") || voidTags.contains(name)
            tokens.append(.open(name: name, attributes: attributes(of: inner, name: name), selfClosing: selfClosing))
            if rawTextTags.contains(name), !selfClosing {
                // Skip to the matching close tag: scripts and styles are never content.
                let closing = Array("</\(name)")
                if let end = findCaseInsensitive(closing, in: chars, from: i) {
                    i = end
                } else {
                    i = chars.count
                }
            }
        }
        flush()
        return tokens
    }

    static let maxTagLength = 4096

    /// The `>` that ends a tag, honoring quoted attribute values.
    static func tagEnd(_ chars: [Character], from: Int) -> Int? {
        var quote: Character?
        var j = from
        // No real tag is this long: a `<` with no `>` close by is text, and not worth scanning the rest of a long post for
        // (a run of them would otherwise rescan it once each).
        let limit = min(chars.count, from + maxTagLength)
        while j < limit {
            let c = chars[j]
            if let q = quote {
                if c == q { quote = nil }
            } else if c == "\"" || c == "'" {
                quote = c
            } else if c == ">" {
                return j
            }
            j += 1
        }
        return nil
    }

    private static func attributes(of inner: String, name: String) -> [String: String] {
        var result: [String: String] = [:]
        let chars = Array(inner.dropFirst(name.count))
        var i = 0
        while i < chars.count {
            while i < chars.count, chars[i].isWhitespace || chars[i] == "/" { i += 1 }
            var key = ""
            while i < chars.count, !chars[i].isWhitespace, chars[i] != "=", chars[i] != "/" { key.append(chars[i]); i += 1 }
            guard !key.isEmpty else { break }
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            var value = ""
            if i < chars.count, chars[i] == "=" {
                i += 1
                while i < chars.count, chars[i].isWhitespace { i += 1 }
                if i < chars.count, chars[i] == "\"" || chars[i] == "'" {
                    let quote = chars[i]
                    i += 1
                    while i < chars.count, chars[i] != quote { value.append(chars[i]); i += 1 }
                    i += 1
                } else {
                    while i < chars.count, !chars[i].isWhitespace { value.append(chars[i]); i += 1 }
                }
            }
            result[key.lowercased()] = decodeEntities(value)
        }
        return result
    }

    private static func find(_ needle: [Character], in chars: [Character], from: Int) -> Int? {
        guard !needle.isEmpty, chars.count >= needle.count, from <= chars.count - needle.count else { return nil }
        for start in from...(chars.count - needle.count) where Array(chars[start..<start + needle.count]) == needle { return start }
        return nil
    }

    private static func findCaseInsensitive(_ needle: [Character], in chars: [Character], from: Int) -> Int? {
        let lower = needle.map { Character($0.lowercased()) }
        guard chars.count >= lower.count, from <= chars.count - lower.count else { return nil }
        for start in from...(chars.count - lower.count) {
            var matches = true
            for offset in 0..<lower.count where Character(chars[start + offset].lowercased()) != lower[offset] { matches = false; break }
            if matches { return start }
        }
        return nil
    }

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}", "hellip": "\u{2026}",
        "mdash": "\u{2014}", "ndash": "\u{2013}", "lsquo": "\u{2018}", "rsquo": "\u{2019}", "ldquo": "\u{201C}",
        "rdquo": "\u{201D}", "copy": "\u{00A9}", "reg": "\u{00AE}", "trade": "\u{2122}", "bull": "\u{2022}",
    ]

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            let c = text[index]
            if c == "&", let semicolon = text[index...].prefix(12).firstIndex(of: ";") {
                let name = String(text[text.index(after: index)..<semicolon])
                var replacement: String?
                if name.hasPrefix("#x") || name.hasPrefix("#X") {
                    replacement = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
                } else if name.hasPrefix("#") {
                    replacement = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) }
                } else {
                    replacement = namedEntities[name]
                }
                if let replacement {
                    result += replacement
                    index = text.index(after: semicolon)
                    continue
                }
            }
            result.append(c)
            index = text.index(after: index)
        }
        return result
    }

    // MARK: Building

    private struct Builder {
        let parser: HTMLContentParser
        var blocks: [RichBlock] = []
        var inlines: [RichInline] = []
        var style: RichStyle = []
        /// Inside `<span class="invisible">`: the text is hidden.
        var hiddenDepth = 0
        var linkDepth = 0

        init(parser: HTMLContentParser) { self.parser = parser }

        mutating func finish() -> [RichBlock] {
            flushInlines()
            return blocks
        }

        mutating func flushInlines() {
            // Trim whitespace at the edges, drop empty paragraphs.
            var trimmed = inlines
            while case .text(let text, let style)? = trimmed.last, text.allSatisfy(\.isWhitespace) || text.isEmpty {
                _ = style
                trimmed.removeLast()
            }
            while case .lineBreak? = trimmed.last { trimmed.removeLast() }
            while case .text(let text, _)? = trimmed.first, text.allSatisfy(\.isWhitespace) { trimmed.removeFirst() }
            inlines = []
            if !trimmed.isEmpty { blocks.append(.paragraph(trimmed)) }
        }

        static let maxDepth = 48

        mutating func consume(_ reader: inout TokenReader, until closing: String?) {
            reader.depth += 1
            defer { reader.depth -= 1 }
            while let token = reader.next() {
                switch token {
                case .text(let text):
                    guard hiddenDepth == 0 else { continue }
                    appendText(text)
                case .close(let name):
                    if name == closing { return }
                    // A stray close tag is ignored; an unmatched one never ends an outer element.
                case .open(let name, let attributes, let selfClosing):
                    open(name, attributes, selfClosing: selfClosing, reader: &reader)
                }
            }
        }

        mutating func appendText(_ text: String) {
            // HTML collapses whitespace runs (newlines inside a paragraph are spaces).
            var collapsed = ""
            var lastWasSpace = false
            for c in text {
                if c.isWhitespace && c != "\u{00A0}" {
                    if !lastWasSpace { collapsed.append(" ") }
                    lastWasSpace = true
                } else {
                    collapsed.append(c)
                    lastWasSpace = false
                }
            }
            if collapsed == " ", inlines.isEmpty { return }
            if linkDepth > 0 {
                inlines.append(.text(collapsed, style))
            } else {
                inlines.append(contentsOf: Linkifier.apply(to: collapsed, style: style, emoji: parser.emoji, detectMentions: false))
            }
        }

        mutating func open(_ name: String, _ attributes: [String: String], selfClosing: Bool, reader: inout TokenReader) {
            // Too deep: ignore the element itself (its content is still read as part of the enclosing one).
            if reader.depth >= Self.maxDepth, !["br", "hr", "img"].contains(name) { return }
            switch name {
            case "br":
                guard hiddenDepth == 0 else { return }
                inlines.append(.lineBreak)
            case "p", "div":
                flushInlines()
                if !selfClosing { consume(&reader, until: name) }
                flushInlines()
            case "h1", "h2", "h3", "h4", "h5", "h6":
                flushInlines()
                if !selfClosing { consume(&reader, until: name) }
                let level = Int(name.dropFirst()) ?? 1
                let content = takeInlines()
                if !content.isEmpty { blocks.append(.heading(level: level, content)) }
            case "blockquote":
                flushInlines()
                var inner = Builder(parser: parser)
                if !selfClosing { inner.consume(&reader, until: name) }
                let content = inner.finish()
                if !content.isEmpty { blocks.append(.quote(content)) }
            case "pre":
                flushInlines()
                var text = ""
                var depth = 0
                while let token = reader.next() {
                    if case .close("pre") = token, depth == 0 { break }
                    switch token {
                    case .text(let t): text += t
                    case .open("br", _, _): text += "\n"
                    case .open(_, _, let closing): if !closing { depth += 1 }
                    case .close: depth = max(0, depth - 1)
                    }
                }
                blocks.append(.code(language: nil, text: text.trimmingCharacters(in: CharacterSet(charactersIn: "\n"))))
            case "ul", "ol":
                flushInlines()
                var items: [[RichBlock]] = []
                while let token = reader.peek() {
                    if case .close(let tag) = token, tag == name { _ = reader.next(); break }
                    _ = reader.next()
                    if case .open("li", _, _) = token {
                        var item = Builder(parser: parser)
                        item.consume(&reader, until: "li")
                        let content = item.finish()
                        if !content.isEmpty { items.append(content) }
                    }
                }
                if !items.isEmpty {
                    blocks.append(.list(ordered: name == "ol", start: Int(attributes["start"] ?? "") ?? 1, items: items))
                }
            case "li":
                // A stray <li> outside a list: treat as a paragraph.
                flushInlines()
                consume(&reader, until: "li")
                flushInlines()
            case "hr":
                flushInlines()
                blocks.append(.rule)
            case "table":
                flushInlines()
                guard !selfClosing else { return }
                if let table = readTable(&reader) { blocks.append(table) }
            case "strong", "b", "em", "i", "del", "s", "strike", "code", "u":
                guard !selfClosing else { return }
                let added: RichStyle
                switch name {
                case "strong", "b": added = .bold
                case "em", "i": added = .italic
                case "code": added = .code
                case "u": added = []
                default: added = .strikethrough
                }
                let saved = style
                style.formUnion(added)
                consume(&reader, until: name)
                style = saved
            case "a":
                openLink(attributes, reader: &reader)
            case "span":
                // Mastodon hides the scheme and tail of long URLs with `invisible`, and shows `ellipsis`.
                let classes = Set((attributes["class"] ?? "").split(separator: " ").map(String.init))
                guard !selfClosing else { return }
                if classes.contains("invisible") {
                    hiddenDepth += 1
                    consume(&reader, until: "span")
                    hiddenDepth -= 1
                } else {
                    consume(&reader, until: "span")
                    if classes.contains("ellipsis"), hiddenDepth == 0 { appendText("\u{2026}") }
                }
            case "img":
                if let src = attributes["src"], let safe = LinkSafety.safeURL(src, relativeTo: parser.base), hiddenDepth == 0 {
                    inlines.append(.image(url: safe, alt: attributes["alt"] ?? ""))
                }
            case "script", "style", "head", "title":
                // The tokenizer already skipped raw text; for head/title swallow until the close.
                if !selfClosing, name == "head" || name == "title" { consume(&reader, until: name); _ = takeInlines() }
            default:
                break  // unknown tags: keep their content
            }
        }

        /// A `<table>`: its rows and cells, however the optional `thead`/`tbody`/`tfoot` and omitted `</td>`/`</tr>` tags
        /// are written. A cell's content is flattened to inline text (nested tables read as their text).
        mutating func readTable(_ reader: inout TokenReader) -> RichBlock? {
            var rows: [[RichTableCell]] = []
            var row: [RichTableCell]?
            func endRow() {
                // Rows past the cap are dropped, and cells past the column cap: a grid is as wide as its widest row.
                if let finished = row, !finished.isEmpty, rows.count < RichTableLimits.maxRows {
                    rows.append(Array(finished.prefix(RichTableLimits.maxColumns)))
                }
                row = nil
            }
            while let token = reader.next() {
                switch token {
                case .close("table"):
                    endRow()
                    return rows.isEmpty ? nil : .table(rows: rows)
                case .close("tr"):
                    endRow()
                case .open("tr", _, _):
                    endRow()
                    row = []
                case .open(let name, let attributes, let selfClosing) where name == "td" || name == "th":
                    // The cell runs to the next cell/row/table boundary at its own nesting level.
                    var inner: [Token] = []
                    var nested = 0
                    if !selfClosing {
                        while let next = reader.peek() {
                            if case .open("table", _, let closing) = next, !closing { nested += 1 }
                            if case .close("table") = next {
                                if nested == 0 { break }
                                nested -= 1
                            }
                            if nested == 0 {
                                if case .open(let tag, _, _) = next, ["td", "th", "tr"].contains(tag) { break }
                                if case .close(let tag) = next, ["td", "th", "tr"].contains(tag) {
                                    _ = reader.next()
                                    break
                                }
                            }
                            inner.append(next)
                            _ = reader.next()
                        }
                    }
                    var cell = Builder(parser: parser)
                    var cellReader = TokenReader(inner)
                    cellReader.depth = reader.depth + 1
                    cell.consume(&cellReader, until: nil)
                    let alignment: RichTableCell.Alignment
                    switch (attributes["align"] ?? "").lowercased() {
                    case "center": alignment = .center
                    case "right", "end": alignment = .trailing
                    default: alignment = .leading
                    }
                    if row == nil { row = [] }
                    if (row?.count ?? 0) < RichTableLimits.maxColumns {
                        row?.append(RichTableCell(content: Self.flatten(cell.finish()), isHeader: name == "th", alignment: alignment))
                    }
                default:
                    continue  // thead, tbody, caption, colgroup... and stray text between cells
                }
            }
            endRow()
            return rows.isEmpty ? nil : .table(rows: rows)
        }

        /// Blocks as one run of inlines (a table cell holds inline content only): paragraphs are separated by line breaks.
        static func flatten(_ blocks: [RichBlock]) -> [RichInline] {
            var result: [RichInline] = []
            for block in blocks {
                let piece: [RichInline]
                switch block {
                case .paragraph(let inlines): piece = inlines
                case .heading(_, let inlines):
                    piece = inlines.map { inline in
                        if case .text(let text, let style) = inline { return .text(text, style.union(.bold)) }
                        return inline
                    }
                case .image(let url, let alt): piece = [.image(url: url, alt: alt)]
                case .rule: piece = []
                default:
                    let text = block.plainText
                    piece = text.isEmpty ? [] : [.text(text, [])]
                }
                guard !piece.isEmpty else { continue }
                if !result.isEmpty { result.append(.lineBreak) }
                result.append(contentsOf: piece)
            }
            return result
        }

        mutating func takeInlines() -> [RichInline] {
            let taken = inlines
            inlines = []
            var trimmed = taken
            while case .lineBreak? = trimmed.last { trimmed.removeLast() }
            return trimmed
        }

        mutating func openLink(_ attributes: [String: String], reader: inout TokenReader) {
            let classes = Set((attributes["class"] ?? "").split(separator: " ").map(String.init))
            let href = attributes["href"] ?? ""
            let outer = inlines
            inlines = []
            linkDepth += 1
            consume(&reader, until: "a")
            linkDepth -= 1
            let children = inlines
            inlines = outer
            let label = RichInline.plainText(children)

            if classes.contains("hashtag") || (classes.contains("mention") && label.hasPrefix("#")) {
                let tag = label.drop { $0 == "#" }
                if !tag.isEmpty { inlines.append(.hashtag(String(tag))); return }
            }
            if classes.contains("mention"), let profile = Self.mastodonProfile(href: href) {
                inlines.append(.mention(label: label.hasPrefix("@") ? label : "@\(label)", profile: profile))
                return
            }
            if let safe = LinkSafety.safeURL(href, relativeTo: parser.base), !children.isEmpty {
                inlines.append(.link(children, url: safe))
            } else {
                inlines.append(contentsOf: children)
            }
        }

        /// `https://instance/@user` or `https://instance/users/user`.
        static func mastodonProfile(href: String) -> ProfileRef? {
            guard let url = URL(string: href), let scheme = url.scheme, scheme == "https" || scheme == "http", let host = url.host else { return nil }
            let parts = url.path.split(separator: "/").map(String.init)
            if parts.count == 1, parts[0].hasPrefix("@") {
                return .mastodon(username: String(parts[0].dropFirst()), instance: host.lowercased())
            }
            if parts.count == 2, parts[0] == "users" { return .mastodon(username: parts[1], instance: host.lowercased()) }
            return nil
        }
    }
}
