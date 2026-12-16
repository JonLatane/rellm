import Foundation
import SwiftProtobuf

// Writing to a Rellm server: posts, replies, events, RSVPs, follows, tags, the signed-in user's profile. Every call
// acts as the data source's account (`RellmDataSource.call`); the server refuses what needs an account when there is none.

/// Who can see a post: the same five choices the web app offers (`Visibility` in visibility_moderation.proto).
enum VisibilityChoice: String, CaseIterable, Identifiable, Sendable {
    case privateOnly, limited, serverPublic, globalPublic, direct

    var id: String { rawValue }

    init?(_ proto: Rellm_Visibility) {
        switch proto {
        case .private: self = .privateOnly
        case .limited: self = .limited
        case .serverPublic: self = .serverPublic
        case .globalPublic: self = .globalPublic
        case .direct: self = .direct
        default: return nil
        }
    }

    var proto: Rellm_Visibility {
        switch self {
        case .privateOnly: return .private
        case .limited: return .limited
        case .serverPublic: return .serverPublic
        case .globalPublic: return .globalPublic
        case .direct: return .direct
        }
    }

    var label: String {
        switch self {
        case .privateOnly: return "Private"
        case .limited: return "Limited"
        case .serverPublic: return "Server Public"
        case .globalPublic: return "Global Public"
        case .direct: return "Direct"
        }
    }

    var summary: String {
        switch self {
        case .privateOnly: return "Only you"
        case .limited: return "People you follow or who follow you"
        case .serverPublic: return "Anyone signed in to this server"
        case .globalPublic: return "Anyone, including people who aren't signed in"
        case .direct: return "Only the people it is shared with"
        }
    }
}

/// What a person types into the composer.
struct PostDraft: Equatable, Sendable {
    var title = ""
    var content = ""
    var link = ""
    var visibility: VisibilityChoice = .globalPublic
    /// Posting a reply to this post.
    var replyToPostId: String?
    var mediaIds: [String] = []
    /// Users to tag (the server decides whether each tag needs their approval).
    var taggedUserIds: [String] = []

    /// A post needs *something* to say.
    var isEmpty: Bool {
        [title, content, link].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } && mediaIds.isEmpty
    }

    func proto(context: Rellm_PostContext = .post, authorId: String? = nil) -> Rellm_Post {
        var post = Rellm_Post()
        post.context = replyToPostId == nil ? context : .reply
        func trimmed(_ text: String) -> String? {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        if let value = trimmed(title) { post.title = value }
        if let value = trimmed(content) { post.content = value }
        if let value = trimmed(link) { post.link = value }
        if let replyToPostId { post.replyToPostID = replyToPostId }
        post.visibility = visibility.proto
        post.media = mediaIds.map {
            var reference = Rellm_MediaReference()
            reference.id = $0
            return reference
        }
        post.tags = taggedUserIds.filter { $0 != authorId }.map {
            var tag = Rellm_Tag()
            tag.taggedUser.userID = $0
            return tag
        }
        return post
    }
}

/// A post as it can be edited: the raw fields, not the parsed content the feed draws.
struct EditablePost: Identifiable, Equatable, Sendable {
    var id: String
    var authorId: String
    var title: String
    var content: String
    var link: String
    var visibility: VisibilityChoice?
    var moderation: Rellm_Moderation
    var mediaIds: [String]
    var context: Rellm_PostContext
    var replyToPostId: String?
    var shareable: Bool

    init(_ post: Rellm_Post) {
        id = post.id
        authorId = post.hasAuthor ? post.author.userID : ""
        title = post.hasTitle ? post.title : ""
        content = post.hasContent ? post.content : ""
        link = post.hasLink ? post.link : ""
        visibility = VisibilityChoice(post.visibility)
        moderation = post.moderation
        mediaIds = post.media.map(\.id)
        context = post.context
        replyToPostId = post.hasReplyToPostID ? post.replyToPostID : nil
        shareable = post.shareable
    }
}

