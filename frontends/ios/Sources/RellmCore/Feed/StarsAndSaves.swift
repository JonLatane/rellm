import Foundation
import SwiftProtobuf

// Stars (public, counted) and saves (private) of posts and media, on any of the three networks: what can be marked and by which ID, where a
// new mark goes, and what every switched-on server says. The rules are the web app's (`Shared.StarredPanel`) and the Android app's
// (`feed/StarsAndSaves.kt`); keep the three in step.

/// What can be put on a post or media item.
enum Mark: String, Sendable, CaseIterable { case star, save }

// MARK: - IDs

/// The one ID a post of any network has on every Rellm server (`FederatedPostRequest.post_id` in `protos/posts.proto`):
/// `{id}@{frontend host}`, `{did}~{rkey}@bluesky`, or `{id}@mastodon:{instance}` as *the instance it was posted on* numbers it. The rules
/// are `FederatedPostId`'s in the backend and `Shared.Federation.PostId`'s in the web app.
enum FederatedPostId {
    static func of(source: FeedSource, sourceId: String, permalink: URL?) -> String {
        switch source.kind {
        case .rellm:
            return "\(sourceId)@\(source.host.lowercased())"
        case .bluesky:
            return "\(blueskyRouteId(sourceId))@bluesky"
        case .mastodon:
            // A status has another ID on every instance: one read through some other instance goes by its public address, which has the ID
            // it was given where it was posted.
            return permalink.flatMap(mastodonOrigin) ?? "\(sourceId)@mastodon:\(source.host.lowercased())"
        }
    }

    static func of(_ post: FeedPost) -> String { of(source: post.source, sourceId: post.sourceId, permalink: post.permalink) }

    /// Where to read the post an ID names, and its ID there; nil for anything that isn't one.
    static func parse(_ id: String) -> (source: FeedSource, sourceId: String)? {
        let parts = id.split(separator: "@", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        if parts[1] == "bluesky" {
            let halves = parts[0].split(separator: "~", omittingEmptySubsequences: false).map(String.init)
            guard halves.count == 2, !halves[0].isEmpty, !halves[1].isEmpty else { return nil }
            return (.bluesky, "at://\(halves[0])/app.bsky.feed.post/\(halves[1])")
        }
        if parts[1].hasPrefix("mastodon:") {
            let instance = String(parts[1].dropFirst("mastodon:".count))
            return instance.isEmpty ? nil : (FeedSource(kind: .mastodon, host: instance), parts[0])
        }
        return (FeedSource(kind: .rellm, host: parts[1]), parts[0])
    }

    private static func blueskyRouteId(_ uri: String) -> String {
        uri.hasPrefix("at://") ? uri.dropFirst("at://".count).replacingOccurrences(of: "/app.bsky.feed.post/", with: "~") : uri
    }

    /// `https://{instance}/@{name}/{id}`, `https://{instance}/users/{name}/statuses/{id}` or
    /// `https://{instance}/ap/users/{number}/statuses/{id}` as `{id}@mastodon:{instance}`.
    private static func mastodonOrigin(_ url: URL) -> String? {
        let parts = url.absoluteString.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 5, parts[0] == "https:", parts[1].isEmpty, !parts[2].isEmpty else { return nil }
        // `/@name@elsewhere/{id}` is an instance's own page for someone else's status, so not its origin.
        let isPage = parts.count == 5 && parts[3].hasPrefix("@") && !parts[3].dropFirst().contains("@")
        let isObject = (parts.count == 7 && parts[3] == "users" && parts[5] == "statuses")
            || (parts.count == 8 && parts[3] == "ap" && parts[4] == "users" && parts[6] == "statuses")
        guard isPage || isObject, let id = parts.last, !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return "\(id)@mastodon:\(parts[2].lowercased())"
    }
}

/// The same for a Rellm server's media items: `{media id}@{frontend host}`, with `media:` in front wherever it stands beside post IDs (a
/// media item and a post of one server can have the same ID). A Mastodon or Bluesky file has none: the post it is in is what gets marked.
enum FederatedMediaId {
    private static let prefix = "media:"

    static func of(host: String, mediaId: String) -> String { "\(prefix)\(mediaId)@\(host.lowercased())" }

