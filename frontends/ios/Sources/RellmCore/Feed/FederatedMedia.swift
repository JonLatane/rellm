import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The videos, tracks and pictures of Mastodon and Bluesky *posts*, for the Video, Audio and Images pages (the web app's `Shared.Federation.Media`).
/// Neither network has a media library to list, nor a way to ask for just the posts with a video in them, so these read posts and
/// keep the ones that have what the page lists, a few pages at a time until enough turned up (`collect`).
enum FederatedMedia {
    /// How many items one load tries to find before it stops reading on.
    static let wanted = 12
    /// The most pages of posts one load reads: a source with next to no video mustn't be searched forever.
    static let maxPages = 5
    /// Nor for longer than this: the page's next load waits for this one.
    static let patience: TimeInterval = 10

    struct Page: Sendable {
        var items: [MediaItem]
        /// Where the next load goes on; nil once the source has run out.
        var next: String?
    }

    /// The hashtag a search asks Mastodon for (its posts can't be searched without signing in): the first word, as a tag is spelled.
    /// Nil when that leaves nothing.
    static func hashtag(_ search: String) -> String? {
        let word = search.split(whereSeparator: \.isWhitespace).first ?? ""
        let tag = word.filter { $0.isLetter || $0.isNumber || $0 == "_" }
        return tag.isEmpty ? nil : String(tag)
    }

    /// Every `kind` attachment of `posts`, in their order. Media its author marked sensitive is left out: the page has nowhere to warn.
    static func items(in posts: [FeedPost], kind: MediaKind) -> [MediaItem] {
        posts.filter { !$0.sensitive }.flatMap { post in
            post.media.compactMap { media in
                let item = MediaItem(attachment: media, of: post)
                return item.kind == kind ? item : nil
            }
        }
    }

    /// Reads `source` (a page of posts, and the cursor after it) from `cursor` until there are `wanted` items, it runs out, or it has
    /// been asked enough. A page that fails after something was found ends the load there, and the next one asks for that page again.
    static func collect(
        kind: MediaKind, from cursor: String?, now: () -> Date = { Date() }, page: (String?) async throws -> FeedLoader.Page
    ) async throws -> Page {
        let started = now()
        var found: [MediaItem] = []
        var cursor = cursor
        for _ in 0..<maxPages {
            let result: FeedLoader.Page
            do {
                result = try await page(cursor)
            } catch {
                if found.isEmpty || Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
                return Page(items: found, next: cursor)
            }
            found += items(in: result.posts, kind: kind)
            cursor = result.next
            if cursor == nil || found.count >= wanted || now().timeIntervalSince(started) >= patience { break }
        }
        return Page(items: found, next: cursor)
    }

    /// What to call an attachment with no description of its own: the start of its post's text (or of its content warning).
    static func title(of post: FeedPost, limit: Int = 90) -> String? {
        let text = post.contentWarning ?? post.content.map(\.plainText).joined(separator: " ")
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty else { return nil }
        return line.count > limit ? line.prefix(limit) + "…" : line
    }

    /// An author's name without the custom emoji a line of plain text can't draw.
    static func plainName(_ author: FeedAuthor) -> String {
        let bare = author.emoji.keys.reduce(author.name) { $0.replacingOccurrences(of: ":\($1):", with: "") }.trimmingCharacters(in: .whitespaces)
        return bare.isEmpty ? author.handle : bare
    }
}

extension MediaItem {
    /// A file shown in the thing it is attached to. One of `post` on Mastodon or Bluesky is starred and saved by that post.
    init(attachment media: FeedMedia, source: FeedSource, in post: FeedPost?) {
        self.init(attachment: media, source: source)
        if source.kind != .rellm { carrier = post.map(CarrierPost.init) }
    }

    /// A file attached to `post`, on a page that lists the file rather than the post: it is called after the post, says whose it is
    /// and when, and leads back to it. (A Mastodon `gifv` is a video like any other here, as on the web.)
    init(attachment media: FeedMedia, of post: FeedPost) {
        self.init(attachment: media, source: post.source)
        if title == MediaItem.untitled(kind) { name = FederatedMedia.title(of: post) }
        if kind == .image && thumbnailURL == nil { thumbnailURL = viewURL }
        isLoopingClip = false
        author = post.author
        authorName = FederatedMedia.plainName(post.author)
        createdAt = post.createdAt
        postId = post.sourceId
        carrier = CarrierPost(post: post)
    }
}

extension FeedLoader {
    /// The networks beside Rellm that the page for `kind` reads: every Mastodon instance and Bluesky the reader has on. Bluesky's posts
    /// carry no audio.
    static func mediaSources(book: AccountBook, mainHost: String, kind: MediaKind?) -> [FeedSource] {
        guard let kind, kind != .other else { return [] }
        return sources(book: book, mainHost: mainHost, mode: .recent).filter { $0.kind == .mastodon || ($0.kind == .bluesky && kind != .audio) }
    }

    /// The next `kind` items of a Mastodon instance or Bluesky. A search is a hashtag on Mastodon, a search of posts on Bluesky; without
    /// one these are the instance's own latest posts with media, and Bluesky's "What's Hot".
    func mediaPage(source: FeedSource, kind: MediaKind, cursor: String?, search: String) async throws -> FederatedMedia.Page {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        switch source.kind {
        case .rellm:
            return FederatedMedia.Page(items: [], next: nil)
        case .mastodon:
            let tag = FederatedMedia.hashtag(text)
            // (Words with nothing a hashtag can be made of find nothing, rather than everything.)
            if tag == nil && !text.isEmpty { return FederatedMedia.Page(items: [], next: nil) }
            return try await FederatedMedia.collect(kind: kind, from: cursor) { try await mastodonMedia(source, tag: tag, cursor: $0) }
        case .bluesky:
            return try await FederatedMedia.collect(kind: kind, from: cursor) {
                try await page(source: source, mode: .popular, cursor: $0, search: text)
            }
        }
    }

    private func mastodonMedia(_ source: FeedSource, tag: String?, cursor: String?) async throws -> Page {
        let api = accounts.mastodonAPI
        let account = await accounts.book.enabledMastodon.first { $0.instanceHost == source.host }
        let result: MastodonAPI.Page
        if let account {
            result = try await accounts.performMastodon(accountId: account.id) { account in
                try await api.timeline(.media(tag: tag), instance: source.host, token: account.accessToken, cursor: cursor, limit: 40)
            }
        } else {
            result = try await api.timeline(.media(tag: tag), instance: source.host, token: nil, cursor: cursor, limit: 40)
        }
        let adapter = MastodonAdapter(instance: source.host)
        return Page(posts: result.statuses.compactMap { adapter.post($0) }, next: result.next)
    }
}

/// A media item in the Countabilibar's terms. An item whose author the server didn't name can't be counted, only hidden with its server.
struct CountedMedia: Countable {
    let source: FeedSource
    let author: FeedAuthor
    let countKind: CountKind
    var boostedBy: FeedAuthor? { nil }

    init?(_ item: MediaItem) {
        guard let author = item.author else { return nil }
        source = item.source
        self.author = author
        countKind = item.kind == .video ? .video : (item.kind == .audio ? .track : .image)
    }
}

extension Countabilibar {
    func isHidden(_ item: MediaItem) -> Bool { CountedMedia(item).map { isHidden($0) } ?? isHidden(item.source) }
}
