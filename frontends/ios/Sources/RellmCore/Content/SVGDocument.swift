import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// What has to be known and changed about an SVG file before SwiftDraw draws it (`SVGImageRenderer`, app): a post's SVG comes
/// from anyone, so its cost is bounded here, and what SwiftDraw can't read or shouldn't be given is replaced. Foundation-only,
/// so it is testable on Linux.
public enum SVGDocument {
    /// What a document may cost before it is refused: size, number of elements, depth and text. (Small output dimensions say
    /// nothing about how much work its tree and paths are.)
    public static let maxBytes = 512 * 1024
    public static let maxElements = 4000
    public static let maxDepth = 32
    public static let maxPathBytes = 64 * 1024
    public static let maxTextBytes = 16 * 1024
    /// Images inside the document past this many are left out.
    public static let maxEmbeddedImages = 16
    /// Past this many filtered elements, or filter steps, none is applied: each costs bitmaps of its own.
    public static let maxFilters = 8
    public static let maxFilterSteps = 32

    public struct Prepared: Equatable, Sendable {
        /// The document to draw.
        public var data: Data
        /// Whether its `<filter>`s may be applied; else what they are on is drawn without them.
        public var appliesFilters: Bool
    }

    /// `data` made ready to draw, or nil if it isn't SVG (or costs too much to bother with).
    /// - Parameter embedded: what to draw for an image inside the document (a badge's logo), given its media type and bytes:
    ///   a PNG, JPEG, WebP or AVIF, or nil to leave it out.
    public static func prepare(
        _ data: Data, embedded: (_ mediaType: String, _ data: Data) -> (mediaType: String, data: Data)?
    ) -> Prepared? {
        guard data.count <= maxBytes, let document = Rewriter.rewrite(data, embedded: embedded) else { return nil }
        return Prepared(data: Data(document.output.utf8), appliesFilters: document.appliesFilters)
    }

