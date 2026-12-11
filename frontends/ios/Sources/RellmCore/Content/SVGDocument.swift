import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// An SVG file read into a tree of elements, for the subset the app draws (the badges and small logos posts embed:
/// `<rect>`, `<path>`, `<circle>`, `<text>`, `<image>`, gradients, clip paths). Foundation-only so the reading is testable on
/// Linux; `SVGImageRenderer` (app) draws it.
public struct SVGElement: Equatable, Sendable {
    public var name: String
    /// Attributes, with the declarations of a `style="..."` attribute folded in (they win, as in CSS).
    public var attributes: [String: String]
    public var children: [SVGElement]
    /// The element's own character data (`<text>`).
    public var text: String

    public init(name: String, attributes: [String: String] = [:], children: [SVGElement] = [], text: String = "") {
        self.name = name
        self.attributes = attributes
        self.children = children
        self.text = text
    }

    public subscript(_ attribute: String) -> String? { attributes[attribute] }

    /// Every element in the tree below this one that has an `id`, by id (gradients and clip paths are looked up by it).
    public func elementsByID() -> [String: SVGElement] {
        var result: [String: SVGElement] = [:]
        func visit(_ element: SVGElement) {
            if let id = element["id"] { result[id] = element }
            element.children.forEach(visit)
        }
        visit(self)
        return result
    }
}

public enum SVGDocument {
    /// What a document may cost before it is refused: size, number of elements, depth and text -- an SVG comes from anyone who
    /// can write a post, and small output dimensions say nothing about how much work its tree and paths are.
    public static let maxBytes = 512 * 1024
    public static let maxElements = 4000
    public static let maxDepth = 32
    public static let maxPathBytes = 64 * 1024
    public static let maxTextBytes = 2048

