import Foundation

/// Turns Bluesky's feed JSON into the app's source-neutral models.
struct BlueskyAdapter: Sendable {
    let source = FeedSource.bluesky
    /// Set when the JSON was read *as* this account: a post's `viewer` block (its own like) is only sent to an authenticated read.
    var viewerAccountId: String? = nil
    /// When the read began: made with the adapter, which loaders build before sending the request.
    var viewerReadAt = Date()

    func author(_ profile: JSON) -> FeedAuthor {
        let handle = profile["handle"]?.text ?? "unknown"
        return FeedAuthor(
            id: profile["did"]?.text ?? handle, source: source, name: profile["displayName"]?.text ?? handle, handle: "@\(handle)",
            avatarURL: MastodonAdapter.imageURL(profile["avatar"]?.text), profile: .bluesky(handle: handle))
    }

    /// A `feedViewPost` (`{post, reason?}`) or a bare `postView`.
    func post(_ item: JSON) -> FeedPost? {
        let view = item["post"] ?? item
        guard let uri = view["uri"]?.text, let authorJSON = view["author"] else { return nil }
        let record = view["record"] ?? .null
        let handle = authorJSON["handle"]?.text ?? ""
        let rkey = uri.split(separator: "/").last.map(String.init) ?? ""
        let embed = view["embed"]
        var post = FeedPost(
            id: "\(source.id)/\(uri)", sourceId: uri, source: source, author: author(authorJSON),
            createdAt: record["createdAt"]?.date ?? view["indexedAt"]?.date ?? Date(timeIntervalSince1970: 0), title: nil,
            content: Self.content(text: record["text"]?.string ?? "", facets: record["facets"]?.array ?? []),
            media: Self.media(embed), card: Self.card(embed),
            replyCount: view["replyCount"]?.int ?? 0, likeCount: view["likeCount"]?.int ?? 0, shareCount: view["repostCount"]?.int ?? 0,
            permalink: URL(string: "https://bsky.app/profile/\(handle)/post/\(rkey)"))
        post.sensitive = (view["labels"]?.array ?? []).contains { ["porn", "sexual", "nudity", "graphic-media", "gore"].contains($0["val"]?.text ?? "") }
        post.editedAt = view["editedAt"]?.date
        if let viewer = viewerAccountId, let state = view["viewer"], state != .null {
            let like = state["like"]?.text
            post.viewerStar = ViewerStar(accountId: viewer, liked: like != nil, saved: state["bookmarked"]?.bool, likeURI: like, readAt: viewerReadAt)
        }
        if let quoted = Self.quotedRecord(embed), let quote = self.post(quoted) { post.quoted = [quote] }
        if item["reason"]?["$type"]?.text == "app.bsky.feed.defs#reasonRepost", let by = item["reason"]?["by"] {
            post.boostedBy = author(by)
            post.listedAt = item["reason"]?["indexedAt"]?.date
        }
        return post
    }

    /// `getPostThread`'s `thread`: the post, the chain of posts above it (oldest first) and its replies, nested. A deleted,
    /// blocked or hidden post (anything without a `post`) is left out.
    func thread(_ response: JSON) -> FeedThread? {
        guard let node = response["thread"], node["post"] != nil, let main = post(node) else { return nil }
        var ancestors: [FeedPost] = []
        var parent = node["parent"]
        // The chain is as long as the server made it; this is only a guard against a malformed, looping one.
        while let current = parent, current["post"] != nil, ancestors.count < 100 {
            if let found = post(current) { ancestors.insert(found, at: 0) }
            parent = current["parent"]
        }
        func replies(_ node: JSON, depth: Int) -> [FeedReply] {
            guard depth < 50 else { return [] }
            return (node["replies"]?.array ?? []).compactMap { item in
                guard item["post"] != nil, let reply = post(item) else { return nil }
                return FeedReply(post: reply, replies: replies(item, depth: depth + 1))
            }
        }
        return FeedThread(ancestors: ancestors, post: main, replies: replies(node, depth: 0))
    }

    // MARK: Text with facets