    /// Whether `data` looks like an SVG document (for a server that sends it as the wrong type).
    public static func looksLikeSVG(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(1024), as: UTF8.self).lowercased()
        return head.contains("<svg")
    }

    /// The bytes of a `data:` URI (base64 or percent-encoded) and its media type.
    public static func dataURI(_ uri: String) -> (mediaType: String, data: Data)? {
        guard uri.lowercased().hasPrefix("data:"), let comma = uri.firstIndex(of: ",") else { return nil }
        let header = uri[uri.index(uri.startIndex, offsetBy: 5)..<comma]
        let payload = String(uri[uri.index(after: comma)...])
        let parts = header.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let mediaType = parts.first ?? "text/plain"
        if parts.contains("base64") {
            let encoded = (payload.removingPercentEncoding ?? payload).filter { !$0.isWhitespace }
            guard let data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters) else { return nil }
            return (mediaType, data)
        }
        guard let decoded = payload.removingPercentEncoding else { return nil }
        return (mediaType, Data(decoded.utf8))
    }

    /// One pass over the document that checks it against the limits and writes it out again. What is drawn is what was
    /// written here, never the file's own text, so nothing can be spelled (character references, entities) so that it is
    /// missed here and read there.
    private final class Rewriter: NSObject, XMLParserDelegate {
        private(set) var output = ""
        private let embedded: (_ mediaType: String, _ data: Data) -> (mediaType: String, data: Data)?
        private var root: String?
        private var isRefused = false
        private var elements = 0
        private var depth = 0
        private var contentBytes = 0
        private var textBytes = 0
        private var textDepth = 0
        private var styleDepth = 0
        private var style = ""
        private var images = 0
        private var filters = 0
        private var filterSteps = 0
        private var drawsThingsAgain = false
        private var hasCostlyStep = false

        private init(embedded: @escaping (_ mediaType: String, _ data: Data) -> (mediaType: String, data: Data)?) {
            self.embedded = embedded
        }

        static func rewrite(
            _ data: Data, embedded: (_ mediaType: String, _ data: Data) -> (mediaType: String, data: Data)?
        ) -> (output: String, appliesFilters: Bool)? {
            withoutActuallyEscaping(embedded) { embedded in
                let rewriter = Rewriter(embedded: embedded)
                let parser = XMLParser(data: data)
                parser.delegate = rewriter
                parser.shouldResolveExternalEntities = false
                guard parser.parse(), !rewriter.isRefused, rewriter.root == "svg" else { return nil }
                return (rewriter.output, rewriter.appliesFilters)
            }
        }

        /// (A filter on something drawn many times over, or set from a style sheet, can't be counted.)
        private var appliesFilters: Bool {
            filters <= maxFilters && filterSteps <= maxFilterSteps && !drawsThingsAgain && !hasCostlyStep && !Self.maySetFilter(style)
        }

        /// Whether CSS may set a filter: it names one, or has a comment or an escape that could be splitting the word.
        private static func maySetFilter(_ css: String) -> Bool {
            css.range(of: "filter", options: .caseInsensitive) != nil || css.contains("/*") || css.contains("\\")
        }

        private static func escaped(_ value: String) -> String {
            var result = ""
            for character in value.unicodeScalars {
                switch character {
                case "&": result += "&amp;"
                case "<": result += "&lt;"
                case ">": result += "&gt;"
                case "\"": result += "&quot;"
                // (As they are, an attribute's would be read back as spaces.)
                case "\n", "\r", "\t": result += "&#\(character.value);"
                default: result.unicodeScalars.append(character)
                }
            }
            return result
        }

        /// What to write for an address: an image inside the document is replaced or left out. (SwiftDraw reads a `data:`
        /// wherever it is in the address, so one that only contains it is left out too.)
        private func address(_ value: String) -> String {
            guard value.filter({ !$0.isWhitespace }).lowercased().contains("data:") else { return value }
            images += 1
            guard images <= maxEmbeddedImages, let image = dataURI(value.trimmingCharacters(in: .whitespacesAndNewlines)),
                let drawn = embedded(image.mediaType, image.data)
            else { return "" }
            return "data:\(drawn.mediaType);base64,\(drawn.data.base64EncodedString())"
        }

        /// (Entities can unpack to far more than the file's own size.)
        private func isWithinSize(adding bytes: Int) -> Bool {
            contentBytes += bytes
            return contentBytes <= maxBytes
        }

        private static func localName(_ name: String) -> String { name.split(separator: ":").last.map(String.init) ?? name }

        func parser(
            _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
            attributes: [String: String]
        ) {
            let name = Self.localName(elementName)
            if root == nil { root = name }
            elements += 1
            depth += 1
            // (A polygon's `points` are geometry as much as a path's `d`.)
            let geometry = max(attributes["d"]?.utf8.count ?? 0, attributes["points"]?.utf8.count ?? 0)
            if elements > maxElements || depth > maxDepth || geometry > maxPathBytes { return refuse(parser) }
            if name == "text" || textDepth > 0 { textDepth += 1 }
            if name == "style" || styleDepth > 0 { styleDepth += 1 }
            if attributes["filter"] != nil || attributes["style"].map(Self.maySetFilter) == true { filters += 1 }
            switch name {
            case "use", "pattern", "marker", "mask", "feImage": drawsThingsAgain = true
            case "feTurbulence", "feConvolveMatrix": hasCostlyStep = true
            default: break
            }
            if name.hasPrefix("fe") { filterSteps += 1 }
            guard isWithinSize(adding: attributes.reduce(0) { $0 + $1.key.utf8.count + $1.value.utf8.count }) else { return refuse(parser) }
            output += "<\(elementName)"
            for (key, value) in attributes.sorted(by: { $0.key < $1.key }) {
                output += " \(key)=\"\(Self.escaped(Self.localName(key) == "href" ? address(value) : value))\""
            }
            output += ">"
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            output += "</\(elementName)>"
            depth -= 1
            if textDepth > 0 { textDepth -= 1 }
            if styleDepth > 0 { styleDepth -= 1 }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard isWithinSize(adding: string.utf8.count) else { return refuse(parser) }
            if styleDepth > 0 {
                style += string
                // No at-rule is kept. The only one SwiftDraw reads is `@font-face`, and fonts inside the document aren't
                // loaded, since a small compressed one can unpack to any size: the text is drawn in the next family it names.
                output += Self.escaped(string.replacingOccurrences(of: "@", with: "@ignored-"))
            } else {
                output += Self.escaped(string)
            }
            guard textDepth > 0 else { return }
            textBytes += string.utf8.count
            if textBytes > maxTextBytes { refuse(parser) }
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self))
        }

        private func refuse(_ parser: XMLParser) {
            isRefused = true
            parser.abortParsing()
        }
    }
}
