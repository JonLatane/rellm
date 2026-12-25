import Foundation

/// What `PageSafeAreaPin` (the app's SwiftUI layer) does to a horizontal safe-area inset, kept here so Linux can test it.
///
/// The pin adds the opposite of the inset it reads, and what it adds is part of the next inset it reads. That settles at once when
/// the reading is up to date, and a few changes later when every reading is equally old. If some readings in a layout pass are current
/// and some from before the last change, it need not settle at all, each change asking for another layout.
public enum SafeAreaPinRule {
    /// What to add at one edge so its inset (which already includes `added`) becomes zero; nil when it is close enough as it is.
    public static func correction(added: Double, inset: Double, width: Double) -> Double? {
        let wanted = max(-max(width, 1), min(0, added - inset))
        return abs(wanted - added) > 0.5 ? wanted : nil
    }
}

/// How many times something that is laid out again by its own change may make that change in one turn of the main run loop.
/// A layout loop never lets the turn end, so without a limit it holds the main thread until the system kills the app.
public struct LayoutChangeBudget: Sendable {
    private let limit: Int
    private var used = 0
    private var refused = false
    private var retrying = false

    public init(limit: Int = 4) { self.limit = limit }

    /// Whether another change may be made this turn. (The first one of a turn is when to arrange for `turnEnded`.)
    public mutating func spend() -> Bool {
        guard used < limit else {
            refused = true
            return false
        }
        used += 1
        return true
    }

    /// Nothing has been spent since the last turn ended.
    public var isFresh: Bool { used == 0 }

    /// Starts over for the next turn. True when a change was refused and is worth trying again now that the layout is done: once,
    /// so something that never settles waits for the next real layout instead of keeping the run loop busy.
    public mutating func turnEnded() -> Bool {
        let retry = refused && !retrying
        used = 0
        refused = false
        retrying = retry
        return retry
    }
}
