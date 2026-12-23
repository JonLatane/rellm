import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The arithmetic of swiping the sidebar open and folded (the Android app's `SidebarDrag` is its twin). Openness is 0 folded to
/// its icons and 1 open; `travel` is how much wider the open sidebar is than the folded one. Pure, so it is tested on Linux.
public enum SidebarDrag {
    /// How much further than the lift a flick carries, in seconds of its velocity.
    public static let flickSeconds: CGFloat = 0.12
    /// The furthest past open the sidebar stretches, as a share of `travel`.
    public static let stretch: CGFloat = 0.08

    /// A horizontal distance or velocity on the screen (positive to the right) as one towards open. The sidebar is at the leading
    /// edge, so in a right-to-left layout it is at the right and opens to the left.
    public static func towardsOpen(_ x: CGFloat, rightToLeft: Bool) -> CGFloat { rightToLeft ? -x : x }

    /// How open the sidebar is with the finger `dragged` points towards open from where the swipe began: it follows the finger
    /// one to one, resists past open, and never gets narrower than its icons.
    public static func openness(expanded: Bool, dragged: CGFloat, travel: CGFloat) -> CGFloat {
        let start: CGFloat = expanded ? 1 : 0
        guard travel > 0, dragged.isFinite else { return start }
        let raw = start + dragged / travel
        if raw <= 1 { return max(0, raw) }
        return 1 + stretch * (1 - 1 / ((raw - 1) * 2 + 1))
    }

    /// Whether a sidebar let go at `openness`, moving at `velocity` points a second towards open, ends up open: whichever end is
    /// nearer, a flick counting for a bit more than where the finger was.
    public static func opens(openness: CGFloat, velocity: CGFloat, travel: CGFloat) -> Bool {
        guard travel > 0, velocity.isFinite else { return openness >= 0.5 }
        return openness + velocity * flickSeconds / travel >= 0.5
    }
}
