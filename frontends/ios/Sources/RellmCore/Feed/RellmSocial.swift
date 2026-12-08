import Foundation
import SwiftProtobuf

// Messages, tags, groups and stars: the rest of what the web app's panels cover.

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

    var unreadMessages: Int { threads.reduce(0) { $0 + $1.unreadCount } }
    var pendingTags: Int { tags.filter(\.isPending).count }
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
    /// Messages and tag approvals in one read (the `GetInbox` snapshot). The web app keeps this live with a stream; the app
    /// asks again when the page appears, on pull-to-refresh and while it is open.
    func inbox() async throws -> InboxSnapshot {
        let response: Rellm_Inbox = try await call("GetInbox", Rellm_GetInboxRequest())
        let adapter = await adapter()
        return InboxSnapshot(
            threads: MessageThread.group(response.messages.map(adapter.message)), tags: response.tags.map(adapter.tagItem),
            friendTagModeration: response.friendTagModeration)
    }

    /// One conversation's messages (the inbox holds the latest of each).
    func messages(groupId: String) async throws -> [MessageItem] {
        var request = Rellm_GetMessagesRequest()
        request.listingType = .personalMessages
        request.messageGroupID = groupId
        let response: Rellm_GetMessagesResponse = try await call("GetMessages", request)
        let adapter = await adapter()
        return response.messages.map(adapter.message).sorted { $0.createdAt < $1.createdAt }
    }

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

// MARK: - Groups

/// How the viewer stands with a group.
enum GroupMembershipState: Equatable, Sendable {
    case none, requested, invited, member
}

struct GroupItem: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var shortname: String
    var description: [RichBlock]
    var rawDescription: String
    var avatarURL: URL?
    var visibility: VisibilityChoice?
    var memberCount: Int
    var postCount: Int
    var eventCount: Int
    var membership: GroupMembershipState
    var membershipPermissions: Set<Rellm_Permission>
    /// Members join without a moderator's approval.
    var opensToAnyone: Bool
    var permalink: URL?

    func canPost(admin: Bool) -> Bool {
        admin || (membership == .member && (membershipPermissions.contains(.createPosts) || membershipPermissions.contains(.admin)))
    }
}

struct GroupMember: Identifiable, Equatable, Sendable {
    var user: FeedAuthor
    var permissions: Set<Rellm_Permission>
    var moderation: Rellm_Moderation
    var id: String { user.id }
    var isPending: Bool { moderation == .pending }
}

/// What a person types into the group editor.
struct GroupDraft: Equatable, Sendable {
    var name = ""
    var shortname = ""
    var description = ""
    var visibility: VisibilityChoice = .serverPublic
    /// New members need approval.
    var approvesMembers = true
    var avatarMediaId: String?

    var isValid: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }
}

extension RellmAdapter {
    func group(_ group: Rellm_Group) -> GroupItem {
        let membership: GroupMembershipState
        if group.hasCurrentUserMembership {
            let moderation = group.currentUserMembership.groupModeration
            let userSide = group.currentUserMembership.userModeration
            if moderation == .pending { membership = .requested }
            else if userSide == .pending { membership = .invited }
            else { membership = .member }
        } else {
            membership = .none
        }
        return GroupItem(
            id: group.id, name: group.name, shortname: group.shortname,
            description: MarkdownParser(base: endpoint.origin).parse(group.description_p).map { $0.resolvingLocalHost(endpoint.host) },
            rawDescription: group.description_p, avatarURL: group.hasAvatar ? mediaURL(group.avatar, size: "small") : nil,
            visibility: VisibilityChoice(group.visibility), memberCount: Int(group.memberCount), postCount: Int(group.postCount),
            eventCount: Int(group.eventCount), membership: membership,
            membershipPermissions: group.hasCurrentUserMembership ? Set(group.currentUserMembership.permissions) : [],
            opensToAnyone: group.defaultMembershipModeration != .pending,
            permalink: endpoint.url(path: "/group/\(group.shortname.isEmpty ? group.id : group.shortname)"))
    }
}

extension RellmDataSource {
    struct GroupsResult: Sendable {
        var groups: [GroupItem]
        var hasMore: Bool
    }

    func groups(listing: Rellm_GroupListingType = .allGroups, page: Int = 0) async throws -> GroupsResult {
        var request = Rellm_GetGroupsRequest()
        request.listingType = listing
        request.page = Int32(page)
        let response: Rellm_GetGroupsResponse = try await call("GetGroups", request)
        let adapter = await adapter()
        return GroupsResult(groups: response.groups.map(adapter.group), hasMore: response.hasNextPage_p)
    }

    func group(id: String) async throws -> GroupItem? {
        var request = Rellm_GetGroupsRequest()
        request.groupID = id
        let response: Rellm_GetGroupsResponse = try await call("GetGroups", request)
        let adapter = await adapter()
        return response.groups.first.map(adapter.group)
    }

    @discardableResult
    func createGroup(_ draft: GroupDraft) async throws -> GroupItem {
        let response: Rellm_Group = try await call("CreateGroup", Self.groupProto(draft, id: nil))
        return await adapter().group(response)
    }

