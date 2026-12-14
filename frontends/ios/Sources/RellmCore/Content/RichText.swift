import Foundation

/// A block of formatted content, the common form every source's text is turned into -- Rellm Markdown, Mastodon's
/// HTML, Bluesky's text with facets -- so the app has exactly one thing to draw (and to test).
indirect enum RichBlock: Equatable, Sendable {
    case paragraph([RichInline])
    case heading(level: Int, [RichInline])
    case quote([RichBlock])
    case list(ordered: Bool, start: Int, items: [[RichBlock]])
    case code(language: String?, text: String)
    case rule
    /// An image on a line of its own.
    case image(url: String, alt: String)
    /// A table (an HTML `<table>` or a GFM pipe table): rows of cells, header cells flagged.
    case table(rows: [[RichTableCell]])

    /// The text alone, for accessibility labels, search and tests.
    var plainText: String {
        switch self {
        case .paragraph(let inlines), .heading(_, let inlines): return RichInline.plainText(inlines)
        case .quote(let blocks): return blocks.map(\.plainText).joined(separator: "\n")
        case .list(_, _, let items): return items.map { $0.map(\.plainText).joined(separator: "\n") }.joined(separator: "\n")
        case .code(_, let text): return text
        case .rule: return ""
        case .image(_, let alt): return alt
        case .table(let rows): return rows.map { $0.map { RichInline.plainText($0.content) }.joined(separator: "\t") }.joined(separator: "\n")
        }
    }
}

/// The most a table may lay out: a post's text is small, but a table pads every row to its widest, so a few thousand
/// characters of `|` could otherwise ask for millions of cells. Parsers keep within this; the rest is cut (HTML) or left
/// as plain text (Markdown).
enum RichTableLimits {
    static let maxColumns = 20
    static let maxRows = 200
}

/// One cell of a `RichBlock.table`.
struct RichTableCell: Equatable, Sendable {
    enum Alignment: Equatable, Sendable { case leading, center, trailing }
    var content: [RichInline]
    var isHeader = false
    var alignment: Alignment = .leading
}

struct RichStyle: OptionSet, Equatable, Sendable {
    let rawValue: Int
    static let bold = RichStyle(rawValue: 1)
    static let italic = RichStyle(rawValue: 2)
    static let strikethrough = RichStyle(rawValue: 4)
    static let code = RichStyle(rawValue: 8)
}

/// Whose profile an `@mention` opens.
enum ProfileRef: Equatable, Hashable, Sendable {
    /// A user of a Rellm server; `host` nil = the server the content is from.
    case rellm(username: String, host: String?)
    /// A user of a Rellm server by their stable ID (a name can change hands; the Accounts panel's "View Profile" uses this).
    /// `accountId`: read it as that signed-in account (one's own profile, which a Limited-visibility account may see only as itself).
    case rellmUser(id: String, host: String, accountId: String? = nil)
    case mastodon(username: String, instance: String)
    case bluesky(handle: String)
}

extension RichBlock {
    /// Mentions with no server (`@user`) mean a user of the server the content came from: say which.
    func resolvingLocalHost(_ host: String) -> RichBlock {
        switch self {
        case .paragraph(let inlines): return .paragraph(inlines.map { $0.resolvingLocalHost(host) })
        case .heading(let level, let inlines): return .heading(level: level, inlines.map { $0.resolvingLocalHost(host) })
        case .quote(let blocks): return .quote(blocks.map { $0.resolvingLocalHost(host) })
        case .list(let ordered, let start, let items): return .list(ordered: ordered, start: start, items: items.map { $0.map { $0.resolvingLocalHost(host) } })
        case .table(let rows):
            return .table(rows: rows.map { $0.map { cell in
                var copy = cell
                copy.content = cell.content.map { $0.resolvingLocalHost(host) }
                return copy
            } })
        case .code, .rule, .image: return self
        }
    }
}

extension RichInline {
    func resolvingLocalHost(_ host: String) -> RichInline {
        switch self {
        case .mention(let label, .rellm(let username, nil)): return .mention(label: label, profile: .rellm(username: username, host: host))
        case .link(let children, let url): return .link(children.map { $0.resolvingLocalHost(host) }, url: url)
        default: return self
        }
    }
}

