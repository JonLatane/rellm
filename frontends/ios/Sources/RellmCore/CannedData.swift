// What `CannedServer` says: people, posts, events, messages, media, products and settings, all made up.

#if DEBUG
import Foundation
import SwiftProtobuf

extension CannedServer {
    // MARK: Rellm

    /// The serialized answer to an RPC, or nil for one this server doesn't know (answered `Unimplemented`).
    func rpc(_ method: String, _ body: Data, host: String) throws -> Data? {
        let other = host != Self.host
        switch method {
        case "GetServiceVersion":
            var response = Rellm_GetServiceVersionResponse()
            response.version = "9.9.9"
            return try response.serializedData()
        case "GetServerConfiguration":
            return try configuration(other: other).serializedData()
        case "AccessToken":
            var response = Rellm_AccessTokenResponse()
            response.accessToken.token = "canned-access"
            response.accessToken.expiresAt = stamp(24)
            return try response.serializedData()
        case "GetCurrentUser":
            return try currentUser(other: other).serializedData()
        case "AcceptPolicies":
            acceptPolicy()
            return try currentUser(other: other).serializedData()
        case "GetUsers":
            return try users(Rellm_GetUsersRequest(serializedBytes: body), other: other).serializedData()
        case "GetPosts":
            return try posts(Rellm_GetPostsRequest(serializedBytes: body), other: other).serializedData()
        case "GetEvents":
            return try events(Rellm_GetEventsRequest(serializedBytes: body), other: other).serializedData()
        case "GetMedia":
            let request = try Rellm_GetMediaRequest(serializedBytes: body)
            var response = Rellm_GetMediaResponse()
            if !other {
                response.media = library().filter {
                    (!request.hasMediaID || $0.id == request.mediaID)
                        && (!request.hasContentType || $0.sizes.contains { $0.contentType.hasPrefix(request.contentType) })
                }
            }
            response.hasNextPage_p = false
            return try response.serializedData()
        case "GetInbox":
            return try inbox().serializedData()
        case "GetMessages":
            let request = try Rellm_GetMessagesRequest(serializedBytes: body)
            var response = Rellm_GetMessagesResponse()
            response.messages = messages().filter { !request.hasMessageGroupID || $0.messagingGroup.id == request.messageGroupID }
            response.hasNextPage_p = false
            return try response.serializedData()
        case "GetMarketProducts":
            var response = Rellm_GetMarketProductsResponse()
            response.marketProducts = products()
            return try response.serializedData()
        case "GetMarketSubscriptions":
            var response = Rellm_GetMarketSubscriptionsResponse()
            response.marketSubscriptions = [subscription(id: "s1", mine: true)]
            return try response.serializedData()
        case "GetAIProviders":
            var response = Rellm_GetAIProvidersResponse()
            var model = Rellm_AIModel()
            model.modelName = "canned-model-1"
            model.provider.id = "ai1"
            model.provider.name = "Canned AI"
            response.aiModels = [model]
            return try response.serializedData()
        case "GetAppleProductStatuses":
            var response = Rellm_GetAppleProductStatusesResponse()
            var status = Rellm_AppleProductStatus()
            status.marketProductID = "m1"
            status.appleProductID = "org.rellm.canned.storage"
            status.state = "READY_TO_SUBMIT"
            status.price = 599
            response.statuses = [status]
            return try response.serializedData()
        case "SetUpAppStore":
            var response = Rellm_SetUpAppStoreResponse()
            var app = Rellm_AppStoreApp()
            app.appID = "123456789"
            app.name = "Canned App"
            app.bundleID = "org.rellm.canned"
            response.apps = [app]
            response.notificationURL = "https://\(Self.host)/webhooks/apple"
            return try response.serializedData()
        case "GetRsvps":
            return try rsvps().serializedData()
        case "GetCurrentUserRefreshTokens":
            var response = Rellm_UserRefreshTokensResponse()
            response.refreshTokens = sessions()
            return try response.serializedData()
        case "GetAccountSessions":
            var response = Rellm_GetAccountSessionsResponse()
            response.accounts = [("u1", "casey", "Casey Canned"), ("u2", "riley", "Riley Rivers")].map { id, username, name in
                var account = Rellm_AccountSessions()
                account.user = author(id, username, name)
                account.lastActiveAt = stamp(-1)
                account.sessions = sessions()
                return account
            }
            response.hasMore_p = true
            return try response.serializedData()
        case "UpdateRefreshToken":
            return try sessions()[0].serializedData()
        case "GetServerFailures":
            var response = Rellm_GetServerFailuresResponse()
            var failure = Rellm_ServerFailure()
            failure.id = "f1"
            failure.kind = .serverFailureError
            failure.source = .serverFailureRpc
            failure.component = "GetPosts"
            failure.location = "src/canned.rs:1"
            failure.message = "a canned failure"
            failure.serverVersion = "9.9.9"
            failure.occurrences = 3
            failure.firstAt = stamp(-48)
            failure.lastAt = stamp(-2)
            response.failures = [failure]
            return try response.serializedData()
        case "GetFederatedStars":
            let request = try Rellm_GetFederatedStarsRequest(serializedBytes: body)
            var response = Rellm_GetFederatedStarsResponse()
            response.stars = request.postIds.map {
                var stars = Rellm_FederatedPostStars()
                stars.postID = $0
                stars.starCount = 2
                return stars
            }
            return try response.serializedData()
        case "GetMediaStars":
            let request = try Rellm_GetMediaStarsRequest(serializedBytes: body)
            var response = Rellm_GetMediaStarsResponse()
            response.stars = request.mediaIds.map { mediaStars($0) }
            return try response.serializedData()
        case "StarMedia", "UnstarMedia", "SaveMedia", "UnsaveMedia":
            let request = try Rellm_MediaStarRequest(serializedBytes: body)
            var stars = mediaStars(request.mediaID)
            if method == "StarMedia" { stars.currentUserStarredAt = stamp(0) }
            if method == "SaveMedia" { stars.currentUserSavedAt = stamp(0) }
            return try stars.serializedData()
        case "StarPost", "UnstarPost", "SavePost", "UnsavePost":
            let request = try Rellm_Post(serializedBytes: body)
            var marked = catalog().first { $0.id == request.id } ?? request
            if method == "StarPost" { marked.currentUserStarredAt = stamp(0) }
            if method == "SavePost" { marked.currentUserSavedAt = stamp(0) }
            return try marked.serializedData()
        case "StarFederatedPost", "UnstarFederatedPost", "SaveFederatedPost", "UnsaveFederatedPost":
            let request = try Rellm_FederatedPostRequest(serializedBytes: body)
            var stars = Rellm_FederatedPostStars()
            stars.postID = request.postID
            if method == "StarFederatedPost" { stars.currentUserStarredAt = stamp(0) }
            if method == "SaveFederatedPost" { stars.currentUserSavedAt = stamp(0) }
            return try stars.serializedData()
        case "GetStarredPosts":
            var response = Rellm_GetStarredPostsResponse()
            if !other { response.posts = catalog().prefix(2).map { marked($0) } }
            return try response.serializedData()
        case "GetSavedPosts":
            var response = Rellm_GetSavedPostsResponse()
            if !other { response.posts = catalog().dropFirst(1).prefix(1).map { marked($0) } }
            return try response.serializedData()
        case "GetStarredMedia":
            var response = Rellm_GetStarredMediaResponse()
            if !other { response.media = library().prefix(2).map { marked($0) } }
            return try response.serializedData()
        case "GetSavedMedia":
            var response = Rellm_GetSavedMediaResponse()
            if !other { response.media = library().dropFirst(1).prefix(1).map { marked($0) } }
            return try response.serializedData()
        case "MarkMessagesRead":
            let request = try Rellm_MarkMessagesReadRequest(serializedBytes: body)
            var response = Rellm_MarkMessagesReadResponse()
            if !request.unread {
                response.messageReads = request.messageIds.map {
                    var read = Rellm_MessageRead()
                    read.messageID = $0
                    read.userID = "u1"
                    read.readAt = stamp(0)
                    return read
                }
            }
            return try response.serializedData()
        case "SendMessage":
            let request = try Rellm_SendMessageRequest(serializedBytes: body)
            return try message("m-sent", group: "g1", from: author("u1", "casey", "Casey Canned"), text: request.bodyText, hours: 0, read: true).serializedData()
        // Writes that answer with what they were given.
        case "CreatePost", "UpdatePost", "DeletePost", "SetPostTags", "CreateEvent", "DeleteEvent", "UpdateEventDetails", "CreateNewOccasions",
            "UpdateOccasions", "UpdateUser", "UpdateMedia", "DeleteMediaSizes", "CreateFollow", "UpdateFollow", "ConfigureServer", "UpsertRsvp",
            "FederateProfile", "CreateMarketProduct", "UpdateMarketProduct", "UpdateTag", "UpdateMarketSubscription", "CancelMarketSubscription",
            "StartContactMethodVerification":
            return body
        case "DeleteOccasion":
            return try event("e1", other: other).serializedData()
        case "MarkFulfillmentNotesRead":
            return try subscription(id: "s1", mine: true).serializedData()
        case "DeleteRefreshTokens", "DeleteMedia", "DeleteFollow", "DeleteRsvp", "DefederateProfile", "DeleteUser", "ResetPassword",
            "RegisterApnsDevice", "UnregisterApnsDevice":
            return Data()
        default:
            return nil
        }
    }