/// A post with what's needed to act on it, and the replies under it (each a thread of its own).
struct PostThread: Identifiable, Equatable, Sendable {
    var post: FeedPost
    var editable: EditablePost
    var replies: [PostThread]
    /// The post is an event's (or one occasion's): the web app opens those on the event page (`/post/<id>` redirects to
    /// `/event/<id>`), with the schedule and RSVP controls, and so does the app.
    var isEvent = false
    var id: String { post.id }

    var replyTotal: Int { replies.reduce(replies.count) { $0 + $1.replyTotal } }
}

/// One occasion of an event with the fields an editor changes.
struct OccasionDetail: Identifiable, Equatable, Sendable {
    var id: String
    /// The occasion's own post (its title and discussion).
    var post: FeedPost
    var editablePost: EditablePost
    var startsAt: Date
    var endsAt: Date
    var timeZoneId: String?
    var location: String
    var allowsRsvps: Bool?
    var maxAttendees: Int?
    var goingAttendees: Int
    var interestedAttendees: Int
    var myRsvp: RsvpItem?
}

/// An event, its own post and each occasion.
struct EventDetail: Identifiable, Equatable, Sendable {
    var id: String
    var post: FeedPost
    var editable: EditablePost
    var occasions: [OccasionDetail]
    var allowsRsvps: Bool
    var allowsAnonymousRsvps: Bool
    var maxAttendees: Int?
    var permalink: URL?
}

enum RsvpChoice: String, CaseIterable, Identifiable, Sendable {
    case going, interested, notGoing

    var id: String { rawValue }

    init?(_ status: Rellm_RsvpStatus) {
        switch status {
        case .going: self = .going
        case .interested: self = .interested
        case .notGoing: self = .notGoing
        default: return nil
        }
    }

    var proto: Rellm_RsvpStatus {
        switch self {
        case .going: return .going
        case .interested: return .interested
        case .notGoing: return .notGoing
        }
    }

    var label: String {
        switch self {
        case .going: return "Going"
        case .interested: return "Interested"
        case .notGoing: return "Not Going"
        }
    }
}

struct RsvpItem: Identifiable, Equatable, Sendable {
    var id: String
    var occasionId: String
    var userId: String?
    var name: String
    var avatarURL: URL?
    var choice: RsvpChoice?
    /// Waiting for the host to approve it.
    var requested: Bool
    var guests: Int
    var publicNote: String
    var privateNote: String
}

struct RsvpSummary: Equatable, Sendable {
    var items: [RsvpItem]
    var going: Int
    var interested: Int
    var notGoing: Int
}

/// What a person types into the event composer.
struct EventDraft: Equatable, Sendable {
    var post = PostDraft()
    var startsAt: Date
    var endsAt: Date
    var timeZoneId: String
    var location = ""
    var allowsRsvps = true

    var isValid: Bool {
        !post.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && endsAt >= startsAt
    }

    func proto(authorId: String? = nil) -> Rellm_Event {
        var event = Rellm_Event()
        event.post = post.proto(context: .event, authorId: authorId)
        event.post.context = .event
        var info = Rellm_EventInfo()
        info.allowsRsvps = allowsRsvps
        event.info = info
        var occasion = Rellm_Occasion()
        occasion.startsAt = Google_Protobuf_Timestamp(date: startsAt)
        occasion.endsAt = Google_Protobuf_Timestamp(date: endsAt)
        occasion.timezone = timeZoneId
        let address = location.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty {
            var place = Rellm_Location()
            place.uniformlyFormattedAddress = address
            occasion.location = place
        }
        event.occasions = [occasion]
        return event
    }
}

/// Who the signed-in account is, as the server sees it: what decides which edit buttons show.
struct Viewer: Equatable, Sendable {
    var userId: String
    var username: String
    var realName: String
    var permissions: Set<Rellm_Permission>
    var friendTagModeration: Rellm_Moderation

    var isAdmin: Bool { permissions.contains(.admin) }

    func canEdit(authorId: String) -> Bool { isAdmin || authorId == userId }
    func can(_ permission: Rellm_Permission) -> Bool { isAdmin || permissions.contains(permission) }
}

extension RellmDataSource {
    // MARK: The viewer

    func viewer() async throws -> Viewer {
        let user: Rellm_User = try await call("GetCurrentUser", Google_Protobuf_Empty())
        return Viewer(
            userId: user.id, username: user.username, realName: user.realName, permissions: Set(user.permissions),
            friendTagModeration: user.friendTagModeration)
    }

