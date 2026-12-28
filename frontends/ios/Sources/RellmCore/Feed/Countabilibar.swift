import Foundation

/// Anything the Countabilibar can count: a post or an event.
protocol Countable {
    var source: FeedSource { get }
    var author: FeedAuthor { get }
    /// Who boosted it into the feed, if anyone: hiding the booster hides it too.
    var boostedBy: FeedAuthor? { get }
    /// What is being counted, so a bar counting more than one kind (Home: events and posts) can say so.
    var countKind: CountKind { get }
}

/// What a Countabilibar counts.
enum CountKind: Int, CaseIterable, Sendable {
    // In the order a mixed count reads: "3 events, 5 posts".
    case event, post, person, video, track, image

    func noun(_ count: Int) -> String {
        switch self {
        case .event: return count == 1 ? "event" : "events"
        case .post: return count == 1 ? "post" : "posts"
        case .person: return count == 1 ? "person" : "people"
        case .video: return count == 1 ? "video" : "videos"
        case .track: return count == 1 ? "track" : "tracks"
        case .image: return count == 1 ? "image" : "images"
        }
    }

    /// A count of `total` items, `kinds` of each: just the number while there is one kind, else "3 events, 5 posts" (a kind with
    /// none is left out). A count with no breakdown (a hand-made chip) is the number too.
    static func label(total: Int, kinds: [CountKind: Int]) -> String {
        let present = allCases.filter { kinds[$0, default: 0] > 0 }
        guard present.count > 1 else { return String(total) }
        return present.map { "\(kinds[$0, default: 0]) \($0.noun(kinds[$0, default: 0]))" }.joined(separator: ", ")
    }

    /// The same, for VoiceOver: "3 events, 5 posts"; for one recorded kind that kind's own noun ("3 events" on Home, whose
    /// bar's generic noun is "posts"); the page's `noun` only for a count with no breakdown.
    static func spoken(total: Int, kinds: [CountKind: Int], noun: String) -> String {
        let present = allCases.filter { kinds[$0, default: 0] > 0 }
        if present.count == 1, let only = present.first { return "\(total) \(only.noun(total))" }
        return present.count > 1 ? label(total: total, kinds: kinds) : "\(total) \(noun)"
    }
}

extension FeedPost: Countable { var countKind: CountKind { .post } }
extension FeedEvent: Countable { var boostedBy: FeedAuthor? { nil }; var countKind: CountKind { .event } }
extension FeedUser: Countable { var boostedBy: FeedAuthor? { nil }; var countKind: CountKind { .person } }

/// The model behind the Countabilibar: a row of per-source chips ("rellm.org 12", "mastodon.social 7") with
/// checkboxes, and per-author counts inside each. Unchecking a source or an author hides their posts at once, from what
/// is already loaded.
/// The port of `Shared.Countabilibar` (without its animation: SwiftUI animates the reorder itself).
struct Countabilibar: Equatable, Sendable {
    struct AuthorCount: Equatable, Identifiable, Sendable {
        var author: FeedAuthor
        var count: Int
        var isHidden: Bool
        /// How many of each kind make up `count` (empty for a hand-made count).
        var kinds: [CountKind: Int] = [:]
        var id: String { "\(author.source.id)/\(author.id)" }
        /// "3 events, 5 posts" when the count mixes kinds, else the number.
        var label: String { CountKind.label(total: count, kinds: kinds) }
    }

    struct SourceCount: Equatable, Identifiable, Sendable {
        var source: FeedSource
        var count: Int
        var isHidden: Bool
        var authors: [AuthorCount]
        /// How many of each kind make up `count` (empty for a hand-made count).
        var kinds: [CountKind: Int] = [:]
        var id: String { source.id }
        /// "3 events, 5 posts" when the count mixes kinds, else the number.
        var label: String { CountKind.label(total: count, kinds: kinds) }
        func spoken(noun: String) -> String { CountKind.spoken(total: count, kinds: kinds, noun: noun) }
        var title: String { source.title }
        /// The authors hidden on this source, whether or not any of their posts are currently loaded.
        var hiddenAuthorCount: Int { authors.filter(\.isHidden).count }
    }

    /// Whole sources the reader unchecked.
    private(set) var hiddenSources: Set<FeedSource> = []
    /// Unchecked authors: `FeedAuthor.id` scoped by source.
    private(set) var hiddenAuthors: [FeedSource: Set<String>] = [:]
    /// Registered so a hidden author stays listed (to be re-checked) even when none of their posts are loaded.
    private var knownAuthors: [FeedSource: [String: FeedAuthor]] = [:]
    private var knownSources: [FeedSource] = []

    init() {}

    // MARK: Hiding

    func isHidden(_ source: FeedSource) -> Bool { hiddenSources.contains(source) }
    func isHidden(_ author: FeedAuthor) -> Bool { hiddenAuthors[author.source]?.contains(author.id) ?? false }
    func isHidden<Item: Countable>(_ post: Item) -> Bool {
        // A boost is shown under the original's author but the post is "from" the booster in the reader's feed;
        // hiding either hides it, as in Elm.
        isHidden(post.source) || isHidden(post.author) || (post.boostedBy.map(isHidden) ?? false)
    }
    var hasHidden: Bool { !hiddenSources.isEmpty || hiddenAuthors.values.contains { !$0.isEmpty } }

