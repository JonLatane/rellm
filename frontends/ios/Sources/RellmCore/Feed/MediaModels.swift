import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What kind of file a media item is, from its content type: what decides which page lists it and how it plays.
enum MediaKind: String, Sendable, CaseIterable {
    case video, audio, image, other

    init(contentType: String) {
        let type = contentType.lowercased()
        if type.hasPrefix("video/") { self = .video }
        else if type.hasPrefix("audio/") { self = .audio }
        else if type.hasPrefix("image/") { self = .image }
        else { self = .other }
    }

    /// `GetMedia`'s `content_type` filter for the page (a wildcard subtype), `nil` for every kind.
    var contentTypeFilter: String? {
        switch self {
        case .video: return "video/*"
        case .audio: return "audio/*"
        case .image: return "image/*"
        case .other: return nil
        }
    }
}

/// One media item (`Media`) on one Rellm server, in the shape the media pages draw.
struct MediaItem: Identifiable, Equatable, Hashable, Sendable {
    struct Credit: Equatable, Hashable, Sendable {
        var label: String
        var value: String
    }

    /// Globally unique: `<host>/<media id>`.
    var id: String
    var mediaId: String
    var source: FeedSource
    var name: String?
    var description: String?
    var contentType: String
    var kind: MediaKind
    var authorId: String?
    var authorName: String?
    var createdAt: Date?
    /// Every stored copy's bytes together (what the item costs its owner's storage).
    var totalBytes: UInt64
    var originalBytes: UInt64
    var credits: [Credit]
    /// A still to show in a grid: a picture's medium copy, a video's poster frame, an audio track's cover art or waveform.
    var thumbnailURL: URL?
    /// A picture sized for a full screen (an image's large copy, else its medium one, else the original).
    var viewURL: URL?
    /// The file itself (token-less: private media is authorized when it is drawn or played, `MediaAuthorizer`).
    var fileURL: URL?
    var generated: Bool
    var visibility: Rellm_Visibility
    /// An external URL (federated media): never gets a Rellm token.
    var isExternal: Bool
    /// A silent clip that loops by itself (a Mastodon `gifv`), played by `GifvPlayer` rather than the video player.
    var isLoopingClip = false
    /// A picture's or video's width over its height, if its server says.
    var aspectRatio: Double?
    /// Whose it is, with what a link to them needs (`authorName` is the same person as plain text).
    var author: FeedAuthor?
    /// The Mastodon or Bluesky post it came in, by its ID on `source` (nil for a file of a library).
    var postId: String?
    /// That post, which is what starring or saving the file does it to.
    var carrier: CarrierPost?
    /// A video its server is still making the first copies of (`VideoProcessing`).
    var isProcessing = false

    /// What to call it when it has no name.
    var title: String {
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        return Self.untitled(kind)
    }

    static func untitled(_ kind: MediaKind) -> String { "Untitled \(kind == .other ? "file" : kind.rawValue)" }

    /// "Artist - Album", or whichever there is; for a track's second line.
    var byline: String? {
        let parts = [credits.first { $0.label == "Artist" }?.value, credits.first { $0.label == "Album" }?.value].compactMap { $0 }
        return parts.isEmpty ? authorName : parts.joined(separator: " – ")
    }
}

extension MediaItem {
    /// A file attached to a post (a Mastodon `video`/`gifv`/`audio`/`image`, a Bluesky HLS playlist or picture, a Rellm post's own
    /// file), in the shape the in-app players and the photo gallery take: `fileURL` is the address as the post gave it (a Rellm
    /// server's own `/media/...` gets the reader's token when it is played or drawn, `MediaAuthorizer`; every other host never
    /// does). The ID is the address itself (the library's `host/mediaId` for a file on a Rellm server), so a video picks up where the reader left it wherever it is shown.
    init(attachment media: FeedMedia, source: FeedSource) {
        let kind: MediaKind
        switch media.kind {
        case .image: kind = .image
        case .video: kind = .video
        case .audio: kind = .audio
        case .other: kind = .other
        }
        let contentType = kind == .other ? "application/octet-stream" : "\(kind.rawValue)/*"
        // A file on the Rellm server the post is from is the same media the library lists, so it takes the library's identity
        // (and so its saved position); anything else is known by its address.
        var id = "attachment/\(media.url.absoluteString)"
        var mediaId = media.url.absoluteString
        if source.kind == .rellm, media.url.host?.lowercased() == source.host.lowercased() {
            let parts = media.url.pathComponents
            if parts.count == 3, parts[1] == "media", !parts[2].isEmpty {
                id = "\(source.host)/\(parts[2])"
                mediaId = parts[2]
            }
        }
        self.init(
            id: id, mediaId: mediaId, source: source,
            name: media.alt.isEmpty ? nil : media.alt, description: nil, contentType: contentType, kind: kind,
            authorId: media.ownerId, authorName: nil, createdAt: nil, totalBytes: 0, originalBytes: 0, credits: [],
            thumbnailURL: media.previewURL, viewURL: kind == .image ? media.url : nil, fileURL: media.url, generated: false,
            visibility: .globalPublic, isExternal: source.kind != .rellm)
        isLoopingClip = media.isLooping && kind == .video
        aspectRatio = media.aspectRatio
        isProcessing = media.isProcessing
    }
}

