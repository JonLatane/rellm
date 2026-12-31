import SwiftProtobuf
import XCTest

@testable import RellmCore

final class MediaAdapterTests: XCTestCase {
    private let endpoint = ServerEndpoint("rellm.org")!

    private func size(_ conversion: Rellm_MediaConversion, _ type: String, bytes: UInt64 = 100) -> Rellm_MediaSize {
        var size = Rellm_MediaSize()
        size.conversion = conversion
        size.contentType = type
        size.sizeBytes = bytes
        return size
    }

    private func media(_ id: String, _ sizes: [Rellm_MediaSize], name: String? = nil) -> Rellm_Media {
        var media = Rellm_Media()
        media.id = id
        media.sizes = sizes
        if let name { media.name = name }
        media.createdAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date(timeIntervalSince1970: 5000))
        return media
    }

    func testKindsComeFromTheContentType() {
        XCTAssertEqual(MediaKind(contentType: "video/mp4"), .video)
        XCTAssertEqual(MediaKind(contentType: "Audio/MPEG"), .audio)
        XCTAssertEqual(MediaKind(contentType: "image/png"), .image)
        XCTAssertEqual(MediaKind(contentType: "application/pdf"), .other)
        XCTAssertEqual(MediaKind.video.contentTypeFilter, "video/*")
        XCTAssertNil(MediaKind.other.contentTypeFilter)
    }

    func testSizesFromAServerThatAddUpPastTheMaximumDoNotTrap() {
        let huge = media("h", [size(.original, "video/mp4", bytes: UInt64.max), size(.medium, "video/mp4", bytes: 10)])
        XCTAssertEqual(MediaAdapter(endpoint: endpoint).item(huge).totalBytes, UInt64.max, "saturates instead of crashing")
    }

    func testAnImageUsesItsMediumCopyWhenThereIsOne() {
        let adapter = MediaAdapter(endpoint: endpoint)
        let plain = adapter.item(media("a", [size(.original, "image/png")]))
        XCTAssertEqual(plain.thumbnailURL?.absoluteString, "https://rellm.org/media/a")
        let converted = adapter.item(media("b", [size(.original, "image/png"), size(.medium, "image/jpeg", bytes: 40)]))
        XCTAssertEqual(converted.thumbnailURL?.absoluteString, "https://rellm.org/media/b?size=medium")
        XCTAssertEqual(converted.fileURL?.absoluteString, "https://rellm.org/media/b")
        XCTAssertEqual(converted.viewURL?.absoluteString, "https://rellm.org/media/b?size=medium")
        let big = adapter.item(media("c", [size(.original, "image/png"), size(.medium, "image/jpeg"), size(.large, "image/jpeg")]))
        XCTAssertEqual(big.viewURL?.absoluteString, "https://rellm.org/media/c?size=large")
        XCTAssertNil(adapter.item(media("d", [size(.original, "video/mp4")])).viewURL)
        XCTAssertEqual(converted.totalBytes, 140)
        XCTAssertEqual(converted.originalBytes, 100)
        XCTAssertEqual(converted.id, "rellm.org/b")
    }

    func testAVideoPosterIsOnlyAskedForWhenTheServerMadeOne() {
        let adapter = MediaAdapter(endpoint: endpoint)
        XCTAssertNil(adapter.item(media("v", [size(.original, "video/mp4")])).thumbnailURL, "no poster: an unknown size would be a different video")
        let withPoster = adapter.item(media("v", [size(.original, "video/mp4"), size(.videoPreviewThumbnailMedium, "image/jpeg")]))
        XCTAssertEqual(withPoster.thumbnailURL?.absoluteString, "https://rellm.org/media/v?size=video_preview_medium")
        XCTAssertEqual(withPoster.kind, .video)
    }

    func testAVideosShapeIsItsOriginals() {
        let adapter = MediaAdapter(endpoint: endpoint)
        var portrait = media("v", [size(.videoPreviewThumbnailMedium, "image/jpeg"), size(.original, "video/mp4")])
        XCTAssertNil(adapter.item(portrait).aspectRatio)
        portrait.sizes[1].aspectRatio = 0.5625
        XCTAssertEqual(adapter.item(portrait).aspectRatio, 0.5625)
        let attached = FeedMedia(kind: .video, url: URL(string: "https://files.example/v.mp4")!, previewURL: nil, alt: "", aspectRatio: 1.25)
        XCTAssertEqual(MediaItem(attachment: attached, source: FeedSource(kind: .mastodon, host: "files.example")).aspectRatio, 1.25)
    }

    func testAnAudioTrackPrefersItsCoverArtMedia() {
        let adapter = MediaAdapter(endpoint: endpoint)
        var track = media("t", [size(.original, "audio/mpeg"), size(.audioPreviewThumbnailMedium, "image/jpeg")])
        XCTAssertEqual(adapter.item(track).thumbnailURL?.absoluteString, "https://rellm.org/media/t?size=audio_preview_medium")
        track.metadata.coverArtMediaID = "cover1"
        track.metadata.artist = "  Ann  "
        track.metadata.album = "Songs"
        track.metadata.cast = "   "
        let item = adapter.item(track)
        XCTAssertEqual(item.thumbnailURL?.absoluteString, "https://rellm.org/media/cover1?size=medium")
        XCTAssertEqual(item.credits, [.init(label: "Artist", value: "Ann"), .init(label: "Album", value: "Songs")], "blank credits are dropped")
        XCTAssertEqual(item.byline, "Ann – Songs")
    }

    func testExternalMediaKeepsItsOwnHttpsURLAndNeverAnythingElse() {
        let adapter = MediaAdapter(endpoint: endpoint)
        var federated = media("f", [size(.original, "image/jpeg")])
        federated.url = "https://files.example/pic.jpg"
        let item = adapter.item(federated)
        XCTAssertEqual(item.fileURL?.absoluteString, "https://files.example/pic.jpg")
        XCTAssertTrue(item.isExternal)
        federated.url = "http://insecure.example/pic.jpg"
        let insecure = adapter.item(federated)
        XCTAssertEqual(insecure.fileURL?.absoluteString, "https://rellm.org/media/f", "a non-https URL is ignored")
        XCTAssertFalse(insecure.isExternal)
    }

    func testTitlesAndAuthors() {
        let adapter = MediaAdapter(endpoint: endpoint)
        XCTAssertEqual(adapter.item(media("a", [size(.original, "video/mp4")])).title, "Untitled video")
        XCTAssertEqual(adapter.item(media("a", [size(.original, "audio/mpeg")], name: "  Song  ")).title, "Song")
        var owned = media("a", [size(.original, "image/png")])
        owned.author.userID = "u1"
        owned.author.username = "jon"
        XCTAssertEqual(adapter.item(owned).authorName, "jon")
        owned.author.realName = "Jon L"
        XCTAssertEqual(adapter.item(owned).authorName, "Jon L")
    }
}