    static func isMedia(_ id: String) -> Bool { id.hasPrefix(prefix) }

    static func parse(_ id: String) -> (source: FeedSource, mediaId: String)? {
        guard isMedia(id), let (source, mediaId) = FederatedPostId.parse(String(id.dropFirst(prefix.count))), source.kind == .rellm else { return nil }
        return (source, mediaId)
    }

    /// The ID to use in a request to the Rellm server `server`: plain on its own server.
    static func onServer(_ server: String, _ id: String) -> String {
        guard let (source, mediaId) = parse(id) else { return id }
        return source.host == server.lowercased() ? mediaId : "\(mediaId)@\(source.host)"
    }

    /// The other way round: the ID of an item that `server` named.
    static func named(by server: String, _ mediaId: String) -> String {
        mediaId.contains("@") ? prefix + mediaId : of(host: server, mediaId: mediaId)
    }
}

// MARK: - What is marked

/// A post, event date or media item as something to star or save.
struct Markable: Equatable, Hashable, Sendable {
    /// `FederatedPostId` or `FederatedMediaId`.
    var id: String
    var source: FeedSource
    /// Its ID on `source`.
    var sourceId: String
    /// The stars it was read with: its own server's, or its network's. None for media, whose stars are always asked for.
    var count = 0
    /// Whether the account it was read as (on its own Rellm server) has marked it.
    var starred = false
    var saved = false
    /// When it was read (`FeedPost.readAt`); nil for one that is only named.
    var readAt: Date?

    var isMedia: Bool { FederatedMediaId.isMedia(id) }

    func has(_ mark: Mark) -> Bool { mark == .star ? starred : saved }
}

extension FeedPost {
    var markable: Markable {
        Markable(id: FederatedPostId.of(self), source: source, sourceId: sourceId, count: likeCount, starred: starredHere, saved: savedHere, readAt: readAt)
    }
}

extension MediaItem {
    /// What starring or saving it marks, with the post when that is one of another network.
    var marked: (item: Markable, post: FeedPost?)? {
        if let carrier { return (carrier.post.markable, carrier.post) }
        return markable.map { ($0, nil) }
    }

    /// A library's item. Nil for a file of another network, or an address nobody's library has: `carrier` is what those are marked by.
    var markable: Markable? {
        guard source.kind == .rellm, carrier == nil, !mediaId.isEmpty, !mediaId.contains("/") else { return nil }
        return Markable(id: FederatedMediaId.of(host: source.host, mediaId: mediaId), source: source, sourceId: mediaId)
    }
}

/// The Mastodon or Bluesky post a media item came in, which is what its star and save buttons mark. (Items are compared by address, not
/// by their posts' text.)
struct CarrierPost: Hashable, Sendable {
    let post: FeedPost
    static func == (a: CarrierPost, b: CarrierPost) -> Bool { a.post.id == b.post.id }
    func hash(into hasher: inout Hasher) { hasher.combine(post.id) }
}

// MARK: - Where a mark goes

/// Where a star or save is kept. A new one goes to exactly one place, so that nobody's star counts twice; taking one off takes it off
/// everywhere it is.
enum MarkPlace: Equatable, Hashable, Sendable {
    case device
    /// The post's own Rellm server.
    case ownServer(accountId: String)
    /// A Rellm server that keeps it under its federated ID -- or an item of media's own, which has only the one way.
    case otherServer(accountId: String, host: String)
    /// The Mastodon or Bluesky account's own favourites, likes, bookmarks.
    case network(accountId: String)

    var accountId: String? {
        switch self {
        case .device: return nil
        case .ownServer(let id), .otherServer(let id, _), .network(let id): return id
        }
    }
}

extension AccountBook {
    /// The Rellm servers that are switched on, whose stars therefore count.
    func shownRellmServers(main: String) -> [String] {
        rellmServers(main: main).filter { !isPaused(FeedSource(kind: .rellm, host: $0)) }
    }

    /// The signed-in, switched-on accounts that can star and save, in the Accounts panel's order.
    func markingAccounts(main: String, unsupported: Set<String> = []) -> [RellmAccount] {
        let shown = Set(shownRellmServers(main: main)).subtracting(unsupported)
        return accountRows.compactMap { row in
            guard case .rellm(let id) = row else { return nil }
            return rellm.first { $0.id == id && $0.enabled && !$0.needsPassword && shown.contains($0.host) }
        }
    }