    func mediaStars(_ id: String) -> Rellm_MediaStars {
        var stars = Rellm_MediaStars()
        stars.mediaID = id
        stars.starCount = 4
        return stars
    }

    private func marked(_ post: Rellm_Post) -> Rellm_MarkedPost {
        var marked = Rellm_MarkedPost()
        marked.postID = post.id
        marked.post = post
        marked.markedAt = stamp(-3)
        return marked
    }

    private func marked(_ media: Rellm_Media) -> Rellm_MarkedMedia {
        var marked = Rellm_MarkedMedia()
        marked.mediaID = media.id
        marked.media = media
        marked.markedAt = stamp(-4)
        return marked
    }

    // MARK: Server settings

    func configuration(other: Bool) -> Rellm_ServerConfiguration {
        var info = Rellm_ServerInfo()
        info.name = other ? "Canned Oak" : "Canned Commons"
        info.shortName = other ? "Oak" : "Canned"
        info.description_p = "A made-up server for testing, with **bold** words and a [link](https://\(Self.host)/about)."
        info.privacyPolicy = "## Privacy\n\nNothing here is real, so nothing is collected."
        info.mediaPolicy = "## Media\n\nOnly test patterns."
        info.privacyPolicyUpdatedAt = stamp(-24)
        info.mediaPolicyUpdatedAt = stamp(-24)
        info.colors.primary = other ? 0x1565C0 : 0x2E7D32
        info.colors.navigation = other ? 0x0D47A1 : 0x1B5E20
        info.logo.squareMediaID = "logo"

        var configuration = Rellm_ServerConfiguration()
        configuration.serverInfo = info
        configuration.anonymousUserPermissions = [.viewUsers, .viewPosts, .viewEvents, .viewMedia]
        configuration.defaultUserPermissions = [.viewUsers, .followUsers, .viewPosts, .createPosts, .replyToPosts, .viewEvents, .createEvents, .createMedia]
        configuration.basicUserPermissions = [.viewPosts]
        configuration.peopleSettings = feature()
        configuration.groupSettings = feature()
        configuration.postSettings.visible = true
        configuration.postSettings.enableReplies = true
        configuration.postSettings.defaultVisibility = .globalPublic
        configuration.postSettings.defaultModeration = .unmoderated
        configuration.eventSettings.visible = true
        configuration.eventSettings.defaultVisibility = .globalPublic
        configuration.eventSettings.defaultModeration = .unmoderated
        configuration.eventSettings.calendarLookbackDays = 30
        configuration.eventSettings.defaultCalendarDisplayMode = .calendarDisplayMonth
        configuration.mediaSettings.visible = true
        configuration.mediaSettings.defaultVisibility = .globalPublic
        configuration.mediaSettings.defaultModeration = .unmoderated
        configuration.mediaSettings.defaultUserMediaAllocationBytes = 1 << 30
        configuration.mediaSettings.serverMediaAllocationBytes = 10 << 30
        configuration.mediaSettings.serverMediaUsageBytes = 1 << 28
        configuration.mediaSettings.serverMediaUsageCalculatedAt = stamp(-5)
        configuration.marketSettings.enabled = true
        configuration.marketSettings.stripeConfigured = true
        configuration.marketSettings.appleConfigured = true
        configuration.marketSettings.appleConfig.appleEnabled = true
        configuration.marketSettings.appleConfig.appleBundleID = "org.rellm.canned"
        configuration.marketSettings.appleConfig.appleAppID = "123456789"
        configuration.searchSettings.semanticSearchEnabled = false
        configuration.authenticationFeatures = [.createAccountWithPassword, .loginWithPassword, .loginWithSms, .loginWithEmail]
        configuration.supportedContactProtocols = [.tel, .mailto]
        configuration.webPushConfig.publicVapidKey = "canned-public-key"
        configuration.twilioConfig.twilioEnabled = true
        configuration.twilioConfig.twilioFromNumber = "+15555550100"
        configuration.stripeConfig.stripeEnabled = true
        configuration.stripeConfig.stripePublishableKey = "pk_canned"
        configuration.externalCdnConfig.frontendHost = other ? Self.otherHost : Self.host
        configuration.externalCdnConfig.backendHost = other ? Self.otherHost : Self.host

        var recommended = Rellm_FederatedServer()
        recommended.host = Self.otherHost
        recommended.configuredByDefault = true
        recommended.pinnedByDefault = true
        configuration.federationInfo.servers = other ? [] : [recommended]
        var mastodon = Rellm_MastodonServer()
        mastodon.domain = Self.mastodonHost
        mastodon.appID = "canned-app"
        mastodon.configuredByDefault = true
        mastodon.pinnedByDefault = true
        configuration.federationInfo.mastodonServers = other ? [] : [mastodon]

        var tabs = Rellm_CustomNavigationTabSet()
        tabs.home.tab = .homeTab
        tabs.home.showEventsStrip = true
        tabs.home.pinnedPostIds = other ? [] : ["p-pinned"]
        let pages: [(Rellm_NavigationTab, String)] = [
            (.eventsTab, "events"), (.postsTab, "posts"), (.peopleTab, "people"), (.videoTab, "video"), (.audioTab, "audio"),
            (.imagesTab, "images"), (.mediaTab, "media"), (.marketTab, "market"), (.aboutTab, "about"),
        ]
        tabs.tabs = pages.map { page, path in
            var tab = Rellm_CustomNavigationTab()
            tab.tab = page
            tab.path = path
            return tab
        }
        var guide = Rellm_CustomNavigationTab()
        guide.postID = "p-guide"
        guide.path = "guide"
        guide.title = "Guide"
        guide.emojiIcon = "\u{1F4D8}"
        tabs.tabs.append(guide)
        configuration.customTabs = tabs

        if isAdmin {
            configuration.appStoreConnectConfig.connectIssuerID = "canned-issuer"
            configuration.appStoreConnectConfig.connectKeyID = "CANNEDKEY1"
            configuration.appStoreConnectConfig.connectPrivateKeySet = true
            configuration.apnsConfig.shared.teamID = "CANNEDTEAM"
            configuration.apnsConfig.shared.keyID = "CANNEDKEY2"
            configuration.apnsConfig.shared.privateKeySet = true
            configuration.fcmConfig.serviceAccountSet = true
            configuration.fcmConfig.projectID = "canned-project"
        }
        return configuration
    }