    // MARK: Posts

    /// One post and its replies, `depth` levels down. `GetPosts` answers a `post_id` with a `reply_depth` with the post's
    /// *replies* (not the post), so the post and its replies are two requests, as in the web app.
    func thread(postId: String, depth: Int = 4) async throws -> PostThread? {
        var postRequest = Rellm_GetPostsRequest()
        postRequest.postID = postId
        var repliesRequest = postRequest
        repliesRequest.replyDepth = UInt32(max(1, depth))
        async let postResponse: Rellm_GetPostsResponse = call("GetPosts", postRequest)
        async let repliesResponse: Rellm_GetPostsResponse = call("GetPosts", repliesRequest)
        let (found, replies) = try await (postResponse, repliesResponse)
        guard var post = found.posts.first(where: { $0.id == postId }) else { return nil }
        post.replies = replies.posts
        return Self.thread(post, adapter: await adapter())
    }

    static func thread(_ post: Rellm_Post, adapter: RellmAdapter) -> PostThread {
        PostThread(
            post: adapter.post(post), editable: EditablePost(post),
            replies: post.replies.sorted { $0.createdAt.date < $1.createdAt.date }.map { thread($0, adapter: adapter) },
            isEvent: post.context == .event || post.context == .occasion)
    }

    @discardableResult
    func createPost(_ draft: PostDraft, authorId: String? = nil) async throws -> FeedPost {
        let response: Rellm_Post = try await call("CreatePost", draft.proto(authorId: authorId))
        return await adapter().post(response)
    }

    /// The post as the server has it right now (without replies and tags). Updates start from this copy: `UpdatePost`
    /// *replaces* title, body, media, visibility, sharing and layout with whatever it is sent (and an admin's or moderator's
    /// moderation), so a request holding only the changed fields would reset the rest.
    func currentPost(id: String) async throws -> Rellm_Post {
        var request = Rellm_GetPostsRequest()
        request.postID = id
        request.replyDepth = 0
        let response: Rellm_GetPostsResponse = try await call("GetPosts", request)
        guard var post = response.posts.first else { throw RPCError(code: 5, message: "post_not_found") }
        post.replies = []
        post.tags = []
        return post
    }

    /// The event as the server has it right now (without replies and tags on its post), for the same reason.
    func currentEvent(id: String) async throws -> Rellm_Event {
        var request = Rellm_GetEventsRequest()
        request.postID = id
        let response: Rellm_GetEventsResponse = try await call("GetEvents", request)
        guard var event = response.events.first else { throw RPCError(code: 5, message: "event_not_found") }
        event.post.replies = []
        event.post.tags = []
        return event
    }

    /// Saves the editable fields of a post; everything else (sharing, media layout, moderation) stays as the server has it.
    @discardableResult
    func updatePost(_ edited: EditablePost) async throws -> FeedPost {
        var post = try await currentPost(id: edited.id)
        post.title = edited.title
        post.content = edited.content
        post.link = edited.link
        if let visibility = edited.visibility { post.visibility = visibility.proto }
        post.media = edited.mediaIds.map {
            var reference = Rellm_MediaReference()
            reference.id = $0
            return reference
        }
        let response: Rellm_Post = try await call("UpdatePost", post)
        return await adapter().post(response)
    }

    /// Changes the moderation status only (an admin or a moderator). `moderation_only` makes a server that knows it apply just the decision,
    /// so an older copy of the title, content or media can never be put over what the author edited meanwhile. The post is still read and
    /// sent whole: a server that predates the flag ignores it and would treat a bare request's omitted content as empty -- so if the post
    /// can't be read, nothing is sent at all.
    func moderate(postId: String, to moderation: Rellm_Moderation) async throws {
        var post = try await currentPost(id: postId)
        post.moderation = moderation
        post.moderationOnly = true
        let _: Rellm_Post = try await call("UpdatePost", post)
    }

    func deletePost(id: String) async throws {
        var post = Rellm_Post()
        post.id = id
        let _: Rellm_Post = try await call("DeletePost", post)
    }