    /// Where a new star or save goes: the account on the item's own server or network if there is one; else the first switched-on Rellm
    /// account, whose server keeps it under its federated ID; else a star is this device's (and an unauthenticated one on the post's
    /// own Rellm server), while a save needs an account, and so does anything on media.
    func markPlace(_ mark: Mark, _ item: Markable, main: String, unsupported: Set<String> = []) -> MarkPlace? {
        if let network = serverStarAccountId(for: item.source) { return .network(accountId: network) }
        let accounts = markingAccounts(main: main, unsupported: unsupported)
        if item.source.kind == .rellm, let own = accounts.first(where: { $0.host.lowercased() == item.source.host.lowercased() }) {
            return item.isMedia ? .otherServer(accountId: own.id, host: own.host) : .ownServer(accountId: own.id)
        }
        if let first = accounts.first { return .otherServer(accountId: first.id, host: first.host) }
        return mark == .star && !item.isMedia ? .device : nil
    }
}

// MARK: - What the servers say

/// What one Rellm server says about an item: its stars there, and whether the account it was asked as has marked it.
struct MarkSay: Equatable, Sendable {
    var count = 0
    var starred = false
    var saved = false

    func has(_ mark: Mark) -> Bool { mark == .star ? starred : saved }

    /// As the server will say it once the mark is on (or off).
    func with(_ mark: Mark, _ on: Bool) -> MarkSay {
        guard has(mark) != on else { return self }
        var next = self
        switch mark {
        case .star:
            next.starred = on
            next.count = max(0, count + (on ? 1 : -1))
        case .save:
            next.saved = on
        }
        return next
    }
}

/// What every switched-on server says about everything shown so far. An item's count is its own (its server's or network's) plus the stars
/// on every *other* server that is switched on, which is what makes counts move as servers are switched on and off.
struct StarsState: Equatable, Sendable {
    private struct Server: Equatable, Sendable {
        /// Who it was asked as (nil: nobody). What it told one account says nothing to another.
        var account: String?
        var asked: Set<String> = []
        var says: [String: MarkSay] = [:]
    }

    /// At most this many IDs to a request (a server refuses more than 500).
    static let batch = 200

    private var servers: [String: Server] = [:]
    private var shown: Set<String> = []
    /// What a post's own server said after a mark was put on it or taken off here, over what the copies of it on screen were read with.
    private var own: [String: Own] = [:]

    private struct Own: Equatable, Sendable {
        var say: MarkSay
        /// The star was given (or taken back) as nobody, which no copy of the post tells about itself.
        var anonymously = false
        /// A copy of the post read after this has the change in its count already, and maybe other people's.
        var at = Date()
    }
    /// Servers from before accounts could star or save.
    private(set) var unsupported: Set<String> = []

    /// Drops what servers that were switched off said, and what was said to another account; adds newly switched-on ones, with nothing
    /// asked of them yet. Returns whether anything changed.
    @discardableResult
    mutating func sync(book: AccountBook, main: String) -> Bool {
        let before = self
        var next: [String: Server] = [:]
        for host in book.shownRellmServers(main: main) {
            let account = book.activeRellmAccount(on: host)?.id
            if let known = servers[host], known.account == account {
                next[host] = known
            } else {
                next[host] = Server(account: account)
                own = own.filter { Self.host(of: $0.key) != host.lowercased() }
            }
        }
        servers = next
        unsupported = unsupported.filter { next[$0] != nil }
        return self != before
    }

    /// Notes that an item is on screen. Returns whether some server has yet to be asked about it.
    mutating func show(_ item: Markable) -> Bool { shown.insert(item.id).inserted }

