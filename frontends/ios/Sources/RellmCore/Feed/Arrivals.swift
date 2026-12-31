import Foundation

/// Which rows of a list have just been loaded, and so animate into place (the web app's `UI.Flip.enter`, Android's `Arrivals`). A lazy stack
/// makes a row whenever it is scrolled to, so the row can't tell by itself; and a list opened with its rows already loaded shows them as they
/// are.
public final class Arrivals {
    /// How long after it was loaded a row made for the first time still animates in: a busy screen makes it late.
    public static let fresh: TimeInterval = 0.6

    private var keys: [String]?
    private var since: [String: TimeInterval] = [:]

    public init() {}

    /// The list now holds `current`. The first call only says what is there to start with.
    public func note(_ current: [String], at now: TimeInterval) {
        let before = keys
        keys = current
        guard let before, before != current else { return }
        let present = Set(current)
        since = since.filter { present.contains($0.key) && now - $0.value < Self.fresh }
        for key in present.subtracting(before) { since[key] = now }
    }

    /// Whether the row being made now has just been loaded.
    public func isArriving(_ key: String, at now: TimeInterval) -> Bool {
        since[key].map { now - $0 < Self.fresh } ?? false
    }
}
