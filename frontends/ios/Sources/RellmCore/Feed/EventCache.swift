import Foundation

/// What the calendar and event lists have in hand from one server, and how much of time it is *all* of -- so that moving
/// around a calendar only asks for what isn't here yet (a week forward and back again asks for nothing).
///
/// `covered` is one stretch of time `[from, until)` such that every event of the listing that touches it has been
/// fetched; `until` is `.distantFuture` when the server had nothing more. Events from outside it are kept (they are shown
/// while being asked for again) but prove nothing by their absence. The rules match the Android app's `EventCache`.
struct EventCache: Equatable, Sendable {
    /// How long what was fetched is believed before it is asked for again (in the background, the old events staying up).
    static let freshFor: TimeInterval = 5 * 60

    private(set) var events: [FeedEvent] = []
    private(set) var covered: Range<Date>?
    /// When the oldest part of `covered` was asked for.
    private(set) var fetchedAt: Date?

    /// The stretch to ask the server for so that `need` is in hand (with `margin` more on either side, so the next few
    /// steps need nothing), or nil when it already is and is fresh.
    func rangeToFetch(for need: Range<Date>, margin: TimeInterval, now: Date) -> Range<Date>? {
        let wide = need.lowerBound.addingTimeInterval(-margin)..<need.upperBound.addingTimeInterval(margin)
        guard let covered, let fetchedAt, now.timeIntervalSince(fetchedAt) < Self.freshFor else { return wide }
        let before = need.lowerBound < covered.lowerBound
        let after = need.upperBound > covered.upperBound
        if !before && !after { return nil }
        // Far from what is covered (or around both ends of it): there is no gap to fill, only the new stretch.
        if wide.upperBound < covered.lowerBound || wide.lowerBound > covered.upperBound || (before && after) { return wide }
        return before ? wide.lowerBound..<covered.lowerBound : covered.upperBound..<wide.upperBound
    }

    /// Takes in what the server said when asked for `asked` at `date`. What it returned replaces the copy in hand; what it
    /// didn't is dropped only where the answer was the whole story (up to `coveredUntil`).
    mutating func merge(_ incoming: [FeedEvent], asked: Range<Date>, coveredUntil: Date?, at date: Date) {
        let upper = coveredUntil.map { max(asked.lowerBound, $0) }
        var seen = Set<String>()
        let fresh = incoming.filter { seen.insert($0.id).inserted }
        let kept = events.filter { event in
            if seen.contains(event.id) { return false }
            guard let upper else { return true }
            return !(event.endsAt > asked.lowerBound && event.startsAt < upper)
        }
        events = (kept + fresh).sorted { $0.startsAt != $1.startsAt ? $0.startsAt < $1.startsAt : $0.id < $1.id }

        guard let upper, upper > asked.lowerBound else { return }
        let new = asked.lowerBound..<upper
        if let covered, let fetchedAt, date.timeIntervalSince(fetchedAt) < Self.freshFor, new.lowerBound <= covered.upperBound,
            covered.lowerBound <= new.upperBound
        {
            self.covered = min(covered.lowerBound, new.lowerBound)..<max(covered.upperBound, new.upperBound)
            self.fetchedAt = min(fetchedAt, date)
        } else {
            covered = new
            fetchedAt = date
        }
    }

    /// Something changed (a pull to refresh, an RSVP, a new event): ask again, showing what is in hand meanwhile.
    mutating func expire() {
        covered = nil
        fetchedAt = nil
    }
}
