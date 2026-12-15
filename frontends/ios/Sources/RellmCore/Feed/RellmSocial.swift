import Foundation
import SwiftProtobuf

// Messages, tags and stars: the rest of what the web app's panels cover.

// MARK: - Messages

struct MessageItem: Identifiable, Equatable, Sendable {
    var id: String
    var sender: FeedAuthor?
    /// The conversation: the same people, in any order, always share one.
    var groupId: String
    var members: [FeedAuthor]
    var subject: String?
    var body: [RichBlock]
    var rawBody: String
    var createdAt: Date
    var read: Bool
}

/// One conversation: its messages oldest first.
struct MessageThread: Identifiable, Equatable, Sendable {
    var id: String
    var members: [FeedAuthor]
    var messages: [MessageItem]

    var latest: MessageItem? { messages.last }
    var unreadCount: Int { messages.filter { !$0.read }.count }
    var subject: String? { messages.reversed().compactMap(\.subject).first { !$0.isEmpty } }

    /// The other people (everyone but the viewer).
    func others(excluding viewerId: String?) -> [FeedAuthor] {
        let rest = members.filter { $0.id != viewerId }
        return rest.isEmpty ? members : rest
    }

    /// Conversations, the one with the newest message first.
    static func group(_ messages: [MessageItem]) -> [MessageThread] {
        let grouped = Dictionary(grouping: messages, by: \.groupId)
        return grouped.map { id, items in
            let sorted = items.sorted { $0.createdAt < $1.createdAt }
            let members = items.first { !$0.members.isEmpty }?.members ?? sorted.compactMap(\.sender)
            return MessageThread(id: id, members: members, messages: sorted)
        }
        .sorted { ($0.latest?.createdAt ?? .distantPast) > ($1.latest?.createdAt ?? .distantPast) }
    }
}

/// Someone tagged in a post, waiting on (or having given) their answer.
struct TagItem: Identifiable, Equatable, Sendable {
    var postId: String
    var taggedUser: FeedAuthor
    var taggedBy: FeedAuthor?
    var moderation: Rellm_Moderation
    var post: FeedPost?
    var createdAt: Date
    var id: String { postId + "/" + taggedUser.id }
    var isPending: Bool { moderation == .pending }
}

struct InboxSnapshot: Equatable, Sendable {
    var threads: [MessageThread]
    var tags: [TagItem]
    var friendTagModeration: Rellm_Moderation
    /// The reader's own subscriptions, each with its chat with the host admins (newest first).
    var subscriptions: [FulfillmentThread] = []
    /// Admins only: every subscription on the server, seen from the host admin's side.
    var fulfillment: [FulfillmentThread] = []
    /// Whose notes don't count as unread: the account the snapshot is of.
    var viewerId: String = ""
    /// Whether the account is an admin of its server, so the Fulfillment tab is theirs even while the queue is empty (a
    /// non-empty `fulfillment` is only ever sent to an admin). nil: not known (not asked this time, or the lookup failed);
    /// the model keeps what it last learned.
    var isAdmin: Bool?

    var unreadMessages: Int { threads.reduce(0) { $0 + $1.unreadCount } }
    var pendingTags: Int { tags.filter(\.isPending).count }
    /// Notes on the reader's own subscriptions they haven't read (the buyer's marker).
    var unreadSubscriptionNotes: Int { subscriptions.reduce(0) { $0 + $1.unreadCount(readerId: viewerId, asAdmin: false) } }
    /// Notes on any subscription the reader, as an admin, hasn't read (their own marker).
    var unreadFulfillmentNotes: Int { fulfillment.reduce(0) { $0 + $1.unreadCount(readerId: viewerId, asAdmin: true) } }
}

extension RellmAdapter {
    func message(_ message: Rellm_Message) -> MessageItem {
        let body = message.bodyText
        return MessageItem(
            id: message.id, sender: message.hasSender ? author(message.sender) : nil,
            groupId: message.hasMessagingGroup ? message.messagingGroup.id : message.id,
            members: message.hasMessagingGroup ? message.messagingGroup.members.map(author) : [],
            subject: message.hasSubject && !message.subject.isEmpty ? message.subject : nil,
            body: MarkdownParser(base: endpoint.origin).parse(body).map { $0.resolvingLocalHost(endpoint.host) },
            rawBody: body, createdAt: message.createdAt.date, read: message.hasCurrentUserRead)
    }

    func tagItem(_ tag: Rellm_Tag) -> TagItem {
        TagItem(
            postId: tag.postID, taggedUser: author(tag.taggedUser), taggedBy: tag.hasTaggedBy ? author(tag.taggedBy) : nil,
            moderation: tag.moderation, post: tag.hasPost ? post(tag.post) : nil, createdAt: tag.createdAt.date)
    }
}