    /// Stars (or unstars) a post; the server only keeps a count, who starred is kept on the device (`StarredPosts`).
    @discardableResult
    func setStarred(postId: String, starred: Bool) async throws -> Int {
        var post = Rellm_Post()
        post.id = postId
        let response: Rellm_Post = try await call(starred ? "StarPost" : "UnstarPost", post)
        return Int(response.unauthenticatedStarCount)
    }

    func setTags(postId: String, userIds: [String]) async throws -> [FeedTag] {
        var request = Rellm_SetPostTagsRequest()
        request.postID = postId
        request.taggedUserIds = userIds
        let response: Rellm_Post = try await call("SetPostTags", request)
        return response.tags.map(await adapter().tag)
    }

    // MARK: Events

    func eventDetail(eventId: String) async throws -> EventDetail? {
        var request = Rellm_GetEventsRequest()
        request.postID = eventId
        let response: Rellm_GetEventsResponse = try await call("GetEvents", request)
        let adapter = await adapter()
        return response.events.first.map { Self.eventDetail($0, adapter: adapter) }
    }

    static func eventDetail(_ event: Rellm_Event, adapter: RellmAdapter) -> EventDetail {
        let post = adapter.post(event.post)
        let info = event.hasInfo ? event.info : nil
        let occasions = event.occasions.map { occasion -> OccasionDetail in
            let own = occasion.hasPost ? occasion.post : event.post
            let rsvp = occasion.hasInfo && occasion.info.hasRsvpInfo ? occasion.info.rsvpInfo : nil
            return OccasionDetail(
                id: own.id, post: adapter.post(own), editablePost: EditablePost(own),
                startsAt: occasion.startsAt.date, endsAt: max(occasion.endsAt.date, occasion.startsAt.date),
                timeZoneId: occasion.hasTimezone ? occasion.timezone : nil,
                location: occasion.hasLocation ? occasion.location.uniformlyFormattedAddress : "",
                allowsRsvps: rsvp?.hasAllowsRsvps == true ? rsvp?.allowsRsvps : nil,
                maxAttendees: rsvp?.hasMaxAttendees == true ? Int(rsvp?.maxAttendees ?? 0) : nil,
                goingAttendees: Int(rsvp?.goingAttendees ?? 0), interestedAttendees: Int(rsvp?.interestedAttendees ?? 0),
                myRsvp: occasion.hasCurrentUserRsvp ? Self.rsvpItem(occasion.currentUserRsvp, adapter: adapter) : nil)
        }
        return EventDetail(
            id: event.post.id, post: post, editable: EditablePost(event.post), occasions: occasions,
            allowsRsvps: info?.hasAllowsRsvps == true ? info?.allowsRsvps ?? true : true,
            allowsAnonymousRsvps: info?.hasAllowsAnonymousRsvps == true ? info?.allowsAnonymousRsvps ?? false : false,
            maxAttendees: info?.hasMaxAttendees == true ? Int(info?.maxAttendees ?? 0) : nil,
            permalink: adapter.endpoint.url(path: "/event/\(event.post.id)"))
    }

    @discardableResult
    func createEvent(_ draft: EventDraft, authorId: String? = nil) async throws -> EventDetail {
        let response: Rellm_Event = try await call("CreateEvent", draft.proto(authorId: authorId))
        return Self.eventDetail(response, adapter: await adapter())
    }

    func deleteEvent(id: String) async throws {
        var event = Rellm_Event()
        event.post.id = id
        let _: Rellm_Event = try await call("DeleteEvent", event)
    }

    /// Whether RSVPs are on, for the whole event. Starts from the event as it is, so the event's own post and the other
    /// settings in its info (such as hiding the location until an RSVP is approved) are sent back unchanged.
    @discardableResult
    func updateEventDetails(eventId: String, allowsRsvps: Bool, allowsAnonymousRsvps: Bool, maxAttendees: Int?) async throws -> EventDetail {
        var event = try await currentEvent(id: eventId)
        event.occasions = []
        var info = event.hasInfo ? event.info : Rellm_EventInfo()
        info.allowsRsvps = allowsRsvps
        info.allowsAnonymousRsvps = allowsAnonymousRsvps
        if let maxAttendees { info.maxAttendees = UInt32(max(0, maxAttendees)) } else { info.clearMaxAttendees() }
        event.info = info
        let response: Rellm_Event = try await call("UpdateEventDetails", event)
        return Self.eventDetail(response, adapter: await adapter())
    }