/// `Rellm_Media` -> `MediaItem` for one server.
struct MediaAdapter: Sendable {
    let endpoint: ServerEndpoint

    var source: FeedSource { FeedSource(kind: .rellm, host: endpoint.host) }

    func item(_ media: Rellm_Media) -> MediaItem {
        let original = media.sizes.first { $0.conversion == .original } ?? media.sizes.first
        let contentType = original?.contentType ?? ""
        let kind = MediaKind(contentType: contentType)
        let external = media.hasURL && Self.externalURL(media.url) != nil
        let name = media.hasName ? media.name : nil
        let description = media.hasDescription_p ? media.description_p : nil
        var item = MediaItem(
            id: "\(endpoint.host)/\(media.id)", mediaId: media.id, source: source,
            name: name, description: description, contentType: contentType, kind: kind,
            authorId: media.hasAuthor ? media.author.userID : nil,
            authorName: media.hasAuthor ? Self.authorName(media.author) : nil,
            createdAt: media.hasCreatedAt ? media.createdAt.date : nil,
            totalBytes: media.sizes.reduce(UInt64(0)) { $0.addingReportingOverflow($1.sizeBytes).overflow ? UInt64.max : $0 + $1.sizeBytes }, originalBytes: original?.sizeBytes ?? 0,
            credits: Self.credits(media.metadata, has: media.hasMetadata),
            thumbnailURL: thumbnail(media, kind: kind), viewURL: viewURL(media, kind: kind), fileURL: fileURL(media),
            generated: media.generated, visibility: media.visibility, isExternal: external)
        if let original, original.hasAspectRatio, kind != .audio { item.aspectRatio = Double(original.aspectRatio) }
        item.isProcessing = VideoProcessing.isPending(media.sizes, processed: media.processed, isExternal: external)
        if media.hasAuthor { item.author = RellmAdapter(endpoint: endpoint).author(media.author) }
        return item
    }

