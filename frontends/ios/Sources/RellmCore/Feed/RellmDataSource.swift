import Foundation
import SwiftProtobuf

/// Reads posts, events and users from one Rellm server -- as the signed-in account for that server if there is one,
/// anonymously otherwise (a server's public content needs no account, as in the web app).
struct RellmDataSource: Sendable {
    /// How many posts a full page holds (`PAGE_SIZE` in the backend). Only a server that predates `has_next_page` makes it matter:
    /// it can't say whether a page is the last one, so a full page is taken to have a successor.
    static let pageSize = 200
    /// The same for a page of users (`PAGE_SIZE` in `get_users.rs`) and of occasions (`LISTING_OCCASION_LIMIT` in `get_events.rs`).
    static let usersPageSize = 1000
    static let eventsPageSize = 1000
    /// Pages of events one listing follows at most (10,000 occasions, far more than a calendar shows).
    static let maxEventPages = 10

    /// Whether another page follows: what the server said (`has_next_page`, present on every server that has it), else -- a
    /// server that predates the field -- whether the page came back full.
    static func hasNextPage(reported: Bool?, count: Int, pageSize: Int) -> Bool {
        reported ?? (count >= pageSize)
    }

    let endpoint: ServerEndpoint
    let rpc: RellmRPC
    let accounts: AccountService
    /// Act as this account (never another one on the same server): My Media and an account's own details. `nil`: the
    /// server's active account, if any, as for browsing.
    var accountId: String?
    /// Never use an account, even one that signs in meanwhile: a guest's listing must be a guest's. (`accountId` nil alone means
    /// "whichever account is active when the request goes out".)
    var anonymous = false
    /// Let an account that is switched off (still signed in) act, when `accountId` names it: for managing that account's own signed-in
    /// devices, which switching an account off doesn't end. Browsing and everything else leaves it `false`, so a switched-off account is
    /// never used to read or post. It never lets another account, or a guest, stand in.
    var includesSwitchedOff = false

    var source: FeedSource { FeedSource(kind: .rellm, host: endpoint.host) }

    /// The signed-in account used for this server, if any.
    func activeAccount() async -> RellmAccount? {
        if anonymous { return nil }
        let book = await accounts.book
        if let accountId {
            return book.rellm.first { $0.id == accountId && $0.host == endpoint.host && ($0.enabled || includesSwitchedOff) && !$0.needsPassword }
        }
        return book.activeRellmAccount(on: endpoint.host)
    }

    /// The adapter for this server, for something about to be asked for. (It carries no token: private media is authorized when drawn, `MediaAuthorizer`.)
    func adapter() async -> RellmAdapter {
        RellmAdapter(endpoint: endpoint)
    }

    /// `patience`: how long to wait for a call the server itself takes long over (`RellmRPC.call`).
    func call<Request: SwiftProtobuf.Message, Response: SwiftProtobuf.Message>(
        _ method: String, _ request: Request, patience: TimeInterval? = nil
    ) async throws -> Response {
        if let account = await activeAccount() {
            do {
                return try await accounts.perform(as: account.id) { token in
                    try await rpc.call(method, request, on: endpoint, accessToken: token, patience: patience) as Response
                }
            } catch AccountError.sessionEnded where accountId == nil {
                // The session is over (the Accounts panel will say so); the server's public content is still readable.
            }
        } else if accountId != nil {
            // Asked to act as one account that can't: never as another, and never anonymously.
            throw AccountError.sessionEnded
        }
        return try await rpc.call(method, request, on: endpoint, patience: patience)
    }

    // MARK: Posts

    struct PostsRequest: Equatable, Sendable {
        var listing: Rellm_PostListingType = .allAccessiblePosts
        var page: Int = 0
        var authorUserId: String?
        var excludedAuthorUserIds: [String] = []
        var searchText: String?
        /// Only posts published or created before this time: pins a popularity ranking (it moves with the clock) while paging.
        var publishedOrCreatedBefore: Date?
    }

    struct PostsResult: Sendable {
        var posts: [FeedPost]
        /// Whether to ask for `page + 1`.
        var hasMore: Bool
    }

    func posts(_ options: PostsRequest) async throws -> PostsResult {
        var request = Rellm_GetPostsRequest()
        request.listingType = options.listing
        request.page = UInt32(options.page)
        if let author = options.authorUserId { request.authorUserID = author }
        request.excludedAuthorUserIds = options.excludedAuthorUserIds
        if let before = options.publishedOrCreatedBefore { request.publishedOrCreatedBefore = .init(date: before) }
        if let text = options.searchText, !text.isEmpty {
            request.searchText = text
            if options.listing == .allAccessiblePosts { request.listingType = .textSearch }
        }
        let adapter = await adapter()
        let response: Rellm_GetPostsResponse = try await call("GetPosts", request)
        let hasMore = Self.hasNextPage(
            reported: response.hasHasNextPage_p ? response.hasNextPage_p : nil, count: response.posts.count, pageSize: Self.pageSize)
        return PostsResult(posts: response.posts.map(adapter.post), hasMore: hasMore)
    }