    private func feature() -> Rellm_FeatureSettings {
        var settings = Rellm_FeatureSettings()
        settings.visible = true
        settings.defaultVisibility = .globalPublic
        settings.defaultModeration = .unmoderated
        return settings
    }

    // MARK: People

    func author(_ id: String, _ username: String, _ name: String) -> Rellm_Author {
        var author = Rellm_Author()
        author.userID = id
        author.username = username
        author.realName = name
        author.avatar = reference("avatar", "image/png")
        return author
    }

    private var casey: Rellm_Author { author("u1", "casey", "Casey Canned") }
    private var riley: Rellm_Author { author("u2", "riley", "Riley Rivers") }
    private var sam: Rellm_Author { author("u3", "sam", "Sam Stone") }

    func currentUser(other: Bool) -> Rellm_User {
        var user = person(other ? "o1" : "u1", "casey", "Casey Canned")
        user.permissions = [.viewUsers, .createPosts, .createEvents, .createMedia, .publishPostsGlobally, .publishEventsGlobally, .publishMediaGlobally]
        if isAdmin && !other { user.permissions.append(.admin) }
        user.hasPassword_p = true
        user.mediaStorageBytesUsed = 1 << 27
        user.mediaStorageLimitBytes = 1 << 30
        user.friendTagModeration = .pending
        user.email.value = "mailto:casey@canned.invalid"
        user.email.visibility = .private
        user.email.supportedByServer = true
        user.email.verifiedAt = stamp(-400)
        user.phone.value = "tel:+15555550123"
        user.phone.visibility = .private
        user.phone.supportedByServer = true
        if !other {
            var linked = Rellm_FederatedAccount()
            linked.host = Self.otherHost
            linked.userID = "o1"
            user.federatedProfiles = [linked]
            if owesPolicy { user.pendingPolicies.privacyPolicyUpdatedAt = stamp(-24) }
        }
        return user
    }

