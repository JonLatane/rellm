import Foundation
import SwiftProtobuf

/// Reads posts, events and users from one Rellm server -- as the signed-in account for that server if there is one,
/// anonymously otherwise (a server's public content needs no account, as in the web app).
struct RellmDataSource: Sendable {
    /// How many posts a full page holds (`PAGE_SIZE` in the backend): a shorter page is the last one.
    static let pageSize = 200

    let endpoint: ServerEndpoint
    let rpc: RellmRPC
    let accounts: AccountService
    /// Act as this account (never another one on the same server): My Media and an account's own details. `nil`: the
    /// server's active account, if any, as for browsing.
    var accountId: String?

    var source: FeedSource { FeedSource(kind: .rellm, host: endpoint.host) }

    /// The signed-in account used for this server, if any.
    func activeAccount() async -> RellmAccount? {
        let book = await accounts.book
        if let accountId {
            return book.rellm.first { $0.id == accountId && $0.host == endpoint.host && $0.enabled && !$0.needsPassword }
        }
        return book.activeRellmAccount(on: endpoint.host)
    }

    /// The adapter for this server. (It carries no token: private media is authorized when drawn, `MediaAuthorizer`.)
    func adapter() async -> RellmAdapter {
        RellmAdapter(endpoint: endpoint)
    }

    fileprivate func call<Request: SwiftProtobuf.Message, Response: SwiftProtobuf.Message>(_ method: String, _ request: Request) async throws -> Response {
        if let account = await activeAccount() {
            do {
                return try await accounts.perform(as: account.id) { token in
                    try await rpc.call(method, request, on: endpoint, accessToken: token) as Response
                }
            } catch AccountError.sessionEnded where accountId == nil {
                // The session is over (the Accounts panel will say so); the server's public content is still readable.
            }
        } else if accountId != nil {
            // Asked to act as one account that can't: never as another, and never anonymously.
            throw AccountError.sessionEnded
        }
        return try await rpc.call(method, request, on: endpoint)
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
        let response: Rellm_GetPostsResponse = try await call("GetPosts", request)
        let adapter = await adapter()
        return PostsResult(posts: response.posts.map(adapter.post), hasMore: response.posts.count >= Self.pageSize)
    }

    /// One post by ID (a custom tab that shows a post).
    func post(id: String) async throws -> FeedPost? {
        var request = Rellm_GetPostsRequest()
        request.postID = id
        let response: Rellm_GetPostsResponse = try await call("GetPosts", request)
        let adapter = await adapter()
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
    }

    func events(_ options: EventsRequest) async throws -> [FeedEvent] {
        var request = Rellm_GetEventsRequest()
        request.listingType = options.listing
        var filter = Rellm_TimeFilter()
        if let date = options.startsAfter { filter.startsAfter = Google_Protobuf_Timestamp(date: date) }
        if let date = options.endsAfter { filter.endsAfter = Google_Protobuf_Timestamp(date: date) }
        if let date = options.startsBefore { filter.startsBefore = Google_Protobuf_Timestamp(date: date) }
        if let date = options.endsBefore { filter.endsBefore = Google_Protobuf_Timestamp(date: date) }
        request.timeFilter = filter
        if let author = options.authorUserId { request.authorUserID = author }
        request.excludedAuthorUserIds = options.excludedAuthorUserIds
        let response: Rellm_GetEventsResponse = try await call("GetEvents", request)
        let adapter = await adapter()
        return response.events.flatMap(adapter.events)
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
        if let search, !search.isEmpty { request.searchText = search }
        let response: Rellm_GetUsersResponse = try await call("GetUsers", request)
        let adapter = await adapter()
        return UsersResult(users: response.users.map(adapter.user), hasMore: response.hasNextPage_p)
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

    /// Renames and re-describes a media item; everything else about it is left as is (the server ignores what isn't sent).
    func updateMedia(id: String, name: String, description: String) async throws -> MediaItem {
        var request = Rellm_Media()
        request.id = id
        request.name = name
        request.description_p = description
        let response: Rellm_Media = try await call("UpdateMedia", request)
        return MediaAdapter(endpoint: endpoint).item(response)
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
        /// The server answered with neither (a missing or non-https page): not something to open.
        case invalid
    }

    static func outcome(of response: Rellm_MakeMarketPurchaseResponse) -> CheckoutOutcome {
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

    func startPurchase(productId: String) async throws -> CheckoutOutcome {
        var request = Rellm_MakeMarketPurchaseRequest()
        request.marketProductID = productId
        let response: Rellm_MakeMarketPurchaseResponse = try await call("MakeMarketPurchase", request)
        return Self.outcome(of: response)
    }

    /// Whether this server's Market is open, and whether it can take payments (the public signals in its configuration).
    struct MarketStatus: Equatable, Sendable {
        var enabled: Bool
        var stripeConfigured: Bool
    }

    func marketStatus() async -> MarketStatus? {
        guard let configuration: Rellm_ServerConfiguration = try? await call("GetServerConfiguration", Google_Protobuf_Empty()) else { return nil }
        return MarketStatus(enabled: configuration.marketSettings.enabled, stripeConfigured: configuration.marketSettings.stripeConfigured)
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
