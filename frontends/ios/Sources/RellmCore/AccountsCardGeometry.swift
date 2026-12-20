import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// How wide the Accounts card is. Pure, so the rule is tested on Linux; the app hands it the room its container leaves the card.
public enum AccountsCardGeometry {
    /// The widest the card gets (a tablet or a landscape window has room for far more).
    public static let maxWidth: CGFloat = 400

    /// The card's width in `available` points of room: `maxWidth`, or all of the room when that is less -- never wider, so a narrow
    /// window (the iPhone Duo's closed screen in portrait, beside its side strip, or either half of a split screen) never gets a card
    /// that reaches past its own edge and over the strip.
    public static func width(available: CGFloat) -> CGFloat {
        guard available.isFinite else { return maxWidth }
        return max(0, min(maxWidth, available))
    }
}