    private func person(_ id: String, _ username: String, _ name: String) -> Rellm_User {
        var user = Rellm_User()
        user.id = id
        user.username = username
        user.realName = name
        user.bio = "Made up for testing. Likes *test patterns*."
        user.avatar = reference("avatar", "image/png")
        user.visibility = .globalPublic
        user.moderation = .unmoderated
        user.defaultFollowModeration = .pending
        user.followerCount = 3
        user.followingCount = 2
        user.friendCount = 1
        user.postCount = 4
        user.eventCount = 2
        user.createdAt = stamp(-2000)
        return user
    }

    private func users(_ request: Rellm_GetUsersRequest, other: Bool) -> Rellm_GetUsersResponse {
        var rileyUser = person("u2", "riley", "Riley Rivers")
        rileyUser.currentUserFollow.userID = "u1"
        rileyUser.currentUserFollow.targetUserID = "u2"
        rileyUser.currentUserFollow.targetUserModeration = .approved
        rileyUser.targetCurrentUserFollow.userID = "u2"
        rileyUser.targetCurrentUserFollow.targetUserID = "u1"
        rileyUser.targetCurrentUserFollow.targetUserModeration = .approved
        var samUser = person("u3", "sam", "Sam Stone")
        samUser.targetCurrentUserFollow.userID = "u3"
        samUser.targetCurrentUserFollow.targetUserID = "u1"
        samUser.targetCurrentUserFollow.targetUserModeration = .pending
        var response = Rellm_GetUsersResponse()
        response.hasNextPage_p = false
        if other {
            var linked = currentUser(other: true)
            var back = Rellm_FederatedAccount()
            back.host = Self.host
            back.userID = "u1"
            linked.federatedProfiles = [back]
            response.users = [linked]
        } else {
            response.users = [currentUser(other: false), rileyUser, samUser]
        }
        if request.hasUserID {
            response.users = response.users.filter { $0.id == request.userID }
        } else if request.hasUsername {
            response.users = response.users.filter { $0.username == request.username }
        } else if request.listingType == .followRequests {
            response.users = other ? [] : [samUser]
        }
        return response
    }

    // MARK: Media

    func reference(_ id: String, _ type: String, url: String? = nil) -> Rellm_MediaReference {
        var media = Rellm_MediaReference()
        media.id = id
        var size = Rellm_MediaSize()
        size.conversion = .original
        size.contentType = type
        size.sizeBytes = 123_456
        size.aspectRatio = type.hasPrefix("video") ? 1.7778 : 1.3333
        media.sizes = [size]
        media.processed = true
        media.visibility = .globalPublic
        if let url { media.url = url }
        return media
    }