    /// What to ask, server by server; it counts as asked from here on. An item's own server isn't asked about a post (which carries its
    /// stars), but is about media.
    mutating func takeRequests() -> [(host: String, account: String?, ids: [String])] {
        var requests: [(host: String, account: String?, ids: [String])] = []
        for host in servers.keys.sorted() where !unsupported.contains(host) {
            let missing = shown.filter { !(servers[host]?.asked.contains($0) ?? true) && (FederatedMediaId.isMedia($0) || Self.host(of: $0) != host.lowercased()) }.sorted()
            servers[host]?.asked.formUnion(missing)
            for start in stride(from: 0, to: missing.count, by: Self.batch) {
                requests.append((host, servers[host]?.account, Array(missing[start..<min(start + Self.batch, missing.count)])))
            }
        }
        return requests
    }

    /// Takes in an answer, unless the server was switched off or is asked as someone else by now.
    mutating func record(_ says: [String: MarkSay], from host: String, as account: String?) {
        guard servers[host]?.account == account else { return }
        servers[host]?.says.merge(says) { _, new in new }
    }

    /// A request that failed is asked again the next time something new is shown -- but never of a server that can't answer it.
    mutating func fail(_ ids: [String], from host: String, as account: String?, unsupported isUnsupported: Bool) {
        if isUnsupported { unsupported.insert(host) }
        guard servers[host]?.account == account else { return }
        servers[host]?.asked.subtract(ids)
    }

    mutating func markUnsupported(_ host: String) { unsupported.insert(host) }

    /// Everything is asked again (a pull to refresh).
    mutating func forget() {
        own = [:]
        for host in servers.keys { servers[host]?.asked = [] }
    }

    /// What `item`'s own server says about it now.
    private func ownSay(_ item: Markable) -> MarkSay {
        guard let known = own[item.id] else { return MarkSay(count: item.count, starred: item.starred, saved: item.saved) }
        // (One that arrived since, but still has the reader's star the old way, was asked for before.)
        if let readAt = item.readAt, readAt > known.at, known.anonymously || known.say.starred == item.starred { return MarkSay(count: item.count, starred: known.say.starred, saved: known.say.saved) }
        return known.say
    }

    func count(_ item: Markable) -> Int {
        servers.values.reduce(ownSay(item).count) { $0 + ($1.says[item.id]?.count ?? 0) }
    }

    /// The stars from Rellm servers other than the item's own.
    func countElsewhere(_ item: Markable) -> Int { servers.values.reduce(0) { $0 + ($1.says[item.id]?.count ?? 0) } }

    /// Whether some account of the reader's has marked it, as far as the servers have said.
    func has(_ mark: Mark, _ item: Markable) -> Bool {
        ownSay(item).has(mark) || servers.values.contains { $0.says[item.id]?.has(mark) ?? false }
    }

    /// The accounts that have, and where.
    func places(_ mark: Mark, _ item: Markable, accounts: [RellmAccount]) -> [MarkPlace] {
        accounts.compactMap { account in
            if account.host.lowercased() == item.source.host.lowercased(), item.source.kind == .rellm, !item.isMedia {
                return ownSay(item).has(mark) ? .ownServer(accountId: account.id) : nil
            }
            guard let server = servers[account.host], server.account == account.id, server.says[item.id]?.has(mark) ?? false else { return nil }
            return .otherServer(accountId: account.id, host: account.host)
        }
    }

    /// Shows a mark that was just asked for (and, called with `!on`, puts it back).
    mutating func apply(_ mark: Mark, _ on: Bool, _ item: Markable, at place: MarkPlace) {
        switch place {
        case .ownServer:
            guard isRead(item, as: place.accountId) else { return }
            own[item.id] = Own(say: ownSay(item).with(mark, on))
        case .device where item.source.kind == .rellm && mark == .star:
            // An unauthenticated star is only a number to the server.
            var say = ownSay(item)
            say.count = max(0, say.count + (on ? 1 : -1))
            own[item.id] = Own(say: say, anonymously: true)
        case .otherServer(let account, let host):
            guard servers[host]?.account == account else { return }
            let say = (servers[host]?.says[item.id] ?? MarkSay()).with(mark, on)
            servers[host]?.says[item.id] = say
        case .device, .network:
            break
        }
    }

