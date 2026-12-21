import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where the cards of the calendar's event preview sit in their sideways-scrolling row. Every card is the same width, so card `i`
/// is at rest exactly when the row's scroll offset is `i * stride`, whatever the row's width: the padding is part of the scrolled
/// content, and the scroll anchor is the point that keeps a card at that padding. (Scroll content margins with a `.center` anchor
/// left the tapped event right of center on a wide screen -- the open iPhone Duo held sideways.) Pure, so it is tested on Linux.
public struct PreviewRowGeometry: Equatable, Sendable {
    /// Between neighboring cards.
    public static let spacing: CGFloat = 12
    /// The room left of the first card of a group, which starts at the left edge.
    public static let edge: CGFloat = 16

    /// The row's width.
    public let width: CGFloat
    public let cardWidth: CGFloat
    /// A group of events starts at the left; a single event sits in the middle of its neighbors.
    public let startsAtLeading: Bool

    public init(width: CGFloat, cardWidth: CGFloat, startsAtLeading: Bool) {
        self.width = width
        self.cardWidth = cardWidth
        self.startsAtLeading = startsAtLeading
    }

    /// From one card's left edge to the next one's.
    public var stride: CGFloat { cardWidth + Self.spacing }

    /// Before the first card: where the card at rest has its left edge.
    public var leading: CGFloat { startsAtLeading ? Self.edge : max(0, (width - cardWidth) / 2) }

    /// After the last card: enough for it to come to rest where the others do.
    public var trailing: CGFloat { max(startsAtLeading ? Self.edge : 0, width - cardWidth - leading) }

    /// The horizontal unit point for `scrollPosition(id:anchor:)`. SwiftUI lines up that point of the card with the same point of the
    /// row, which puts the card's left edge `anchor * (width - cardWidth)` into the row: `leading`, for this one.
    public var anchor: CGFloat { width > cardWidth ? leading / (width - cardWidth) : 0.5 }

    /// The offset a scroll heading for `target` settles at: the nearest card's. With `start` (where the drag began) it moves at most
    /// one card from there.
    public func restingOffset(for target: CGFloat, count: Int, from start: CGFloat? = nil) -> CGFloat {
        guard stride > 0, count > 0, target.isFinite else { return 0 }
        var index = (target / stride).rounded()
        if let start, start.isFinite {
            let first = (start / stride).rounded()
            index = min(max(index, first - 1), first + 1)
        }
        return min(max(index, 0), CGFloat(count - 1)) * stride
    }
}