final class MediaFeedStateTests: XCTestCase {
    private let a = FeedSource(kind: .rellm, host: "a.example")
    private let b = FeedSource(kind: .rellm, host: "b.example")

    private func item(_ id: String, _ source: FeedSource, at seconds: TimeInterval?) -> MediaItem {
        MediaItem(
            id: "\(source.host)/\(id)", mediaId: id, source: source, name: id, description: nil, contentType: "video/mp4", kind: .video,
            authorId: nil, authorName: nil, createdAt: seconds.map { Date(timeIntervalSince1970: $0) }, totalBytes: 1, originalBytes: 1,
            credits: [], thumbnailURL: nil, viewURL: nil, fileURL: nil, generated: false, visibility: .globalPublic, isExternal: false)
    }

    func testASearchKeepsEachServersRankingAndLetsServersTakeTurns() {
        var state = MediaFeedState()
        state.reset(sources: [a, b], ranked: true)
        // a's best match is its oldest item; b's has the newest.
        state.record([item("a-best", a, at: 1), item("a-next", a, at: 90)], hasMore: false, for: a)
        state.record([item("b-best", b, at: 50), item("b-next", b, at: 2)], hasMore: false, for: b)
        XCTAssertEqual(state.items.map(\.mediaId), ["a-best", "b-best", "a-next", "b-next"])
        state.reset(sources: [a, b])
        state.record([item("x", a, at: 1), item("y", a, at: 90)], hasMore: false, for: a)
        XCTAssertEqual(state.items.map(\.mediaId), ["y", "x"], "browsing is newest first")
    }

