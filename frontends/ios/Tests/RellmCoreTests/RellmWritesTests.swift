import SwiftProtobuf
import XCTest

@testable import RellmCore

/// What each write sends to a Rellm server (the Android twins are in `DataSourceTests` and `DataSourceAccountTests`).
final class RellmWritesTests: XCTestCase {
    private let endpoint = ServerEndpoint("rellm.org")!

    private func harness(signedIn: Bool = true) async -> (FakeRellm, RellmDataSource) {
        let fake = FakeRellm()
        let rpc = RellmRPC(transport: fake)
        let accounts = AccountService(store: InMemorySecretStore(), rpc: rpc)
        if signedIn {
            await accounts.update {
                $0.rellm = [RellmAccount(host: "rellm.org", userId: "me", username: "ann", refreshToken: "r", accessToken: "a", accessTokenExpiresAt: Date.distantFuture)]
            }
        }
        return (fake, RellmDataSource(endpoint: endpoint, rpc: rpc, accounts: accounts))
    }

    private func sent<M: SwiftProtobuf.Message>(_ fake: FakeRellm, _ method: String, as type: M.Type) throws -> M {
        try M(serializedBytes: XCTUnwrap(fake.calls(method).last).body)
    }

    private static func user(_ id: String = "me") -> Rellm_User {
        var user = Rellm_User()
        user.id = id
        user.username = "ann"
        user.realName = "Ann"
        user.permissions = [.createPosts]
        return user
    }

