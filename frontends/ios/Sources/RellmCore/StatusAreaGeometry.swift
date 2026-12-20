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

    /// The reserved regions that can be part of the status area: non-empty, hanging from the top of the screen, and not reaching
    /// further than a status area can.
    public static func topRegions(_ regions: [CGRect]) -> [CGRect] {
        regions.filter { $0.height > 0 && $0.width > 0 && $0.minY < topBand && $0.maxY <= maxReach }
    }

    /// The lower edge of the status area in points from the top of the screen, or nil when nothing was reported: the greater of the
    /// status bar's own frame and of every `topRegions` reading (`occlusions`, active ones only). Each reading is checked on its own, so
    /// one that is not a status area (a region reaching past `maxReach`) never throws away another that is.
    public static func extent(statusBar: CGRect, occlusions: [CGRect]) -> CGFloat? {
        var reach: CGFloat?
        if statusBar.height > 0, statusBar.maxY > 0, statusBar.maxY <= maxReach { reach = statusBar.maxY }
        for region in topRegions(occlusions) {
            reach = max(reach ?? 0, region.maxY)
        }
        return reach
    }
}
