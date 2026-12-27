import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The arithmetic of pulling a full-screen video down into its small window -- Picture in Picture here, the window over the page in
/// the Android app, whose `VideoPull` is the twin. Distances are points down the screen from where the pull began, velocities points
/// a second. Pure, so it is tested on Linux.
public enum VideoPull {
    /// Halfway between full screen and the window, as a part of the screen's height: the window is about half a screen down from the
    /// middle, where the video starts.
    public static let halfway: CGFloat = 0.25
    /// A finger moving at least this fast is a flick, which says where the video goes by its direction, wherever it is.
    public static let flickVelocity: CGFloat = 600
    /// The smallest the video gets under the finger.
    public static let smallest: CGFloat = 0.45
    /// How far down the black behind the video has gone.
    public static let fadeDistance: CGFloat = 300

    /// Whether a drag that has moved (or is moving at) `x`, `y` is a pull down, rather than a sideways or upward one.
    public static func begins(x: CGFloat, y: CGFloat) -> Bool { y > 0 && y > abs(x) * 1.2 }

    /// Whether a video let go `dragged` down a screen `height` tall goes to its window rather than back to full screen: to whichever it
    /// is closer to, or the way it was flicked. There is no third answer, so it never stays where it was let go.
    public static func floats(dragged: CGFloat, velocity: CGFloat, height: CGFloat) -> Bool {
        guard dragged > 0, dragged.isFinite, height > 0 else { return false }
        if velocity.isFinite, abs(velocity) >= flickVelocity { return velocity > 0 }
        return dragged >= height * halfway
    }

    /// Where a video on its way to its window goes to meet it: shrunk to `smallest` in the bottom right of a view this size, as an
    /// offset for a picture that shrinks about `anchor` (parts of its width and height).
    public static func landing(anchorX: CGFloat, anchorY: CGFloat, width: CGFloat, height: CGFloat) -> CGSize {
        func shift(_ anchor: CGFloat, _ length: CGFloat) -> CGFloat {
            // The picture's middle, shrunk about the anchor, comes to rest with its far edge at the view's.
            let middle = anchor + (0.5 - anchor) * smallest
            return (1 - smallest / 2 - middle) * length
        }
        return CGSize(width: shift(anchorX, width), height: shift(anchorY, height))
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