    private var photo: Rellm_MediaReference {
        var media = reference("photo", "image/png")
        media.description_p = "A test pattern"
        return media
    }
    private var clip: Rellm_MediaReference {
        var media = reference("clip", "video/mp4", url: Self.mediaOrigin + "/clip.mp4")
        media.name = "Canned clip"
        return media
    }
    private var tune: Rellm_MediaReference {
        var media = reference("tune", "audio/wav", url: Self.mediaOrigin + "/tune.wav")
        media.name = "Canned tune"
        return media
    }

    /// The reader's own media library.
    func library() -> [Rellm_Media] {
        let items: [(String, String, String)] = [
            ("photo", "image/png", "Canned photo"), ("clip", "video/mp4", "Canned clip"), ("tune", "audio/wav", "Canned tune"),
            ("paper", "application/pdf", "Canned paper"), ("photo2", "image/png", "Second photo"),
        ]
        return items.enumerated().map { index, item in
            var media = Rellm_Media()
            media.id = item.0
            media.name = item.2
            media.description_p = "About the \(item.2.lowercased())"
            media.author = casey
            media.visibility = index == 4 ? .private : .globalPublic
            media.moderation = .unmoderated
            media.processed = true
            media.createdAt = stamp(-Double(index + 1))
            media.updatedAt = stamp(-1)
            media.sizes = reference(item.0, item.1).sizes
            var medium = media.sizes[0]
            medium.conversion = .medium
            medium.sizeBytes = 2_000
            media.sizes.append(medium)
            if item.1.hasPrefix("audio") {
                media.metadata.artist = "The Patterns"
                media.metadata.album = "Test Signals"
            }
            return media
        }
    }

    // MARK: Posts

    private func post(_ id: String, _ author: Rellm_Author, _ title: String, _ content: String, hours: Double, replies: Int32 = 0) -> Rellm_Post {
        var post = Rellm_Post()
        post.id = id
        post.author = author
        post.title = title
        post.content = content
        post.visibility = .globalPublic
        post.moderation = .unmoderated
        post.context = .post
        post.createdAt = stamp(hours)
        post.publishedAt = stamp(hours)
        post.lastActivityAt = stamp(hours)
        post.replyCount = replies
        post.responseCount = replies
        post.authenticatedStarCount = 2
        return post
    }

    func catalog() -> [Rellm_Post] {
        var plain = post(
            "p1", casey, "Canned hello",
            "A first post with **bold**, *italics*, `code` and a [link](https://\(Self.host)/post/p2).\n\n- one\n- two\n\n> A quote.\n\n| A | B |\n|---|---|\n| 1 | 2 |",
            hours: -1, replies: 2)
        plain.media = [photo]
        var video = post("p2", riley, "Canned video post", "A video and a sound.", hours: -2)
        video.media = [clip, tune, photo]
        var quoting = post("p3", sam, "Canned quoting post", "Look at this.", hours: -3)
        quoting.link = "https://\(Self.host)/post/p1"
        quoting.quotedPost = plain
        var tagged = post("p4", riley, "Canned tagged post", "Casey was there.", hours: -4)
        var tag = Rellm_Tag()
        tag.postID = "p4"
        tag.taggedUser = casey
        tag.taggedBy = riley
        tag.moderation = .pending
        tag.createdAt = stamp(-4)
        tagged.tags = [tag]
        let pinned = post("p-pinned", casey, "Canned pinned notice", "Pinned to the home page.", hours: -100)
        let guide = post("p-guide", casey, "Canned guide", "How to use the canned server.", hours: -200)
        return [plain, video, quoting, tagged, pinned, guide]
    }

    private func replies(to id: String) -> [Rellm_Post] {
        guard id == "p1" else { return [] }
        var first = post("r1", riley, "", "The first reply.", hours: -0.5, replies: 1)
        first.context = .reply
        first.replyToPostID = "p1"
        var nested = post("r2", casey, "", "A reply to the reply.", hours: -0.4)
        nested.context = .reply
        nested.replyToPostID = "r1"
        first.replies = [nested]
        return [first]
    }

    private func posts(_ request: Rellm_GetPostsRequest, other: Bool) -> Rellm_GetPostsResponse {
        var response = Rellm_GetPostsResponse()
        response.hasNextPage_p = false
        var all = catalog()
        if other {
            all = [post("o-p1", author("o1", "casey", "Casey Canned"), "Canned post from Oak", "From the other server.", hours: -6)]
        }
        if request.hasPostID {
            if request.hasReplyDepth {
                response.posts = replies(to: request.postID)
            } else {
                response.posts = all.filter { $0.id == request.postID }
                if response.posts.isEmpty, request.postID.hasPrefix("e") { response.posts = [event(request.postID, other: other).post] }
            }
        } else if request.page == 0 {
            response.posts = all.filter { $0.id != "p-pinned" && $0.id != "p-guide" }
            if request.hasAuthorUserID { response.posts = response.posts.filter { $0.author.userID == request.authorUserID } }
        }
        return response
    }

