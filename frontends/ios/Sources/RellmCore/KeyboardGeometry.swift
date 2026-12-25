import Foundation
#if canImport(CoreGraphics)
// On Apple platforms `CGRect`'s members (`height`, `maxY`, ...) come from CoreGraphics; Foundation alone no longer exposes them to
// a Swift package build. On Linux, Foundation provides them.
import CoreGraphics
#endif

/// How much of a window's bottom the on-screen keyboard covers. Pure geometry, so the rules for what counts as "covering" are
/// tested on Linux; the app feeds it the keyboard's end frame from UIKit's notification (screen coordinates).
public enum KeyboardGeometry {
    /// A keyboard docked along the bottom of the screen is as wide as the screen (a split keyboard's frame is too); a floating one is
    /// a small window over the page and covers nothing. The bottom edge gets a little slack, since a docked keyboard is not always
    /// flush with the screen's edge (rounded-corner iPads).
    public static let dockedWidthFraction: CGFloat = 0.8
    public static let dockedBottomSlack: CGFloat = 40

    /// The height of the window's bottom edge that the keyboard covers: `keyboard` and `window` are both in the screen's
    /// coordinate space, `screen` is the screen's bounds. 0 for a hidden or floating keyboard, or one clear of the window.
    public static func coverage(keyboard: CGRect, window: CGRect, screen: CGRect) -> CGFloat {
        guard keyboard.height > 0, window.height > 0, screen.width > 0 else { return 0 }
        let docked = keyboard.width >= screen.width * dockedWidthFraction && keyboard.maxY >= screen.maxY - dockedBottomSlack
        guard docked else { return 0 }
        return min(window.height, max(0, window.maxY - keyboard.minY))
    }

    /// What to keep of a measurement that is itself laid out from the last one: `measured`, or `current` when the two differ by less
    /// than half a point. The same edge can come out as 635.0 and then 635.0000000000001; taking each as a change lays the page out
    /// again, which measures the other one, without end.
    public static func settled(_ current: CGFloat, measured: CGFloat) -> CGFloat {
        abs(measured - current) < 0.5 ? current : measured
    }
}