    /// What the server answered is the truth, over what `apply` guessed.
    mutating func answer(_ say: MarkSay, _ item: Markable, at place: MarkPlace) {
        switch place {
        case .ownServer:
            // (Only while that account is still the one there: it says nothing about another's marks.)
            guard isRead(item, as: place.accountId) else { return }
            own[item.id] = Own(say: say)
        case .device:
            // Asked as nobody, so it says nothing about the reader's own marks.
            let before = ownSay(item)
            // Nor, if nobody may see the post, about its stars: none at all, where the reader's account was told of some, isn't an answer.
            if say.count == 0, before.count > 0, server(of: item)?.account != nil { return }
            own[item.id] = Own(say: MarkSay(count: say.count, starred: before.starred, saved: before.saved), anonymously: true)
        case .otherServer(let account, let host):
            record([item.id: say], from: host, as: account)
        case .network:
            break
        }
    }

    private func server(of item: Markable) -> Server? { servers.first { $0.key.lowercased() == item.source.host.lowercased() }?.value }
    private func isRead(_ item: Markable, as account: String?) -> Bool { server(of: item)?.account == account }

    private static func host(of id: String) -> String? { id.split(separator: "@").last.map(String.init) }
}

// MARK: - An account's list

/// One entry of an account's stars or saves. A Rellm server sends its own posts and media whole, and only names the ones of other servers
/// and networks: those are read when their row is.
struct MarkedItem: Identifiable, Equatable, Sendable {
    enum Content: Equatable, Sendable {
        case post(FeedPost)
        case media(MediaItem)
        case unread
    }

    /// `FederatedPostId` or `FederatedMediaId`.
    var id: String
    var source: FeedSource
    var sourceId: String
    var content: Content
    /// Nil on Mastodon and Bluesky, which don't say (their lists are in order).
    var markedAt: Date?

    var isMedia: Bool { FederatedMediaId.isMedia(id) }
    var post: FeedPost? { if case .post(let post) = content { return post } else { return nil } }

    init(post: FeedPost, markedAt: Date? = nil) {
        id = FederatedPostId.of(post)
        source = post.source
        sourceId = post.sourceId
        content = .post(post)
        self.markedAt = markedAt
    }

    init(media: MediaItem, markedAt: Date? = nil) {
        id = FederatedMediaId.of(host: media.source.host, mediaId: media.mediaId)
        source = media.source
        sourceId = media.mediaId
        content = .media(media)
        self.markedAt = markedAt
    }

    /// How an item marked here stands in its account's list: in full if the post is at hand, else named (its row reads it).
    init(marking item: Markable, post: FeedPost?) {
        id = item.id
        source = item.source
        sourceId = item.sourceId
        content = post.map(Content.post) ?? .unread
        markedAt = Date()
    }

    /// A post starred on this device.
    init(_ entry: StarredPosts.Entry) {
        id = FederatedPostId.of(source: entry.source, sourceId: entry.postId, permalink: entry.address.flatMap(URL.init(string:)))
        source = entry.source
        sourceId = entry.postId
        content = .unread
        markedAt = entry.starredAt
    }

    /// One that is only named; nil if the name isn't one.
    init?(id: String, markedAt: Date?) {
        if let (source, mediaId) = FederatedMediaId.parse(id) {
            self.source = source
            sourceId = mediaId
        } else if !FederatedMediaId.isMedia(id), let (source, sourceId) = FederatedPostId.parse(id) {
            self.source = source
            self.sourceId = sourceId
        } else {
            return nil
        }
        self.id = id
        content = .unread
        self.markedAt = markedAt
    }

    /// What is known of it without reading it.
    var markable: Markable {
        switch content {
        case .post(let post): return post.markable
        case .media(let media): return media.markable ?? Markable(id: id, source: source, sourceId: sourceId)
        case .unread: return Markable(id: id, source: source, sourceId: sourceId)
        }
    }