    // MARK: Events

    /// When each event starts, in hours from now, and how long it lasts.
    private static let schedule: [(String, String, Double, Double)] = [
        ("e1", "Canned picnic", 1, 1), ("e2", "Canned workshop", 1.1, 1), ("e3", "Canned stand-up", 2, 0.5),
        ("e4", "Canned meetup", 26, 2), ("e5", "Canned weekend", 50, 30), ("e6", "Canned overnight", 10, 12),
    ]

    func event(_ id: String, other: Bool) -> Rellm_Event {
        let spec = Self.schedule.first { $0.0 == id } ?? Self.schedule[0]
        var body = post(spec.0, casey, spec.1, "Bring a test pattern to the \(spec.1.lowercased()).", hours: -20)
        body.context = .event
        if spec.0 == "e1" { body.media = [photo] }
        var event = Rellm_Event()
        event.post = body
        event.info.allowsRsvps = true
        event.info.allowsAnonymousRsvps = true
        event.info.maxAttendees = 20
        let dates: [Double] = spec.0 == "e1" ? [spec.2, spec.2 + 168, spec.2 + 336] : [spec.2]
        event.occasions = dates.enumerated().map { index, start in
            var occasion = Rellm_Occasion()
            occasion.eventID = spec.0
            var own = post("\(spec.0)-o\(index)", casey, "", index == 0 ? "This date's own note." : "", hours: -20)
            own.context = .occasion
            occasion.post = own
            occasion.startsAt = stamp(start)
            occasion.endsAt = stamp(start + spec.3)
            occasion.timezone = "America/New_York"
            occasion.location.uniformlyFormattedAddress = "1 Pattern Street, Testville"
            occasion.info.rsvpInfo.allowsRsvps = true
            occasion.info.rsvpInfo.goingRsvps = 2
            occasion.info.rsvpInfo.goingAttendees = 3
            occasion.info.rsvpInfo.interestedRsvps = 1
            occasion.info.rsvpInfo.interestedAttendees = 1
            return occasion
        }
        event.occasionCount = UInt64(event.occasions.count)
        return event
    }

    private func events(_ request: Rellm_GetEventsRequest, other: Bool) -> Rellm_GetEventsResponse {
        var response = Rellm_GetEventsResponse()
        response.hasNextPage_p = false
        if other || request.page > 0 { return response }
        response.events = Self.schedule.map { event($0.0, other: other) }
        if request.hasPostID {
            let wanted = request.postID
            response.events = response.events.filter { $0.post.id == wanted || $0.occasions.contains { $0.post.id == wanted } }
        }
        if !request.occasionPostIds.isEmpty {
            response.events = response.events.filter { $0.occasions.contains { request.occasionPostIds.contains($0.post.id) } }
        }
        return response
    }

    private func rsvps() -> Rellm_Rsvps {
        var response = Rellm_Rsvps()
        response.rsvps = [("u1", "casey", RellmRsvp.mine), ("u2", "riley", RellmRsvp.theirs)].map { id, username, kind in
            var rsvp = Rellm_Rsvp()
            rsvp.id = "rsvp-\(id)"
            rsvp.occasionID = "e1-o0"
            rsvp.userAttendee.userID = id
            rsvp.userAttendee.username = username
            rsvp.numberOfGuests = 1
            rsvp.status = kind == .mine ? .going : .interested
            rsvp.publicNote = "See you there."
            rsvp.moderation = .approved
            rsvp.createdAt = stamp(-10)
            return rsvp
        }
        var anonymous = Rellm_Rsvp()
        anonymous.id = "rsvp-anonymous"
        anonymous.occasionID = "e1-o0"
        anonymous.anonymousAttendee.name = "A Visitor"
        anonymous.status = .requested
        anonymous.moderation = .pending
        anonymous.createdAt = stamp(-9)
        response.rsvps.append(anonymous)
        response.goingCount = 1
        response.goingAttendees = 2
        response.interestedCount = 1
        response.interestedAttendees = 1
        return response
    }

    private enum RellmRsvp { case mine, theirs }

    // MARK: Messages, tags and subscriptions

    private func message(_ id: String, group: String, from sender: Rellm_Author, text: String, hours: Double, read: Bool) -> Rellm_Message {
        var message = Rellm_Message()
        message.id = id
        message.sender = sender
        message.messagingGroup.id = group
        message.messagingGroup.members = group == "g1" ? [casey, riley] : [casey, riley, sam]
        message.messagingGroup.createdAt = stamp(-100)
        message.bodyText = text
        message.subject = group == "g1" ? "Canned plans" : "Canned group"
        message.createdAt = stamp(hours)
        if read {
            message.currentUserRead.messageID = id
            message.currentUserRead.userID = "u1"
            message.currentUserRead.readAt = stamp(hours)
        }
        return message
    }