    /// Applies Bluesky's rich-text facets -- link, mention and hashtag annotations over **UTF-8 byte ranges** of the
    /// text -- and turns line breaks into `lineBreak`s. Bad ranges (out of bounds, overlapping, splitting a character)
    /// are ignored rather than trusted.
    static func content(text: String, facets: [JSON]) -> [RichBlock] {
        guard !text.isEmpty else { return [] }
        let bytes = Array(text.utf8)
        struct Span { var start: Int; var end: Int; var inline: ([RichInline]) -> RichInline }
        var spans: [Span] = []
        for facet in facets {
            guard let start = facet["index"]?["byteStart"]?.int, let end = facet["index"]?["byteEnd"]?.int, start >= 0, end > start, end <= bytes.count,
                String(bytes: bytes[start..<end], encoding: .utf8) != nil
            else { continue }
            for feature in facet["features"]?.array ?? [] {
                switch feature["$type"]?.text {
                case "app.bsky.richtext.facet#link":
                    if let uri = feature["uri"]?.text, let safe = LinkSafety.safeURL(uri) {
                        spans.append(Span(start: start, end: end) { .link($0, url: safe) })
                    }
                case "app.bsky.richtext.facet#mention":
                    let label = String(decoding: bytes[start..<end], as: UTF8.self)
                    // The facet's DID is what the mention points at: the visible text can be abbreviated, and a handle can change.
                    let did = feature["did"]?.text.flatMap { $0.hasPrefix("did:") ? $0 : nil }
                    let handle = label.hasPrefix("@") ? String(label.dropFirst()) : label
                    spans.append(Span(start: start, end: end) { _ in .mention(label: label, profile: .bluesky(handle: did ?? handle.lowercased())) })
                case "app.bsky.richtext.facet#tag":
                    if let tag = feature["tag"]?.text {
                        spans.append(Span(start: start, end: end) { _ in .hashtag(tag) })
                    }
                default: continue
                }
                break  // the first understood feature wins
            }
        }
        spans.sort { $0.start < $1.start }
        var inlines: [RichInline] = []
        var cursor = 0
        func plain(_ range: Range<Int>) {
            let piece = String(decoding: bytes[range], as: UTF8.self)
            let lines = piece.components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                if index > 0 { inlines.append(.lineBreak) }
                if !line.isEmpty { inlines.append(.text(line, [])) }
            }
        }
        for span in spans where span.start >= cursor {
            if span.start > cursor { plain(cursor..<span.start) }
            let label = String(decoding: bytes[span.start..<span.end], as: UTF8.self)
            inlines.append(span.inline([.text(label, [])]))
            cursor = span.end
        }
        if cursor < bytes.count { plain(cursor..<bytes.count) }
        return [.paragraph(inlines)]
    }

    // MARK: Embeds

    /// `app.bsky.embed.images#view`, `video#view`, and the media half of `recordWithMedia#view`.
    static func media(_ embed: JSON?) -> [FeedMedia] {
        guard let embed else { return [] }
        switch embed["$type"]?.text {
        case "app.bsky.embed.images#view":
            return embed["images"]?.array.compactMap { image in
                guard let url = MastodonAdapter.imageURL(image["fullsize"]?.text ?? image["thumb"]?.text) else { return nil }
                let ratio = image["aspectRatio"].flatMap { ratio -> Double? in
                    guard let w = ratio["width"]?.double, let h = ratio["height"]?.double, h > 0 else { return nil }
                    return w / h
                }
                return FeedMedia(kind: .image, url: url, previewURL: MastodonAdapter.imageURL(image["thumb"]?.text), alt: image["alt"]?.text ?? "", aspectRatio: ratio)
            } ?? []
        case "app.bsky.embed.video#view":
            guard let url = MastodonAdapter.imageURL(embed["playlist"]?.text) else { return [] }
            let ratio = embed["aspectRatio"].flatMap { ratio -> Double? in
                guard let w = ratio["width"]?.double, let h = ratio["height"]?.double, h > 0 else { return nil }
                return w / h
            }
            return [FeedMedia(kind: .video, url: url, previewURL: MastodonAdapter.imageURL(embed["thumbnail"]?.text), alt: embed["alt"]?.text ?? "", aspectRatio: ratio)]
        case "app.bsky.embed.recordWithMedia#view":
            return media(embed["media"])
        default:
            return []
        }
    }

    static func card(_ embed: JSON?) -> FeedLinkCard? {
        var embed = embed
        if embed?["$type"]?.text == "app.bsky.embed.recordWithMedia#view" { embed = embed?["media"] }
        guard embed?["$type"]?.text == "app.bsky.embed.external#view", let external = embed?["external"],
            let raw = external["uri"]?.text, let safe = LinkSafety.safeURL(raw), let url = URL(string: safe)
        else { return nil }
        return FeedLinkCard(
            url: url, title: external["title"]?.text ?? safe, summary: external["description"]?.text ?? "",
            imageURL: MastodonAdapter.imageURL(external["thumb"]?.text))
    }

    /// The post a quote embeds, shaped like a `postView` so it can be adapted by the same code.
    static func quotedRecord(_ embed: JSON?) -> JSON? {
        var embed = embed
        if embed?["$type"]?.text == "app.bsky.embed.recordWithMedia#view" { embed = embed?["record"] }
        guard let record = embed?["record"], record["$type"]?.text == "app.bsky.embed.record#viewRecord" else { return nil }
        guard let uri = record["uri"], let author = record["author"], let value = record["value"] else { return nil }
        var fields: [String: JSON] = ["uri": uri, "author": author, "record": value]
        fields["indexedAt"] = record["indexedAt"] ?? .null
        fields["embed"] = record["embeds"]?[0] ?? .null
        return .object(fields)
    }
}