    func testServersAreMergedNewestFirstAndPagedIndependently() {
        var state = MediaFeedState()
        state.reset(sources: [a, b])
        XCTAssertEqual(state.pending, [a, b])
        state.record([item("a2", a, at: 30), item("a1", a, at: 10)], hasMore: true, for: a)
        state.record([item("b1", b, at: 20)], hasMore: false, for: b)
        XCTAssertEqual(state.items.map(\.mediaId), ["a2", "b1", "a1"])
        XCTAssertEqual(state.pending, [a], "b has no more pages")
        XCTAssertEqual(state.page(for: a), 1)
        XCTAssertTrue(state.hasMore)
        state.record([item("a0", a, at: 5)], hasMore: false, for: a)
        XCTAssertFalse(state.hasMore)
    }

    func testAFailedServerHoldsNothingUpAndIsReported() {
        var state = MediaFeedState()
        state.reset(sources: [a, b])
        state.record([item("a1", a, at: 10)], hasMore: false, for: a)
        state.fail(b)
        XCTAssertEqual(state.failedSources, [b])
        XCTAssertEqual(state.pending, [])
        XCTAssertEqual(state.items.count, 1)
    }

    func testRepeatsAreShownOnceUndatedItemsGoLastAndResetDropsLateAnswers() {
        var state = MediaFeedState()
        state.reset(sources: [a])
        state.record([item("x", a, at: nil), item("y", a, at: 1)], hasMore: true, for: a)
        state.record([item("y", a, at: 1)], hasMore: true, for: a)
        XCTAssertEqual(state.items.map(\.mediaId), ["y", "x"])
        state.remove(id: "a.example/y")
        XCTAssertEqual(state.items.map(\.mediaId), ["x"])
        state.reset(sources: [b])
        state.record([item("late", a, at: 1)], hasMore: false, for: a)  // asked before the reset
        XCTAssertTrue(state.items.isEmpty)
    }
}

final class MediaUploadTests: XCTestCase {
    func testTheRequestCarriesTheTokenFilenameAndType() throws {
        let request = try XCTUnwrap(MediaUpload.request(endpoint: ServerEndpoint("rellm.org")!, token: "tok", filename: "Holiday.mov", contentType: "video/quicktime"))
        XCTAssertEqual(request.url?.absoluteString, "https://rellm.org/media")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "tok")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Filename"), "Holiday.mov")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "video/quicktime")
        XCTAssertNil(MediaUpload.request(endpoint: ServerEndpoint("rellm.org")!, token: "", filename: "a", contentType: "x/y"))
    }

    func testFilenamesAreMadeHeaderSafe() {
        XCTAssertEqual(MediaUpload.headerSafe("Café – 1.png"), "Caf_ _ 1.png")
        XCTAssertEqual(MediaUpload.headerSafe("a\r\nX-Evil: 1"), "a__X-Evil: 1", "no line breaks reach the header")
        XCTAssertEqual(MediaUpload.headerSafe("   "), "upload")
        XCTAssertEqual(MediaUpload.headerSafe(String(repeating: "a", count: 300)).count, 120)
        XCTAssertEqual(MediaUpload.request(endpoint: ServerEndpoint("rellm.org")!, token: "t", filename: "f", contentType: "")?.value(forHTTPHeaderField: "Content-Type"), "application/octet-stream")
    }

    func testFailureMessagesDoNotEchoTheServer() {
        XCTAssertEqual(MediaUpload.failureMessage(status: 413, body: "secret detail"), "That file is over your storage limit.")
        XCTAssertEqual(MediaUpload.failureMessage(status: 403, body: ""), "You're not allowed to upload here.")
        XCTAssertEqual(MediaUpload.failureMessage(status: 500, body: ""), "The upload failed. Try again.")
    }
}

final class FormatTests: XCTestCase {
    func testBytesAreBinary() {
        XCTAssertEqual(ByteFormat.string(0), "0 B")
        XCTAssertEqual(ByteFormat.string(1023), "1023 B")
        XCTAssertEqual(ByteFormat.string(1024), "1 KB")
        XCTAssertEqual(ByteFormat.string(1_572_864), "1.5 MB")
        XCTAssertEqual(ByteFormat.string(5 * 1024 * 1024 * 1024), "5 GB")
        XCTAssertEqual(ByteFormat.string(UInt64.max).hasSuffix("PB"), true)
    }