    private static func event() -> Rellm_Event {
        var event = Rellm_Event()
        event.post.id = "e1"
        event.post.content = "About it"
        event.info.hideLocationUntilRsvpApproved = true
        var occasion = Rellm_Occasion()
        occasion.post.id = "o1"
        occasion.startsAt = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 1000))
        occasion.endsAt = Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 4600))
        occasion.timezone = "America/New_York"
        occasion.location.uniformlyFormattedAddress = "Park"
        occasion.info.rsvpInfo.maxAttendees = 5
        occasion.info.rsvpInfo.allowsRsvps = true
        occasion.info.rsvpInfo.goingAttendees = 2
        occasion.currentUserRsvp.id = "r1"
        occasion.currentUserRsvp.status = .going
        occasion.currentUserRsvp.userAttendee.userID = "me"
        event.occasions = [occasion]
        return event
    }

    private func eventServer(_ fake: FakeRellm) {
        let event = Self.event()
        fake.on("GetEvents") { _ in
            var response = Rellm_GetEventsResponse()
            response.events = [event]
            return response
        }
        for method in ["CreateEvent", "DeleteEvent", "UpdateEventDetails", "UpdateOccasions", "CreateNewOccasions", "DeleteOccasion"] {
            fake.on(method) { _ in event }
        }
    }

    func testTheViewerIsTheSignedInUser() async throws {
        let (fake, data) = await harness()
        fake.on("GetCurrentUser") { _ in Self.user() }
        let viewer = try await data.viewer()
        XCTAssertEqual(viewer.userId, "me")
        XCTAssertTrue(viewer.canEdit(authorId: "me"))
        XCTAssertFalse(viewer.canEdit(authorId: "other"))
        XCTAssertFalse(viewer.isAdmin)
        XCTAssertTrue(viewer.can(.createPosts))
        XCTAssertFalse(viewer.can(.moderatePosts))
        XCTAssertEqual(fake.calls("GetCurrentUser")[0].authorization, "a")
    }

    func testDeletingAndTaggingAPostNameIt() async throws {
        let (fake, data) = await harness()
        fake.on("DeletePost") { _ in Rellm_Post() }
        fake.on("SetPostTags") { _ in
            var post = Rellm_Post()
            var tag = Rellm_Tag()
            tag.taggedUser.userID = "u2"
            post.tags = [tag]
            return post
        }
        try await data.deletePost(id: "p1")
        XCTAssertEqual(try sent(fake, "DeletePost", as: Rellm_Post.self).id, "p1")
        let tags = try await data.setTags(postId: "p1", userIds: ["u2"])
        XCTAssertEqual(tags.count, 1)
        XCTAssertEqual(try sent(fake, "SetPostTags", as: Rellm_SetPostTagsRequest.self).taggedUserIds, ["u2"])
    }

    func testAMissingPostOrEventIsAnErrorRatherThanAnEmptyUpdate() async throws {
        let (fake, data) = await harness()
        fake.on("GetPosts") { _ in Rellm_GetPostsResponse() }
        fake.on("GetEvents") { _ in Rellm_GetEventsResponse() }
        do {
            try await data.moderate(postId: "p", to: .rejected)
            XCTFail("expected a refusal")
        } catch let error as RPCError {
            XCTAssertEqual(error.message, "post_not_found")
        }
        do {
            try await data.updateEventDetails(eventId: "e", allowsRsvps: true, allowsAnonymousRsvps: false, maxAttendees: nil)
            XCTFail("expected a refusal")
        } catch let error as RPCError {
            XCTAssertEqual(error.message, "event_not_found")
        }
        XCTAssertTrue(fake.calls("UpdatePost").isEmpty)
        let none = try await data.eventDetail(eventId: "e")
        XCTAssertNil(none)
    }

    func testAnEventIsReadWithEachOccasion() async throws {
        let (fake, data) = await harness()
        eventServer(fake)
        let read = try await data.eventDetail(eventId: "e1")
        let detail = try XCTUnwrap(read)
        XCTAssertEqual(detail.id, "e1")
        XCTAssertTrue(detail.allowsRsvps)
        XCTAssertFalse(detail.allowsAnonymousRsvps)
        XCTAssertNil(detail.maxAttendees)
        XCTAssertEqual(detail.permalink?.absoluteString.hasSuffix("/event/e1"), true)
        let occasion = try XCTUnwrap(detail.occasions.first)
        XCTAssertEqual(occasion.location, "Park")
        XCTAssertEqual(occasion.timeZoneId, "America/New_York")
        XCTAssertEqual(occasion.maxAttendees, 5)
        XCTAssertEqual(occasion.goingAttendees, 2)
        XCTAssertEqual(occasion.myRsvp?.choice, .going)
    }

    func testCreatingAndDeletingAnEvent() async throws {
        let (fake, data) = await harness()
        eventServer(fake)
        var draft = EventDraft(startsAt: Date(timeIntervalSince1970: 0), endsAt: Date(timeIntervalSince1970: 60), timeZoneId: "UTC")
        draft.post.title = "T"
        let created = try await data.createEvent(draft, authorId: "me")
        XCTAssertEqual(created.id, "e1")
        XCTAssertEqual(try sent(fake, "CreateEvent", as: Rellm_Event.self).post.title, "T")
        try await data.deleteEvent(id: "e1")
        XCTAssertEqual(try sent(fake, "DeleteEvent", as: Rellm_Event.self).post.id, "e1")
    }

    func testEventSettingsKeepWhatTheFormDoesNotShow() async throws {
        let (fake, data) = await harness()
        eventServer(fake)
        try await data.updateEventDetails(eventId: "e1", allowsRsvps: false, allowsAnonymousRsvps: true, maxAttendees: 9)
        var request = try sent(fake, "UpdateEventDetails", as: Rellm_Event.self)
        XCTAssertFalse(request.info.allowsRsvps)
        XCTAssertTrue(request.info.allowsAnonymousRsvps)
        XCTAssertEqual(request.info.maxAttendees, 9)
        XCTAssertTrue(request.info.hideLocationUntilRsvpApproved)
        XCTAssertEqual(request.post.content, "About it")
        XCTAssertTrue(request.occasions.isEmpty)
        try await data.updateEventDetails(eventId: "e1", allowsRsvps: true, allowsAnonymousRsvps: false, maxAttendees: nil)
        request = try sent(fake, "UpdateEventDetails", as: Rellm_Event.self)
        XCTAssertFalse(request.info.hasMaxAttendees)
    }

    func testAnOccasionIsChangedFromTheServersCopy() async throws {
        let (fake, data) = await harness()
        eventServer(fake)
        let start = Date(timeIntervalSince1970: 9000)
        try await data.updateOccasion(
            eventId: "e1", occasionId: "o1", startsAt: start, endsAt: Date(timeIntervalSince1970: 100), timeZoneId: nil, location: " ", title: "New")
        var occasion = try sent(fake, "UpdateOccasions", as: Rellm_Event.self).occasions[0]
        XCTAssertEqual(occasion.eventID, "e1")
        XCTAssertEqual(occasion.post.title, "New")
        XCTAssertFalse(occasion.hasLocation)
        XCTAssertEqual(occasion.timezone, "America/New_York", "an unset zone keeps the old one")
        XCTAssertEqual(occasion.endsAt.date, start, "it can't end before it starts")
        try await data.updateOccasion(
            eventId: "e1", occasionId: "o1", startsAt: start, endsAt: start, timeZoneId: "UTC", location: "Hall")
        occasion = try sent(fake, "UpdateOccasions", as: Rellm_Event.self).occasions[0]
        XCTAssertEqual(occasion.location.uniformlyFormattedAddress, "Hall")
        XCTAssertEqual(occasion.timezone, "UTC")
        do {
            try await data.updateOccasion(eventId: "e1", occasionId: "gone", startsAt: start, endsAt: start, timeZoneId: nil, location: "")
            XCTFail("expected a refusal")
        } catch let error as RPCError {
            XCTAssertEqual(error.message, "occasion_not_found")
        }
    }

    func testMoreOccasionsFollowTheLastAndOneIsDeletedAlone() async throws {
        let (fake, data) = await harness()
        eventServer(fake)
        let read = try await data.eventDetail(eventId: "e1")
        let detail = try XCTUnwrap(read)
        _ = try await data.addOccasions(to: detail, count: 0, every: .day)
        XCTAssertTrue(fake.calls("CreateNewOccasions").isEmpty)
        try await data.addOccasions(to: detail, count: 2, every: .week)
        let added = try sent(fake, "CreateNewOccasions", as: Rellm_Event.self).occasions
        XCTAssertEqual(added.count, 2)
        XCTAssertEqual(added[0].startsAt.date.timeIntervalSince1970, 1000 + 7 * 86400)
        XCTAssertEqual(added[1].endsAt.date.timeIntervalSince(added[1].startsAt.date), 3600)
        XCTAssertEqual(added[0].location.uniformlyFormattedAddress, "Park")
        XCTAssertEqual(added[0].timezone, "America/New_York")
        try await data.deleteOccasion("o1", from: detail)
        let deleted = try sent(fake, "DeleteOccasion", as: Rellm_Occasion.self)
        XCTAssertEqual(deleted.eventID, "e1")
        XCTAssertEqual(deleted.post.id, "o1")
    }

    func testRepeatsAreCountedInCalendarSteps() {
        let start = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(RellmDataSource.recurringStarts(after: start, count: 0, every: .day, timeZoneId: nil).isEmpty)
        let days = RellmDataSource.Recurrence.allCases.map {
            RellmDataSource.recurringStarts(after: start, count: 1, every: $0, timeZoneId: "UTC")[0].timeIntervalSince(start) / 86400
        }
        XCTAssertEqual(days, [1, 7, 14, 31, 365])
    }

    func testRsvpsAreReadWithWhoAnswered() async throws {
        let (fake, data) = await harness()
        fake.on("GetRsvps") { _ in
            var guest = Rellm_Rsvp()
            guest.anonymousAttendee.name = ""
            guest.status = .requested
            var named = Rellm_Rsvp()
            named.userAttendee.userID = "u2"
            named.userAttendee.username = "bo"
            var nobody = Rellm_Rsvp()
            nobody.status = .interested
            var response = Rellm_Rsvps()
            response.rsvps = [guest, named, nobody]
            response.goingAttendees = 3
            response.notGoingCount = 1
            return response
        }
        let summary = try await data.rsvps(occasionId: "o1")
        XCTAssertEqual(summary.items.map(\.name), ["Guest", "bo", "Guest"])
        XCTAssertTrue(summary.items[0].requested)
        XCTAssertNil(summary.items[0].choice)
        XCTAssertEqual(summary.items[2].choice, .interested)
        XCTAssertEqual([summary.going, summary.interested, summary.notGoing], [3, 0, 1])
    }

    func testAnswersNameTheSignedInAttendeeAndKeepNotes() async throws {
        let (fake, data) = await harness()
        fake.on("UpsertRsvp") { _ in Rellm_Rsvp() }
        fake.on("DeleteRsvp") { _ in Google_Protobuf_Empty() }
        var mine = RsvpItem(id: "r1", occasionId: "o1", userId: "me", name: "Ann", choice: .going, requested: false, guests: 1, publicNote: "hi", privateNote: "shh")
        try await data.setRsvp(occasionId: "o1", existing: mine, choice: .interested, guests: 0, publicNote: "yo")
        var request = try sent(fake, "UpsertRsvp", as: Rellm_Rsvp.self)
        XCTAssertEqual(request.id, "r1")
        XCTAssertEqual(request.numberOfGuests, 1)
        XCTAssertEqual(request.publicNote, "yo")
        XCTAssertEqual(request.privateNote, "shh")
        XCTAssertEqual(request.userAttendee.userID, "me")
        // Another account's cached answer is not reused.
        mine.userId = "someone"
        try await data.setRsvp(occasionId: "o1", existing: mine, choice: .going)
        request = try sent(fake, "UpsertRsvp", as: Rellm_Rsvp.self)
        XCTAssertEqual(request.id, "")
        XCTAssertEqual(request.privateNote, "")
        try await data.deleteRsvp(mine)
        XCTAssertEqual(try sent(fake, "DeleteRsvp", as: Rellm_Rsvp.self).userAttendee.userID, "someone")
        mine.userId = nil
        try await data.deleteRsvp(mine)
        XCTAssertEqual(try sent(fake, "DeleteRsvp", as: Rellm_Rsvp.self).userAttendee.userID, "me")
    }

    func testSignedOutThereIsNobodyToAnswerAs() async throws {
        let (fake, data) = await harness(signedIn: false)
        do {
            try await data.setRsvp(occasionId: "o", existing: nil, choice: .going)
            XCTFail("expected a refusal")
        } catch AccountError.sessionEnded {}
        let item = RsvpItem(id: "r", occasionId: "o", name: "x", requested: false, guests: 1, publicNote: "", privateNote: "")
        do {
            try await data.deleteRsvp(item)
            XCTFail("expected a refusal")
        } catch AccountError.sessionEnded {}
        XCTAssertTrue(fake.calls("UpsertRsvp").isEmpty)
        XCTAssertTrue(fake.calls("DeleteRsvp").isEmpty)
    }

    func testFollowingSaysWhetherItWaitsForApproval() async throws {
        let (fake, data) = await harness()
        fake.on("CreateFollow") { call in
            var follow = (try? Rellm_Follow(serializedBytes: call.body)) ?? Rellm_Follow()
            follow.targetUserModeration = follow.targetUserID == "locked" ? .pending : .unmoderated
            return follow
        }
        fake.on("DeleteFollow") { _ in Google_Protobuf_Empty() }
        fake.on("UpdateFollow") { _ in Rellm_Follow() }
        let open = try await data.follow(userId: "u2", viewerId: "me")
        let locked = try await data.follow(userId: "locked", viewerId: "me")
        XCTAssertEqual(open, .following)
        XCTAssertEqual(locked, .requested)
        try await data.unfollow(userId: "u2", viewerId: "me")
        XCTAssertEqual(try sent(fake, "DeleteFollow", as: Rellm_Follow.self).targetUserID, "u2")
        try await data.answerFollowRequest(followerId: "f", viewerId: "me", approve: true)
        var answer = try sent(fake, "UpdateFollow", as: Rellm_Follow.self)
        XCTAssertEqual([answer.userID, answer.targetUserID], ["f", "me"])
        XCTAssertEqual(answer.targetUserModeration, .approved)
        try await data.answerFollowRequest(followerId: "f", viewerId: "me", approve: false)
        answer = try sent(fake, "UpdateFollow", as: Rellm_Follow.self)
        XCTAssertEqual(answer.targetUserModeration, .rejected)
    }

    func testProfilesAreReadByNameByIdAndAsOnesOwn() async throws {
        let (fake, data) = await harness()
        fake.on("GetUsers") { _ in
            var response = Rellm_GetUsersResponse()
            response.users = [Self.user("u2")]
            return response
        }
        fake.on("GetCurrentUser") { _ in Self.user() }
        fake.on("UpdateUser") { call in (try? Rellm_User(serializedBytes: call.body)) ?? Rellm_User() }
        let byName = try await data.profile(username: "ann", viewerId: "me")
        XCTAssertNotNil(byName)
        XCTAssertEqual(try sent(fake, "GetUsers", as: Rellm_GetUsersRequest.self).username, "ann")
        let byId = try await data.profile(id: "u2")
        XCTAssertNotNil(byId)
        let wrong = try await data.profile(id: "u3")
        XCTAssertNil(wrong, "a different person in the answer is not the one asked for")
        _ = try await data.ownProfile()
        _ = try await data.updateProfile(ProfileChange())
        XCTAssertEqual(try sent(fake, "UpdateUser", as: Rellm_User.self).id, "me")
        let related = try await data.relatedUsers(.followers, of: "u2", search: "bo", page: 2)
        XCTAssertEqual(related.users.count, 1)
        let request = try sent(fake, "GetUsers", as: Rellm_GetUsersRequest.self)
        XCTAssertEqual(request.searchText, "bo")
        XCTAssertEqual(request.page, 2)
    }
}