    @discardableResult
    func updateGroup(id: String, _ draft: GroupDraft) async throws -> GroupItem {
        let response: Rellm_Group = try await call("UpdateGroup", Self.groupProto(draft, id: id))
        return await adapter().group(response)
    }

    static func groupProto(_ draft: GroupDraft, id: String?) -> Rellm_Group {
        var group = Rellm_Group()
        if let id { group.id = id }
        group.name = draft.name.trimmingCharacters(in: .whitespaces)
        group.shortname = draft.shortname.trimmingCharacters(in: .whitespaces)
        group.description_p = draft.description
        group.visibility = draft.visibility.proto
        group.defaultMembershipModeration = draft.approvesMembers ? .pending : .unmoderated
        group.defaultPostModeration = .unmoderated
        group.defaultEventModeration = .unmoderated
        if let avatar = draft.avatarMediaId {
            var reference = Rellm_MediaReference()
            reference.id = avatar
            group.avatar = reference
        }
        return group
    }

    func deleteGroup(id: String) async throws {
        var group = Rellm_Group()
        group.id = id
        let _: Google_Protobuf_Empty = try await call("DeleteGroup", group)
    }

    func members(groupId: String, page: Int = 0) async throws -> (members: [GroupMember], hasMore: Bool) {
        var request = Rellm_GetMembersRequest()
        request.groupID = groupId
        request.page = Int32(page)
        let response: Rellm_GetMembersResponse = try await call("GetMembers", request)
        let adapter = await adapter()
        return (
            response.members.map {
                GroupMember(user: adapter.author($0.user), permissions: Set($0.membership.permissions), moderation: $0.membership.groupModeration)
            }, response.hasNextPage_p
        )
    }

    /// Joins (or asks to join, or accepts an invitation to) a group.
    func join(groupId: String, viewerId: String) async throws {
        var membership = Rellm_Membership()
        membership.userID = viewerId
        membership.groupID = groupId
        let _: Rellm_Membership = try await call("CreateMembership", membership)
    }

    func leave(groupId: String, userId: String) async throws {
        var membership = Rellm_Membership()
        membership.userID = userId
        membership.groupID = groupId
        let _: Google_Protobuf_Empty = try await call("DeleteMembership", membership)
    }

    /// A moderator approving (or turning away) someone who asked to join.
    func answerMembership(groupId: String, userId: String, approve: Bool) async throws {
        var membership = Rellm_Membership()
        membership.userID = userId
        membership.groupID = groupId
        membership.groupModeration = approve ? .approved : .rejected
        let _: Rellm_Membership = try await call("UpdateMembership", membership)
    }

    /// A group's posts.
    func groupPosts(groupId: String, page: Int = 0) async throws -> PostsResult {
        var request = Rellm_GetPostsRequest()
        request.listingType = .groupPosts
        request.groupID = groupId
        request.page = UInt32(page)
        let response: Rellm_GetPostsResponse = try await call("GetPosts", request)
        let adapter = await adapter()
        return PostsResult(posts: response.posts.map(adapter.post), hasMore: response.posts.count >= Self.pageSize)
    }

    func groupEvents(groupId: String) async throws -> [FeedEvent] {
        var request = Rellm_GetEventsRequest()
        request.listingType = .groupEvents
        request.groupID = groupId
        let response: Rellm_GetEventsResponse = try await call("GetEvents", request)
        let adapter = await adapter()
        return response.events.flatMap(adapter.events)
    }

    /// Shares an existing post into a group.
    func share(postId: String, toGroup groupId: String) async throws {
        var groupPost = Rellm_GroupPost()
        groupPost.postID = postId
        groupPost.groupID = groupId
        let _: Rellm_GroupPost = try await call("CreateGroupPost", groupPost)
    }

    func unshare(postId: String, fromGroup groupId: String) async throws {
        var groupPost = Rellm_GroupPost()
        groupPost.postID = postId
        groupPost.groupID = groupId
        let _: Google_Protobuf_Empty = try await call("DeleteGroupPost", groupPost)
    }
}

// MARK: - Stars

/// The posts the reader has starred, newest first. The server only counts stars (anyone can star, signed in or not), so
/// who starred what lives on the device -- as in the web app's browser storage.
struct StarredPosts: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Hashable, Sendable {
        var host: String
        var postId: String
        var starredAt: Date
    }

    private(set) var entries: [Entry] = []

    func isStarred(host: String, postId: String) -> Bool {
        entries.contains { $0.host == host && $0.postId == postId }
    }

    /// Toggles a post; returns whether it is starred afterwards.
    @discardableResult
    mutating func toggle(host: String, postId: String, now: Date = Date()) -> Bool {
        if let index = entries.firstIndex(where: { $0.host == host && $0.postId == postId }) {
            entries.remove(at: index)
            return false
        }
        entries.insert(Entry(host: host, postId: postId, starredAt: now), at: 0)
        return true
    }

    mutating func remove(host: String, postId: String) {
        entries.removeAll { $0.host == host && $0.postId == postId }
    }

    var hosts: [String] {
        var seen = Set<String>()
        return entries.map(\.host).filter { seen.insert($0).inserted }
    }

    func entries(on host: String) -> [Entry] { entries.filter { $0.host == host } }
}
