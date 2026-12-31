import SwiftProtobuf
import XCTest

@testable import RellmCore

final class WritesTests: XCTestCase {
    private let endpoint = ServerEndpoint("rellm.org")!

    private func harness() -> (FakeRellm, RellmDataSource) {
        let fake = FakeRellm()
        let rpc = RellmRPC(transport: fake)
        let accounts = AccountService(store: InMemorySecretStore(), rpc: rpc)
        return (fake, RellmDataSource(endpoint: endpoint, rpc: rpc, accounts: accounts))
    }

    private func stamp(_ seconds: Double) -> SwiftProtobuf.Google_Protobuf_Timestamp {
        SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: seconds))
    }

    // MARK: Drafts

    func testAPostDraftBecomesAPostWithoutTaggingTheAuthor() {
        var draft = PostDraft()
        draft.title = "  Hi  "
        draft.content = "Body"
        draft.visibility = .serverPublic
        draft.mediaIds = ["m1", "m2"]
        draft.taggedUserIds = ["me", "u2"]
        let post = draft.proto(authorId: "me")
        XCTAssertEqual(post.title, "Hi")
        XCTAssertEqual(post.visibility, .serverPublic)
        XCTAssertEqual(post.media.map(\.id), ["m1", "m2"])
        XCTAssertEqual(post.tags.map(\.taggedUser.userID), ["u2"], "an author can't tag themself")
        XCTAssertFalse(post.hasLink, "a blank field isn't sent")
        XCTAssertEqual(post.context, .post)
    }

    func testAReplyDraftHasTheReplyContext() {
        var draft = PostDraft()
        draft.content = "yes"
        draft.replyToPostId = "p1"
        let post = draft.proto()
        XCTAssertEqual(post.context, .reply)
        XCTAssertEqual(post.replyToPostID, "p1")
    }

    func testADraftWithNothingInItIsEmpty() {
        XCTAssertTrue(PostDraft().isEmpty)
        var withMedia = PostDraft()
        withMedia.mediaIds = ["m"]
        XCTAssertFalse(withMedia.isEmpty)
        var spaces = PostDraft()
        spaces.content = "  \n"
        XCTAssertTrue(spaces.isEmpty)
    }

    func testAnEventDraftHasOneOccasionAndIsValidOnlyWithATitleAndOrderedTimes() {
        var draft = EventDraft(startsAt: Date(timeIntervalSince1970: 1000), endsAt: Date(timeIntervalSince1970: 5000), timeZoneId: "America/New_York")
        XCTAssertFalse(draft.isValid, "an event needs a title")
        draft.post.title = "Picnic"
        draft.location = " Central Park "
        XCTAssertTrue(draft.isValid)
        let event = draft.proto()
        XCTAssertEqual(event.post.context, .event)
        XCTAssertEqual(event.occasions.count, 1)
        XCTAssertEqual(event.occasions[0].timezone, "America/New_York")
        XCTAssertEqual(event.occasions[0].location.uniformlyFormattedAddress, "Central Park")
        XCTAssertTrue(event.info.allowsRsvps)
        draft.endsAt = Date(timeIntervalSince1970: 500)
        XCTAssertFalse(draft.isValid, "it can't end before it starts")
    }

    // MARK: Posts

    func testAThreadHoldsItsRepliesOldestFirst() async throws {
        let (fake, data) = harness()
        // As the server answers: a `post_id` alone is the post; with a `reply_depth` it is the post's *replies* (never the post).
        fake.on("GetPosts") { call in
            let request = (try? Rellm_GetPostsRequest(serializedBytes: call.body)) ?? Rellm_GetPostsRequest()
            var response = Rellm_GetPostsResponse()
            if request.replyDepth > 0 {
                var late = Rellm_Post()
                late.id = "r2"
                late.createdAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 300))
                var early = Rellm_Post()
                early.id = "r1"
                early.createdAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 100))
                early.replies = [{
                    var nested = Rellm_Post()
                    nested.id = "r1a"
                    return nested
                }()]
                response.posts = [late, early]
            } else {
                var root = Rellm_Post()
                root.id = "p1"
                root.author.userID = "u1"
                root.content = "hello"
                response.posts = [root]
            }
            return response
        }
        let loaded = try await data.thread(postId: "p1")
        let thread = try XCTUnwrap(loaded)
        XCTAssertEqual(thread.editable.id, "p1", "the page shows the post that was asked for, not its newest reply")
        XCTAssertEqual(thread.replies.map(\.editable.id), ["r1", "r2"])
        XCTAssertEqual(thread.replies[0].replies.map(\.editable.id), ["r1a"])
        XCTAssertEqual(thread.replyTotal, 3)
        XCTAssertEqual(thread.editable.authorId, "u1")
        let requests = try fake.calls("GetPosts").map { try Rellm_GetPostsRequest(serializedBytes: $0.body) }
        XCTAssertEqual(requests.count, 2)
        XCTAssertTrue(requests.allSatisfy { $0.postID == "p1" })
        XCTAssertEqual(requests.map(\.replyDepth).sorted(), [0, 4])
    }

    func testEventSearchSwitchesTheListingAndKeepsTheTimeFilter() async throws {
        let (fake, data) = harness()
        fake.on("GetEvents") { _ in Rellm_GetEventsResponse() }
        var options = RellmDataSource.EventsRequest()
        options.endsAfter = Date(timeIntervalSince1970: 1000)
        _ = try await data.events(options)
        options.searchText = "  yoga "
        _ = try await data.events(options)
        options.searchText = "   "
        _ = try await data.events(options)
        let requests = try fake.calls("GetEvents").map { try Rellm_GetEventsRequest(serializedBytes: $0.body) }
        XCTAssertEqual(requests[0].listingType, .allAccessibleEvents)
        XCTAssertFalse(requests[0].hasSearchText)
        XCTAssertEqual(requests[1].listingType, .eventTextSearch)
        XCTAssertEqual(requests[1].searchText, "yoga")
        XCTAssertEqual(requests[1].timeFilter.endsAfter.seconds, 1000, "'Events After' still applies to a search")
        XCTAssertEqual(requests[2].listingType, .allAccessibleEvents, "blank text isn't a search")
    }

    func testAThreadOfAMissingPostIsNil() async throws {
        let (fake, data) = harness()
        fake.on("GetPosts") { _ in Rellm_GetPostsResponse() }
        let loaded = try await data.thread(postId: "gone")
        XCTAssertNil(loaded)
    }

    func testCreatingAndEditingAPostSendsItsFields() async throws {
        let (fake, data) = harness()
        fake.on("CreatePost") { call in
            var post = (try? Rellm_Post(serializedBytes: call.body)) ?? Rellm_Post()
            post.id = "new"
            return post
        }
        fake.on("GetPosts") { _ in
            var stored = Rellm_Post()
            stored.id = "p1"
            stored.title = "Old"
            stored.shareable = true
            stored.moderation = .approved
            stored.postMediaLayout = .mediaLayoutDynamicVerticalScroll
            stored.visibility = .serverPublic
            var reply = Rellm_Post()
            reply.id = "r1"
            stored.replies = [reply]
            var response = Rellm_GetPostsResponse()
            response.posts = [stored]
            return response
        }
        fake.on("UpdatePost") { call in (try? Rellm_Post(serializedBytes: call.body)) ?? Rellm_Post() }
        var draft = PostDraft()
        draft.content = "x"
        let created = try await data.createPost(draft)
        XCTAssertEqual(created.sourceId, "new")

        var editable = EditablePost(Rellm_Post())
        editable.id = "p1"
        editable.title = "T"
        editable.content = "C"
        editable.visibility = .limited
        editable.mediaIds = ["m1"]
        _ = try await data.updatePost(editable)
        let sent = try Rellm_Post(serializedBytes: fake.calls("UpdatePost")[0].body)
        XCTAssertEqual(sent.id, "p1")
        XCTAssertEqual(sent.title, "T")
        XCTAssertEqual(sent.content, "C")
        XCTAssertEqual(sent.visibility, .limited)
        XCTAssertEqual(sent.media.map(\.id), ["m1"])
        XCTAssertTrue(sent.shareable, "settings the editor doesn't show stay as the server has them")
        XCTAssertEqual(sent.postMediaLayout, .mediaLayoutDynamicVerticalScroll)
        XCTAssertEqual(sent.moderation, .approved)
        XCTAssertTrue(sent.replies.isEmpty, "replies aren't sent back")
    }

    func testModeratingSendsTheWholePostWithOnlyTheModerationChanged() async throws {
        let (fake, data) = harness()
        fake.on("GetPosts") { _ in
            var stored = Rellm_Post()
            stored.id = "p1"
            stored.content = "keep me"
            stored.shareable = true
            stored.moderation = .pending
            var response = Rellm_GetPostsResponse()
            response.posts = [stored]
            return response
        }
        fake.on("UpdatePost") { call in (try? Rellm_Post(serializedBytes: call.body)) ?? Rellm_Post() }
        try await data.moderate(postId: "p1", to: .rejected)
        let sent = try Rellm_Post(serializedBytes: fake.calls("UpdatePost")[0].body)
        XCTAssertEqual(sent.moderation, .rejected)
        XCTAssertEqual(sent.content, "keep me")
        XCTAssertTrue(sent.shareable)
        XCTAssertTrue(sent.moderationOnly, "a server that knows the flag applies only the decision")
    }

    func testEditingAPostThatIsGoneFailsWithoutSavingAnything() async throws {
        let (fake, data) = harness()
        fake.on("GetPosts") { _ in Rellm_GetPostsResponse() }
        var editable = EditablePost(Rellm_Post())
        editable.id = "gone"
        do {
            _ = try await data.updatePost(editable)
            XCTFail("expected an error")
        } catch let error as RPCError {
            XCTAssertEqual(error.code, 5)
        }
        XCTAssertTrue(fake.calls("UpdatePost").isEmpty)
    }

    func testStarringReturnsTheServersCountAndUsesTheRightMethod() async throws {
        let (fake, data) = harness()
        fake.on("StarPost") { _ in
            var post = Rellm_Post()
            post.unauthenticatedStarCount = 5
            return post
        }
        fake.on("UnstarPost") { _ in
            var post = Rellm_Post()
            post.unauthenticatedStarCount = 4
            return post
        }
        let up = try await data.setStarred(postId: "p1", starred: true)
        let down = try await data.setStarred(postId: "p1", starred: false)
        XCTAssertEqual([up, down], [5, 4])
    }

    // MARK: Events and RSVPs

    private func event() -> Rellm_Event {
        var event = Rellm_Event()
        event.post.id = "e1"
        event.post.title = "Picnic"
        event.post.author.userID = "u1"
        event.info.allowsRsvps = true
        event.info.maxAttendees = 30
        for (index, start) in [1000.0, 90_000].enumerated() {
            var occasion = Rellm_Occasion()
            occasion.post.id = "o\(index + 1)"
            occasion.startsAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: start))
            occasion.endsAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: start + 3600))
            occasion.timezone = "UTC"
            occasion.location.uniformlyFormattedAddress = "Park"
            occasion.info.rsvpInfo.goingAttendees = 4
            event.occasions.append(occasion)
        }
        var mine = Rellm_Rsvp()
        mine.id = "r1"
        mine.occasionID = "o1"
        mine.status = .interested
        mine.userAttendee.userID = "u1"
        mine.userAttendee.username = "jon"
        event.occasions[0].currentUserRsvp = mine
        return event
    }

    func testAnEventDetailListsItsOccasionsAndTheViewersRsvp() async throws {
        let (fake, data) = harness()
        let source = event()
        fake.on("GetEvents") { _ in
            var response = Rellm_GetEventsResponse()
            response.events = [source]
            return response
        }
        let loaded = try await data.eventDetail(eventId: "e1")
        let detail = try XCTUnwrap(loaded)
        XCTAssertEqual(detail.occasions.map(\.id), ["o1", "o2"])
        XCTAssertEqual(detail.maxAttendees, 30)
        XCTAssertTrue(detail.allowsRsvps)
        XCTAssertEqual(detail.occasions[0].myRsvp?.choice, .interested)
        XCTAssertNil(detail.occasions[1].myRsvp)
        XCTAssertEqual(detail.occasions[0].goingAttendees, 4)
        XCTAssertEqual(detail.occasions[0].location, "Park")
        XCTAssertEqual(detail.permalink?.absoluteString, "https://rellm.org/event/e1")
        XCTAssertEqual(try Rellm_GetEventsRequest(serializedBytes: fake.calls("GetEvents")[0].body).postID, "e1")
    }

    func testDeletingAnOccasionNamesJustThatOccasion() async throws {
        let (fake, data) = harness()
        var survivor = event()
        survivor.occasions.removeFirst()
        let remaining = survivor
        fake.on("DeleteOccasion") { _ in remaining }
        let detail = RellmDataSource.eventDetail(event(), adapter: RellmAdapter(endpoint: endpoint))
        let updated = try await data.deleteOccasion("o1", from: detail)
        let sent = try Rellm_Occasion(serializedBytes: fake.calls("DeleteOccasion")[0].body)
        XCTAssertEqual(sent.post.id, "o1")
        XCTAssertEqual(sent.eventID, "e1")
        XCTAssertTrue(fake.calls("GetEvents").isEmpty, "no list of the other dates is read or sent: a hidden one can't be swept up")
        XCTAssertTrue(fake.calls("DeleteRemovedOccasions").isEmpty)
        XCTAssertEqual(updated.occasions.map(\.id), ["o2"])
    }

    func testEditingEventDetailsKeepsTheOtherInfoSettings() async throws {
        let (fake, data) = harness()
        var edited = event()
        edited.info.hideLocationUntilRsvpApproved = true
        let stored = edited
        fake.on("GetEvents") { _ in
            var response = Rellm_GetEventsResponse()
            response.events = [stored]
            return response
        }
        fake.on("UpdateEventDetails") { call in (try? Rellm_Event(serializedBytes: call.body)) ?? Rellm_Event() }
        _ = try await data.updateEventDetails(eventId: "e1", allowsRsvps: false, allowsAnonymousRsvps: true, maxAttendees: nil)
        let sent = try Rellm_Event(serializedBytes: fake.calls("UpdateEventDetails")[0].body)
        XCTAssertTrue(sent.info.hideLocationUntilRsvpApproved)
        XCTAssertFalse(sent.info.allowsRsvps)
        XCTAssertTrue(sent.info.allowsAnonymousRsvps)
        XCTAssertFalse(sent.info.hasMaxAttendees, "no limit clears the old one")
        XCTAssertTrue(sent.occasions.isEmpty)
    }

    func testEditingAnOccasionKeepsItsPostSettings() async throws {
        let (fake, data) = harness()
        var edited = event()
        edited.occasions[0].post.visibility = .limited
        let stored = edited
        fake.on("GetEvents") { _ in
            var response = Rellm_GetEventsResponse()
            response.events = [stored]
            return response
        }
        fake.on("UpdateOccasions") { call in (try? Rellm_Event(serializedBytes: call.body)) ?? Rellm_Event() }
        _ = try await data.updateOccasion(
            eventId: "e1", occasionId: "o1", startsAt: Date(timeIntervalSince1970: 2000), endsAt: Date(timeIntervalSince1970: 3000),
            timeZoneId: "UTC", location: "  ")
        let sent = try Rellm_Event(serializedBytes: fake.calls("UpdateOccasions")[0].body)
        XCTAssertEqual(sent.occasions.count, 1)
        XCTAssertEqual(sent.occasions[0].post.visibility, .limited)
        XCTAssertEqual(sent.occasions[0].startsAt.date, Date(timeIntervalSince1970: 2000))
        XCTAssertFalse(sent.occasions[0].hasLocation, "a blank place clears it")
    }

    func testAddingOccasionsSpacesThemFromTheLastOne() async throws {
        let (fake, data) = harness()
        let source = event()
        fake.on("CreateNewOccasions") { _ in source }
        let detail = RellmDataSource.eventDetail(source, adapter: RellmAdapter(endpoint: endpoint))
        _ = try await data.addOccasions(to: detail, count: 2, every: .week)
        let sent = try Rellm_Event(serializedBytes: fake.calls("CreateNewOccasions")[0].body)
        XCTAssertEqual(sent.occasions.count, 2)
        XCTAssertEqual(sent.occasions[0].startsAt.date, Date(timeIntervalSince1970: 90_000 + 7 * 86400))
        XCTAssertEqual(sent.occasions[1].startsAt.date, Date(timeIntervalSince1970: 90_000 + 14 * 86400))
        XCTAssertEqual(sent.occasions[0].endsAt.date.timeIntervalSince(sent.occasions[0].startsAt.date), 3600)
        XCTAssertEqual(sent.occasions[0].location.uniformlyFormattedAddress, "Park")
    }

    func testRecurrenceKeepsTheWallClockTimeAcrossDaylightSaving() {
        // 9:00 in New York on the Saturday before the US clocks went forward (2024-03-10), then each week after.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let first = calendar.date(from: DateComponents(year: 2024, month: 3, day: 9, hour: 9))!
        let starts = RellmDataSource.recurringStarts(after: first, count: 2, every: .week, timeZoneId: "America/New_York")
        XCTAssertEqual(starts.map { calendar.dateComponents([.month, .day, .hour], from: $0) }, [
            DateComponents(month: 3, day: 16, hour: 9), DateComponents(month: 3, day: 23, hour: 9),
        ])
        XCTAssertEqual(RellmDataSource.recurringStarts(after: first, count: 1, every: .twoWeeks, timeZoneId: "America/New_York").map { calendar.component(.day, from: $0) }, [23])
        XCTAssertEqual(RellmDataSource.recurringStarts(after: first, count: 1, every: .month, timeZoneId: "America/New_York").map { calendar.component(.month, from: $0) }, [4])
    }

    private func signedInHarness(userId: String = "u7") async -> (FakeRellm, RellmDataSource) {
        let fake = FakeRellm()
        let rpc = RellmRPC(transport: fake)
        let accounts = AccountService(store: InMemorySecretStore(), rpc: rpc)
        var me = RellmAccount(host: "rellm.org", userId: userId, username: "me", refreshToken: "r", accessToken: "t")
        me.accessTokenExpiresAt = Date().addingTimeInterval(3600)
        await accounts.update { $0.rellm = [me] }
        return (fake, RellmDataSource(endpoint: endpoint, rpc: rpc, accounts: accounts))
    }

    private func rsvpItem(userId: String?, guests: Int = 1, publicNote: String = "", privateNote: String = "") -> RsvpItem {
        RsvpItem(id: "r9", occasionId: "o1", userId: userId, name: "Jon", avatarURL: nil, choice: .interested, requested: false, guests: guests, publicNote: publicNote, privateNote: privateNote)
    }

    func testRsvpsMapGoingAndGuestsAndUpsertKeepsTheExistingId() async throws {
        let (fake, data) = await signedInHarness(userId: "u1")
        fake.on("UpsertRsvp") { call in (try? Rellm_Rsvp(serializedBytes: call.body)) ?? Rellm_Rsvp() }
        let saved = try await data.setRsvp(occasionId: "o1", existing: rsvpItem(userId: "u1", guests: 0), choice: .going, guests: 2, publicNote: "see you")
        XCTAssertEqual(saved.id, "r9")
        XCTAssertEqual(saved.choice, .going)
        XCTAssertEqual(saved.guests, 2)
        XCTAssertEqual(saved.publicNote, "see you")
    }

    func testAnRsvpAlwaysCountsAtLeastTheReaderAndNamesThemAsTheAttendee() async throws {
        let (fake, data) = await signedInHarness()
        fake.on("UpsertRsvp") { call in (try? Rellm_Rsvp(serializedBytes: call.body)) ?? Rellm_Rsvp() }
        _ = try await data.setRsvp(occasionId: "o1", existing: nil, choice: .going)
        _ = try await data.setRsvp(occasionId: "o1", existing: nil, choice: .going, guests: 0)
        let sent = try fake.calls("UpsertRsvp").map { try Rellm_Rsvp(serializedBytes: $0.body) }
        XCTAssertEqual(sent.map(\.numberOfGuests), [1, 1])
        XCTAssertEqual(sent.map(\.userAttendee.userID), ["u7", "u7"], "the server finds the RSVP by who is attending")
    }

    func testChangingAnRsvpKeepsTheNoteTheFormDoesNotShow() async throws {
        let (fake, data) = await signedInHarness()
        fake.on("UpsertRsvp") { call in (try? Rellm_Rsvp(serializedBytes: call.body)) ?? Rellm_Rsvp() }
        let existing = rsvpItem(userId: "u7", publicNote: "public hello", privateNote: "private from the web")
        _ = try await data.setRsvp(occasionId: "o1", existing: existing, choice: .going, guests: 2)
        _ = try await data.setRsvp(occasionId: "o1", existing: existing, choice: .going, privateNote: "new private")
        let sent = try fake.calls("UpsertRsvp").map { try Rellm_Rsvp(serializedBytes: $0.body) }
        XCTAssertEqual(sent.map(\.publicNote), ["public hello", "public hello"])
        XCTAssertEqual(sent.map(\.privateNote), ["private from the web", "new private"])
    }

    func testAnAnswerCachedForAnotherAccountIsNotReused() async throws {
        let (fake, data) = await signedInHarness(userId: "u7")
        fake.on("UpsertRsvp") { call in (try? Rellm_Rsvp(serializedBytes: call.body)) ?? Rellm_Rsvp() }
        _ = try await data.setRsvp(occasionId: "o1", existing: rsvpItem(userId: "u1", privateNote: "theirs"), choice: .going)
        let sent = try Rellm_Rsvp(serializedBytes: fake.calls("UpsertRsvp")[0].body)
        XCTAssertEqual(sent.userAttendee.userID, "u7", "whoever is signed in now is the attendee")
        XCTAssertEqual(sent.id, "", "the other account's answer isn't updated")
        XCTAssertEqual(sent.privateNote, "")
    }

    func testAnRsvpNeedsASignedInReader() async {
        let (fake, data) = harness()
        fake.on("UpsertRsvp") { _ in Rellm_Rsvp() }
        do {
            _ = try await data.setRsvp(occasionId: "o1", existing: nil, choice: .going)
            XCTFail("expected an error")
        } catch {}
        XCTAssertTrue(fake.calls("UpsertRsvp").isEmpty)
    }

    func testRemovingAnRsvpNamesTheAttendee() async throws {
        let (fake, data) = await signedInHarness()
        fake.on("DeleteRsvp") { _ in Google_Protobuf_Empty() }
        try await data.deleteRsvp(rsvpItem(userId: "u7"))
        try await data.deleteRsvp(rsvpItem(userId: nil))
        let sent = try fake.calls("DeleteRsvp").map { try Rellm_Rsvp(serializedBytes: $0.body) }
        XCTAssertEqual(sent.map(\.userAttendee.userID), ["u7", "u7"])
        XCTAssertEqual(sent.map(\.occasionID), ["o1", "o1"])
    }

    // MARK: Following

    func testFollowingAnApprovalOnlyAccountIsARequest() async throws {
        let (fake, data) = harness()
        fake.on("CreateFollow") { call in
            var follow = (try? Rellm_Follow(serializedBytes: call.body)) ?? Rellm_Follow()
            follow.targetUserModeration = .pending
            return follow
        }
        let outcome = try await data.follow(userId: "u2", viewerId: "u1")
        XCTAssertEqual(outcome, .requested)
        let sent = try Rellm_Follow(serializedBytes: fake.calls("CreateFollow")[0].body)
        XCTAssertEqual([sent.userID, sent.targetUserID], ["u1", "u2"])
    }

    // MARK: Profiles

    private func user() -> Rellm_User {
        var user = Rellm_User()
        user.id = "u1"
        user.username = "jon"
        user.realName = "Jon"
        user.bio = "hi"
        user.visibility = .globalPublic
        user.defaultFollowModeration = .unmoderated
        user.email.value = "mailto:jon@example.com"
        user.email.visibility = .limited
        user.email.verifiedAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 1))
        user.permissions = [.admin]
        user.mediaStorageLimitBytes = 1000
        return user
    }

    func testAProfileEditChangesOnlyWhatItSetsAndKeepsTheRest() {
        var user = user()
        var change = ProfileChange()
        change.bio = "new bio"
        change.approvesFollowers = true
        change.apply(to: &user)
        XCTAssertEqual(user.bio, "new bio")
        XCTAssertEqual(user.defaultFollowModeration, .pending)
        XCTAssertEqual(user.realName, "Jon")
        XCTAssertEqual(user.email.value, "mailto:jon@example.com", "an untouched contact method is sent back as it was")
        XCTAssertEqual(user.permissions, [.admin])
        XCTAssertEqual(user.mediaStorageLimitBytes, 1000)
    }

    func testEditingTheEmailKeepsItsVerificationAndRemovingClearsIt() {
        var user = user()
        var change = ProfileChange()
        change.email = .set(value: "jon@new.example", visibility: .globalPublic, useForSignIn: nil)
        change.apply(to: &user)
        XCTAssertEqual(user.email.value, "mailto:jon@new.example")
        XCTAssertEqual(user.email.visibility, .globalPublic)
        XCTAssertTrue(user.email.hasVerifiedAt, "the server decides whether a changed value is still verified")
        change.email = .remove
        change.apply(to: &user)
        XCTAssertFalse(user.hasEmail)
    }

    func testTheAvatarCanBeSetAndRemoved() {
        var user = user()
        var change = ProfileChange()
        change.avatarMediaId = .some("m1")
        change.apply(to: &user)
        XCTAssertEqual(user.avatar.id, "m1")
        change.avatarMediaId = .some(nil)
        change.apply(to: &user)
        XCTAssertFalse(user.hasAvatar)
    }

    func testSavingAProfileStartsFromAFreshCopyOfTheUser() async throws {
        let (fake, data) = harness()
        let stored = user()
        fake.on("GetCurrentUser") { _ in stored }
        fake.on("UpdateUser") { call in (try? Rellm_User(serializedBytes: call.body)) ?? Rellm_User() }
        var change = ProfileChange()
        change.realName = " Jonathan "
        let saved = try await data.updateProfile(change)
        let sent = try Rellm_User(serializedBytes: fake.calls("UpdateUser")[0].body)
        XCTAssertEqual(sent.realName, "Jonathan")
        XCTAssertEqual(sent.email.value, "mailto:jon@example.com")
        XCTAssertEqual(sent.mediaStorageLimitBytes, 1000, "a field the page doesn't edit is not wiped")
        XCTAssertEqual(saved.follow, .itself)
        XCTAssertEqual(saved.email?.value, "jon@example.com")
        XCTAssertEqual(saved.email?.verified, true)
    }

    func testFollowStateFromTheTwoFollowRecords() {
        var other = user()
        other.id = "u2"
        other.currentUserFollow.targetUserModeration = .approved
        let adapter = RellmAdapter(endpoint: endpoint)
        XCTAssertEqual(ProfileDetail(other, adapter: adapter, viewerId: "u1").follow, .following)
        other.targetCurrentUserFollow.targetUserModeration = .approved
        XCTAssertEqual(ProfileDetail(other, adapter: adapter, viewerId: "u1").follow, .friends)
        other.currentUserFollow.targetUserModeration = .pending
        XCTAssertEqual(ProfileDetail(other, adapter: adapter, viewerId: "u1").follow, .requested)
        other.clearCurrentUserFollow()
        XCTAssertEqual(ProfileDetail(other, adapter: adapter, viewerId: "u1").follow, .followedBy)
        XCTAssertEqual(ProfileDetail(other, adapter: adapter, viewerId: "u2").follow, .itself)
    }

    func testTheViewerKnowsWhatItCanEdit() async throws {
        let (fake, data) = harness()
        fake.on("GetCurrentUser") { _ in
            var user = Rellm_User()
            user.id = "u1"
            user.permissions = [.moderatePosts]
            return user
        }
        let viewer = try await data.viewer()
        XCTAssertTrue(viewer.canEdit(authorId: "u1"))
        XCTAssertFalse(viewer.canEdit(authorId: "u2"))
        XCTAssertTrue(viewer.can(.moderatePosts))
        XCTAssertFalse(viewer.can(.moderateEvents))
        XCTAssertFalse(viewer.isAdmin)
    }

    // MARK: Messages and tags

    private static func message(_ id: String, group: String, at seconds: Double, read: Bool, sender: String = "u2") -> Rellm_Message {
        var message = Rellm_Message()
        message.id = id
        message.bodyText = "text \(id)"
        message.createdAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: seconds))
        message.sender.userID = sender
        message.sender.username = "u" + sender
        message.messagingGroup.id = group
        if read {
            message.currentUserRead.messageID = id
        }
        return message
    }

    func testTheInboxGroupsMessagesIntoThreadsNewestFirst() async throws {
        let (fake, data) = harness()
        fake.on("GetInbox") { _ in
            var inbox = Rellm_Inbox()
            inbox.messages = [
                WritesTests.message("m1", group: "gA", at: 100, read: true),
                WritesTests.message("m2", group: "gB", at: 500, read: false),
                WritesTests.message("m3", group: "gA", at: 300, read: false),
            ]
            var tag = Rellm_Tag()
            tag.postID = "p1"
            tag.taggedUser.userID = "u1"
            tag.moderation = .pending
            inbox.tags = [tag]
            inbox.friendTagModeration = .pending
            return inbox
        }
        let inbox = try await data.inbox()
        XCTAssertEqual(inbox.threads.map(\.id), ["gB", "gA"])
        XCTAssertEqual(inbox.threads[1].messages.map(\.id), ["m1", "m3"], "oldest first inside a thread")
        XCTAssertEqual(inbox.unreadMessages, 2)
        XCTAssertEqual(inbox.pendingTags, 1)
        XCTAssertEqual(inbox.threads[1].unreadCount, 1)
        XCTAssertEqual(inbox.friendTagModeration, .pending)
    }

    func testSendingMarkingAndAnsweringTags() async throws {
        let (fake, data) = harness()
        fake.on("SendMessage") { call in
            let request = (try? Rellm_SendMessageRequest(serializedBytes: call.body)) ?? Rellm_SendMessageRequest()
            var message = Rellm_Message()
            message.id = "new"
            message.bodyText = request.bodyText
            return message
        }
        fake.on("MarkMessagesRead") { _ in Rellm_MarkMessagesReadResponse() }
        fake.on("UpdateTag") { call in (try? Rellm_Tag(serializedBytes: call.body)) ?? Rellm_Tag() }
        let sent = try await data.sendMessage(to: ["u2", "u3"], subject: "  ", body: "hello")
        XCTAssertEqual(sent.rawBody, "hello")
        let request = try Rellm_SendMessageRequest(serializedBytes: fake.calls("SendMessage")[0].body)
        XCTAssertEqual(request.toUserIds, ["u2", "u3"])
        XCTAssertFalse(request.hasSubject, "a blank subject isn't sent")
        try await data.markMessages(["m1"], unread: true)
        let mark = try Rellm_MarkMessagesReadRequest(serializedBytes: fake.calls("MarkMessagesRead")[0].body)
        XCTAssertEqual(mark.messageIds, ["m1"])
        XCTAssertTrue(mark.unread)
        let tag = TagItem(postId: "p1", taggedUser: FeedAuthor(id: "u1", source: FeedSource(kind: .rellm, host: "rellm.org"), name: "", handle: "", avatarURL: nil, profile: nil), taggedBy: nil, moderation: .pending, post: nil, createdAt: Date())
        try await data.answerTag(tag, approve: false)
        let answered = try Rellm_Tag(serializedBytes: fake.calls("UpdateTag")[0].body)
        XCTAssertEqual(answered.moderation, .rejected)
        XCTAssertEqual(answered.postID, "p1")
        XCTAssertEqual(answered.taggedUser.userID, "u1")
    }

    // MARK: Stars

    func testStarringIsTogglingAndNewestFirst() {
        var stars = StarredPosts()
        XCTAssertTrue(stars.toggle(host: "rellm.org", postId: "a", now: Date(timeIntervalSince1970: 1)))
        XCTAssertTrue(stars.toggle(host: "other.org", postId: "a", now: Date(timeIntervalSince1970: 2)))
        XCTAssertTrue(stars.toggle(host: "rellm.org", postId: "b", now: Date(timeIntervalSince1970: 3)))
        XCTAssertEqual(stars.entries.map(\.postId), ["b", "a", "a"])
        XCTAssertEqual(stars.hosts, ["rellm.org", "other.org"])
        XCTAssertEqual(stars.entries(on: "rellm.org").map(\.postId), ["b", "a"])
        XCTAssertFalse(stars.toggle(host: "rellm.org", postId: "a"))
        XCTAssertTrue(stars.isStarred(host: "other.org", postId: "a"), "the same post id on another server is another post")
        XCTAssertFalse(stars.isStarred(host: "rellm.org", postId: "a"))
        let data = try! JSONEncoder().encode(stars)
        XCTAssertEqual(try! JSONDecoder().decode(StarredPosts.self, from: data), stars)
    }

    func testStarsOfMastodonAndBlueskyPostsAreBookmarksOnTheDevice() throws {
        let mastodon = FeedSource(kind: .mastodon, host: "mastodon.social")
        let bluesky = FeedSource.bluesky
        let rellm = FeedSource(kind: .rellm, host: "mastodon.social")
        var stars = StarredPosts()
        XCTAssertTrue(stars.set(true, source: mastodon, postId: "1"), "a first star changes something")
        XCTAssertFalse(stars.set(true, source: mastodon, postId: "1"), "already starred: nothing changes")
        XCTAssertTrue(stars.toggle(source: bluesky, postId: "at://did:plc:x/app.bsky.feed.post/3k"))
        XCTAssertTrue(stars.isStarred(source: mastodon, postId: "1"))
        XCTAssertFalse(stars.isStarred(source: rellm, postId: "1"), "a Rellm server of the same name is another post")
        XCTAssertFalse(stars.isStarred(host: "mastodon.social", postId: "1"))
        XCTAssertEqual(stars.entries.map(\.source.kind), [.bluesky, .mastodon])
        XCTAssertEqual(stars.hosts, [], "only Rellm servers are listed as hosts")
        XCTAssertEqual(stars.entries(on: "mastodon.social"), [])
        // Saved and read back, and an entry saved before posts of the other networks could be starred is a Rellm post.
        let data = try JSONEncoder().encode(stars)
        XCTAssertEqual(try JSONDecoder().decode(StarredPosts.self, from: data), stars)
        let old = #"{"entries":[{"host":"rellm.org","postId":"a","starredAt":0}]}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(StarredPosts.self, from: old)
        XCTAssertTrue(decoded.isStarred(host: "rellm.org", postId: "a"))
        XCTAssertTrue(stars.set(false, source: mastodon, postId: "1"))
        XCTAssertFalse(stars.isStarred(source: mastodon, postId: "1"))
    }

    func testAMastodonStatusStarredThroughAnotherInstanceIsTheSameStar() {
        let origin = FeedSource(kind: .mastodon, host: "mastodon.social")
        let home = FeedSource(kind: .mastodon, host: "hachyderm.io")
        var stars = StarredPosts()
        stars.set(true, source: origin, postId: "111", address: "https://mastodon.social/@a/111")
        // The account's own instance knows the status by another ID, but it is the same address.
        XCTAssertTrue(stars.isStarred(source: home, postId: "999", address: "https://mastodon.social/@a/111"))
        XCTAssertFalse(stars.isStarred(source: home, postId: "999", address: "https://mastodon.social/@a/222"))
        XCTAssertFalse(stars.isStarred(source: home, postId: "999"), "no address, no match")
        XCTAssertTrue(stars.set(false, source: home, postId: "999", address: "https://mastodon.social/@a/111"))
        XCTAssertTrue(stars.entries.isEmpty, "unstarring through the other instance takes the bookmark off")
    }

    func testVisibilityChoicesRoundTrip() {
        for choice in VisibilityChoice.allCases { XCTAssertEqual(VisibilityChoice(choice.proto), choice) }
        XCTAssertNil(VisibilityChoice(.unknown))
    }
}

