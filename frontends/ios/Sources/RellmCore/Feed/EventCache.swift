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

    /// This cache as it will be once the requests still out (`pending`) have answered, as far as that is one stretch around
    /// `need`: what `rangeToFetch` is asked of, so a step past the edge of a request in flight asks only for what that one
    /// won't bring.
    func assuming(_ pending: [Range<Date>], near need: Range<Date>, now: Date) -> EventCache {
        guard !pending.isEmpty else { return self }
        let isFresh = fetchedAt.map { now.timeIntervalSince($0) < Self.freshFor } ?? false
        var spans: [Range<Date>] = []
        for span in (pending + (isFresh ? [covered].compactMap { $0 } : [])).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = spans.last, span.lowerBound <= last.upperBound {
                spans[spans.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
            } else {
                spans.append(span)
            }
        }
        func overlap(_ span: Range<Date>) -> TimeInterval {
            min(span.upperBound, need.upperBound).timeIntervalSince(max(span.lowerBound, need.lowerBound))
        }
        guard let span = spans.max(by: { overlap($0) < overlap($1) }), overlap(span) >= 0 else { return self }
        var cache = self
        cache.covered = span
        cache.fetchedAt = isFresh ? fetchedAt : now
        return cache
    }

    /// What to ask next when the answer to `asked` was cut short before the dates on screen (`need`) were all in: a busy
    /// server can fill a whole reply with the margin before them. Asking again from the start of `need` brings those first.
    static func visibleRetry(asked: Range<Date>, coveredUntil: Date?, need: Range<Date>) -> Range<Date>? {
        guard let coveredUntil, asked.lowerBound < need.lowerBound, need.lowerBound < asked.upperBound,
            coveredUntil < min(need.upperBound, asked.upperBound)
        else { return nil }
        return need.lowerBound..<asked.upperBound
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