    /// One post by ID (a custom tab that shows a post).
    func post(id: String) async throws -> FeedPost? {
        var request = Rellm_GetPostsRequest()
        request.postID = id
        let adapter = await adapter()
        let response: Rellm_GetPostsResponse = try await call("GetPosts", request)
        return response.posts.first.map(adapter.post)
    }

    // MARK: Events

    struct EventsRequest: Equatable, Sendable {
        var listing: Rellm_EventListingType = .allAccessibleEvents
        var startsAfter: Date?
        var endsAfter: Date?
        var startsBefore: Date?
        var endsBefore: Date?
        var authorUserId: String?
        var excludedAuthorUserIds: [String] = []
        /// A text search over events (the listing becomes `EVENT_TEXT_SEARCH`).
        var searchText: String?
    }

    /// What an events listing found.
    struct EventsResult: Sendable {
        var events: [FeedEvent]
        /// Whether this is everything the request matched. `false`: the server's paging ran out (`maxEventPages`), or it is a
        /// server that predates `has_next_page` -- which can't page, and cut its answer at its limit -- so what is *absent* from
        /// `events` proves nothing.
        var isComplete: Bool
        /// Every matching event that starts before this (and ends after the request's `endsAfter`) is in `events`;
        /// `.distantFuture` when the server had nothing more, nil when nothing can be said.
        var coveredUntil: Date? = nil
    }

    /// Every event of the listing, as one list. The server answers up to 1000 occasions a page: while it says another follows
    /// (`GetEventsResponse.has_next_page`) the next is asked for.
    func eventsListing(_ options: EventsRequest) async throws -> EventsResult {
        var events: [FeedEvent] = []
        // A listing is in start order (a search is in relevance order): everything before the latest start is in hand.
        func reached() -> Date? {
            (options.searchText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) ? events.map(\.startsAt).max() : nil
        }
        for page in 0..<Self.maxEventPages {
            let adapter = await adapter()
            var request = eventsRequest(options)
            request.page = UInt32(page)
            let response: Rellm_GetEventsResponse
            do {
                response = try await call("GetEvents", request)
            } catch {
                // A later page failing keeps what the earlier ones brought (flagged incomplete); the first failing is an error.
                if page == 0 || error is CancellationError || Task.isCancelled { throw error }
                return EventsResult(events: events, isComplete: false, coveredUntil: reached())
            }
            let pageEvents = response.events.flatMap(adapter.events)
            events += pageEvents
            guard response.hasHasNextPage_p else {
                // An older server ignores `page` (it would answer page 0 again), so it is not paged: a full answer may be cut short.
                let complete = response.events.count < Self.eventsPageSize
                return EventsResult(events: events, isComplete: complete, coveredUntil: complete ? .distantFuture : reached())
            }
            if !response.hasNextPage_p { return EventsResult(events: events, isComplete: true, coveredUntil: .distantFuture) }
            // Listing pages come in start order and the server does not apply `starts_before`: once a page reaches past it,
            // later pages hold only events the caller would discard. (A search is in relevance order, so it reads on.)
            if request.searchText.isEmpty, let before = options.startsBefore, let last = pageEvents.map(\.startsAt).max(), last > before {
                return EventsResult(events: events, isComplete: true, coveredUntil: last)
            }
        }
        return EventsResult(events: events, isComplete: false, coveredUntil: reached())
    }

    func events(_ options: EventsRequest) async throws -> [FeedEvent] {
        try await eventsListing(options).events
    }