    /// Changes one occasion's time, place and/or title. Starts from the occasion as it is (`UpdateOccasions` sets its post's
    /// visibility from what it is sent).
    @discardableResult
    func updateOccasion(
        eventId: String, occasionId: String, startsAt: Date, endsAt: Date, timeZoneId: String?, location: String, title: String? = nil
    ) async throws -> EventDetail {
        let current = try await currentEvent(id: eventId)
        guard var occasion = current.occasions.first(where: { $0.post.id == occasionId }) else {
            throw RPCError(code: 5, message: "occasion_not_found")
        }
        occasion.post.replies = []
        occasion.post.tags = []
        occasion.eventID = eventId
        if let title { occasion.post.title = title }
        occasion.startsAt = Google_Protobuf_Timestamp(date: startsAt)
        occasion.endsAt = Google_Protobuf_Timestamp(date: max(endsAt, startsAt))
        if let timeZoneId { occasion.timezone = timeZoneId }
        let address = location.trimmingCharacters(in: .whitespacesAndNewlines)
        if address.isEmpty {
            occasion.clearLocation()
        } else {
            var place = Rellm_Location()
            place.uniformlyFormattedAddress = address
            occasion.location = place
        }
        var event = Rellm_Event()
        event.post.id = eventId
        event.occasions = [occasion]
        let response: Rellm_Event = try await call("UpdateOccasions", event)
        return Self.eventDetail(response, adapter: await adapter())
    }

    /// How far apart new occasions are.
    enum Recurrence: String, CaseIterable, Identifiable, Sendable {
        case day, week, twoWeeks, month, year
        var id: String { rawValue }
        var label: String {
            switch self {
            case .day: return "Every day"
            case .week: return "Every week"
            case .twoWeeks: return "Every 2 weeks"
            case .month: return "Every month"
            case .year: return "Every year"
            }
        }
        var component: Calendar.Component {
            switch self {
            case .day: return .day
            case .week, .twoWeeks: return .weekOfYear
            case .month: return .month
            case .year: return .year
            }
        }
        var amount: Int { self == .twoWeeks ? 2 : 1 }
    }

    /// The start times of `count` more occasions after `last`, in the zone the event happens in (so a weekly event stays
    /// at the same wall-clock time across a change of daylight saving).
    static func recurringStarts(after last: Date, count: Int, every recurrence: Recurrence, timeZoneId: String?) -> [Date] {
        var calendar = Calendar(identifier: .gregorian)
        if let timeZoneId, let zone = TimeZone(identifier: timeZoneId) { calendar.timeZone = zone }
        guard count > 0 else { return [] }
        return (1...count).compactMap { calendar.date(byAdding: recurrence.component, value: recurrence.amount * $0, to: last) }
    }

    /// Adds `count` more occasions after the last one, each `recurrence` apart.
    @discardableResult
    func addOccasions(to detail: EventDetail, count: Int, every recurrence: Recurrence) async throws -> EventDetail {
        guard let last = detail.occasions.last, count > 0 else { return detail }
        var event = Rellm_Event()
        event.post.id = detail.id
        let length = last.endsAt.timeIntervalSince(last.startsAt)
        event.occasions = Self.recurringStarts(after: last.startsAt, count: count, every: recurrence, timeZoneId: last.timeZoneId).map { start in
            var occasion = Rellm_Occasion()
            occasion.eventID = detail.id
            occasion.startsAt = Google_Protobuf_Timestamp(date: start)
            occasion.endsAt = Google_Protobuf_Timestamp(date: start.addingTimeInterval(length))
            if let zone = last.timeZoneId { occasion.timezone = zone }
            if !last.location.isEmpty {
                var place = Rellm_Location()
                place.uniformlyFormattedAddress = last.location
                occasion.location = place
            }
            return occasion
        }
        let response: Rellm_Event = try await call("CreateNewOccasions", event)
        return Self.eventDetail(response, adapter: await adapter())
    }