    /// An `https://` URL only: `url` is something a server (or another network's user) wrote.
    static func externalURL(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    private func fileURL(_ media: Rellm_Media) -> URL? {
        if media.hasURL, let url = Self.externalURL(media.url) { return url }
        return endpoint.mediaURL(id: media.id)
    }

    private func viewURL(_ media: Rellm_Media, kind: MediaKind) -> URL? {
        guard kind == .image else { return nil }
        if media.hasURL, let url = Self.externalURL(media.url) { return url }
        let conversions = Set(media.sizes.map(\.conversion))
        let size = conversions.contains(.large) ? "large" : (conversions.contains(.medium) ? "medium" : nil)
        return endpoint.mediaURL(id: media.id, size: size)
    }

    /// The still to draw: which copy exists decides what to ask for (an unknown `size` falls back to a differently sized
    /// *video*, never a picture, so a poster is only asked for when the server says it made one).
    private func thumbnail(_ media: Rellm_Media, kind: MediaKind) -> URL? {
        let conversions = Set(media.sizes.map(\.conversion))
        switch kind {
        case .image:
            if media.hasURL, let url = Self.externalURL(media.url) { return url }
            return endpoint.mediaURL(id: media.id, size: conversions.contains(.medium) ? "medium" : nil)
        case .video:
            for (conversion, size) in [(Rellm_MediaConversion.videoPreviewThumbnailMedium, "video_preview_medium"), (.videoPreviewThumbnailSmall, "video_preview_small"), (.videoPreviewThumbnailLarge, "video_preview_large")]
            where conversions.contains(conversion) { return endpoint.mediaURL(id: media.id, size: size) }
            return nil
        case .audio:
            if media.hasMetadata, media.metadata.hasCoverArtMediaID, let url = endpoint.mediaURL(id: media.metadata.coverArtMediaID, size: "medium") { return url }
            for (conversion, size) in [(Rellm_MediaConversion.audioCoverArtMedium, "audio_cover_art_medium"), (.audioPreviewThumbnailMedium, "audio_preview_medium"), (.audioPreviewThumbnailSmall, "audio_preview_small")]
            where conversions.contains(conversion) { return endpoint.mediaURL(id: media.id, size: size) }
            return nil
        case .other:
            return nil
        }
    }

    private static func authorName(_ author: Rellm_Author) -> String? {
        for candidate in [author.hasRealName ? author.realName : nil, author.hasUsername ? author.username : nil] {
            if let text = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
        }
        return nil
    }

    private static func credits(_ metadata: Rellm_MediaMetadata, has: Bool) -> [MediaItem.Credit] {
        guard has else { return [] }
        let fields: [(String, Bool, String)] = [
            ("Artist", metadata.hasArtist, metadata.artist), ("Album", metadata.hasAlbum, metadata.album),
            ("Composer", metadata.hasComposer, metadata.composer), ("Director", metadata.hasDirector, metadata.director),
            ("Producer", metadata.hasProducer, metadata.producer), ("Starring", metadata.hasStarring, metadata.starring),
            ("Cast", metadata.hasCast, metadata.cast), ("Crew", metadata.hasCrew, metadata.crew),
            ("Narrator", metadata.hasNarrator, metadata.narrator), ("Publisher", metadata.hasPublisher, metadata.publisher),
        ]
        return fields.compactMap { label, present, value in
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return present && !text.isEmpty ? MediaItem.Credit(label: label, value: text) : nil
        }
    }
}

// MARK: - A page of media from several servers

/// The media pages' list: every enabled server's pages merged, newest first. Each server is asked for its next page
/// only while it has one; a server that fails holds nothing up (its chip says so).
struct MediaFeedState: Sendable, Equatable {
    struct SourceState: Equatable, Sendable {
        var nextPage = 0
        /// Where a Mastodon or Bluesky source goes on (they have no page numbers).
        var cursor: String?
        var hasMore = true
        var failed = false
    }

    private(set) var sources: [FeedSource: SourceState] = [:]
    private var loaded: [FeedSource: [MediaItem]] = [:]

    /// Whether the listing is a search: each server answers a search best match first, and that order is kept (it is
    /// merged across servers by rank, not sorted by date).
    private(set) var ranked = false

    /// Starts over with these servers.
    mutating func reset(sources newSources: [FeedSource], ranked isRanked: Bool = false) {
        sources = Dictionary(uniqueKeysWithValues: newSources.map { ($0, SourceState()) })
        loaded = [:]
        ranked = isRanked
    }

    /// Changes the servers without starting the others over: those in `resetting` (and new ones) start at their first page,
    /// those no longer listed are dropped.
    mutating func resync(sources newSources: [FeedSource], resetting: Set<FeedSource>) {
        let old = sources
        sources = Dictionary(uniqueKeysWithValues: newSources.map { ($0, resetting.contains($0) ? SourceState() : old[$0] ?? SourceState()) })
        loaded = loaded.filter { sources[$0.key] != nil && !resetting.contains($0.key) }
    }

    /// The servers still worth asking for another page.
    var pending: [FeedSource] { sources.filter { $0.value.hasMore && !$0.value.failed }.map(\.key).sorted { $0.id < $1.id } }

    var hasMore: Bool { !pending.isEmpty }

    func page(for source: FeedSource) -> Int { sources[source]?.nextPage ?? 0 }
    func cursor(for source: FeedSource) -> String? { sources[source]?.cursor }

    mutating func record(_ items: [MediaItem], hasMore: Bool, for source: FeedSource) {
        guard sources[source] != nil else { return }  // the list was reset while this was in flight
        var known = Set(loaded[source, default: []].map(\.id))
        loaded[source, default: []] += items.filter { known.insert($0.id).inserted }
        sources[source]?.nextPage += 1
        sources[source]?.hasMore = hasMore
        sources[source]?.failed = false
    }

    /// The same for a source that goes on from a cursor: no `next` is its end.
    mutating func record(_ items: [MediaItem], next: String?, for source: FeedSource) {
        record(items, hasMore: next != nil, for: source)
        sources[source]?.cursor = next
    }

    mutating func fail(_ source: FeedSource) {
        sources[source]?.failed = true
    }

    /// Forgets a deleted item.
    mutating func remove(id: String) {
        for source in loaded.keys { loaded[source]?.removeAll { $0.id == id } }
    }