    private func eventsRequest(_ options: EventsRequest) -> Rellm_GetEventsRequest {
        var request = Rellm_GetEventsRequest()
        request.listingType = options.listing
        var filter = Rellm_TimeFilter()
        if let date = options.startsAfter { filter.startsAfter = Google_Protobuf_Timestamp(date: date) }
        if let date = options.endsAfter { filter.endsAfter = Google_Protobuf_Timestamp(date: date) }
        // (`startsBefore` is not sent: the listing stops itself once past it, which keeps `coveredUntil` exact.)
        if let date = options.endsBefore { filter.endsBefore = Google_Protobuf_Timestamp(date: date) }
        request.timeFilter = filter
        if let author = options.authorUserId { request.authorUserID = author }
        request.excludedAuthorUserIds = options.excludedAuthorUserIds
        if let text = options.searchText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            request.searchText = text
            if options.listing == .allAccessibleEvents { request.listingType = .eventTextSearch }
        }
        return request
    }

    // MARK: Users

    struct UsersResult: Sendable {
        var users: [FeedUser]
        var hasMore: Bool
    }

    func users(listing: Rellm_UserListingType = .everyone, search: String? = nil, page: Int = 0) async throws -> UsersResult {
        var request = Rellm_GetUsersRequest()
        request.listingType = listing
        request.page = Int32(page)
        // `search_text` is only read by the `*_TEXT_SEARCH` listings: sent with `EVERYONE` it is ignored and the server answers
        // with everyone (which is what a search that "finds unrelated people" was).
        if let text = search?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            request.searchText = text
            if listing == .everyone { request.listingType = .usersTextSearch }
        }
        let response: Rellm_GetUsersResponse = try await call("GetUsers", request)
        let adapter = await adapter()
        return UsersResult(users: response.users.map(adapter.user), hasMore: Self.usersHaveNextPage(response))
    }

    static func usersHaveNextPage(_ response: Rellm_GetUsersResponse) -> Bool {
        hasNextPage(reported: response.hasHasNextPage_p ? response.hasNextPage_p : nil, count: response.users.count, pageSize: usersPageSize)
    }

    /// A user by their stable ID.
    func user(id: String) async throws -> FeedUser? {
        var request = Rellm_GetUsersRequest()
        request.userID = id
        let response: Rellm_GetUsersResponse = try await call("GetUsers", request)
        let adapter = await adapter()
        return response.users.first { $0.id == id }.map(adapter.user)
    }

    /// One user by username (a profile page).
    func user(username: String) async throws -> FeedUser? {
        var request = Rellm_GetUsersRequest()
        request.username = username
        let response: Rellm_GetUsersResponse = try await call("GetUsers", request)
        let adapter = await adapter()
        return response.users.first.map(adapter.user)
    }
}

// MARK: - Media, Market and the account's own details

extension RellmDataSource {
    struct MediaRequest: Equatable, Sendable {
        var kind: MediaKind?
        /// Only this user's media (My Media).
        var userId: String?
        var searchText: String?
        var page = 0
    }

    struct MediaPage: Sendable {
        var items: [MediaItem]
        var hasMore: Bool
    }

    func media(_ options: MediaRequest) async throws -> MediaPage {
        var request = Rellm_GetMediaRequest()
        if let filter = options.kind?.contentTypeFilter { request.contentType = filter }
        if let user = options.userId { request.userID = user }
        if let text = options.searchText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { request.searchText = text }
        request.page = UInt32(options.page)
        let response: Rellm_GetMediaResponse = try await call("GetMedia", request)
        let adapter = MediaAdapter(endpoint: endpoint)
        return MediaPage(items: response.media.map(adapter.item), hasMore: response.hasNextPage_p)
    }

    func deleteMedia(id: String) async throws {
        var request = Rellm_Media()
        request.id = id
        let _: Google_Protobuf_Empty = try await call("DeleteMedia", request)
    }

    /// One media item as the server describes it now, for the editor (whoever may see it: its owner, an admin).
    func mediaToEdit(id: String) async throws -> Rellm_Media? {
        var request = Rellm_GetMediaRequest()
        request.mediaID = id
        let response: Rellm_GetMediaResponse = try await call("GetMedia", request)
        return response.media.first { $0.id == id }
    }

    /// Saves the editor's changes (`MediaDraft.request`): name, description, visibility and *all* of the metadata are replaced.
    func updateMedia(_ request: Rellm_Media) async throws -> Rellm_Media {
        try await call("UpdateMedia", request)
    }

    /// Deletes one stored copy of a file. The server refuses to delete the last one.
    func deleteMediaVersion(id: String, _ conversion: Rellm_MediaConversion) async throws -> Rellm_Media {
        var size = Rellm_MediaSize()
        size.conversion = conversion
        var request = Rellm_Media()
        request.id = id
        request.sizes = [size]
        return try await call("DeleteMediaSizes", request)
    }

    // MARK: Market

    func products() async throws -> [MarketProductItem] {
        let response: Rellm_GetMarketProductsResponse = try await call("GetMarketProducts", Rellm_GetMarketProductsRequest())
        return response.marketProducts.map(MarketAdapter.product).filter { !$0.delisted }
    }

    func mySubscriptions() async throws -> [SubscriptionItem] {
        var request = Rellm_GetMarketSubscriptionsRequest()
        request.requestType = .getMarketSubscriptionsRequestForPurchase
        let response: Rellm_GetMarketSubscriptionsResponse = try await call("GetMarketSubscriptions", request)
        return response.marketSubscriptions.map(MarketAdapter.subscription)
    }

