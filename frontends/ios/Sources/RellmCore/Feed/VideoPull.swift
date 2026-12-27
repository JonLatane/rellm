import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The arithmetic of pulling a full-screen video down into its small window -- Picture in Picture here, the window over the page in
/// the Android app, whose `VideoPull` is the twin. Distances are points down the screen from where the pull began, velocities points
/// a second. Pure, so it is tested on Linux.
public enum VideoPull {
    /// How far down the video goes, when let go there.
    public static let distance: CGFloat = 110
    /// How much further than the lift a moving finger carries, in seconds of its velocity.
    public static let flickSeconds: CGFloat = 0.15
    /// Moving up faster than this is taking the pull back (a finger held still wavers by less).
    public static let backVelocity: CGFloat = 50
    /// The smallest the video gets under the finger.
    public static let smallest: CGFloat = 0.45
    /// How far down the black behind the video has gone.
    public static let fadeDistance: CGFloat = 300

    /// Whether a drag that has moved (or is moving at) `x`, `y` is a pull down, rather than a sideways or upward one.
    public static func begins(x: CGFloat, y: CGFloat) -> Bool { y > 0 && y > abs(x) * 1.2 }

    /// Whether a video let go `dragged` down, moving at `velocity`, goes to its window. One on its way back up doesn't, however far
    /// down it still is: that is how a pull is taken back.
    public static func floats(dragged: CGFloat, velocity: CGFloat) -> Bool {
        guard dragged > 0, velocity.isFinite, velocity >= -backVelocity else { return false }
        return dragged + velocity * flickSeconds >= distance
    }

    /// The video's size under the finger: full where the pull began, shrinking evenly over the height of the screen.
    public static func scale(dragged: CGFloat, height: CGFloat) -> CGFloat {
        guard height > 0, dragged.isFinite else { return 1 }
        return 1 - (1 - smallest) * min(max(dragged / height, 0), 1)
    }

    /// How opaque the black behind the video still is.
    public static func backdrop(dragged: CGFloat) -> CGFloat {
        guard dragged.isFinite else { return 1 }
        return 1 - min(max(dragged / fadeDistance, 0), 1)
    }
}
