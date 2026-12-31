import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The shape of a video's card on the Video page: the video's own, so its preview is the whole picture and nothing changes when it starts
/// to play. Only one too tall for the page is cut down to it, with black beside the picture. (Android's `VideoShape`, the web app's
/// `MediaRenderer.videoCardShape`.)
public enum VideoShape {
    /// For a video whose shape nothing tells: neither its server nor its preview.
    public static let usual = 16.0 / 9.0

    /// A width over a height as it can be used: none if it is no shape at all, and never so long or tall that the player's controls have
    /// no room.
    public static func ratio(_ width: Double?, over height: Double? = 1) -> Double? {
        guard let width, let height, width > 0, height > 0, (width / height).isFinite else { return nil }
        return min(max(width / height, 0.3), 4)
    }

    /// How tall the card's picture is. `room`: the height the page shows at once (0: not known yet).
    public static func height(width: CGFloat, ratio: Double, room: CGFloat) -> CGFloat {
        let whole = width / CGFloat(ratio)
        return room > 0 ? min(whole, max(room, 200)) : whole
    }

    /// Which column each card goes in, where there are several: whichever is shortest so far, so cards of different heights leave no holes.
    /// A card never moves as more are added after it. `below`: the height of what is under each picture.
    public static func columns(of ratios: [Double?], count: Int, width: CGFloat, room: CGFloat, below: CGFloat = 74) -> [[Int]] {
        var columns = [[Int]](repeating: [], count: max(count, 1))
        var heights = [CGFloat](repeating: 0, count: columns.count)
        for (index, declared) in ratios.enumerated() {
            let shortest = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            columns[shortest].append(index)
            heights[shortest] += height(width: width, ratio: ratio(declared) ?? usual, room: room) + below
        }
        return columns
    }

    /// How many columns at least `minimum` wide fit in `width`.
    public static func columnCount(in width: CGFloat, minimum: CGFloat, spacing: CGFloat) -> Int {
        guard width.isFinite, width > 0 else { return 1 }
        return max(1, Int((width + spacing) / (minimum + spacing)))
    }
}