    /// Posts and media in one list, most recently marked first. If one kind has more than was read, what the other has from before the last
    /// item read is left out: it would stand where the unread ones belong. Media that is comes back apart, for the list of media alone.
    static func merge(posts: [MarkedItem], morePosts: Bool, media: [MarkedItem], moreMedia: Bool) -> (items: [MarkedItem], olderMedia: [MarkedItem]) {
        func readTo(_ items: [MarkedItem], _ more: Bool) -> Date { more ? items.compactMap(\.markedAt).min() ?? .distantPast : .distantPast }
        let from = max(readTo(posts, morePosts), readTo(media, moreMedia))
        func isRecent(_ item: MarkedItem) -> Bool { (item.markedAt ?? .distantPast) >= from }
        let items = (posts + media).filter(isRecent).enumerated()
            .sorted { a, b in
                let (x, y) = (a.element.markedAt ?? .distantPast, b.element.markedAt ?? .distantPast)
                return x == y ? a.offset < b.offset : x > y
            }
            .map(\.element)
        return (items, media.filter { !isRecent($0) })
    }
}

/// Someone who starred an item.
struct StarredBy: Identifiable, Equatable, Sendable {
    var person: FeedAuthor
    var at: Date
    var id: String { "\(person.source.id)/\(person.id)" }
}

// MARK: - The RPCs

extension MarkSay {
    init(_ post: Rellm_Post) {
        self.init(
            count: Int(post.unauthenticatedStarCount + post.authenticatedStarCount), starred: post.hasCurrentUserStarredAt, saved: post.hasCurrentUserSavedAt)
    }

    init(_ stars: Rellm_FederatedPostStars) {
        self.init(count: Int(stars.starCount + stars.unauthenticatedStarCount), starred: stars.hasCurrentUserStarredAt, saved: stars.hasCurrentUserSavedAt)
    }

    init(_ stars: Rellm_MediaStars) {
        self.init(count: Int(stars.starCount), starred: stars.hasCurrentUserStarredAt, saved: stars.hasCurrentUserSavedAt)
    }
}

extension RellmDataSource {
    /// Puts a mark on an item, or takes it off, as this data source's account. `federated`: this isn't the item's own server.
    func setMark(_ mark: Mark, _ on: Bool, _ item: Markable, federated: Bool) async throws -> MarkSay {
        let verb: String
        switch (mark, on) {
        case (.star, true): verb = "Star"
        case (.star, false): verb = "Unstar"
        case (.save, true): verb = "Save"
        case (.save, false): verb = "Unsave"
        }
        if item.isMedia {
            var request = Rellm_MediaStarRequest()
            request.mediaID = FederatedMediaId.onServer(endpoint.host, item.id)
            return MarkSay(try await call("\(verb)Media", request) as Rellm_MediaStars)
        }
        if federated {
            var request = Rellm_FederatedPostRequest()
            request.postID = item.id
            return MarkSay(try await call("\(verb)FederatedPost", request) as Rellm_FederatedPostStars)
        }
        var post = Rellm_Post()
        post.id = item.sourceId
        return MarkSay(try await call("\(verb)Post", post) as Rellm_Post)
    }

    /// What this server says about each of `ids` (posts and media together).
    func stars(on ids: [String]) async throws -> [String: MarkSay] {
        async let posts = postStars(ids.filter { !FederatedMediaId.isMedia($0) })
        async let media = mediaStars(ids.filter(FederatedMediaId.isMedia))
        let (ofPosts, ofMedia) = try await (posts, media)
        return ofPosts.merging(ofMedia) { first, _ in first }
    }

    private func postStars(_ ids: [String]) async throws -> [String: MarkSay] {
        guard !ids.isEmpty else { return [:] }
        var request = Rellm_GetFederatedStarsRequest()
        request.postIds = ids
        let response: Rellm_GetFederatedStarsResponse = try await call("GetFederatedStars", request)
        return Dictionary(response.stars.map { ($0.postID, MarkSay($0)) }) { first, _ in first }
    }

    private func mediaStars(_ ids: [String]) async throws -> [String: MarkSay] {
        guard !ids.isEmpty else { return [:] }
        var request = Rellm_GetMediaStarsRequest()
        request.mediaIds = ids.map { FederatedMediaId.onServer(endpoint.host, $0) }
        let response: Rellm_GetMediaStarsResponse = try await call("GetMediaStars", request)
        return Dictionary(response.stars.map { (FederatedMediaId.named(by: endpoint.host, $0.mediaID), MarkSay($0)) }) { first, _ in first }
    }