    func testMoneyUsesTheCurrencysOwnDecimals() {
        XCTAssertEqual(Money.format(amount: 499, currency: 840), "$4.99")
        XCTAssertEqual(Money.format(amount: 5, currency: 840), "$0.05")
        XCTAssertEqual(Money.format(amount: 1200, currency: 392), "¥1200", "JPY has no minor unit")
        XCTAssertEqual(Money.format(amount: 1000, currency: 978), "€10.00")
        XCTAssertEqual(Money.format(amount: 7, currency: 999), "7 (currency 999)")
    }
}

final class MarketAndAccountDetailsTests: XCTestCase {
    private let endpoint = ServerEndpoint("rellm.org")!

    private func harness() -> (FakeRellm, RellmDataSource, AccountService) {
        let fake = FakeRellm()
        let rpc = RellmRPC(transport: fake)
        let accounts = AccountService(store: InMemorySecretStore(), rpc: rpc)
        return (fake, RellmDataSource(endpoint: endpoint, rpc: rpc, accounts: accounts), accounts)
    }

    private static func product(_ id: String, _ type: Rellm_PurchaseType, amount: UInt32 = 500, period: Rellm_PurchasePeriod = .monthly) -> Rellm_MarketProduct {
        var product = Rellm_MarketProduct()
        product.id = id
        product.type = type
        product.amount = amount
        product.currency = 840
        product.period = period
        return product
    }