extension ProfileRef {
    /// A link the text view can carry for this mention (`rellm-profile:` is handled inside the app, never opened).
    static let urlScheme = "rellm-profile"

    var url: URL? {
        var components = URLComponents()
        components.scheme = Self.urlScheme
        components.host = "open"
        switch self {
        case .rellm(let username, let host):
            components.queryItems = [URLQueryItem(name: "kind", value: "rellm"), URLQueryItem(name: "user", value: username)]
                + (host.map { [URLQueryItem(name: "host", value: $0)] } ?? [])
        case .rellmUser(let id, let host, let accountId):
            components.queryItems = [URLQueryItem(name: "kind", value: "rellm-id"), URLQueryItem(name: "user", value: id), URLQueryItem(name: "host", value: host)]
                + (accountId.map { [URLQueryItem(name: "as", value: $0)] } ?? [])
        case .mastodon(let username, let instance):
            components.queryItems = [URLQueryItem(name: "kind", value: "mastodon"), URLQueryItem(name: "user", value: username), URLQueryItem(name: "host", value: instance)]
        case .bluesky(let handle):
            components.queryItems = [URLQueryItem(name: "kind", value: "bluesky"), URLQueryItem(name: "user", value: handle)]
        }
        return components.url
    }

    init?(url: URL) {
        guard url.scheme == Self.urlScheme, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        guard let user = value("user") else { return nil }
        switch value("kind") {
        case "rellm": self = .rellm(username: user, host: value("host"))
        case "rellm-id":
            guard let host = value("host") else { return nil }
            self = .rellmUser(id: user, host: host, accountId: value("as"))
        case "mastodon":
            guard let host = value("host") else { return nil }
            self = .mastodon(username: user, instance: host)
        case "bluesky": self = .bluesky(handle: user)
        default: return nil
        }
    }
}

indirect enum RichInline: Equatable, Sendable {
    case text(String, RichStyle)
    /// A web link; `url` is always http(s) or mailto (anything else is dropped to plain text).
    case link([RichInline], url: String)
    case mention(label: String, profile: ProfileRef)
    case hashtag(String)
    /// A Mastodon custom emoji, `:shortcode:` in the source.
    case emoji(shortcode: String, url: String)
    case image(url: String, alt: String)
    case lineBreak

    /// `inlines` cut at its top-level line breaks (a README's badges, one to a line): each line without the break itself.
    static func lines(_ inlines: [RichInline]) -> [[RichInline]] {
        var result: [[RichInline]] = [[]]
        for inline in inlines {
            if case .lineBreak = inline { result.append([]) } else { result[result.count - 1].append(inline) }
        }
        return result
    }

    static func plainText(_ inlines: [RichInline]) -> String {
        inlines.map { inline -> String in
            switch inline {
            case .text(let text, _): return text
            case .link(let children, _): return plainText(children)
            case .mention(let label, _): return label
            case .hashtag(let tag): return "#\(tag)"
            case .emoji(let shortcode, _): return ":\(shortcode):"
            case .image(_, let alt): return alt
            case .lineBreak: return "\n"
            }
        }.joined()
    }
}

