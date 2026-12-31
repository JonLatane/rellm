import Foundation

/// Turns Mastodon's JSON (statuses, accounts) into the app's source-neutral models.
struct MastodonAdapter: Sendable {
    /// The instance the JSON came from (an account's own `acct` omits it for local users).
    let instance: String
    /// Set when the JSON was read *as* this account (with its token): a status's `favourited` is then that account's own like.
    var viewerAccountId: String? = nil
    /// When the read began: made with the adapter, which loaders build before sending the request.
    var viewerReadAt = Date()

    var source: FeedSource { FeedSource(kind: .mastodon, host: instance) }

    func author(_ account: JSON) -> FeedAuthor {
        let username = account["username"]?.text ?? "unknown"
        let acct = account["acct"]?.text ?? username
        let host = acct.contains("@") ? String(acct.split(separator: "@").last ?? "") : instance
        let name = account["display_name"]?.text ?? username
        return FeedAuthor(
            id: account["id"]?.text ?? acct, source: source, name: name, handle: "@\(username)@\(host)",
            avatarURL: Self.imageURL(account["avatar"]?.text),
            profile: .mastodon(username: username, instance: host.lowercased()),
            emoji: Self.emoji(account["emojis"]))
    }

    func post(_ status: JSON) -> FeedPost? {
        // A boost wraps the original: show the original, say who boosted it.
        if let original = status["reblog"] {
            guard var boosted = post(original) else { return nil }
            boosted.boostedBy = author(status["account"] ?? .null)
            boosted.listedAt = status["created_at"]?.date
            return boosted
        }
        guard let id = status["id"]?.text, let account = status["account"] else { return nil }
        let emoji = Self.emoji(status["emojis"])
        let parser = HTMLContentParser(emoji: emoji, base: URL(string: "https://\(instance)"))
        let warning = status["spoiler_text"]?.text
        let link = status["url"]?.text ?? status["uri"]?.text
        var post = FeedPost(
            id: "\(source.id)/\(id)", sourceId: id, source: source, author: author(account),
            createdAt: status["created_at"]?.date ?? Date(timeIntervalSince1970: 0), title: nil,
            content: parser.parse(status["content"]?.string ?? ""), contentWarning: warning,
            sensitive: status["sensitive"]?.bool ?? false,
            media: status["media_attachments"]?.array.compactMap(Self.media) ?? [],
            card: Self.card(status["card"]),
            replyCount: status["replies_count"]?.int ?? 0, likeCount: status["favourites_count"]?.int ?? 0,
            shareCount: status["reblogs_count"]?.int ?? 0,
            permalink: link.flatMap { LinkSafety.safeURL($0) }.flatMap { URL(string: $0) })
        post.editedAt = status["edited_at"]?.date
        if let viewer = viewerAccountId, let favourited = status["favourited"]?.bool {
            post.viewerStar = ViewerStar(accountId: viewer, liked: favourited, saved: status["bookmarked"]?.bool, likeURI: nil, readAt: viewerReadAt)
        }
        return post
    }

    /// How deep and how many replies a thread page builds from a remote context.
    static let maxReplyDepth = 30
    static let maxReplyNodes = 400

    /// The conversation around `status`: the posts above it and the posts below it as a tree (each status under the one its
    /// `in_reply_to_id` names; one whose parent isn't in the context is left out rather than guessed at).
    func thread(status: JSON, ancestors: [JSON], descendants: [JSON]) -> FeedThread? {
        guard let main = post(status), let mainId = status["id"]?.text else { return nil }
        var children: [String: [JSON]] = [:]
        for item in descendants {
            if let parent = item["in_reply_to_id"]?.text { children[parent, default: []].append(item) }
        }
        // A remote server's context can be arbitrarily deep and wide: keep at most `maxReplyDepth` levels and `maxReplyNodes`
        // replies, chosen level by level (so the shallow part of every branch survives a cut, not just the first branch's
        // depths), each status once. Only then is the tree built, at most `maxReplyDepth` calls deep.
        var seen: Set<String> = [mainId]
        var budget = Self.maxReplyNodes
        var kept: [String: [(id: String, post: FeedPost)]] = [:]
        var frontier = [mainId]
        var depth = 0
        var truncated = false
        while !frontier.isEmpty {
            if depth >= Self.maxReplyDepth {
                truncated = truncated || frontier.contains { children[$0]?.isEmpty == false }
                break
            }
            var next: [String] = []
            for parent in frontier {
                for item in children[parent] ?? [] {
                    guard let childId = item["id"]?.text, !seen.contains(childId), let child = post(item) else { continue }
                    guard budget > 0 else { truncated = true; continue }
                    seen.insert(childId)
                    budget -= 1
                    kept[parent, default: []].append((childId, child))
                    next.append(childId)
                }
            }
            frontier = next
            depth += 1
        }
        func build(_ id: String) -> [FeedReply] {
            (kept[id] ?? []).map { FeedReply(post: $0.post, replies: build($0.id)) }
        }
        return FeedThread(ancestors: ancestors.compactMap { post($0) }, post: main, replies: build(mainId), repliesTruncated: truncated)
    }

    static func emoji(_ json: JSON?) -> [String: String] {
        var result: [String: String] = [:]
        for item in json?.array ?? [] {
            guard let shortcode = item["shortcode"]?.text, let url = imageURL(item["url"]?.text)?.absoluteString else { continue }
            result[shortcode] = url
        }
        return result
    }

    /// Only http(s) images are ever loaded.
    static func imageURL(_ raw: String?) -> URL? {
        guard let raw, let safe = LinkSafety.safeURL(raw), safe.hasPrefix("http") else { return nil }
        return URL(string: safe)
    }

    /// A file's width over its height. A picture's is given as such; a video's is only its size, or its preview's.
    private static func aspect(_ meta: JSON?) -> Double? {
        for size in [meta?["original"], meta?["small"]] {
            guard let size else { continue }
            if let aspect = size["aspect"]?.double, aspect > 0 { return aspect }
            if let width = size["width"]?.double, let height = size["height"]?.double, width > 0, height > 0 { return width / height }
        }
        return nil
    }

    static func media(_ attachment: JSON) -> FeedMedia? {
        guard let url = imageURL(attachment["url"]?.text) else { return nil }
        let kind: FeedMediaKind
        switch attachment["type"]?.text {
        case "image": kind = .image
        case "video", "gifv": kind = .video
        case "audio": kind = .audio
        default: kind = .other
        }
        return FeedMedia(
            kind: kind, url: url, previewURL: imageURL(attachment["preview_url"]?.text),
            alt: attachment["description"]?.text ?? "", aspectRatio: aspect(attachment["meta"]),
            isLooping: attachment["type"]?.text == "gifv")
    }

    static func card(_ json: JSON?) -> FeedLinkCard? {
        guard let json, let raw = json["url"]?.text, let safe = LinkSafety.safeURL(raw), let url = URL(string: safe) else { return nil }
        let title = json["title"]?.text ?? ""
        guard !title.isEmpty || json["description"]?.text != nil else { return nil }
        return FeedLinkCard(url: url, title: title, summary: json["description"]?.text ?? "", imageURL: imageURL(json["image"]?.text))
    }
}
