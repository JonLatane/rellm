import Foundation

/// How an SVG `<text>` with a `textLength` is fitted to that length when the face that draws it is not the one the file was
/// measured with (shields.io measures its badges in Verdana).
///
/// The SVG default, `lengthAdjust="spacing"`, leaves the glyphs alone and spreads the difference between them as letter spacing
/// -- a badge's "for-the-badge" style relies on it, its `textLength` includes a pixel of tracking per letter. Only
/// `lengthAdjust="spacingAndGlyphs"` squeezes or stretches the glyphs. Stretching in every case (as the renderer first did)
/// drew a narrower face fat and wide.
public enum SVGTextFit {
    public struct Fit: Equatable {
        /// Extra advance after each glyph but the last, in the text's own units (0 = none).
        public var spacing: Double
        /// Horizontal scale applied to the whole line afterwards (1 = none).
        public var stretch: Double
    }

    /// The most spacing a fit may take or give, in ems: past it the face is too unlike the one measured and the glyphs take up
    /// the rest, so the text still ends where the file said it does.
    static let spacingRange = (-0.08)...0.35

    /// - Parameters:
    ///   - natural: the line's width as drawn with no adjustment.
    ///   - target: the `textLength`, if the file gave one.
    ///   - glyphs: how many characters the line has.
    ///   - fontSize: the size it is drawn at, in the same units as `natural`.
    ///   - adjust: the `lengthAdjust` attribute, if any.
    public static func fit(natural: Double, target: Double?, glyphs: Int, fontSize: Double, adjust: String?) -> Fit {
        guard let target, target > 0, natural > 0 else { return Fit(spacing: 0, stretch: 1) }
        if adjust == "spacingAndGlyphs" { return Fit(spacing: 0, stretch: target / natural) }
        // One glyph has no gap to put the difference in (browsers leave it be).
        guard glyphs > 1 else { return Fit(spacing: 0, stretch: 1) }
        let gaps = Double(glyphs - 1)
        let wanted = (target - natural) / gaps
        let spacing = min(max(wanted, spacingRange.lowerBound * fontSize), spacingRange.upperBound * fontSize)
        let drawn = natural + spacing * gaps
        return Fit(spacing: spacing, stretch: drawn > 0 ? target / drawn : 1)
    }
}