    mutating func toggle(_ source: FeedSource) {
        if hiddenSources.contains(source) { hiddenSources.remove(source) } else { hiddenSources.insert(source) }
    }

    mutating func toggle(_ author: FeedAuthor) {
        var set = hiddenAuthors[author.source] ?? []
        if set.contains(author.id) { set.remove(author.id) } else { set.insert(author.id) }
        hiddenAuthors[author.source] = set.isEmpty ? nil : set
        knownAuthors[author.source, default: [:]][author.id] = author
    }

    mutating func showAll() { hiddenSources = []; hiddenAuthors = [:] }

    /// A hidden source isn't asked for anything while hidden (what it already sent is kept). Hiding an *author* never
    /// changes what is asked: their items are only left out of what is shown, so checking them again needs no request.
    func shouldFetch(_ source: FeedSource) -> Bool { !isHidden(source) }

    // MARK: Counting

    /// Counts what the page shows. `sources` is every source in play, in the page's own order; one with no posts has no
    /// chip (see `counts`).
    mutating func register<Item: Countable>(_ posts: [Item], sources: [FeedSource]) {
        knownSources = sources
        for post in posts { knownAuthors[post.source, default: [:]][post.author.id] = post.author }
    }

    /// The chips, most posts first (ties by name), with each source's authors under it in the same order. A hidden
    /// source or author keeps its place with its count of *loaded* posts, so re-checking brings them back. Sources with
    /// a count of 0 are left out.
    func counts<Item: Countable>(for posts: [Item], sources: [FeedSource]) -> [SourceCount] {
        var perSource: [FeedSource: [String: (author: FeedAuthor, count: Int, kinds: [CountKind: Int])]] = [:]
        for post in posts {
            var authors = perSource[post.source] ?? [:]
            var entry = authors[post.author.id] ?? (post.author, 0, [:])
            entry.count += 1
            entry.kinds[post.countKind, default: 0] += 1
            authors[post.author.id] = entry
            perSource[post.source] = authors
        }
        let order = Dictionary(uniqueKeysWithValues: sources.enumerated().map { ($1, $0) })
        let all = sources + knownSources.filter { order[$0] == nil } + perSource.keys.filter { order[$0] == nil && !knownSources.contains($0) }
        var seen = Set<FeedSource>()
        let chips: [SourceCount] = all.filter { seen.insert($0).inserted }.map { source in
            var authors = perSource[source] ?? [:]
            // Hidden authors with no loaded posts stay listed.
            for id in hiddenAuthors[source] ?? [] where authors[id] == nil {
                if let known = knownAuthors[source]?[id] { authors[id] = (known, 0, [:]) }
            }
            let list = authors.values.map { AuthorCount(author: $0.author, count: $0.count, isHidden: isHidden($0.author), kinds: $0.kinds) }
                .sorted { $0.count != $1.count ? $0.count > $1.count : $0.author.name.localizedCaseInsensitiveCompare($1.author.name) == .orderedAscending }
            var kinds: [CountKind: Int] = [:]
            for author in list { for (kind, count) in author.kinds { kinds[kind, default: 0] += count } }
            return SourceCount(source: source, count: list.reduce(0) { $0 + $1.count }, isHidden: isHidden(source), authors: list, kinds: kinds)
        }
        // A source with nothing to show has no chip -- unless it is unchecked (or has an unchecked author), which is what
        // the chip is there to undo.
        return chips.filter { $0.count > 0 || $0.isHidden || $0.hiddenAuthorCount > 0 }.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    /// Per-source counts only (no authors registered or summarized): for lists where each item *is* its author (People). A hidden
    /// source keeps its chip (to be re-checked) even with a count of 0; one with nothing to show and not hidden has none.
    func sourceCounts<Item: Countable>(for items: [Item], sources: [FeedSource]) -> [SourceCount] {
        var perSource: [FeedSource: Int] = [:]
        var perKind: [FeedSource: [CountKind: Int]] = [:]
        for item in items {
            perSource[item.source, default: 0] += 1
            perKind[item.source, default: [:]][item.countKind, default: 0] += 1
        }
        var seen = Set<FeedSource>()
        let all = (sources + perSource.keys.sorted { $0.id < $1.id }).filter { seen.insert($0).inserted }
        return all
            .map { SourceCount(source: $0, count: perSource[$0] ?? 0, isHidden: isHidden($0), authors: [], kinds: perKind[$0] ?? [:]) }
            .filter { $0.count > 0 || $0.isHidden }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
    }

    /// Posts the page should show (hidden ones removed).
    func filtered<Item: Countable>(_ posts: [Item]) -> [Item] { posts.filter { !isHidden($0) } }

    /// The one-source case the Elm bar handles: with a single source the chips are the *authors*.
    func isSingleSource(_ chips: [SourceCount]) -> Bool { chips.count == 1 }
}
