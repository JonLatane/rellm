import Foundation
import SwiftProtobuf

/// Turns Rellm protobuf messages into the app's source-neutral models. `endpoint` is the server the messages came from
/// (media and permalinks are relative to it); `token` is the viewer's access token, appended to media URLs so media
/// that isn't public still loads (`?authorization=`, exactly as the web app does).
struct RellmAdapter: Sendable {
    let endpoint: ServerEndpoint
    var token: String?

    var source: FeedSource { FeedSource(kind: .rellm, host: endpoint.host) }
    private var markdown: MarkdownParser { MarkdownParser(base: endpoint.origin) }

    // MARK: Media

    func mediaURL(_ media: Rellm_MediaReference, size: String? = nil) -> URL? {
        // Federated media carries its own URL, used as is (no size, no Rellm token).
        if media.hasURL, let url = LinkSafety.safeURL(media.url).flatMap(URL.init(string:)) { return url }
        var parts: [String] = []
        if let size { parts.append("size=\(size)") }
        if let token, !token.isEmpty { parts.append("authorization=\(Self.queryEncode(token))") }
        guard var url = endpoint.mediaURL(id: media.id) else { return nil }
        if !parts.isEmpty { url = URL(string: url.absoluteString + "?" + parts.joined(separator: "&")) ?? url }
        return url
    }

    private static func queryEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? value
    }

    func feedMedia(_ media: Rellm_MediaReference) -> FeedMedia? {
        let contentType = media.sizes.first { $0.conversion == .original }?.contentType ?? media.sizes.first?.contentType ?? ""
        let aspect = media.sizes.first { $0.conversion == .original }.flatMap { $0.hasAspectRatio ? Double($0.aspectRatio) : nil }
        let kind: FeedMediaKind
        switch contentType.split(separator: "/").first {
        case "image": kind = .image
        case "video": kind = .video
        case "audio": kind = .audio
        default: kind = media.hasURL ? .image : .other
        }
        let alt = media.hasDescription_p ? media.description_p : (media.hasName ? media.name : "")
        switch kind {
        case .image:
            guard let url = mediaURL(media, size: "large") else { return nil }
            return FeedMedia(kind: .image, url: url, previewURL: mediaURL(media, size: "medium"), alt: alt, aspectRatio: aspect)
        case .video:
            guard let url = mediaURL(media) else { return nil }
            let hasPoster = media.sizes.contains { $0.conversion == .videoPreviewThumbnailMedium }
            return FeedMedia(kind: .video, url: url, previewURL: hasPoster ? mediaURL(media, size: "video_preview_medium") : nil, alt: alt, aspectRatio: aspect)
        case .audio:
            guard let url = mediaURL(media) else { return nil }
            return FeedMedia(kind: .audio, url: url, previewURL: nil, alt: alt, aspectRatio: nil)
        case .other:
            guard let url = mediaURL(media) else { return nil }
            return FeedMedia(kind: .other, url: url, previewURL: nil, alt: alt.isEmpty ? media.name : alt, aspectRatio: nil)
        }
    }

    // MARK: People

    func author(_ author: Rellm_Author) -> FeedAuthor {
        let username = author.hasUsername ? author.username : ""
        let real = author.hasRealName ? author.realName : ""
        return FeedAuthor(
            id: author.userID, source: source, name: real.isEmpty ? (username.isEmpty ? "Unknown" : username) : real,
            handle: username.isEmpty ? "" : "@\(username)@\(endpoint.host)",
            avatarURL: author.hasAvatar ? mediaURL(author.avatar, size: "small") : nil,
            profile: username.isEmpty ? nil : .rellm(username: username, host: endpoint.host))
    }

    func author(_ user: Rellm_User) -> FeedAuthor {
        FeedAuthor(
            id: user.id, source: source, name: user.realName.isEmpty ? user.username : user.realName,
            handle: "@\(user.username)@\(endpoint.host)",
            avatarURL: user.hasAvatar ? mediaURL(user.avatar, size: "small") : nil,
            profile: .rellm(username: user.username, host: endpoint.host))
    }

    func user(_ user: Rellm_User) -> FeedUser {
        FeedUser(
            id: user.id, source: source, author: author(user), bio: user.bio,
            following: user.hasCurrentUserFollow ? [.approved, .unmoderated].contains(user.currentUserFollow.targetUserModeration) : nil)
    }

    // MARK: Posts

    func post(_ post: Rellm_Post) -> FeedPost {
        let title = post.hasTitle && !post.title.isEmpty ? post.title : nil
        var content = post.hasContent ? markdown.parse(post.content).map { $0.resolvingLocalHost(endpoint.host) } : []
        // A bare link post (no text): show the link.
        if content.isEmpty, post.hasLink, let safe = LinkSafety.safeURL(post.link) {
            content = [.paragraph([.link([.text(post.link, [])], url: safe)])]
        }
        let permalink = endpoint.url(path: "/post/\(post.id)")
        return FeedPost(
            id: "\(source.id)/\(post.id)", sourceId: post.id, source: source,
            author: post.hasAuthor ? author(post.author) : FeedAuthor(id: "", source: source, name: "Unknown", handle: "", avatarURL: nil, profile: nil),
            createdAt: (post.hasPublishedAt ? post.publishedAt : post.createdAt).date, title: title, content: content,
            media: post.media.compactMap(feedMedia),
            replyCount: Int(post.replyCount), likeCount: Int(post.unauthenticatedStarCount), shareCount: 0,
            permalink: permalink, tags: post.tags.map(tag),
            quoted: post.hasQuotedPost ? [self.post(post.quotedPost)] : [])
    }

    func tag(_ tag: Rellm_Tag) -> FeedTag {
        let status: FeedTag.Status
        switch tag.moderation {
        case .pending: status = .pending
        case .rejected: status = .rejected
        default: status = .approved
        }
        return FeedTag(user: author(tag.taggedUser), status: status)
    }

    // MARK: Events

    /// One `FeedEvent` per occasion (a recurring event is several calendar entries).
    func events(_ event: Rellm_Event) -> [FeedEvent] {
        let eventPost = post(event.post)
        return event.occasions.map { occasion in
            let occasionPost = occasion.hasPost ? post(occasion.post) : eventPost
            let rsvp = occasion.hasInfo && occasion.info.hasRsvpInfo ? occasion.info.rsvpInfo : nil
            let title = occasionPost.title ?? eventPost.title ?? "Event"
            return FeedEvent(
                id: "\(source.id)/\(event.post.id)/\(occasion.post.id)", eventId: event.post.id, occasionId: occasion.post.id,
                source: source, author: eventPost.author, title: title,
                content: occasionPost.content.isEmpty ? eventPost.content : occasionPost.content,
                startsAt: occasion.startsAt.date, endsAt: max(occasion.endsAt.date, occasion.startsAt.date),
                timeZoneId: occasion.hasTimezone ? occasion.timezone : nil,
                location: occasion.hasLocation ? occasion.location.uniformlyFormattedAddress : nil,
                media: eventPost.media, permalink: endpoint.url(path: "/event/\(event.post.id)"),
                goingCount: Int(rsvp?.goingAttendees ?? 0), interestedCount: Int(rsvp?.interestedAttendees ?? 0),
                occasionCount: max(Int(event.occasionCount), event.occasions.count))
        }
    }
}