    /// Deletes one occasion and nothing else (`DeleteOccasion`: the request names just that date and its event). The older
    /// keep-list call, `DeleteRemovedOccasions`, deletes every date *missing* from the list it is sent, which would take
    /// along any the reader can't see (a private date someone else owns) or that `GetEvents` didn't return.
    @discardableResult
    func deleteOccasion(_ occasionId: String, from detail: EventDetail) async throws -> EventDetail {
        var occasion = Rellm_Occasion()
        occasion.eventID = detail.id
        occasion.post.id = occasionId
        let response: Rellm_Event = try await call("DeleteOccasion", occasion)
        return Self.eventDetail(response, adapter: await adapter())
    }

    // MARK: RSVPs

    static func rsvpItem(_ rsvp: Rellm_Rsvp, adapter: RellmAdapter) -> RsvpItem {
        var name = "Guest"
        var userId: String?
        var avatar: URL?
        switch rsvp.attendee {
        case .userAttendee(let user)?:
            userId = user.userID
            name = user.hasRealName && !user.realName.isEmpty ? user.realName : (user.hasUsername ? user.username : "Someone")
            if user.hasAvatar { avatar = adapter.mediaURL(user.avatar, size: "small") }
        case .anonymousAttendee(let guest)?:
            name = guest.name.isEmpty ? "Guest" : guest.name
        case nil: break
        }
        return RsvpItem(
            id: rsvp.id, occasionId: rsvp.occasionID, userId: userId, name: name, avatarURL: avatar,
            choice: RsvpChoice(rsvp.status), requested: rsvp.status == .requested, guests: Int(rsvp.numberOfGuests),
            publicNote: rsvp.publicNote, privateNote: rsvp.privateNote)
    }

    func rsvps(occasionId: String) async throws -> RsvpSummary {
        var request = Rellm_GetRsvpsRequest()
        request.occasionID = occasionId
        let response: Rellm_Rsvps = try await call("GetRsvps", request)
        let adapter = await adapter()
        return RsvpSummary(
            items: response.rsvps.map { Self.rsvpItem($0, adapter: adapter) }, going: Int(response.goingAttendees),
            interested: Int(response.interestedAttendees), notGoing: Int(response.notGoingCount))
    }

    /// Saves the signed-in reader's answer. Whoever is signed in *now* is the attendee (a cached answer from another account
    /// on this server is not reused), and a note left unset keeps what the answer already had -- `UpsertRsvp` replaces both
    /// notes with what it is sent, so the one this form doesn't show must be sent back as it was.
    @discardableResult
    func setRsvp(
        occasionId: String, existing: RsvpItem?, choice: RsvpChoice, guests: Int = 1, publicNote: String? = nil, privateNote: String? = nil
    ) async throws -> RsvpItem {
        // The server finds the RSVP by *who is attending* in the request (not by its id or the session), so the signed-in user
        // goes in as the attendee, as the web app does. Signed out, there is no one to RSVP as.
        guard let attendeeId = await activeAccount()?.userId else { throw AccountError.sessionEnded }
        let mine = existing.flatMap { $0.userId == attendeeId ? $0 : nil }
        var rsvp = Rellm_Rsvp()
        if let mine { rsvp.id = mine.id }
        var attendee = Rellm_UserAttendee()
        attendee.userID = attendeeId
        rsvp.userAttendee = attendee
        rsvp.occasionID = occasionId
        rsvp.status = choice.proto
        // The number of people coming, the reader included: the server refuses fewer than one.
        rsvp.numberOfGuests = UInt32(max(1, guests))
        rsvp.publicNote = publicNote ?? mine?.publicNote ?? ""
        rsvp.privateNote = privateNote ?? mine?.privateNote ?? ""
        let response: Rellm_Rsvp = try await call("UpsertRsvp", rsvp)
        return Self.rsvpItem(response, adapter: await adapter())
    }