    /// The root `<svg>` element of `data`, or nil if it isn't SVG (or is too big or too deep to bother with).
    public static func parse(_ data: Data) -> SVGElement? {
        guard data.count <= maxBytes else { return nil }
        let delegate = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), !delegate.tooBig, let root = delegate.root, root.name == "svg" else { return nil }
        return root
    }

    /// Whether `data` looks like an SVG document (for a server that sends it as the wrong type).
    public static func looksLikeSVG(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(1024), as: UTF8.self).lowercased()
        return head.contains("<svg")
    }

    // MARK: Values

    /// A length like `14`, `14px`, `110%` (of `reference`) as a number; nil if it isn't one.
    public static func length(_ string: String?, reference: Double = 0) -> Double? {
        guard var text = string?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        var percent = false
        for suffix in ["px", "pt", "%"] where text.hasSuffix(suffix) {
            text.removeLast(suffix.count)
            percent = suffix == "%"
            break
        }
        guard let value = Double(text) else { return nil }
        return percent ? value / 100 * reference : value
    }

    /// The numbers in a list like `0 0 104 20` or `1,2`.
    public static func numbers(_ string: String?) -> [Double] {
        guard let string else { return [] }
        return string.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\n" || $0 == "\t" }).compactMap { Double($0) }
    }

    public struct Color: Equatable, Sendable {
        public var red: Double
        public var green: Double
        public var blue: Double
        public var alpha: Double = 1
    }

    /// A paint: `none`, a color (`#rgb`, `#rrggbb`, `rgb(...)`, a few names), or a reference `url(#id)`.
    public enum Paint: Equatable, Sendable {
        case none
        case color(Color)
        case reference(String)
    }

    public static func paint(_ string: String?) -> Paint? {
        guard let original = string?.trimmingCharacters(in: .whitespaces), !original.isEmpty else { return nil }
        let text = original.lowercased()
        if text == "none" || text == "transparent" { return Paint.none }
        if text.hasPrefix("url(") {
            // (The id keeps its own spelling: ids are case-sensitive, and `elementsByID()` has them as written.)
            guard let open = original.firstIndex(of: "#"), let close = original.firstIndex(of: ")"), open < close else { return Paint.none }
            return .reference(String(original[original.index(after: open)..<close]).trimmingCharacters(in: CharacterSet(charactersIn: "'\" ")))
        }
        return color(text).map { .color($0) }
    }

    public static func color(_ string: String) -> Color? {
        let text = string.trimmingCharacters(in: .whitespaces).lowercased()
        if text.hasPrefix("#") {
            var hex = String(text.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
            return Color(
                red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
        }
        if text.hasPrefix("rgb") {
            guard let open = text.firstIndex(of: "("), let close = text.firstIndex(of: ")"), open < close else { return nil }
            let parts = text[text.index(after: open)..<close].split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" })
            let values = parts.compactMap { part -> Double? in
                part.hasSuffix("%") ? Double(part.dropLast()).map { $0 * 2.55 } : Double(part)
            }
            guard values.count >= 3 else { return nil }
            return Color(red: values[0] / 255, green: values[1] / 255, blue: values[2] / 255, alpha: values.count > 3 ? values[3] : 1)
        }
        switch text {
        case "black": return Color(red: 0, green: 0, blue: 0)
        case "white": return Color(red: 1, green: 1, blue: 1)
        case "red": return Color(red: 1, green: 0, blue: 0)
        case "green": return Color(red: 0, green: 0.5, blue: 0)
        case "blue": return Color(red: 0, green: 0, blue: 1)
        case "yellow": return Color(red: 1, green: 1, blue: 0)
        case "orange": return Color(red: 1, green: 0.647, blue: 0)
        case "gray", "grey": return Color(red: 0.5, green: 0.5, blue: 0.5)
        case "lightgray", "lightgrey": return Color(red: 0.827, green: 0.827, blue: 0.827)
        case "darkgray", "darkgrey": return Color(red: 0.663, green: 0.663, blue: 0.663)
        case "currentcolor": return Color(red: 0, green: 0, blue: 0)
        default: return nil
        }
    }

    /// A `transform` attribute as one matrix `[a, b, c, d, e, f]` (`translate`, `scale`, `rotate`, `matrix`, in order).
    public static func transform(_ string: String?) -> [Double] {
        var result: [Double] = [1, 0, 0, 1, 0, 0]
        guard let string else { return result }
        var rest = Substring(string)
        while let open = rest.firstIndex(of: "("), let close = rest[open...].firstIndex(of: ")") {
            let name = rest[rest.startIndex..<open].trimmingCharacters(in: CharacterSet(charactersIn: " ,\n\t"))
            let values = numbers(String(rest[rest.index(after: open)..<close]))
            var next: [Double]?
            switch name {
            case "translate": next = [1, 0, 0, 1, values.first ?? 0, values.count > 1 ? values[1] : 0]
            case "scale":
                let sx = values.first ?? 1
                next = [sx, 0, 0, values.count > 1 ? values[1] : sx, 0, 0]
            case "rotate":
                let angle = (values.first ?? 0) * .pi / 180
                let (c, s) = (cos(angle), sin(angle))
                var m: [Double] = [c, s, -s, c, 0, 0]
                if values.count == 3 {
                    // Rotation about a point: translate there, rotate, translate back.
                    let (cx, cy) = (values[1], values[2])
                    m = multiply([1, 0, 0, 1, cx, cy], multiply(m, [1, 0, 0, 1, -cx, -cy]))
                }
                next = m
            case "matrix": if values.count == 6 { next = values }
            default: break
            }
            if let next { result = multiply(result, next) }
            rest = rest[rest.index(after: close)...]
        }
        return result
    }

    /// `a` then `b` applied to a point (the matrix product `a * b`).
    public static func multiply(_ a: [Double], _ b: [Double]) -> [Double] {
        [
            a[0] * b[0] + a[2] * b[1], a[1] * b[0] + a[3] * b[1],
            a[0] * b[2] + a[2] * b[3], a[1] * b[2] + a[3] * b[3],
            a[0] * b[4] + a[2] * b[5] + a[4], a[1] * b[4] + a[3] * b[5] + a[5],
        ]
    }

    /// The bytes of a `data:` URI (base64 or percent-encoded) and its media type.
    public static func dataURI(_ uri: String) -> (mediaType: String, data: Data)? {
        guard uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ",") else { return nil }
        let header = uri[uri.index(uri.startIndex, offsetBy: 5)..<comma]
        let payload = String(uri[uri.index(after: comma)...])
        let parts = header.split(separator: ";").map(String.init)
        let mediaType = parts.first ?? "text/plain"
        if parts.contains("base64") {
            guard let data = Data(base64Encoded: payload.filter { !$0.isWhitespace }, options: .ignoreUnknownCharacters) else { return nil }
            return (mediaType, data)
        }
        guard let decoded = payload.removingPercentEncoding else { return nil }
        return (mediaType, Data(decoded.utf8))
    }

    // MARK: Reading

    private final class Builder: NSObject, XMLParserDelegate {
        var root: SVGElement?
        var tooBig = false
        private var stack: [SVGElement] = []
        private var elements = 0

        func parser(
            _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
            attributes attributeDict: [String: String]
        ) {
            elements += 1
            if elements > SVGDocument.maxElements || stack.count >= SVGDocument.maxDepth {
                tooBig = true
                parser.abortParsing()
                return
            }
            var attributes = attributeDict
            if let style = attributes["style"] {
                for declaration in style.split(separator: ";") {
                    let pair = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    if pair.count == 2 { attributes[pair[0]] = pair[1] }
                }
            }
            // (A polygon's `points` are geometry as much as a path's `d`.)
            if let path = attributes["d"], path.utf8.count > SVGDocument.maxPathBytes {
                tooBig = true
                parser.abortParsing()
                return
            }
            if let points = attributes["points"], points.utf8.count > SVGDocument.maxPathBytes {
                tooBig = true
                parser.abortParsing()
                return
            }
            // (`xlink:href` and `href` are the same thing.)
            if attributes["href"] == nil, let link = attributes["xlink:href"] { attributes["href"] = link }
            stack.append(SVGElement(name: elementName.split(separator: ":").last.map(String.init) ?? elementName, attributes: attributes))
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            // (Only `<text>` has text of its own that is drawn; a long run anywhere else is dropped, not kept.)
            // A chunk is cut to what is left of the allowance, so one big callback can't carry a label past it.
            guard !stack.isEmpty else { return }
            let room = SVGDocument.maxTextBytes - stack[stack.count - 1].text.utf8.count
            guard room > 0 else { return }
            stack[stack.count - 1].text += string.utf8.count <= room ? string : String(decoding: string.utf8.prefix(room), as: UTF8.self)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            guard let finished = stack.popLast() else { return }
            if stack.isEmpty { root = finished } else { stack[stack.count - 1].children.append(finished) }
        }
    }
}
