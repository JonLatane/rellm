import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where a sideways two-finger swipe on a trackpad comes to rest. The fingers travel no further on the trackpad for a wide window, so
/// half of a Mac window's width -- what a finger on the screen has to cross -- is out of their reach: any page counts as at most
/// `reach` wide.
public enum TrackpadSwipe {
    public static let reach: CGFloat = 600
    /// How much further than the lift a flick carries, in seconds of its velocity.
    public static let flickSeconds: CGFloat = 0.09

    /// Which page a swipe over pages `width` wide goes to: 1 the next (the content was pushed to the left), -1 the one before, 0 back.
    public static func page(translation: CGFloat, velocity: CGFloat, width: CGFloat) -> Int {
        let projected = translation + velocity * flickSeconds
        guard width > 0, projected.isFinite, abs(projected) >= min(width, reach) / 2 else { return 0 }
        return projected < 0 ? 1 : -1
    }
}