/// Which URLs content may link to. Post text is written by strangers (and federated servers): `javascript:`, `data:`
/// and every other scheme never becomes a link.
enum LinkSafety {
    static func safeURL(_ raw: String, relativeTo base: URL? = nil) -> String? {
        let text = escapingNonASCII(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !text.isEmpty else { return nil }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased() {
            switch scheme {
            case "http", "https": return url.host?.isEmpty == false ? url.absoluteString : nil
            case "mailto": return url.absoluteString
            default: return nil
            }
        }
        // No scheme: a path on the server the content came from.
        if text.hasPrefix("/"), !text.hasPrefix("//"), let base, let url = URL(string: text, relativeTo: base) {
            return url.absoluteString
        }
        return nil
    }

    /// Percent-encodes what a URL may not hold raw -- non-ASCII characters (a badge's emoji), spaces and control characters --
    /// and leaves every existing `%XX` alone. `URL(string:)` does that encoding itself, but when it has to it also re-encodes
    /// the `%` of an escape that is already there (`%20` -> `%2520`), so `shields.io/badge/🙏%20BUY%20ME-...` asked for a
    /// label that literally reads "%20". Everything after the host is ASCII by the time it reaches `URL(string:)`. The scheme
    /// and host are left as typed (up to the first `/`, `?` or `#` after `://`): `URL(string:)` turns a non-ASCII host into its
    /// punycode name (`bücher.de` -> `xn--bcher-kva.de`) but would take escapes in one for the literal name, and an
    /// escape-free host does not trigger the `%` re-encoding in the rest.
    static func escapingNonASCII(_ text: String) -> String {
        var head = ""
        var rest = Substring(text)
        if let authority = text.range(of: "://") {
            let end = text[authority.upperBound...].firstIndex(where: { "/?#".contains($0) }) ?? text.endIndex
            head = String(text[..<end])
            rest = text[end...]
        }
        guard rest.unicodeScalars.contains(where: { !$0.isASCII || $0.value <= 0x20 || $0.value == 0x7F }) else { return text }
        var out = head
        for scalar in rest.unicodeScalars {
            if scalar.isASCII, scalar.value > 0x20, scalar.value != 0x7F {
                out.unicodeScalars.append(scalar)
            } else {
                for byte in String(scalar).utf8 { out += String(format: "%%%02X", byte) }
            }
        }
        return out
    }
}

/// Finds `@mentions` in plain text and says whose profile each one opens -- the same rules as the web app's
/// `markdown.js` (`@server.tld/user`, `@user@server.tld` -> a Rellm user; `@handle.tld` -> Bluesky; `@user` -> a user of
/// the content's own server).
enum MentionParser {
    private static let word = "\\p{L}\\p{N}\\p{M}_"
    private static let pattern = "(^|[^\(word)@./:+-])@([\(word).-]+(?:/[\(word).-]+|@[A-Za-z0-9.-]+)?)"
    private static let regex = try! NSRegularExpression(pattern: pattern)
    private static let dottedHost = try! NSRegularExpression(pattern: "^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$")
    private static let usernameChars = try! NSRegularExpression(pattern: "^[\(word).-]+$")
    private static let localUsernameChars = try! NSRegularExpression(pattern: "^[\(word)-]+$")

    struct Match: Equatable {
        /// Range in the searched text, covering `@` and the mention.
        var range: Range<String.Index>
        var label: String
        var profile: ProfileRef
    }

    static func matches(in text: String) -> [Match] {
        guard text.contains("@") else { return [] }
        var found: [Match] = []
        let whole = NSRange(text.startIndex..., in: text)
        regex.enumerateMatches(in: text, range: whole) { match, _, _ in
            guard let match, let prefix = Range(match.range(at: 1), in: text), let body = Range(match.range(at: 2), in: text) else { return }
            var mention = String(text[body])
            while let last = mention.last, last == "." || last == "-" { mention.removeLast() }
            guard let profile = profile(for: mention) else { return }
            let start = text.index(before: body.lowerBound)  // the "@"
            _ = prefix
            let end = text.index(start, offsetBy: 1 + mention.count)
            found.append(Match(range: start..<end, label: "@" + mention, profile: profile))
        }
        return found
    }

    static func profile(for mention: String) -> ProfileRef? {
        if let at = mention.lastIndex(of: "@") {
            let user = String(mention[..<at])
            let host = String(mention[mention.index(after: at)...])
            if fullMatch(dottedHost, host), fullMatch(usernameChars, user), !user.isEmpty {
                return .rellm(username: user, host: host.lowercased())
            }
            return nil
        }
        if let slash = mention.firstIndex(of: "/") {
            let host = String(mention[..<slash])
            let user = String(mention[mention.index(after: slash)...])
            if fullMatch(dottedHost, host), fullMatch(usernameChars, user), !user.isEmpty {
                return .rellm(username: user, host: host.lowercased())
            }
            return nil
        }
        if fullMatch(dottedHost, mention) { return .bluesky(handle: mention.lowercased()) }
        if fullMatch(localUsernameChars, mention) { return .rellm(username: mention, host: nil) }
        return nil
    }