final class AccountOpsTests: XCTestCase {
    private func harness() -> (FakeRellm, RellmDataSource) {
        let fake = FakeRellm()
        let rpc = RellmRPC(transport: fake)
        let accounts = AccountService(store: InMemorySecretStore(), rpc: rpc)
        return (fake, RellmDataSource(endpoint: ServerEndpoint("rellm.org")!, rpc: rpc, accounts: accounts))
    }

    func testSessionsListThisDeviceFirstThenMostRecentlyActive() async throws {
        let (fake, data) = harness()
        fake.on("GetCurrentUserRefreshTokens") { _ in
            func token(_ id: UInt64, name: String, active: Double, this: Bool = false) -> Rellm_RefreshTokenMetadata {
                var token = Rellm_RefreshTokenMetadata()
                token.id = id
                token.deviceName = name
                token.isThisDevice = this
                token.lastActiveAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: active))
                return token
            }
            var response = Rellm_UserRefreshTokensResponse()
            response.refreshTokens = [token(1, name: "old", active: 100), token(2, name: "phone", active: 50, this: true), token(3, name: "laptop", active: 900)]
            return response
        }
        let items = try await data.sessions()
        XCTAssertEqual(items.map(\.deviceName), ["phone", "laptop", "old"])
    }

    func testSigningOutOneDeviceOrTheOthers() async throws {
        let (fake, data) = harness()
        fake.on("DeleteRefreshTokens") { _ in Google_Protobuf_Empty() }
        try await data.signOutSession(id: 7)
        try await data.signOutOtherSessions()
        let calls = try fake.calls("DeleteRefreshTokens").map { try Rellm_DeleteRefreshTokensRequest(serializedBytes: $0.body) }
        XCTAssertEqual(calls[0].ids, [7])
        XCTAssertFalse(calls[0].others)
        XCTAssertTrue(calls[1].others)
        XCTAssertTrue(calls[1].ids.isEmpty)
    }

    func testSigningOutInactiveDevicesTakesOnlyThoseNotActiveForAMonth() async throws {
        let (fake, data) = harness()
        let now = Date(timeIntervalSince1970: 100 * 86400)
        fake.on("GetCurrentUserRefreshTokens") { _ in
            func token(_ id: UInt64, days: Double?, this: Bool = false) -> Rellm_RefreshTokenMetadata {
                var token = Rellm_RefreshTokenMetadata()
                token.id = id
                token.isThisDevice = this
                token.createdAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 0))
                if let days { token.lastActiveAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: now.addingTimeInterval(-days * 86400)) }
                return token
            }
            var response = Rellm_UserRefreshTokensResponse()
            // (6: a server that doesn't say when a session was last active.)
            response.refreshTokens = [token(1, days: 90, this: true), token(2, days: 1), token(3, days: 30), token(4, days: 31), token(5, days: 60), token(6, days: nil)]
            return response
        }
        fake.on("DeleteRefreshTokens") { _ in .success([]) }
        try await data.signOutInactiveSessions(now: now)
        let calls = try fake.calls("DeleteRefreshTokens").map { try Rellm_DeleteRefreshTokensRequest(serializedBytes: $0.body) }
        XCTAssertEqual(calls.map(\.ids), [[4, 5]], "in one call")
        XCTAssertFalse(calls[0].others)

        // All gone already counts as signed out.
        fake.on("DeleteRefreshTokens") { _ in .failure(RPCError(code: RPCError.notFound, message: "refresh_token_not_found")) }
        try await data.signOutInactiveSessions(now: now)

        // With none inactive nothing is sent: a request without IDs would sign *this* device out.
        let sent = fake.calls("DeleteRefreshTokens").count
        try await data.signOutInactiveSessions(now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(fake.calls("DeleteRefreshTokens").count, sent)
    }

    func testRenamingThisDeviceSendsNoId() async throws {
        let (fake, data) = harness()
        fake.on("UpdateRefreshToken") { _ in Rellm_RefreshTokenMetadata() }
        try await data.renameSession(id: nil, to: "Jon's iPhone")
        let request = try Rellm_UpdateRefreshTokenRequest(serializedBytes: fake.calls("UpdateRefreshToken")[0].body)
        XCTAssertFalse(request.hasID)
        XCTAssertEqual(request.deviceName, "Jon's iPhone")
    }

    func testDeletingTheAccountSendsTheWholeUser() async throws {
        let (fake, data) = harness()
        var me = Rellm_User()
        me.id = "u1"
        me.username = "me"
        let stored = me
        fake.on("GetCurrentUser") { _ in stored }
        fake.on("DeleteUser") { _ in Google_Protobuf_Empty() }
        try await data.deleteAccount(userId: "u1")
        XCTAssertEqual(try Rellm_User(serializedBytes: fake.calls("DeleteUser")[0].body), stored)
        do {
            try await data.deleteAccount(userId: "someone else")
            XCTFail("only the account that was asked about is deleted")
        } catch let error as RPCError {
            XCTAssertEqual(error.code, RPCError.permissionDenied)
        }
        XCTAssertEqual(fake.calls("DeleteUser").count, 1)
    }

    func testPasswordChangeOutcomes() async throws {
        let (fake, data) = harness()
        nonisolated(unsafe) var answer: Result<[UInt8], RPCError> = .success([])
        fake.on("ResetPassword") { _ in answer }
        var outcome = try await data.changePassword(userId: "u1", current: "old", new: "new", code: nil)
        XCTAssertEqual(outcome, .changed)
        let request = try Rellm_ResetPasswordRequest(serializedBytes: fake.calls("ResetPassword")[0].body)
        XCTAssertEqual(request.currentPassword, "old")
        XCTAssertFalse(request.hasVerificationCode)
        answer = .failure(RPCError(code: 9, message: "verification_required"))
        outcome = try await data.changePassword(userId: "u1", current: nil, new: "new", code: nil)
        XCTAssertEqual(outcome, .needsCode)
        answer = .failure(RPCError(code: 9, message: "verification_could_not_be_sent"))
        outcome = try await data.changePassword(userId: "u1", current: nil, new: "new", code: nil)
        XCTAssertEqual(outcome, .codeCouldNotBeSent)
        answer = .failure(RPCError(code: 16, message: "too_many_attempts"))
        do {
            _ = try await data.changePassword(userId: "u1", current: "x", new: "new", code: nil)
            XCTFail("a refusal that isn't about a code is an error")
        } catch let error as RPCError {
            XCTAssertEqual(error.message, "too_many_attempts")
        }
    }

    func testAnEventsOrOccasionsPostIsMarkedSoItOpensOnTheEventPage() {
        let adapter = RellmAdapter(endpoint: ServerEndpoint("rellm.org")!)
        func thread(_ context: Rellm_PostContext) -> PostThread {
            var post = Rellm_Post()
            post.id = "p1"
            post.context = context
            return RellmDataSource.thread(post, adapter: adapter)
        }
        XCTAssertTrue(thread(.event).isEvent)
        XCTAssertTrue(thread(.occasion).isEvent)
        XCTAssertFalse(thread(.post).isEvent)
        XCTAssertFalse(thread(.reply).isEvent)
    }
}
