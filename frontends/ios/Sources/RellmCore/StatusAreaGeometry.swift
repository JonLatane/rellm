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

    /// How far in from the screen's trailing edge the status area reaches when it lies *along the top* (the open Duo held upright),
    /// where a Live Activity makes it wider rather than taller: the same two readings as `extent`, read sideways. Only one that starts
    /// in the trailing half counts -- a status bar frame as wide as the screen says nothing about how far in the status goes, and a
    /// camera or cutout elsewhere along the top is not the status. Nil when neither reading says. `occlusions` and `statusBar` are in
    /// the screen's coordinates, with `x` growing towards the trailing edge (the regions are read mirrored for right-to-left).
    public static func trailingReach(screenWidth: CGFloat, statusBar: CGRect, occlusions: [CGRect]) -> CGFloat? {
        var readings = topRegions(occlusions)
        if statusBar.height > 0, statusBar.width > 0 { readings.append(statusBar) }
        let inHalf = readings.filter { $0.minX >= screenWidth / 2 && $0.minX < screenWidth }
        return inHalf.map { screenWidth - $0.minX }.max()
    }

    /// The room to leave at the trailing end of a row in a top status strip: what was measured plus `margin`, never less than `floor`
    /// (the status with no Live Activity) -- or, with nothing measured, `worst`, room for one.
    public static func trailingReserve(_ reach: CGFloat?, floor: CGFloat, worst: CGFloat, margin: CGFloat) -> CGFloat {
        guard let reach, reach > 0 else { return worst }
        return max(floor, reach + margin)
    }
}