    func testProductsAreDescribedByTheirDetailsAndDelistedOnesHidden() async throws {
        let (fake, data, _) = harness()
        fake.on("GetMarketProducts") { _ in
            var storage = Self.product("s", .mediaStorage)
            var details = Rellm_MediaStorageSubscriptionDetails()
            details.allocationBytes = 5 * 1024 * 1024 * 1024
            storage.mediaStorageSubscriptionDetails = details
            var gone = Self.product("g", .aiGrants)
            gone.delistedAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date())
            var hosting = Self.product("h", .rellmHosting, amount: 2000, period: .annual)
            hosting.availableCount = 3
            hosting.soldCount = 3
            var response = Rellm_GetMarketProductsResponse()
            response.marketProducts = [storage, gone, hosting]
            return response
        }
        let products = try await data.products()
        XCTAssertEqual(products.map(\.id), ["s", "h"])
        XCTAssertEqual(products[0].title, "5 GB of media storage")
        XCTAssertEqual(products[0].price, "$5.00 / month")
        XCTAssertEqual(products[1].price, "$20.00 / year")
        XCTAssertTrue(products[1].soldOut)
        XCTAssertTrue(products[1].needsWebForm, "hosting is set up on the web")
        XCTAssertFalse(products[0].soldOut)
    }

    func testCheckoutIsAnHttpsURLOrResumedOrInvalid() async throws {
        let (fake, data, _) = harness()
        fake.on("MakeMarketPurchase") { call in
            var response = Rellm_MakeMarketPurchaseResponse()
            response.checkoutURL = "https://checkout.stripe.com/c/pay/abc"
            return response
        }
        let outcome = try await data.startPurchase(productId: "p")
        guard case .checkout(let url) = outcome else { return XCTFail("expected a checkout, got \(outcome)") }
        XCTAssertEqual(url.host, "checkout.stripe.com")
        for hostile in ["https://evil.example/pay", "https://checkout.stripe.com.evil.example/pay", "https://user@checkout.stripe.com/x", "http://checkout.stripe.com/x", "https://notstripe.com/x"] {
            fake.on("MakeMarketPurchase") { _ in
                var response = Rellm_MakeMarketPurchaseResponse()
                response.checkoutURL = hostile
                return response
            }
            let refused = try await data.startPurchase(productId: "p")
            XCTAssertEqual(refused, .invalid, "\(hostile) isn't Stripe's checkout")
        }
        fake.on("MakeMarketPurchase") { _ in
            var response = Rellm_MakeMarketPurchaseResponse()
            response.checkoutURL = "javascript:alert(1)"
            return response
        }
        let bad = try await data.startPurchase(productId: "p")
        XCTAssertEqual(bad, .invalid)
        // Neither a checkout nor a resumed subscription is not a success.
        fake.on("MakeMarketPurchase") { _ in Rellm_MakeMarketPurchaseResponse() }
        let empty = try await data.startPurchase(productId: "p")
        XCTAssertEqual(empty, .invalid)
        fake.on("MakeMarketPurchase") { _ in
            var response = Rellm_MakeMarketPurchaseResponse()
            response.resumedSubscription = Rellm_MarketSubscription()
            return response
        }
        let resumed = try await data.startPurchase(productId: "p")
        XCTAssertEqual(resumed, .resumed, "a resumed subscription has no checkout")
    }

    func testMarketStatusReadsTheServersPublicSignals() async throws {
        let (fake, data, _) = harness()
        fake.on("GetServerConfiguration") { _ in
            var configuration = Rellm_ServerConfiguration()
            configuration.marketSettings.enabled = true
            configuration.marketSettings.stripeConfigured = false
            return configuration
        }
        let status = await data.marketStatus()
        XCTAssertEqual(status, RellmDataSource.MarketStatus(enabled: true, stripeConfigured: false, appleConfigured: false))
        fake.on("GetServerConfiguration") { _ in
            var configuration = Rellm_ServerConfiguration()
            configuration.marketSettings.enabled = true
            configuration.marketSettings.appleConfigured = true
            return configuration
        }
        let apple = await data.marketStatus()
        XCTAssertEqual(apple, RellmDataSource.MarketStatus(enabled: true, stripeConfigured: false, appleConfigured: true))
    }

    func testAnAppleProductShowsTheAppStorePriceAndHostingIsNeverSoldInTheApp() async throws {
        let (fake, data, _) = harness()
        fake.on("GetMarketProducts") { _ in
            var storage = Self.product("s", .mediaStorage, amount: 500)
            storage.appleProductID = "org.example.storage5"
            storage.appleAmount = 590
            var plain = Self.product("p", .mediaStorage, amount: 500)
            plain.appleAmount = 590  // no App Store product: not sold in the app
            var hosting = Self.product("h", .rellmHosting, amount: 2000, period: .annual)
            hosting.appleProductID = "org.example.hosting"
            hosting.appleAmount = 2360
            var response = Rellm_GetMarketProductsResponse()
            response.marketProducts = [storage, plain, hosting]
            return response
        }
        let products = try await data.products()
        XCTAssertTrue(products[0].soldInApp)
        XCTAssertEqual(products[0].price, "$5.90 / month", "the App Store price is 18% above the web price")
        XCTAssertFalse(products[1].soldInApp)
        XCTAssertEqual(products[1].price, "$5.00 / month")
        XCTAssertFalse(products[2].soldInApp, "hosting needs web-collected details")
        XCTAssertEqual(products[2].price, "$20.00 / year")
    }

    func testAnApplePurchaseIsPreparedByTheServerAndCarriesItsToken() async throws {
        let (fake, data, _) = harness()
        let token = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
        fake.on("MakeMarketPurchase") { call in
            var request = Rellm_MakeMarketPurchaseRequest()
            try? request.merge(serializedBytes: call.body)
            XCTAssertEqual(request.paymentProvider, .apple)
            var response = Rellm_MakeMarketPurchaseResponse()
            response.applePurchase.appleProductID = "org.example.storage5"
            response.applePurchase.appAccountToken = token
            return response
        }
        let outcome = try await data.startPurchase(productId: "s", provider: .apple)
        guard case .apple(let purchase) = outcome else { return XCTFail("expected an App Store purchase, got \(outcome)") }
        XCTAssertEqual(purchase.appleProductId, "org.example.storage5")
        XCTAssertEqual(purchase.token, token.lowercased(), "tokens are kept lower-case, as the server stores them")
        XCTAssertEqual(purchase.accountToken, UUID(uuidString: token))
        // A purchase without a usable token or product can't be bought.
        for (product, bad) in [("org.example.storage5", "not-a-uuid"), ("", token)] {
            fake.on("MakeMarketPurchase") { _ in
                var response = Rellm_MakeMarketPurchaseResponse()
                response.applePurchase.appleProductID = product
                response.applePurchase.appAccountToken = bad
                return response
            }
            let refused = try await data.startPurchase(productId: "s", provider: .apple)
            XCTAssertEqual(refused, .invalid)
        }
    }

    func testRedeemingATransactionSendsTheJWSAndReturnsTheSubscription() async throws {
        let (fake, data, _) = harness()
        fake.on("RedeemAppleTransaction") { call in
            var request = Rellm_RedeemAppleTransactionRequest()
            try? request.merge(serializedBytes: call.body)
            XCTAssertEqual(request.signedTransaction, "header.payload.signature")
            var subscription = Rellm_MarketSubscription()
            subscription.id = "sub"
            subscription.state = .subscriptionActive
            subscription.billedBy = .apple
            subscription.amount = 590
            subscription.currency = 840
            subscription.period = .monthly
            return subscription
        }
        let subscription = try await data.redeemAppleTransaction(signedTransaction: "header.payload.signature")
        XCTAssertEqual(subscription.id, "sub")
        XCTAssertTrue(subscription.billedByApple)
        XCTAssertEqual(subscription.state, .active)
    }

    private struct OfflineError: Error {}

    func testRefusalsOfATransactionSayWhetherToTryAnotherServerGiveUpOrRetry() {
        XCTAssertEqual(AppleRedemptionFailure(RPCError(code: 5, message: "apple_purchase_unknown")), .notForThisServer)
        XCTAssertEqual(AppleRedemptionFailure(RPCError(code: 7, message: "apple_transaction_not_yours")), .notForThisServer)
        XCTAssertEqual(AppleRedemptionFailure(RPCError(code: 9, message: "apple_not_configured")), .notForThisServer)
        XCTAssertEqual(AppleRedemptionFailure(RPCError(code: 3, message: "apple_transaction_expired")), .rejected)
        XCTAssertEqual(AppleRedemptionFailure(RPCError(code: 3, message: "apple_sandbox_not_accepted")), .rejected)
        XCTAssertEqual(AppleRedemptionFailure(RPCError(code: 9, message: "apple_transaction_revoked")), .rejected)
        XCTAssertEqual(AppleRedemptionFailure(RPCError(code: 16, message: "invalid_auth_token")), .retryLater)
        XCTAssertEqual(AppleRedemptionFailure(OfflineError()), .retryLater)
    }

    func testTheLedgerRemembersWhereAPurchaseStartedUntilItIsRedeemedOrOld() {
        var ledger = ApplePurchaseLedger()
        let now = Date()
        ledger.record(token: "ABC-DEF", host: "rellm.org", accountId: "a1", now: now)
        XCTAssertEqual(ledger.entry(forToken: "abc-def")?.host, "rellm.org", "tokens match without regard to case")
        XCTAssertEqual(ledger.destination(forToken: "abc-def")?.accountId, "a1", "a known purchase goes to its own server only")
        XCTAssertNil(ledger.destination(forToken: "unknown"), "a purchase nobody remembers goes nowhere")
        ledger.remove(token: "ABC-DEF")
        XCTAssertNil(ledger.entry(forToken: "abc-def"))
        ledger.record(token: "old", host: "rellm.org", accountId: "a1", now: now.addingTimeInterval(-ApplePurchaseLedger.lifetime - 1))
        ledger.record(token: "new", host: "rellm.org", accountId: "a1", now: now)
        XCTAssertNil(ledger.entry(forToken: "old"), "stale entries are pruned")
        XCTAssertNotNil(ledger.entry(forToken: "new"))
        // A redeemed purchase is the route its (maybe yearly) renewals take: it outlives the lifetime of an abandoned attempt.
        ledger.record(token: "annual", host: "rellm.org", accountId: "a1", redeemed: true, now: now.addingTimeInterval(-ApplePurchaseLedger.lifetime * 4))
        ledger.prune(now: now)
        XCTAssertEqual(ledger.destination(forToken: "annual")?.host, "rellm.org")
        // Entries saved before `redeemed` existed still load.
        let legacy = #"{"entries":{"x":{"host":"rellm.org","accountId":"a1","startedAt":0}}}"#.data(using: .utf8)!
        XCTAssertEqual((try? JSONDecoder().decode(ApplePurchaseLedger.self, from: legacy))?.entry(forToken: "x")?.redeemed, false)
        // It survives a relaunch.
        let decoded = try? JSONDecoder().decode(ApplePurchaseLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(decoded, ledger)
    }

    func testACallScopedToAnAccountUsesThatAccountsToken() async throws {
        let (fake, data, accounts) = harness()
        let future = Date().addingTimeInterval(3600)
        var first = RellmAccount(host: "rellm.org", userId: "u1", username: "one", refreshToken: "r1", accessToken: "token-one")
        first.accessTokenExpiresAt = future
        var second = RellmAccount(host: "rellm.org", userId: "u2", username: "two", refreshToken: "r2", accessToken: "token-two")
        second.accessTokenExpiresAt = future
        await accounts.update { $0.rellm = [first, second] }
        fake.on("GetCurrentUser") { _ in Rellm_User() }
        _ = await data.accountDetails()
        XCTAssertEqual(fake.calls("GetCurrentUser").last?.authorization, "token-one", "unscoped: the server's active account")
        var scoped = data
        scoped.accountId = second.id
        _ = await scoped.accountDetails()
        XCTAssertEqual(fake.calls("GetCurrentUser").last?.authorization, "token-two", "scoped: that account, never another")
        scoped.accountId = "gone"
        _ = await scoped.accountDetails()
        XCTAssertEqual(fake.calls("GetCurrentUser").count, 2, "an account that can't act makes no call as another or anonymously")
    }

    func testAccountDetailsCollectStorageSubscriptionsAndModelsAndEachMayFail() async throws {
        let (fake, data, _) = harness()
        fake.on("GetCurrentUser") { _ in
            var user = Rellm_User()
            user.id = "u1"
            user.mediaStorageBytesUsed = 1024 * 1024 * 512
            user.mediaStorageLimitBytes = 1024 * 1024 * 1024
            return user
        }
        fake.on("GetMarketSubscriptions") { _ in
            var active = Rellm_MarketSubscription()
            active.id = "sub1"
            active.marketProduct.id = "prod1"
            active.type = .mediaStorage
            active.period = .monthly
            active.amount = 300
            active.currency = 840
            active.state = .subscriptionActive
            var canceled = active
            canceled.id = "sub2"
            canceled.state = .subscriptionCanceled
            var response = Rellm_GetMarketSubscriptionsResponse()
            response.marketSubscriptions = [active, canceled]
            return response
        }
        fake.on("GetAIProviders") { call in
            var model = Rellm_AIModel()
            model.modelName = "model-x"
            model.provider.name = "Anthropic"
            var granted = Rellm_AIModel()
            granted.modelName = "model-y"
            granted.provider.name = "Friend's"
            granted.grant = Rellm_AIProviderGrant()
            var response = Rellm_GetAIProvidersResponse()
            response.aiModels = [model, granted]
            return response
        }
        let details = await data.accountDetails()
        XCTAssertEqual(details.storageText, "512 MB of 1 GB used")
        XCTAssertEqual(details.storageFraction, 0.5)
        XCTAssertEqual(details.subscriptions.map(\.id), ["sub1"], "a canceled subscription isn't listed")
        XCTAssertEqual(details.subscriptions.first?.productId, "prod1", "a subscription knows its product")
        XCTAssertEqual(details.subscriptions.first?.price, "$3.00 / month")
        XCTAssertEqual(details.aiModels.map(\.name), ["model-x", "model-y"])
        XCTAssertEqual(details.aiModels.map(\.granted), [false, true])
        XCTAssertTrue(details.failed.isEmpty)

        fake.on("GetMarketSubscriptions") { _ in .failure(RPCError(code: 14, message: nil)) }
        let partial = await data.accountDetails()
        XCTAssertEqual(partial.failed, ["subscriptions"])
        XCTAssertNotNil(partial.storageUsed, "the other parts still show")
    }

    func testMediaListingAsksForTheKindAndPage() async throws {
        let (fake, data, _) = harness()
        fake.on("GetMedia") { call in
            var request = try Rellm_GetMediaRequest(serializedBytes: call.body)
            XCTAssertEqual(request.contentType, "audio/*")
            XCTAssertEqual(request.page, 2)
            XCTAssertEqual(request.searchText, "jazz")
            request = Rellm_GetMediaRequest()
            var media = Rellm_Media()
            media.id = "m1"
            var original = Rellm_MediaSize()
            original.contentType = "audio/mpeg"
            media.sizes = [original]
            var response = Rellm_GetMediaResponse()
            response.media = [media]
            response.hasNextPage_p = true
            return .success(try response.serializedBytes())
        }
        let page = try await data.media(.init(kind: .audio, userId: nil, searchText: " jazz ", page: 2))
        XCTAssertEqual(page.items.map(\.mediaId), ["m1"])
        XCTAssertTrue(page.hasMore)
    }

    func testResumableSubscriptionIsTheOneTheServerRestores() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func item(_ id: String, product: String = "p", state: SubscriptionItem.State = .endsAtRenewal, price: String, renews: TimeInterval?) -> SubscriptionItem {
            SubscriptionItem(id: id, productId: product, kind: .mediaStorage, title: "t", summary: "", state: state, price: price, renewsAt: renews.map { now.addingTimeInterval($0) })
        }
        // An older subscription that runs longer, at another price: the server restores that one.
        let newer = item("new", price: "$5/mo", renews: 1_000)
        let older = item("old", price: "$9/mo", renews: 9_000)
        XCTAssertEqual([newer, older].resumable(forProduct: "p")?.id, "old")
        XCTAssertEqual([older, newer].resumable(forProduct: "p")?.id, "old", "list order doesn't matter")
        // Other products and active or canceled ones are never restored (whether one has run out is the server's state).
        XCTAssertNil([item("a", product: "q", price: "x", renews: 100)].resumable(forProduct: "p"))
        XCTAssertNil([item("a", state: .active, price: "x", renews: 100)].resumable(forProduct: "p"))
        XCTAssertNil([item("a", state: .canceled, price: "x", renews: 100)].resumable(forProduct: "p"))
    }
}