    private static func fullMatch(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

/// Turns what looks like a bare web address, a mention or a `:shortcode:` in already-parsed text into links, mentions
/// and emoji. Applied only to plain (unstyled-as-code, not inside a link) text.
enum Linkifier {
    private static let url = try! NSRegularExpression(pattern: "https?://[^\\s<>\"]+")

    /// `emoji`: shortcode -> image URL, for sources that have custom emoji.
    static func apply(to text: String, style: RichStyle, emoji: [String: String] = [:], detectMentions: Bool = true) -> [RichInline] {
        guard !style.contains(.code) else { return [.text(text, style)] }
        // Collect every special range, then emit the text between them.
        struct Piece { var range: Range<String.Index>; var inline: RichInline }
        var pieces: [Piece] = []

        let whole = NSRange(text.startIndex..., in: text)
        url.enumerateMatches(in: text, range: whole) { match, _, _ in
            guard let match, let range = Range(match.range, in: text) else { return }
            let trimmed = trimTrailingPunctuation(String(text[range]))
            guard let safe = LinkSafety.safeURL(trimmed) else { return }
            let end = text.index(range.lowerBound, offsetBy: trimmed.count)
            pieces.append(Piece(range: range.lowerBound..<end, inline: .link([.text(trimmed, style)], url: safe)))
        }
        if !emoji.isEmpty {
            var index = text.startIndex
            while let open = text[index...].firstIndex(of: ":") {
                let afterOpen = text.index(after: open)
                guard afterOpen < text.endIndex, let close = text[afterOpen...].firstIndex(of: ":") else { break }
                let name = String(text[afterOpen..<close])
                if !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }), let image = emoji[name] {
                    let end = text.index(after: close)
                    pieces.append(Piece(range: open..<end, inline: .emoji(shortcode: name, url: image)))
                    index = end
                } else {
                    index = close  // the closing colon may open the next shortcode
                }
            }
        }
        if detectMentions {
            for mention in MentionParser.matches(in: text) {
                pieces.append(Piece(range: mention.range, inline: .mention(label: mention.label, profile: mention.profile)))
            }
        }
        // Earliest first; drop any piece overlapping an earlier one (a URL containing `@`, say).
        pieces.sort { $0.range.lowerBound < $1.range.lowerBound }
        var result: [RichInline] = []
        var cursor = text.startIndex
        for piece in pieces where piece.range.lowerBound >= cursor {
            if piece.range.lowerBound > cursor { result.append(.text(String(text[cursor..<piece.range.lowerBound]), style)) }
            result.append(piece.inline)
            cursor = piece.range.upperBound
        }
        if cursor < text.endIndex { result.append(.text(String(text[cursor...]), style)) }
        return result
    }

    /// `https://example.com/a).` -> `https://example.com/a` (a `)` stays when the address opened a `(`).
    static func trimTrailingPunctuation(_ address: String) -> String {
        var text = address
        while let last = text.last {
            if ".,;:!?'\"*_~".contains(last) {
                text.removeLast()
            } else if last == ")" {
                let opens = text.filter { $0 == "(" }.count
                let closes = text.filter { $0 == ")" }.count
                if closes > opens { text.removeLast() } else { break }
            } else {
                break
            }
        }
        return text
    }
}

extension Array where Element == RichBlock {
    /// The blocks with every image (and custom emoji) replaced by its alt text: for text the server wrote about itself, shown to someone
    /// who may not have signed in or approved it, where fetching an image would tell a host the server chose that they looked.
    var withoutImages: [RichBlock] {
        compactMap { block in
            switch block {
            case .image(_, let alt):
                return alt.isEmpty ? nil : .paragraph([.text(alt, RichStyle())])
            case .paragraph(let inlines): return .paragraph(RichInline.withoutImages(inlines))
            case .heading(let level, let inlines): return .heading(level: level, RichInline.withoutImages(inlines))
            case .quote(let blocks): return .quote(blocks.withoutImages)
            case .list(let ordered, let start, let items): return .list(ordered: ordered, start: start, items: items.map { $0.withoutImages })
            case .table(let rows):
                return .table(rows: rows.map { row in row.map { cell in var cell = cell; cell.content = RichInline.withoutImages(cell.content); return cell } })
            case .code, .rule: return block
            }
        }
    }
}

extension RichInline {
    static func withoutImages(_ inlines: [RichInline]) -> [RichInline] {
        inlines.map { inline in
            switch inline {
            case .image(_, let alt): return .text(alt, RichStyle())
            case .emoji(let shortcode, _): return .text(":\(shortcode):", RichStyle())
            case .link(let content, let url): return .link(withoutImages(content), url: url)
            default: return inline
            }
        }
    }
}