    /// Takes an answer back. Like saving one, the request names the attendee (the answer's own, else the signed-in reader).
    func deleteRsvp(_ item: RsvpItem) async throws {
        let signedInId = await activeAccount()?.userId
        guard let attendeeId = item.userId ?? signedInId else { throw AccountError.sessionEnded }
        var rsvp = Rellm_Rsvp()
        rsvp.id = item.id
        var attendee = Rellm_UserAttendee()
        attendee.userID = attendeeId
        rsvp.userAttendee = attendee
        rsvp.occasionID = item.occasionId
        let _: Google_Protobuf_Empty = try await call("DeleteRsvp", rsvp)
    }

    // MARK: Following

    /// What following someone came to: followed, or waiting for them to approve.
    enum FollowOutcome: Equatable, Sendable { case following, requested }

    @discardableResult
    func follow(userId: String, viewerId: String) async throws -> FollowOutcome {
        var follow = Rellm_Follow()
        follow.userID = viewerId
        follow.targetUserID = userId
        let response: Rellm_Follow = try await call("CreateFollow", follow)
        return response.targetUserModeration == .pending ? .requested : .following
    }

    func unfollow(userId: String, viewerId: String) async throws {
        var follow = Rellm_Follow()
        follow.userID = viewerId
        follow.targetUserID = userId
        let _: Google_Protobuf_Empty = try await call("DeleteFollow", follow)
    }

    /// Approves (or rejects) someone's request to follow the viewer.
    func answerFollowRequest(followerId: String, viewerId: String, approve: Bool) async throws {
        var follow = Rellm_Follow()
        follow.userID = followerId
        follow.targetUserID = viewerId
        follow.targetUserModeration = approve ? .approved : .rejected
        let _: Rellm_Follow = try await call("UpdateFollow", follow)
    }

    // MARK: Profiles

    /// Everything about a user, for the profile page and its editor.
    func profile(username: String, viewerId: String? = nil) async throws -> ProfileDetail? {
        var request = Rellm_GetUsersRequest()
        request.username = username
        let response: Rellm_GetUsersResponse = try await call("GetUsers", request)
        let adapter = await adapter()
        return response.users.first.map { ProfileDetail($0, adapter: adapter, viewerId: viewerId) }
    }

    /// The same by user ID: what a profile opened from the Accounts panel's "View Profile" is read by, and the way to a person
    /// whose username has changed. (There is no follow-relationship allowance here, so a profile whose visibility is limited is
    /// found by its owner only.)
    func profile(id: String, viewerId: String? = nil) async throws -> ProfileDetail? {
        var request = Rellm_GetUsersRequest()
        request.userID = id
        let response: Rellm_GetUsersResponse = try await call("GetUsers", request)
        let adapter = await adapter()
        return response.users.first { $0.id == id }.map { ProfileDetail($0, adapter: adapter, viewerId: viewerId) }
    }

    /// The signed-in account's own profile.
    func ownProfile() async throws -> ProfileDetail {
        let user: Rellm_User = try await call("GetCurrentUser", Google_Protobuf_Empty())
        return ProfileDetail(user, adapter: await adapter(), viewerId: user.id)
    }

    /// Saves a change to the signed-in user's profile. `UpdateUser` replaces every field it is sent, so this starts from a
    /// fresh copy of the user (never one the page has been holding) and changes only what `change` sets.
    @discardableResult
    func updateProfile(_ change: ProfileChange) async throws -> ProfileDetail {
        var user: Rellm_User = try await call("GetCurrentUser", Google_Protobuf_Empty())
        change.apply(to: &user)
        let response: Rellm_User = try await call("UpdateUser", user)
        return ProfileDetail(response, adapter: await adapter(), viewerId: response.id)
    }

    /// The people in a profile's follower, following and friend lists.
    func relatedUsers(_ listing: Rellm_UserListingType, of userId: String, search: String? = nil, page: Int = 0) async throws -> UsersResult {
        var request = Rellm_GetUsersRequest()
        request.listingType = listing
        request.userID = userId
        request.page = Int32(page)
        if let search, !search.isEmpty { request.searchText = search }
        let response: Rellm_GetUsersResponse = try await call("GetUsers", request)
        let adapter = await adapter()
        return UsersResult(users: response.users.map(adapter.user), hasMore: Self.usersHaveNextPage(response))
    }
}