final class UploadProgressTests: XCTestCase {
    func testProgressIsByBytesAcrossTheBatch() {
        let progress = UploadProgress(sizes: [100, 300])
        XCTAssertEqual(progress.fraction(fileIndex: 0, sent: 0), 0)
        XCTAssertEqual(progress.fraction(fileIndex: 0, sent: 100), 0.25)
        XCTAssertEqual(progress.fraction(fileIndex: 1, sent: 0), 0.25)
        XCTAssertEqual(progress.fraction(fileIndex: 1, sent: 150), 0.625)
        XCTAssertEqual(progress.fraction(fileIndex: 1, sent: 999), 1, "more than the file's size doesn't overshoot")
    }

    func testEmptyAndZeroLengthBatches() {
        XCTAssertEqual(UploadProgress(sizes: []).fraction(fileIndex: 0, sent: 0), 1)
        XCTAssertEqual(UploadProgress(sizes: [0, 0]).fraction(fileIndex: 1, sent: 0), 0.5)
    }

    func testPercentIsClampedAndRoundedDown() {
        XCTAssertEqual(UploadProgress.percent(0.426), "42%")
        XCTAssertEqual(UploadProgress.percent(2), "100%")
        XCTAssertEqual(UploadProgress.percent(-1), "0%")
    }
}