    /// Newest first.
    func messages() -> [Rellm_Message] {
        [
            message("m3", group: "g1", from: riley, text: "Are you coming to the canned picnic?", hours: -0.2, read: false),
            message("m2", group: "g1", from: casey, text: "I will bring the patterns.", hours: -1, read: true),
            message("m1", group: "g1", from: riley, text: "Hello Casey.", hours: -2, read: true),
            message("m0", group: "g2", from: sam, text: "A note to the whole canned group.", hours: -30, read: true),
        ]
    }

    func inbox() -> Rellm_Inbox {
        var inbox = Rellm_Inbox()
        inbox.messages = messages()
        inbox.tags = catalog().first { $0.id == "p4" }.map { post in
            var tag = post.tags[0]
            tag.post = post
            return [tag]
        } ?? []
        inbox.friendTagModeration = .pending
        inbox.subscriptions = [subscription(id: "s1", mine: true)]
        inbox.fulfillmentSubscriptions = isAdmin ? [subscription(id: "s2", mine: false)] : []
        return inbox
    }

    func products() -> [Rellm_MarketProduct] {
        var storage = Rellm_MarketProduct()
        storage.id = "m1"
        storage.type = .mediaStorage
        storage.period = .monthly
        storage.amount = 500
        storage.currency = 840
        storage.availableCount = 10
        storage.soldCount = 2
        storage.mediaStorageSubscriptionDetails.allocationBytes = 5 << 30
        storage.createdAt = stamp(-500)
        storage.appleProductID = "org.rellm.canned.storage"
        storage.appleAmount = 590
        var permissions = Rellm_MarketProduct()
        permissions.id = "m2"
        permissions.type = .permissionsAccess
        permissions.period = .annual
        permissions.amount = 2000
        permissions.currency = 840
        permissions.permissionsAccessSubscriptionDetails.name = "Canned Club"
        permissions.permissionsAccessSubscriptionDetails.description_p = "Extra canned powers."
        permissions.permissionsAccessSubscriptionDetails.permissions = [.createEvents]
        permissions.createdAt = stamp(-400)
        var delisted = storage
        delisted.id = "m3"
        delisted.amount = 100
        delisted.appleProductID = ""
        delisted.delistedAt = stamp(-10)
        return [storage, permissions, delisted]
    }

    func subscription(id: String, mine: Bool) -> Rellm_MarketSubscription {
        var subscription = Rellm_MarketSubscription()
        subscription.id = id
        subscription.buyer = mine ? casey : riley
        subscription.type = .permissionsAccess
        subscription.period = .annual
        subscription.amount = 2000
        subscription.currency = 840
        subscription.marketProduct = products()[1]
        subscription.state = .subscriptionActive
        subscription.createdAt = stamp(-300)
        subscription.renewsAt = stamp(3000)
        var details = Rellm_PermissionsAccessSubscriptionDetails()
        details.name = "Canned Club"
        details.permissions = [.createEvents]
        details.fulfillmentStatus = mine ? .inProgress : .awaitingHostAdmin
        var note = Rellm_FulfillmentNote()
        note.userID = mine ? "u1" : "u2"
        note.note = "A canned note about the order."
        note.fulfillmentStatus = .awaitingHostAdmin
        note.createdAt = stamp(-200)
        details.fulfillmentNotes = [note]
        subscription.permissionsAccessSubscriptionDetails = details
        return subscription
    }

    private func sessions() -> [Rellm_RefreshTokenMetadata] {
        var this = Rellm_RefreshTokenMetadata()
        this.id = 1
        this.deviceName = "Canned iPhone"
        this.isThisDevice = true
        this.createdAt = stamp(-300)
        this.lastActiveAt = stamp(0)
        var registration = Rellm_SessionPushRegistration()
        registration.channel = .apns
        registration.target = "org.rellm.canned"
        registration.sandbox = true
        this.pushRegistrations = [registration]
        var laptop = Rellm_RefreshTokenMetadata()
        laptop.id = 2
        laptop.deviceName = "Canned Laptop"
        laptop.createdAt = stamp(-2000)
        laptop.lastActiveAt = stamp(-2)
        var old = Rellm_RefreshTokenMetadata()
        old.id = 3
        old.deviceName = "Canned Old Tablet"
        old.createdAt = stamp(-3000)
        old.lastActiveAt = stamp(-2400)
        return [this, laptop, old]
    }

    // MARK: Mastodon and Bluesky

    /// The JSON for a Mastodon or Bluesky call, or nil if `url` is neither's.
    func rest(_ url: URL) -> Any? {
        let path = url.path
        if url.host == Self.mastodonHost { return mastodon(path) }
        if path.hasPrefix("/xrpc/") { return bluesky(url.lastPathComponent) }
        return nil
    }

    private func iso(_ hours: Double) -> String { ISO8601DateFormatter().string(from: date(hours)) }

    private var picture: String { "https://\(Self.host)/images/picture.png" }