    /// Shows an edited item as it is now, where it was.
    mutating func update(_ item: MediaItem) {
        for source in loaded.keys { loaded[source] = loaded[source]?.map { $0.id == item.id ? item : $0 } }
    }

    var failedSources: [FeedSource] { sources.filter { $0.value.failed }.map(\.key).sorted { $0.id < $1.id } }

    /// Everything loaded: newest first (undated last), a server's own order breaking ties -- or, for a search, each
    /// server's best-first order, the servers taking turns (every server's best, then every server's second best...).
    /// (A file two sources list -- one post seen from two Mastodon instances -- is there once.)
    var items: [MediaItem] {
        var seen = Set<String>()
        return merged.filter { seen.insert($0.id).inserted }
    }

    private var merged: [MediaItem] {
        if ranked {
            let lists = loaded.keys.sorted { $0.id < $1.id }.map { loaded[$0] ?? [] }
            let longest = lists.map(\.count).max() ?? 0
            return (0..<longest).flatMap { position in lists.compactMap { position < $0.count ? $0[position] : nil } }
        }
        return loaded.values.flatMap { $0 }.sorted {
            switch ($0.createdAt, $1.createdAt) {
            case (let a?, let b?) where a != b: return a > b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.id < $1.id
            }
        }
    }
}

// MARK: - Uploads

/// The requests of an upload (`ChunkedUpload`): the token goes in `Authorization` as is, and the file's name in `Filename`. The body is
/// the file, or a chunk of it.
enum MediaUpload {
    /// `key`: the client's own name for the upload, the same each time it asks to start it, so that the server doesn't start one twice when
    /// its answer is lost.
    static func request(
        _ step: ChunkedUpload.Step = .whole, endpoint: ServerEndpoint, token: String, filename: String, contentType: String, fileBytes: Int64 = 0, key: String = ""
    ) -> URLRequest? {
        guard var request = request(path: ChunkedUpload.path(step), endpoint: endpoint, token: token) else { return nil }
        if step == .whole || step == .start {
            request.setValue(headerSafe(filename), forHTTPHeaderField: "Filename")
            request.setValue(contentType.isEmpty ? "application/octet-stream" : contentType, forHTTPHeaderField: "Content-Type")
        } else {
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        }
        if step == .start {
            request.setValue(String(fileBytes), forHTTPHeaderField: "Upload-Length")
            if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "Upload-Key") }
        }
        return request
    }

    /// Lets the server drop what it has of an upload that was given up.
    static func cancelRequest(_ started: ChunkedUpload.Started, endpoint: ServerEndpoint, token: String) -> URLRequest? {
        request(path: ChunkedUpload.cancelPath(started), endpoint: endpoint, token: token)
    }

    private static func request(path: String, endpoint: ServerEndpoint, token: String) -> URLRequest? {
        guard let url = endpoint.url(path: path), !token.isEmpty else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(token, forHTTPHeaderField: "Authorization")
        return request
    }

    /// A header value is ASCII with no line breaks; anything else would make the request fail (or split the header).
    static func headerSafe(_ name: String) -> String {
        let cleaned = name.unicodeScalars.map { scalar -> Character in
            (scalar.isASCII && scalar.value >= 0x20 && scalar.value != 0x7F) ? Character(scalar) : "_"
        }
        let text = String(cleaned).trimmingCharacters(in: .whitespaces)
        return String((text.isEmpty ? "upload" : text).prefix(120))
    }
}

/// How far along a batch of uploads is, by bytes (so one big video isn't counted the same as a small photo).
struct UploadProgress: Equatable, Sendable {
    /// The size of every file in the batch, in upload order.
    private(set) var sizes: [Int64]

    init(sizes: [Int64]) { self.sizes = sizes.map { max(0, $0) } }

    var totalBytes: Int64 { sizes.reduce(0, +) }

    /// 0...1 while file `index` has had `sent` of its bytes sent (files before it are done). An empty batch is done.
    func fraction(fileIndex index: Int, sent: Int64) -> Double {
        let total = totalBytes
        guard total > 0 else { return sizes.isEmpty ? 1 : Double(max(0, min(index, sizes.count))) / Double(sizes.count) }
        let done = sizes.prefix(max(0, index)).reduce(0, +)
        let current = index >= 0 && index < sizes.count ? min(max(0, sent), sizes[index]) : 0
        return min(1, Double(done + current) / Double(total))
    }

    /// "42%".
    static func percent(_ fraction: Double) -> String { "\(Int((min(1, max(0, fraction)) * 100).rounded(.down)))%" }
}