final class MediaChoiceTests: XCTestCase {
    private func item(kind: MediaKind, visibility: Rellm_Visibility, external: Bool = false) -> MediaItem {
        let source = FeedSource(kind: .rellm, host: "a.example")
        return MediaItem(
            id: "a.example/x", mediaId: "x", source: source, name: "x", description: nil, contentType: kind == .image ? "image/png" : "video/mp4", kind: kind,
            authorId: nil, authorName: nil, createdAt: nil, totalBytes: 1, originalBytes: 1, credits: [], thumbnailURL: nil, viewURL: nil, fileURL: nil,
            generated: false, visibility: visibility, isExternal: external)
    }

    func testEveryChooserTakesImagesOnly() {
        for choice in [MediaChoice.avatar, .logo, .tabIcon] {
            XCTAssertEqual(choice.refusal(for: item(kind: .video, visibility: .globalPublic)), .notAnImage)
            XCTAssertEqual(choice.refusal(for: item(kind: .image, visibility: .globalPublic, external: true)), .notAnImage)
            XCTAssertTrue(choice.accepts(item(kind: .image, visibility: .globalPublic)))
        }
    }

    func testLogosAndTabIconsNeedPublicImagesButAvatarsDoNot() {
        let hidden = item(kind: .image, visibility: .private)
        XCTAssertTrue(MediaChoice.avatar.accepts(hidden))
        XCTAssertEqual(MediaChoice.logo.refusal(for: hidden), .notPublic)
        XCTAssertEqual(MediaChoice.tabIcon.refusal(for: hidden), .notPublic)
        XCTAssertEqual(MediaChoice.tabIcon.refusal(for: item(kind: .image, visibility: .serverPublic)), .notPublic)
    }
}