extension RellmDataSource {
    /// Messages and tag approvals in one read (the `GetInbox` snapshot): what the app reads for an account whose `StreamInbox`
    /// stream isn't delivering (connecting, reconnecting, or a server too old to have it).
    func inbox(checkAdmin: Bool = true) async throws -> InboxSnapshot {
        let response: Rellm_Inbox = try await call("GetInbox", Rellm_GetInboxRequest())
        return await snapshot(of: response, checkAdmin: checkAdmin)
    }

    /// What the Messages page shows of an `Inbox` -- a `GetInbox` answer, or a stream's state (`InboxState`).
    func snapshot(of response: Rellm_Inbox, checkAdmin: Bool) async -> InboxSnapshot {
        let adapter = await adapter()
        // Orders in the answer mean an admin asked; with none, the account's permissions say (an admin of a quiet server
        // still has a Fulfillment tab to open) -- looked up only when asked to, and nil when that fails, never "not an admin".
        let isAdmin: Bool?
        if !response.fulfillmentSubscriptions.isEmpty {
            isAdmin = true
        } else if checkAdmin {
            isAdmin = try? await viewer().isAdmin
        } else {
            isAdmin = nil
        }
        return InboxSnapshot(
            threads: MessageThread.group(response.messages.map(adapter.message)), tags: response.tags.map(adapter.tagItem),
            friendTagModeration: response.friendTagModeration,
            subscriptions: response.subscriptions.map(adapter.fulfillmentThread),
            fulfillment: response.fulfillmentSubscriptions.map(adapter.fulfillmentThread),
            viewerId: await activeAccount()?.userId ?? "", isAdmin: isAdmin)
    }

    /// A conversation's messages (oldest first) and where its older ones continue.
    struct MessageHistory: Sendable {
        var messages: [MessageItem]
        /// Where to ask for what is older than `messages` (`messageHistory(groupId:from:)`); `nil` when `messages` reach the start of
        /// the conversation.
        var older: MessageHistoryCursor?
    }

    /// Where an older page of a conversation starts.
    struct MessageHistoryCursor: Sendable, Equatable {
        /// The server's own continuation (`next_page_cursor`): exact, even through more messages than a page that share a second.
        var pageCursor: String?
        /// For a server that sends none: `sent_before`, the *end* of the oldest message's second (timestamps travel as whole seconds
        /// and the cutoff is exclusive, so its own second is asked again and older messages sharing it aren't skipped).
        var before: Date?
    }

    /// One conversation's messages (the inbox holds the latest of each), the newest `maxMessagePages` pages from `start` (the very
    /// newest by default), with `older` saying where the rest continues -- the caller offers it instead of the history silently
    /// ending at the cap.
    func messageHistory(groupId: String, from start: MessageHistoryCursor? = nil) async throws -> MessageHistory {
        let adapter = await adapter()
        var messages: [MessageItem] = []
        var seen = Set<String>()
        var cursor = start
        // The server answers the newest 200 at a time: while it says older ones remain (`has_next_page`), ask again with the cursor
        // it gave (an older server, which gives none, is asked from the oldest message so far). One that predates `has_next_page`
        // doesn't say, and is not asked again.
        for _ in 0..<Self.maxMessagePages {
            var request = Rellm_GetMessagesRequest()
            request.listingType = .personalMessages
            request.messageGroupID = groupId
            if let pageCursor = cursor?.pageCursor {
                request.pageCursor = pageCursor
            } else if let before = cursor?.before {
                request.sentBefore = .init(date: before)
            }
            let response: Rellm_GetMessagesResponse = try await call("GetMessages", request)
            let page = response.messages.map(adapter.message)
            let fresh = page.filter { seen.insert($0.id).inserted }
            messages += fresh
            guard response.hasHasNextPage_p, response.hasNextPage_p else { cursor = nil; break }
            if response.hasNextPageCursor {
                cursor = MessageHistoryCursor(pageCursor: response.nextPageCursor)
            } else if !fresh.isEmpty, let oldest = page.map(\.createdAt).min() {
                // Without the server's cursor a page that brings nothing new can't advance: stop rather than ask again.
                cursor = MessageHistoryCursor(before: Date(timeIntervalSince1970: oldest.timeIntervalSince1970.rounded(.down) + 1))
            } else {
                cursor = nil
                break
            }
        }
        // The server's order is exact (`created_at`, then `id`, newest first), and kept across pages: reversing it -- not sorting
        // on the whole-second timestamps, which tie -- is what puts messages sharing a second in their real order.
        return MessageHistory(messages: messages.reversed(), older: cursor)
    }

    /// The most pages of a conversation one `messageHistory(groupId:from:)` call reads (2,000 messages).
    static let maxMessagePages = 10