    /// What starting a purchase came to.
    enum CheckoutOutcome: Equatable, Sendable {
        /// The web checkout to send the buyer to (payment happens there, never in the app).
        case checkout(URL)
        /// An earlier, canceled-but-paid subscription was resumed: nothing to pay.
        case resumed
        /// Buy `ApplePurchase.appleProductId` with StoreKit, tagged with the token, then `redeemAppleTransaction`.
        case apple(ApplePurchase)
        /// The server answered with nothing usable (a missing or non-https page, a malformed App Store purchase).
        case invalid
    }

    static func outcome(of response: Rellm_MakeMarketPurchaseResponse) -> CheckoutOutcome {
        if response.hasApplePurchase {
            let purchase = ApplePurchase(appleProductId: response.applePurchase.appleProductID, token: response.applePurchase.appAccountToken.lowercased())
            return !purchase.appleProductId.isEmpty && purchase.accountToken != nil ? .apple(purchase) : .invalid
        }
        // The URL came from a server (any Rellm server the reader picked, not only trusted ones), and payment is taken on
        // the page it names: only an https page on Stripe's own checkout host is opened. (A Stripe account with a custom
        // checkout domain isn't recognized; that is the conservative side of the trade, and the buyer can use the web.)
        if !response.checkoutURL.isEmpty {
            if let url = URL(string: response.checkoutURL), Self.isStripeCheckout(url) { return .checkout(url) }
            return .invalid
        }
        return response.hasResumedSubscription ? .resumed : .invalid
    }

    static func isStripeCheckout(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.port == nil || url.port == 443, let host = url.host?.lowercased() else { return false }
        return host == "stripe.com" || host.hasSuffix(".stripe.com")
    }

    /// `provider` `.stripe` (the default) resumes a canceled Stripe subscription or answers with a web checkout; `.apple`
    /// prepares an App Store purchase (`CheckoutOutcome.apple`).
    func startPurchase(productId: String, provider: Rellm_PaymentProvider = .stripe) async throws -> CheckoutOutcome {
        var request = Rellm_MakeMarketPurchaseRequest()
        request.marketProductID = productId
        request.paymentProvider = provider
        let response: Rellm_MakeMarketPurchaseResponse = try await call("MakeMarketPurchase", request)
        return Self.outcome(of: response)
    }

    /// Hands the server an App Store transaction (the JWS StoreKit gives, `VerificationResult.jwsRepresentation`): the server
    /// verifies it against Apple's root certificate, then starts, renews or ends the subscription it belongs to. Safe to
    /// repeat for the same transaction.
    func redeemAppleTransaction(signedTransaction: String) async throws -> SubscriptionItem {
        var request = Rellm_RedeemAppleTransactionRequest()
        request.signedTransaction = signedTransaction
        let response: Rellm_MarketSubscription = try await call("RedeemAppleTransaction", request)
        return MarketAdapter.subscription(response)
    }

    /// Whether this server's Market is open, and whether it can take payments (the public signals in its configuration).
    struct MarketStatus: Equatable, Sendable {
        var enabled: Bool
        var stripeConfigured: Bool
        /// The server accepts App Store purchases (an admin turned them on and set the app's bundle ID).
        var appleConfigured: Bool = false
    }

    func marketStatus() async -> MarketStatus? {
        guard let configuration: Rellm_ServerConfiguration = try? await call("GetServerConfiguration", Google_Protobuf_Empty()) else { return nil }
        return MarketStatus(enabled: configuration.marketSettings.enabled, stripeConfigured: configuration.marketSettings.stripeConfigured, appleConfigured: configuration.marketSettings.appleConfigured)
    }

    // MARK: The account

    /// Storage, subscriptions and AI models of the signed-in account on this server. Each part fails on its own.
    func accountDetails() async -> AccountDetails {
        var details = AccountDetails()
        var userId: String?
        do {
            let user: Rellm_User = try await call("GetCurrentUser", Google_Protobuf_Empty())
            userId = user.id
            details.storageUsed = user.mediaStorageBytesUsed
            details.storageLimit = user.hasMediaStorageLimitBytes ? user.mediaStorageLimitBytes : nil
        } catch {
            details.failed.insert("storage")
        }
        do {
            details.subscriptions = try await mySubscriptions().filter { $0.state != .canceled }
        } catch {
            details.failed.insert("subscriptions")
        }
        if let userId {
            do {
                var user = Rellm_User()
                user.id = userId
                let response: Rellm_GetAIProvidersResponse = try await call("GetAIProviders", user)
                details.aiModels = response.aiModels.map {
                    AIModelItem(name: $0.modelName, provider: $0.provider.name, granted: $0.hasGrant)
                }
            } catch {
                details.failed.insert("ai")
            }
        }
        return details
    }
}