    private func status(_ id: String, _ text: String, hours: Double, attachment: String? = nil, replyTo: String? = nil) -> [String: Any] {
        var status: [String: Any] = [
            "id": id, "created_at": iso(hours), "content": "<p>\(text) <a href=\"https://\(Self.mastodonHost)/tags/canned\">#canned</a></p>",
            "account": account(), "replies_count": 1, "favourites_count": 5, "reblogs_count": 2, "sensitive": false, "spoiler_text": "",
            "url": "https://\(Self.mastodonHost)/@morgan/\(id)", "uri": "https://\(Self.mastodonHost)/users/morgan/statuses/\(id)",
            "favourited": false, "bookmarked": false, "media_attachments": [[String: Any]](), "emojis": [[String: Any]](),
        ]
        if let attachment {
            let address: String
            switch attachment {
            case "video", "gifv": address = Self.mediaOrigin + "/clip-\(id).mp4"
            case "audio": address = Self.mediaOrigin + "/tune-\(id).wav"
            default: address = picture
            }
            status["media_attachments"] = [
                [
                    "id": "a\(id)", "type": attachment, "url": address, "preview_url": picture, "description": "Canned Mastodon \(attachment)",
                    "meta": ["original": ["width": 160, "height": 90]],
                ] as [String: Any]
            ]
        }
        if let replyTo { status["in_reply_to_id"] = replyTo }
        return status
    }

    private func account() -> [String: Any] {
        ["id": "m2", "username": "morgan", "acct": "morgan", "display_name": "Morgan Mastodon", "avatar": picture, "note": "<p>Made up.</p>",
            "followers_count": 4, "following_count": 2, "statuses_count": 9, "url": "https://\(Self.mastodonHost)/@morgan"]
    }

    private func statuses() -> [[String: Any]] {
        [
            status("101", "A canned toot with a picture.", hours: -1.5, attachment: "image"),
            status("102", "A canned toot with a video.", hours: -2.5, attachment: "video"),
            status("103", "A canned toot with a sound.", hours: -3.5, attachment: "audio"),
            status("104", "A canned toot with a loop.", hours: -4.5, attachment: "gifv"),
            status("105", "A plain canned toot.", hours: -5.5),
        ]
    }

    private func mastodon(_ path: String) -> Any? {
        if path.hasPrefix("/api/v1/timelines") || path == "/api/v1/trends/statuses" || path.hasSuffix("/statuses") || path == "/api/v1/favourites"
            || path == "/api/v1/bookmarks"
        {
            return statuses()
        }
        if path.hasSuffix("/context") { return ["ancestors": [[String: Any]](), "descendants": [status("106", "A canned answer.", hours: -1, replyTo: "101")]] }
        if path.hasPrefix("/api/v1/statuses/") {
            return statuses().first { path.contains($0["id"] as? String ?? "-") } ?? statuses()[0]
        }
        if path == "/api/v1/instance" { return ["title": "Canned Mastodon", "thumbnail": picture] }
        if path.hasPrefix("/api/v1/accounts") { return account() }
        if path == "/api/v2/search" { return ["statuses": statuses(), "accounts": [account()]] }
        return nil
    }

    private func skeet(_ id: String, _ text: String, hours: Double, images: Bool = false) -> [String: Any] {
        var post: [String: Any] = [
            "uri": "at://did:plc:cannedblue/app.bsky.feed.post/\(id)", "cid": "cid-\(id)",
            "author": ["did": "did:plc:cannedblue", "handle": "blair.bsky.social", "displayName": "Blair Bluesky", "avatar": picture],
            "record": ["text": text, "createdAt": iso(hours)], "indexedAt": iso(hours), "replyCount": 1, "likeCount": 3, "repostCount": 1,
            "viewer": [String: Any](),
        ]
        if images {
            post["embed"] = [
                "$type": "app.bsky.embed.images#view",
                "images": [["thumb": picture, "fullsize": picture, "alt": "Canned Bluesky image", "aspectRatio": ["width": 4, "height": 3]] as [String: Any]],
            ] as [String: Any]
        }
        return post
    }

    private func bluesky(_ method: String) -> Any? {
        let posts = [skeet("b1", "A canned skeet with a picture.", hours: -1.2, images: true), skeet("b2", "A plain canned skeet.", hours: -2.2)]
        switch method {
        case "app.bsky.feed.getTimeline", "app.bsky.feed.getFeed", "app.bsky.feed.getAuthorFeed", "app.bsky.feed.getActorLikes":
            return ["feed": posts.map { ["post": $0] }]
        case "app.bsky.feed.searchPosts": return ["posts": posts]
        case "app.bsky.feed.getPosts": return ["posts": posts]
        case "app.bsky.bookmark.getBookmarks": return ["bookmarks": posts.map { ["item": $0] }]
        case "app.bsky.feed.getPostThread":
            return ["thread": ["post": posts[0], "replies": [["post": skeet("b3", "A canned answer.", hours: -1)]]] as [String: Any]]
        case "app.bsky.actor.getProfile":
            return ["did": "did:plc:cannedblue", "handle": "blair.bsky.social", "displayName": "Blair Bluesky", "avatar": picture, "description": "Made up."]
        case "com.atproto.server.refreshSession", "com.atproto.server.createSession":
            return ["did": "did:plc:cannedcasey", "handle": "casey.bsky.social", "accessJwt": "canned", "refreshJwt": "canned"]
        default: return nil
        }
    }
}
#endif
