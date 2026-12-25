import Foundation
#if canImport(CoreGraphics)
// `CGRect`'s members on Apple platforms, as in KeyboardGeometry.swift.
import CoreGraphics
#endif

/// What to keep of a layout measurement that is stored in state: the new reading, or the one already held when the two differ by less
/// than half a point.
///
/// The same edge can come out as 635.0 and then 635.0000000000001. Where the stored value lays out what is measured, taking each as a
/// change lays the page out again, which measures the other one, without end: it froze the app when it was left with a conversation
/// open on an iPhone Duo, until the watchdog killed it. (Holding on to the last value, rather than rounding: a reading that wavers
/// around the point where rounding turns over would still flip.)
public enum SettledMeasurement {
    public static let tolerance: CGFloat = 0.5

    public static func settled(_ current: CGFloat, measured: CGFloat) -> CGFloat {
        abs(measured - current) < tolerance ? current : measured
    }

    /// Several measurements by name: each is held on its own; ones no longer measured go.
    public static func settled<Key: Hashable>(_ current: [Key: CGFloat], measured: [Key: CGFloat]) -> [Key: CGFloat] {
        Dictionary(uniqueKeysWithValues: measured.map { key, value in (key, current[key].map { settled($0, measured: value) } ?? value) })
    }

    /// A list of frames: held as a whole while there are as many and none has moved or changed size by half a point.
    public static func settled(_ current: [CGRect], measured: [CGRect]) -> [CGRect] {
        guard current.count == measured.count else { return measured }
        let same = zip(current, measured).allSatisfy { a, b in
            abs(a.minX - b.minX) < tolerance && abs(a.minY - b.minY) < tolerance
                && abs(a.maxX - b.maxX) < tolerance && abs(a.maxY - b.maxY) < tolerance
        }
        return same ? current : measured
    }
}
