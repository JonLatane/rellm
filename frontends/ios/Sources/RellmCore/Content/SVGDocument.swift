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
        guard data.count <= maxBytes, let source = String(data: data, encoding: .utf8), let survey = Survey.of(data) else { return nil }
        // (An address made of entities would get past `replacingImages`.)
        if survey.hasEmbeddedImages, source.range(of: "<!ENTITY", options: .caseInsensitive) != nil { return nil }
        // Fonts inside the document aren't loaded, since a small compressed one can unpack to any size: the text is drawn in
        // the next family it names.
        let text = replacingImages(in: source, embedded: embedded)
            .replacingOccurrences(of: "@font-face", with: "@ignored-font-face", options: .caseInsensitive)
        return Prepared(data: Data(text.utf8), appliesFilters: survey.appliesFilters)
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

    /// A `data:` address of an image (`href` or `xlink:href`), in either kind of quotes.
    private static let embeddedImage = try! NSRegularExpression(
        pattern: #"href\s*+=\s*+(?:"(\s*+data:[^"]*+)"|'(\s*+data:[^']*+)')"#, options: .caseInsensitive)

    private static func replacingImages(
        in source: String, embedded: (_ mediaType: String, _ data: Data) -> (mediaType: String, data: Data)?
    ) -> String {
        let whole = source as NSString
        var result = ""
        var end = 0
        var count = 0
        for match in embeddedImage.matches(in: source, range: NSRange(location: 0, length: whole.length)) {
            result += whole.substring(with: NSRange(location: end, length: match.range.location - end))
            end = match.range.location + match.range.length
            count += 1
            let value = match.range(at: match.range(at: 1).location != NSNotFound ? 1 : 2)
            let address = unescaped(whole.substring(with: value)).trimmingCharacters(in: .whitespacesAndNewlines)
            if count <= maxEmbeddedImages, let image = dataURI(address), let drawn = embedded(image.mediaType, image.data) {
                result += "href=\"data:\(drawn.mediaType);base64,\(drawn.data.base64EncodedString())\""
            } else {
                result += "href=\"\""
            }
        }
        return result + whole.substring(from: end)
    }

    /// An attribute's value with XML's own entities read (an address percent-encoded by hand often has quotes as `&quot;`).
    private static func unescaped(_ value: String) -> String {
        guard value.contains("&") else { return value }
        return [("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&#34;", "\""), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")]
            .reduce(value) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    /// One pass over the document: is it SVG within the limits, and what does it use?
    private final class Survey: NSObject, XMLParserDelegate {
        private(set) var hasEmbeddedImages = false
        private var root: String?
        private var isRefused = false
        private var elements = 0
        private var depth = 0
        private var textBytes = 0
        private var textDepth = 0
        private var styleDepth = 0
        private var style = ""
        private var filters = 0
        private var filterSteps = 0
        private var drawsThingsAgain = false
        private var hasCostlyStep = false

        static func of(_ data: Data) -> Survey? {
            let survey = Survey()
            let parser = XMLParser(data: data)
            parser.delegate = survey
            parser.shouldResolveExternalEntities = false
            guard parser.parse(), !survey.isRefused, survey.root == "svg" else { return nil }
            return survey
        }

        /// (A filter on something drawn many times over, or set from a style sheet, can't be counted.)
        var appliesFilters: Bool {
            filters <= maxFilters && filterSteps <= maxFilterSteps && !drawsThingsAgain && !hasCostlyStep
                && style.range(of: "filter", options: .caseInsensitive) == nil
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
            if attributes["filter"] != nil || attributes["style"]?.lowercased().contains("filter") == true { filters += 1 }
            switch name {
            case "use", "pattern", "marker", "mask", "feImage": drawsThingsAgain = true
            case "feTurbulence", "feConvolveMatrix": hasCostlyStep = true
            default: break
            }
            if name.hasPrefix("fe") { filterSteps += 1 }
            if let address = attributes["href"] ?? attributes["xlink:href"],
                address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("data:")
            {
                hasEmbeddedImages = true
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            depth -= 1
            if textDepth > 0 { textDepth -= 1 }
            if styleDepth > 0 { styleDepth -= 1 }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if styleDepth > 0 { style += string }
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