    /// The people who starred an item on this server, latest first, as far as the reader may see their profiles.
    func starredBy(_ id: String, page: Int) async throws -> (people: [StarredBy], hasMore: Bool) {
        let adapter = await adapter()
        func people(_ stars: [(Rellm_Author, Google_Protobuf_Timestamp)]) -> [StarredBy] {
            stars.map { StarredBy(person: adapter.author($0.0), at: $0.1.date) }
        }
        if FederatedMediaId.isMedia(id) {
            var request = Rellm_GetMediaStarsRequest()
            request.mediaIds = [FederatedMediaId.onServer(endpoint.host, id)]
            request.page = UInt32(page)
            let response: Rellm_GetMediaStarsResponse = try await call("GetMediaStars", request)
            return (people(response.starredBy.map { ($0.user, $0.starredAt) }), response.hasNextPage_p)
        }
        var request = Rellm_GetFederatedStarsRequest()
        request.postIds = [id]
        request.page = UInt32(page)
        let response: Rellm_GetFederatedStarsResponse = try await call("GetFederatedStars", request)
        return (people(response.starredBy.map { ($0.user, $0.starredAt) }), response.hasNextPage_p)
    }

    /// The account's stars or saves, posts and media in one list, latest first: up to `limit` of each. `hasMore`: there are others;
    /// `olderMedia`: what was read, but isn't in the list as there are posts to come before it (`MarkedItem.merge`).
    func marked(_ mark: Mark, limit: Int) async throws -> (items: [MarkedItem], olderMedia: [MarkedItem], hasMore: Bool) {
        async let posts = collect(limit: limit) { try await markedPosts(mark, page: $0) }
        async let media = collect(limit: limit) { try await markedMedia(mark, page: $0) }
        let (ofPosts, ofMedia) = try await (posts, media)
        let (items, olderMedia) = MarkedItem.merge(posts: ofPosts.items, morePosts: ofPosts.hasMore, media: ofMedia.items, moreMedia: ofMedia.hasMore)
        return (items, olderMedia, ofPosts.hasMore || ofMedia.hasMore)
    }

    private func collect(limit: Int, _ page: @Sendable (Int) async throws -> (items: [MarkedItem], hasMore: Bool)) async throws -> (items: [MarkedItem], hasMore: Bool) {
        var items: [MarkedItem] = []
        var number = 0
        while true {
            let next = try await page(number)
            items += next.items
            if !next.hasMore || items.count >= limit { return (items, next.hasMore) }
            number += 1
        }
    }

    private func markedPosts(_ mark: Mark, page: Int) async throws -> (items: [MarkedItem], hasMore: Bool) {
        let marked: [Rellm_MarkedPost]
        let hasMore: Bool
        if mark == .star {
            var request = Rellm_GetStarredPostsRequest()
            request.page = UInt32(page)
            let response: Rellm_GetStarredPostsResponse = try await call("GetStarredPosts", request)
            (marked, hasMore) = (response.posts, response.hasNextPage_p)
        } else {
            var request = Rellm_GetSavedPostsRequest()
            request.page = UInt32(page)
            let response: Rellm_GetSavedPostsResponse = try await call("GetSavedPosts", request)
            (marked, hasMore) = (response.posts, response.hasNextPage_p)
        }
        let adapter = await adapter()
        let items = marked.compactMap { entry -> MarkedItem? in
            if entry.hasPost { return MarkedItem(post: adapter.post(entry.post), markedAt: entry.markedAt.date) }
            return MarkedItem(id: entry.postID.contains("@") ? entry.postID : "\(entry.postID)@\(endpoint.host.lowercased())", markedAt: entry.markedAt.date)
        }
        return (items, hasMore)
    }

    private func markedMedia(_ mark: Mark, page: Int) async throws -> (items: [MarkedItem], hasMore: Bool) {
        let marked: [Rellm_MarkedMedia]
        let hasMore: Bool
        if mark == .star {
            var request = Rellm_GetStarredMediaRequest()
            request.page = UInt32(page)
            let response: Rellm_GetStarredMediaResponse = try await call("GetStarredMedia", request)
            (marked, hasMore) = (response.media, response.hasNextPage_p)
        } else {
            var request = Rellm_GetSavedMediaRequest()
            request.page = UInt32(page)
            let response: Rellm_GetSavedMediaResponse = try await call("GetSavedMedia", request)
            (marked, hasMore) = (response.media, response.hasNextPage_p)
        }
        let adapter = MediaAdapter(endpoint: endpoint)
        let items = marked.compactMap { entry -> MarkedItem? in
            if entry.hasMedia { return MarkedItem(media: adapter.item(entry.media), markedAt: entry.markedAt.date) }
            return MarkedItem(id: FederatedMediaId.named(by: endpoint.host, entry.mediaID), markedAt: entry.markedAt.date)
        }
        return (items, hasMore)
    }

