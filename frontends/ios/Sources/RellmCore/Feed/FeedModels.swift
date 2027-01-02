import Foundation

/// Which network a post, event or user comes from.
enum SourceKind: String, Codable, Sendable { case rellm, mastodon, bluesky }

/// One place content is read from: a Rellm server, a Mastodon instance, or Bluesky.
struct FeedSource: Hashable, Codable, Sendable, Identifiable {
    var kind: SourceKind
    /// Rellm: the server host. Mastodon: the instance host. Bluesky: `bsky.app`.
    var host: String

    var id: String { "\(kind.rawValue):\(host)" }
    /// What the reader knows it as.
    var title: String { kind == .bluesky ? "Bluesky" : host }
    static let bluesky = FeedSource(kind: .bluesky, host: "bsky.app")
}

struct FeedAuthor: Equatable, Hashable, Sendable {
    /// Source-scoped and stable (a Rellm user ID, a Mastodon account ID, a Bluesky DID).
    var id: String
    var source: FeedSource
    var name: String
    /// `@user@host` / `handle.bsky.social`-style, for display.
    var handle: String
    var avatarURL: URL?
    var profile: ProfileRef?
    /// Custom emoji used in `name` (Mastodon).
    var emoji: [String: String] = [:]
}

enum FeedMediaKind: String, Sendable { case image, video, audio, other }

struct FeedMedia: Equatable, Hashable, Sendable {
    var kind: FeedMediaKind
    var url: URL
    /// A small preview for grids and posters.
    var previewURL: URL?
    var alt: String
    /// Width / height, when known (so a feed can reserve the right space before the image loads).
    var aspectRatio: Double?
    /// A silent clip that plays by itself and repeats, as an animated GIF does (Mastodon's `gifv`: a GIF it converted to MP4):
    /// no controls, no Picture in Picture, no sound.
    var isLooping = false
    /// `previewURL` is an audio track's waveform (the server's `AUDIO_PREVIEW_THUMBNAIL_*`, a square image meant to be squashed into a
    /// strip, as the web app draws it) rather than a picture to crop.
    var previewIsWaveform = false
    /// The user who uploaded it, on its Rellm server (nil elsewhere, or when the server doesn't say): they can edit it.
    var ownerId: String?
    /// A video its server is still making the first copies of (`VideoProcessing`).
    var isProcessing = false
}

/// A link card (Mastodon `card`, Bluesky `external` embed).
struct FeedLinkCard: Equatable, Hashable, Sendable {
    var url: URL
    var title: String
    var summary: String
    var imageURL: URL?
}

/// A user tagged in a Rellm post (see `Tag` in posts.proto). Only `approved` tags are shown to everyone; the author
/// and the tagged user also see `pending` ones.
struct FeedTag: Equatable, Hashable, Sendable {
    enum Status: Sendable { case approved, pending, rejected }
    var user: FeedAuthor
    var status: Status
}

/// What the signed-in account that read a post says about its own like and save: only present when the read was made *as* that account and the
/// network reported it (Mastodon's `favourited` and `bookmarked`, Bluesky's `viewer`). Without it the buttons can only know about marks this device made.
struct ViewerStar: Equatable, Sendable {
    /// The account that made the read (whose like this is).
    var accountId: String
    var liked: Bool
    /// Nil if the network didn't say.
    var saved: Bool?
    /// Bluesky: the like record's `at://` URI when liked (what an unlike deletes).
    var likeURI: String?
    /// When the request that carried this *began* (not when it was converted), so a write the reader made while it was in flight, or
    /// afterwards, isn't overruled by it.
    var readAt: Date
}

/// When a signed-in read's *latest attempt* began (a request retried after a token refresh is a new attempt): what a `ViewerStar`
/// is dated with. Marked at the top of each attempt, from inside the retried closure.
final class ReadClock: @unchecked Sendable {
    private let lock = NSLock()
    private var at = Date()
    func mark() { lock.withLock { at = Date() } }
    var value: Date { lock.withLock { at } }
}

