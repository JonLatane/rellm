import UIKit

/// Draws the SVG a post embeds -- the badges of shields.io and the like, small logos -- into a `UIImage` with Core Graphics, since
/// UIKit has no SVG reader of its own. It reads the subset those use: rectangles (rounded), circles, paths, text (placed and
/// stretched to the `textLength` the file asks for, so a badge keeps its layout whichever font draws it), embedded `data:` images
/// (a badge's logo), linear gradients, clip paths, transforms, opacity. Anything else is left out rather than failing the image.
enum SVGImageRenderer {
    /// A picture of `data`, at its own size in points (drawn at `scale` times that), or nil if it is not a drawable SVG.
    static func image(from data: Data, scale: CGFloat = 3, depth: Int = 0) -> UIImage? {
        guard let root = SVGDocument.parse(data) else { return nil }
        let viewBox = SVGDocument.numbers(root["viewBox"])
        var width = SVGDocument.length(root["width"])
        var height = SVGDocument.length(root["height"])
        if viewBox.count == 4 {
            if width == nil && height == nil { (width, height) = (viewBox[2], viewBox[3]) }
            else if width == nil, let h = height, viewBox[3] > 0 { width = h * viewBox[2] / viewBox[3] }
            else if height == nil, let w = width, viewBox[2] > 0 { height = w * viewBox[3] / viewBox[2] }
        }
        guard let width, let height, width > 0, height > 0, width <= 4000, height <= 4000 else { return nil }

        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        // The bitmap is at most `maxPixels` big whatever the file says (4000 x 4000 points at 3x would be ~550 MiB): the
        // scale comes down to fit, and a picture too big even at 1x is not drawn.
        let maxPixels: CGFloat = 4_000_000
        let fitted = min(scale, (maxPixels / (width * height)).squareRoot())
        guard fitted >= 0.25 else { return nil }
        format.scale = fitted
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            let cg = context.cgContext
            var drawing = Drawing(context: cg, definitions: root.elementsByID(), depth: depth)
            if viewBox.count == 4, viewBox[2] > 0, viewBox[3] > 0 {
                // The viewBox is fitted into the image, centered (`preserveAspectRatio`'s default, "xMidYMid meet").
                let fit = min(width / viewBox[2], height / viewBox[3])
                cg.translateBy(x: (width - viewBox[2] * fit) / 2 - viewBox[0] * fit, y: (height - viewBox[3] * fit) / 2 - viewBox[1] * fit)
                cg.scaleBy(x: fit, y: fit)
            }
            drawing.draw(children: root.children, style: Style(root))
        }
    }

    /// The presentation attributes that are inherited down the tree.
    private struct Style {
        var fill: SVGDocument.Paint? = nil
        var fillOpacity = 1.0
        var stroke: SVGDocument.Paint? = nil
        var strokeWidth = 1.0
        var opacity = 1.0
        var fontSize = 16.0
        var fontFamily = ""
        var bold = false
        var anchor = "start"
        var evenOdd = false

        init() {}

        init(_ element: SVGElement) { self = Style().applying(element) }

        /// This style with `element`'s own attributes on top (opacity multiplies down the tree; the rest replace).
        func applying(_ element: SVGElement) -> Style {
            var next = self
            if let fill = SVGDocument.paint(element["fill"]) { next.fill = fill }
            if let value = element["fill-opacity"].flatMap(Double.init) { next.fillOpacity = value }
            if let stroke = SVGDocument.paint(element["stroke"]) { next.stroke = stroke }
            if let value = SVGDocument.length(element["stroke-width"]) { next.strokeWidth = value }
            if let value = element["opacity"].flatMap(Double.init) { next.opacity *= value }
            if let value = SVGDocument.length(element["font-size"]) { next.fontSize = value }
            if let value = element["font-family"] { next.fontFamily = value }
            if let weight = element["font-weight"] { next.bold = weight == "bold" || (Int(weight) ?? 400) >= 600 }
            if let anchor = element["text-anchor"] { next.anchor = anchor }
            if let rule = element["fill-rule"] { next.evenOdd = rule == "evenodd" }
            return next
        }
    }

    private struct Drawing {
        let context: CGContext
        let definitions: [String: SVGElement]
        let depth: Int

        mutating func draw(children: [SVGElement], style: Style) {
            for child in children { draw(child, style: style) }
        }

        mutating func draw(_ element: SVGElement, style inherited: Style) {
            switch element.name {
            case "defs", "title", "desc", "linearGradient", "radialGradient", "clipPath", "mask", "style", "metadata", "symbol":
                return
            default: break
            }
            if element["display"] == "none" || element["visibility"] == "hidden" { return }
            let style = inherited.applying(element)
            context.saveGState()
            defer { context.restoreGState() }
            let matrix = SVGDocument.transform(element["transform"])
            context.concatenate(CGAffineTransform(a: matrix[0], b: matrix[1], c: matrix[2], d: matrix[3], tx: matrix[4], ty: matrix[5]))
            if case .reference(let id)? = SVGDocument.paint(element["clip-path"]), let clip = definitions[id] {
                clipTo(clip)
            }

            switch element.name {
            case "g", "a", "svg":
                draw(children: element.children, style: style)
            case "rect":
                let x = SVGDocument.length(element["x"]) ?? 0, y = SVGDocument.length(element["y"]) ?? 0
                guard let w = SVGDocument.length(element["width"]), let h = SVGDocument.length(element["height"]), w > 0, h > 0 else { return }
                paint(rectPath(element, x: x, y: y, width: w, height: h), style: style)
            case "circle":
                let cx = SVGDocument.length(element["cx"]) ?? 0, cy = SVGDocument.length(element["cy"]) ?? 0
                guard let r = SVGDocument.length(element["r"]), r > 0 else { return }
                paint(CGPath(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r), transform: nil), style: style)
            case "ellipse":
                let cx = SVGDocument.length(element["cx"]) ?? 0, cy = SVGDocument.length(element["cy"]) ?? 0
                guard let rx = SVGDocument.length(element["rx"]), let ry = SVGDocument.length(element["ry"]), rx > 0, ry > 0 else { return }
                paint(CGPath(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: 2 * rx, height: 2 * ry), transform: nil), style: style)
            case "path":
                guard let data = element["d"], let path = Self.path(from: data) else { return }
                paint(path, style: style)
            case "polygon", "polyline":
                let points = SVGDocument.numbers(element["points"])
                guard points.count >= 4 else { return }
                let path = CGMutablePath()
                path.move(to: CGPoint(x: points[0], y: points[1]))
                var index = 2
                while index + 1 < points.count {
                    path.addLine(to: CGPoint(x: points[index], y: points[index + 1]))
                    index += 2
                }
                if element.name == "polygon" { path.closeSubpath() }
                paint(path, style: style)
            case "text":
                drawText(element, style: style)
            case "image":
                drawImage(element)
            default:
                break
            }
        }

        // MARK: Shapes

        private func rectPath(_ element: SVGElement, x: Double, y: Double, width: Double, height: Double) -> CGPath {
            var rx = SVGDocument.length(element["rx"]), ry = SVGDocument.length(element["ry"])
            if rx == nil { rx = ry }
            if ry == nil { ry = rx }
            let rect = CGRect(x: x, y: y, width: width, height: height)
            guard let rx, let ry, rx > 0 || ry > 0 else { return CGPath(rect: rect, transform: nil) }
            return CGPath(roundedRect: rect, cornerWidth: min(rx, width / 2), cornerHeight: min(ry, height / 2), transform: nil)
        }

        /// A path from SVG path data, in this context's coordinates (the y axis already points down).
        static func path(from data: String) -> CGPath? {
            guard let commands = SVGPath.parse(data) else { return nil }
            let path = CGMutablePath()
            for command in commands {
                switch command {
                case .move(let x, let y): path.move(to: CGPoint(x: x, y: y))
                case .line(let x, let y): path.addLine(to: CGPoint(x: x, y: y))
                case .curve(let x1, let y1, let x2, let y2, let x, let y):
                    path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
                case .close: path.closeSubpath()
                }
            }
            return path
        }

        /// Restricts drawing to the shapes of a `<clipPath>` (rectangles, circles, paths).
        private func clipTo(_ clipPath: SVGElement) {
            let combined = CGMutablePath()
            for shape in clipPath.children {
                switch shape.name {
                case "rect":
                    guard let w = SVGDocument.length(shape["width"]), let h = SVGDocument.length(shape["height"]) else { continue }
                    combined.addPath(rectPath(shape, x: SVGDocument.length(shape["x"]) ?? 0, y: SVGDocument.length(shape["y"]) ?? 0, width: w, height: h))
                case "circle":
                    guard let r = SVGDocument.length(shape["r"]) else { continue }
                    let cx = SVGDocument.length(shape["cx"]) ?? 0, cy = SVGDocument.length(shape["cy"]) ?? 0
                    combined.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
                case "path":
                    if let data = shape["d"], let path = Self.path(from: data) { combined.addPath(path) }
                default: continue
                }
            }
            context.addPath(combined)
            context.clip()
        }

        // MARK: Painting

        private func paint(_ path: CGPath, style: Style) {
            let fill = style.fill ?? .color(SVGDocument.Color(red: 0, green: 0, blue: 0))
            switch fill {
            case .none: break
            case .color(let color):
                context.setFillColor(cgColor(color, opacity: style.fillOpacity * style.opacity))
                context.addPath(path)
                context.fillPath(using: style.evenOdd ? .evenOdd : .winding)
            case .reference(let id):
                if let gradient = definitions[id] { fillGradient(gradient, path: path, opacity: style.fillOpacity * style.opacity, evenOdd: style.evenOdd) }
            }
            if case .color(let color)? = style.stroke, style.strokeWidth > 0 {
                context.setStrokeColor(cgColor(color, opacity: style.opacity))
                context.setLineWidth(style.strokeWidth)
                context.addPath(path)
                context.strokePath()
            }
        }

        private func cgColor(_ color: SVGDocument.Color, opacity: Double) -> CGColor {
            CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha * opacity)
        }

        /// A linear gradient across the shape's bounding box (the default `objectBoundingBox` units), along the gradient's vector.
        private func fillGradient(_ gradient: SVGElement, path: CGPath, opacity: Double, evenOdd: Bool) {
            guard gradient.name == "linearGradient" else { return }
            let stops = gradient.children.filter { $0.name == "stop" }.compactMap { stop -> (offset: Double, color: CGColor)? in
                let offset = SVGDocument.length(stop["offset"], reference: 1) ?? 0
                let color = SVGDocument.color(stop["stop-color"] ?? "#000000") ?? SVGDocument.Color(red: 0, green: 0, blue: 0)
                let alpha = Double(stop["stop-opacity"] ?? "") ?? 1
                return (min(max(offset, 0), 1), CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: alpha * opacity))
            }
            guard stops.count >= 2 else { return }
            let box = path.boundingBox
            func unit(_ name: String, fallback: Double) -> Double { SVGDocument.length(gradient[name], reference: 1) ?? fallback }
            let start = CGPoint(x: box.minX + unit("x1", fallback: 0) * box.width, y: box.minY + unit("y1", fallback: 0) * box.height)
            let end = CGPoint(x: box.minX + unit("x2", fallback: 1) * box.width, y: box.minY + unit("y2", fallback: 0) * box.height)
            guard let drawn = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.color) as CFArray,
                locations: stops.map { CGFloat($0.offset) })
            else { return }
            context.saveGState()
            context.addPath(path)
            context.clip(using: evenOdd ? .evenOdd : .winding)
            context.drawLinearGradient(drawn, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            context.restoreGState()
        }

        // MARK: Text and images

        private func drawText(_ element: SVGElement, style: Style) {
            let string = element.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !string.isEmpty, case .color(let color) = style.fill ?? .color(SVGDocument.Color(red: 0, green: 0, blue: 0)) else { return }
            let x = SVGDocument.length(element["x"]) ?? 0, y = SVGDocument.length(element["y"]) ?? 0
            // The badges are measured in Verdana, which iOS has; a face the device lacks (DejaVu, Geneva) falls to the system font.
            let font = Self.font(family: style.fontFamily, size: style.fontSize, bold: style.bold)
            let uiColor = UIColor(cgColor: cgColor(color, opacity: style.fillOpacity * style.opacity))
            let plain = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: uiColor])
            let measured = plain.size().width
            guard measured > 0 else { return }
            // `textLength` is met by letter spacing (SVG's default, `lengthAdjust="spacing"`), not by stretching the glyphs.
            let fit = SVGTextFit.fit(
                natural: measured, target: SVGDocument.length(element["textLength"]), glyphs: string.count,
                fontSize: style.fontSize, adjust: element["lengthAdjust"])
            let text = NSAttributedString(
                string: string, attributes: [.font: font, .foregroundColor: uiColor, .kern: fit.spacing])
            let stretch = fit.stretch
            let width = (measured + fit.spacing * Double(max(string.count - 1, 0))) * stretch
            let left: Double
            switch style.anchor {
            case "middle": left = x - width / 2
            case "end": left = x - width
            default: left = x
            }
            context.saveGState()
            // The stretch is horizontal only, about the text's own left edge.
            context.translateBy(x: left, y: y - font.ascender)
            context.scaleBy(x: stretch, y: 1)
            text.draw(at: .zero)
            context.restoreGState()
        }

        /// The first face of a CSS `font-family` list that this device has (Verdana for shields.io), else the system font.
        private static func font(family: String, size: Double, bold: Bool) -> UIFont {
            let system = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
            let available = UIFont.familyNames
            for entry in family.split(separator: ",") {
                let name = entry.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'")))
                switch name.lowercased() {
                case "": continue
                case "sans-serif", "system-ui", "-apple-system": return system
                case "monospace": return UIFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
                default:
                    guard let match = available.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
                    var descriptor = UIFontDescriptor(fontAttributes: [.family: match])
                    if bold { descriptor = descriptor.withSymbolicTraits(.traitBold) ?? descriptor }
                    return UIFont(descriptor: descriptor, size: size)
                }
            }
            return system
        }

        private mutating func drawImage(_ element: SVGElement) {
            guard let href = element["href"], let payload = SVGDocument.dataURI(href), depth < 2 else { return }
            let x = SVGDocument.length(element["x"]) ?? 0, y = SVGDocument.length(element["y"]) ?? 0
            let image: UIImage?
            if payload.mediaType.contains("svg") {
                image = SVGImageRenderer.image(from: payload.data, depth: depth + 1)
            } else {
                image = UIImage(data: payload.data)
            }
            // (A small file can still decode into a huge bitmap.)
            guard let image, image.size.width * image.size.height * image.scale * image.scale <= 16_000_000 else { return }
            let w = SVGDocument.length(element["width"]) ?? image.size.width
            let h = SVGDocument.length(element["height"]) ?? image.size.height
            image.draw(in: CGRect(x: x, y: y, width: w, height: h))
        }
    }
}