    /// The dates of events whose own posts these are (what a starred event is), each as one calendar entry.
    func occasions(postIds: [String]) async throws -> [FeedEvent] {
        guard !postIds.isEmpty else { return [] }
        var request = Rellm_GetEventsRequest()
        request.occasionPostIds = postIds
        let response: Rellm_GetEventsResponse = try await call("GetEvents", request)
        let adapter = await adapter()
        return response.events.flatMap(adapter.events)
    }
}

extension AccountService {
    /// Adds a post to a connected account's Mastodon bookmarks or Bluesky saved posts, or takes it out.
    func setServerSave(_ saving: Bool, source: FeedSource, sourceId: String, permalink: URL?, accountId: String) async throws {
        switch source.kind {
        case .mastodon:
            let api = mastodonAPI
            let reference = try await mastodonReference(source: source, sourceId: sourceId, permalink: permalink, accountId: accountId)
            try await performMastodon(accountId: accountId) { account in
                let id = try await api.localStatusId(sourceId, reference: reference, account: account)
                _ = try await api.setBookmark(saving, id: id, instance: account.instanceHost, token: account.accessToken)
            }
        case .bluesky:
            let api = blueskyAPI
            try await performBluesky(accountId: accountId) { account in
                try await api.setBookmark(saving, uri: sourceId, pds: account.pdsHost, accessJwt: account.accessJwt)
            }
        case .rellm:
            throw AccountError.unknownAccount
        }
    }

    /// How the account's own instance can find a status that was read through another one: by its ActivityPub `uri` (from its origin
    /// instance; its web address if that can't be read). Nil when it was read through the account's own, where its ID will do.
    func mastodonReference(source: FeedSource, sourceId: String, permalink: URL?, accountId: String) async throws -> String? {
        guard let account = book.mastodon.first(where: { $0.id == accountId }) else { throw AccountError.unknownAccount }
        if account.instanceHost.lowercased() == source.host.lowercased() { return nil }
        let origin = try? await mastodonAPI.status(id: sourceId, instance: source.host, token: nil)
        guard let reference = origin?["uri"]?.text ?? permalink?.absoluteString else { throw MastodonError.http(404) }
        return reference
    }
}

extension MastodonAPI {
    /// The status's ID on the account's instance.
    func localStatusId(_ id: String, reference: String?, account: MastodonAccount) async throws -> String {
        guard let reference else { return id }
        guard let local = try await resolveStatusId(reference, instance: account.instanceHost, token: account.accessToken) else { throw MastodonError.http(404) }
        return local
    }
}

extension FeedLoader {
    /// One page of what a connected Mastodon account has bookmarked, newest first.
    func bookmarks(of account: MastodonAccount, cursor: String?) async throws -> Page {
        let api = accounts.mastodonAPI
        let adapter = MastodonAdapter(instance: account.instanceHost)
        let result = try await accounts.performMastodon(accountId: account.id) { account in
            try await api.bookmarks(instance: account.instanceHost, token: account.accessToken, cursor: cursor)
        }
        return Page(posts: result.statuses.compactMap { adapter.post($0) }, next: result.next)
    }

    /// One page of a connected Bluesky account's saved posts, newest first.
    func savedPosts(of account: BlueskyAccount, cursor: String?) async throws -> Page {
        let api = accounts.blueskyAPI
        let adapter = BlueskyAdapter()
        let result = try await accounts.performBluesky(accountId: account.id) { account in
            try await api.bookmarks(host: account.pdsHost, accessJwt: account.accessJwt, cursor: cursor)
        }
        // (A saved post that is gone comes without one.)
        return Page(posts: result.items.compactMap { $0["item"].flatMap(adapter.post) }, next: result.cursor)
    }
}