/// A post from any source, in the one shape the feed draws. Adapters (`RellmPostAdapter`, `MastodonAdapter`,
/// `BlueskyAdapter`) build these; nothing outside them knows what the source looked like.
struct FeedPost: Identifiable, Equatable, Sendable {
    /// Globally unique: `<source id>/<post id>`.
    var id: String
    var sourceId: String
    var source: FeedSource
    var author: FeedAuthor
    var createdAt: Date
    var title: String?
    var content: [RichBlock]
    /// Mastodon content warning: the text shown instead of `content` until the reader opens it.
    var contentWarning: String?
    var sensitive: Bool = false
    var media: [FeedMedia] = []
    var card: FeedLinkCard?
    var replyCount: Int = 0
    /// Likes / favourites / stars.
    var likeCount: Int = 0
    /// Rellm: whether the account the post was read as, on its own server, has starred and saved it.
    var starredHere = false
    var savedHere = false
    /// When this copy was asked for, which tells whether its stars are from before or after one given here (`StarsState`).
    var readAt = Date()
    /// Rellm: the post belongs to one date of an event (it has no title of its own unless that date does).
    var isOccasion = false
    /// Reposts / boosts.
    var shareCount: Int = 0
    var permalink: URL?
    /// A Rellm post's own `link` (what it links to or quotes), as written.
    var link: String?
    var tags: [FeedTag] = []
    var boostedBy: FeedAuthor?
    /// The reading account's own like of this post, when the network said (see `ViewerStar`).
    var viewerStar: ViewerStar?
    /// When the post was last edited on its network (Mastodon's `edited_at`, Bluesky's `editedAt`); nil if never.
    var editedAt: Date?
    /// A quoted post or event (shown embedded).
    var quoted: [FeedPost] = []
    /// When the post reached the reader's feed, if that differs from when it was written: a boost or repost is listed at
    /// the time of the boost, not the original's. Ordering and paging use this (a timeline is in listing order).
    var listedAt: Date?
    var sortDate: Date { listedAt ?? createdAt }
    /// Used by "Popular" ordering: replies + likes + shares.
    var popularity: Int { replyCount + likeCount + shareCount }
}

/// A calendar event (a Rellm `Event` with its `Occasion`s), flattened to what a calendar needs.
struct FeedEvent: Identifiable, Equatable, Sendable {
    /// One per occasion: `<source id>/<event id>/<occasion id>`.
    var id: String
    var eventId: String
    var occasionId: String
    var source: FeedSource
    var author: FeedAuthor
    var title: String
    var content: [RichBlock]
    var startsAt: Date
    var endsAt: Date
    /// IANA zone the event happens in, when the server knows it.
    var timeZoneId: String?
    var location: String?
    var media: [FeedMedia] = []
    var permalink: URL?
    var goingCount: Int = 0
    var interestedCount: Int = 0
    /// More than one occasion in the event (a series).
    var occasionCount: Int = 1
    /// This date's own post as something to star or save, as on the web; nil for an event of another network.
    var markable: Markable?
}

extension FeedEvent {
    /// How long an event can last before the calendar's filter calls it "long" (as the web app's `longEventThresholdHours`).
    static let longEventDuration: TimeInterval = 24 * 3600

    /// Lasts more than a day: what makes a calendar's day-by-day grid hard to read.
    var isLong: Bool { endsAt.timeIntervalSince(startsAt) > Self.longEventDuration }
    func hasStarted(by now: Date) -> Bool { startsAt <= now }
    func hasEnded(by now: Date) -> Bool { endsAt <= now }

    /// What the Events filter ("▽" on the web) hides: in the calendar the long events, otherwise the ones already under way.
    func isHiddenByFilter(calendar: Bool, now: Date) -> Bool {
        calendar ? isLong : (hasStarted(by: now) && !hasEnded(by: now))
    }
}

/// What a user list shows.
struct FeedUser: Identifiable, Equatable, Sendable {
    var id: String
    var source: FeedSource
    var author: FeedAuthor
    var bio: String
    /// Is the viewer following them, if known.
    var following: Bool?
    /// Identity in a list mixing servers: `id` is the server's own, so two servers can share one.
    var listID: String { "\(source.id)/\(id)" }
}

/// A reply under a Mastodon or Bluesky post, with the replies under it.
struct FeedReply: Identifiable, Equatable, Sendable {
    var post: FeedPost
    var replies: [FeedReply]
    var id: String { post.id }
    var replyTotal: Int { replies.reduce(replies.count) { $0 + $1.replyTotal } }
}

/// A post of Mastodon or Bluesky with its conversation: what it replies to (oldest first) and the replies under it.
struct FeedThread: Equatable, Sendable {
    var ancestors: [FeedPost]
    var post: FeedPost
    var replies: [FeedReply]
    /// The conversation was longer than the page builds (too deep or too many replies): what is shown is the start of it.
    var repliesTruncated = false
    var replyTotal: Int { replies.reduce(replies.count) { $0 + $1.replyTotal } }
}
