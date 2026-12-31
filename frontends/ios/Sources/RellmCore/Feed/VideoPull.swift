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

    /// How much further down a video let go at this speed drifts while its window opens, so that it doesn't stop dead under the finger.
    /// (Only the system knows where its window is: it takes the picture there itself, from wherever this has got it to.)
    public static func coast(velocity: CGFloat) -> CGFloat {
        guard velocity.isFinite else { return 0 }
        return min(max(velocity * 0.06, 0), 40)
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

/// A video on the whole screen, with things over its edges.
public enum VideoScreen {
    /// Whether the top `top` points of a screen are over the picture of a video of shape `aspect` (width over height), which is shown whole
    /// in the middle, rather than over the black it leaves.
    public static func isCovered(top: CGFloat, width: CGFloat, height: CGFloat, aspect: CGFloat) -> Bool {
        guard width > 0, height > 0, aspect > 0, aspect.isFinite else { return false }
        return (height - min(height, width / aspect)) / 2 < top
    }
}

/// Growing a video from the player it is in (a post's tile, the small window) to the whole screen, and back into it. The picture is laid out
/// full size from the start and drawn smaller and moved, so its shape never changes on the way. The Android app has a twin.
public enum VideoExpansion {
    public struct Place: Equatable, Sendable {
        public var scale: CGFloat
        /// From the middle of the screen.
        public var x: CGFloat
        public var y: CGFloat
        public init(scale: CGFloat, x: CGFloat, y: CGFloat) { self.scale = scale; self.x = x; self.y = y }
    }

    /// The part of a box this size that a picture of this shape (width over height) takes up when all of it is shown.
    public static func fittedWidth(aspect: CGFloat, width: CGFloat, height: CGFloat) -> CGFloat { min(width, height * aspect) }

    /// How the full-size picture has to be drawn to lie exactly over the one in `tile`. Nil if either has no size.
    public static func place(
        tileX: CGFloat, tileY: CGFloat, tileWidth: CGFloat, tileHeight: CGFloat,
        screenX: CGFloat, screenY: CGFloat, screenWidth: CGFloat, screenHeight: CGFloat, aspect: CGFloat
    ) -> Place? {
        guard tileWidth > 0, tileHeight > 0, screenWidth > 0, screenHeight > 0, aspect.isFinite, aspect > 0 else { return nil }
        let small = fittedWidth(aspect: aspect, width: tileWidth, height: tileHeight)
        let large = fittedWidth(aspect: aspect, width: screenWidth, height: screenHeight)
        return Place(
            scale: small / large,
            x: tileX + tileWidth / 2 - (screenX + screenWidth / 2),
            y: tileY + tileHeight / 2 - (screenY + screenHeight / 2))
    }
}
