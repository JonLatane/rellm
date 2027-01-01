import ImageIO
import SwiftDraw
import UIKit

/// Draws the SVG a post embeds -- the badges of shields.io and GitHub, small logos -- into a `UIImage`, since UIKit has no SVG
/// reader of its own. SwiftDraw reads and draws it; `SVGDocument` (RellmCore) first bounds what it may cost.
enum SVGImageRenderer {
    /// What SwiftDraw says about a file it can't read all of would print parts of a post.
    private static let silencesLog: Void = { Log.handler = Log.silent }()

    /// A picture of `data`, at its own size in points (drawn at `scale` times that), or nil if it is not a drawable SVG.
    static func image(from data: Data, scale: CGFloat = 3) -> UIImage? {
        // The bitmap is at most this big whatever the file says (4000 x 4000 points at 3x would be ~550 MiB).
        image(from: data, scale: scale, maxPixels: 4_000_000, depth: 0)
    }

    private static func image(from data: Data, scale: CGFloat, maxPixels: CGFloat, depth: Int) -> UIImage? {
        _ = silencesLog
        guard
            let document = SVGDocument.prepare(data, embedded: { embedded(mediaType: $0, data: $1, depth: depth) }),
            let svg = SVG(data: document.data, options: document.appliesFilters ? .default : .disableFilters)
        else { return nil }
        let size = svg.size
        guard size.width > 0, size.height > 0, size.width <= 4000, size.height <= 4000 else { return nil }

        let format = UIGraphicsImageRendererFormat()
        // The scale comes down to fit, and a picture too big even at a quarter of its size is not drawn.
        let fitted = min(scale, (maxPixels / (size.width * size.height)).squareRoot())
        guard fitted >= 0.25 else { return nil }
        format.scale = fitted
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { $0.cgContext.draw(svg) }
    }

    /// An image inside the document (a badge's logo) as one SwiftDraw reads, which an SVG inside an SVG is not: that is drawn
    /// here, as a PNG.
    private static func embedded(mediaType: String, data: Data, depth: Int) -> (mediaType: String, data: Data)? {
        if mediaType.contains("svg") {
            guard depth < 2, let png = image(from: data, scale: 3, maxPixels: 1_000_000, depth: depth + 1)?.pngData() else { return nil }
            return ("image/png", png)
        }
        // (A small file can still decode into a huge bitmap.)
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0, width <= 16_000, height <= 16_000, width * height <= 16_000_000
        else { return nil }
        if ["image/png", "image/jpeg", "image/webp", "image/avif"].contains(mediaType) { return (mediaType, data) }
        // (A GIF, or a type written some other way.)
        return UIImage(data: data)?.pngData().map { ("image/png", $0) }
    }
}