    func searchMessages(_ text: String) async throws -> [MessageThread] {
        var request = Rellm_GetMessagesRequest()
        request.listingType = .personalMessagesTextSearch
        request.searchText = text
        let response: Rellm_GetMessagesResponse = try await call("GetMessages", request)
        let adapter = await adapter()
        return MessageThread.group(response.messages.map(adapter.message))
    }

    @discardableResult
    func sendMessage(to userIds: [String], subject: String?, body: String) async throws -> MessageItem {
        var request = Rellm_SendMessageRequest()
        request.toUserIds = userIds
        if let subject, !subject.trimmingCharacters(in: .whitespaces).isEmpty { request.subject = subject }
        request.bodyText = body
        let response: Rellm_Message = try await call("SendMessage", request)
        return await adapter().message(response)
    }

    func markMessages(_ ids: [String], unread: Bool) async throws {
        var request = Rellm_MarkMessagesReadRequest()
        request.messageIds = ids
        request.unread = unread
        let _: Rellm_MarkMessagesReadResponse = try await call("MarkMessagesRead", request)
    }

    /// Answers a tag: the tagged person approves or rejects (`approved`/`rejected`).
    func answerTag(_ tag: TagItem, approve: Bool) async throws {
        var proto = Rellm_Tag()
        proto.postID = tag.postId
        proto.taggedUser.userID = tag.taggedUser.id
        proto.moderation = approve ? .approved : .rejected
        let _: Rellm_Tag = try await call("UpdateTag", proto)
    }
}

// MARK: - Stars

/// The posts the reader has starred, newest first. The server only counts stars (anyone can star, signed in or not), so
/// who starred what lives on the device -- as in the web app's browser storage. A Mastodon or Bluesky post can be starred
/// the same way -- a bookmark on this device, whether or not an account of that network is connected (which then also
/// favourites/likes it there, `StarredModel.toggleFederatedStar`).
struct StarredPosts: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Hashable, Sendable {
        /// A Rellm server's host; for a Mastodon post its instance's, for a Bluesky one `bsky.app` (`FeedSource.host`).
        var host: String
        /// A Rellm/Mastodon post's ID on `host`, a Bluesky post's `at://` URI.
        var postId: String
        var starredAt: Date
        /// Which network the post is from; nil for Rellm -- every entry written before posts of the other networks could be
        /// starred has no such field, and is a Rellm post.
        var network: SourceKind?
        /// A Mastodon status's own address (`FeedPost.permalink`): its ID means something only to the instance that served it, so the
        /// same status starred through another instance (an account's favourites) is recognised by this.
        var address: String?

        var source: FeedSource { FeedSource(kind: network ?? .rellm, host: host) }
    }

    private(set) var entries: [Entry] = []

    private static func matches(_ entry: Entry, _ source: FeedSource, _ postId: String, _ address: String?) -> Bool {
        if entry.host == source.host && entry.postId == postId && entry.source.kind == source.kind { return true }
        if source.kind == .mastodon, entry.source.kind == .mastodon, let address, let saved = entry.address { return address == saved }
        return false
    }

    func isStarred(source: FeedSource, postId: String, address: String? = nil) -> Bool {
        entries.contains { Self.matches($0, source, postId, address) }
    }

    func isStarred(host: String, postId: String) -> Bool {
        isStarred(source: FeedSource(kind: .rellm, host: host), postId: postId)
    }

    /// Toggles a post; returns whether it is starred afterwards.
    @discardableResult
    mutating func toggle(source: FeedSource, postId: String, address: String? = nil, now: Date = Date()) -> Bool {
        if isStarred(source: source, postId: postId, address: address) {
            entries.removeAll { Self.matches($0, source, postId, address) }
            return false
        }
        entries.insert(
            Entry(host: source.host, postId: postId, starredAt: now, network: source.kind == .rellm ? nil : source.kind, address: address), at: 0)
        return true
    }

    @discardableResult
    mutating func toggle(host: String, postId: String, now: Date = Date()) -> Bool {
        toggle(source: FeedSource(kind: .rellm, host: host), postId: postId, now: now)
    }

    /// Stars (`starred`) or unstars a post; returns whether that changed anything.
    @discardableResult
    mutating func set(_ starred: Bool, source: FeedSource, postId: String, address: String? = nil, now: Date = Date()) -> Bool {
        guard isStarred(source: source, postId: postId, address: address) != starred else { return false }
        toggle(source: source, postId: postId, address: address, now: now)
        return true
    }

    mutating func remove(host: String, postId: String) {
        entries.removeAll { Self.matches($0, FeedSource(kind: .rellm, host: host), postId, nil) }
    }

    /// The Rellm servers with a starred post.
    var hosts: [String] {
        var seen = Set<String>()
        return entries.filter { $0.source.kind == .rellm }.map(\.host).filter { seen.insert($0).inserted }
    }

    func entries(on host: String) -> [Entry] { entries.filter { $0.source.kind == .rellm && $0.host == host } }
}
