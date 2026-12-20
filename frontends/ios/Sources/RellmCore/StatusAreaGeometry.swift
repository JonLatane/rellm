import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// How far down the screen the system's status area reaches, from what the system says about it. Pure geometry, so the rules for which
/// readings count are tested on Linux; the app feeds it `UIWindowScene.statusBarManager.statusBarFrame` and the iOS 27.1 reserved
/// regions of kind `.occlusion` (the cutout and the Dynamic Island), both in the screen's coordinates held upright.
///
/// Nothing here has run on a Duo: whether a reserved region grows with Live Activities is the thing the Debug tab's "Live Activity
/// Guides" are there to show.
public enum StatusAreaGeometry {
    /// A reserved region counts only if it starts this close to the top of the screen: the status area hangs from the top edge, while
    /// the closed screen's camera on its side sits at the *bottom* end of the strip, which must not read as a status area that long.
    public static let topBand: CGFloat = 80
    /// A reading reaching further than this is not a status area (matches `NavBarMetrics.maxTopReserve`).
    public static let maxReach: CGFloat = 400

    /// The lower edge of the status area in points from the top of the screen, or nil when nothing was reported: the greater of the
    /// status bar's own frame and of every non-empty reserved region (`occlusions`, active ones only) that hangs from the top.
    public static func extent(statusBar: CGRect, occlusions: [CGRect]) -> CGFloat? {
        var reach: CGFloat?
        if statusBar.height > 0 { reach = statusBar.maxY }
        for region in occlusions where region.height > 0 && region.width > 0 && region.minY < topBand {
            reach = max(reach ?? 0, region.maxY)
        }
        guard let reach, reach > 0, reach <= maxReach else { return nil }
        return reach
    }
}
