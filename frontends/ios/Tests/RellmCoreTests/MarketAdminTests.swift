import SwiftProtobuf
import XCTest

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import RellmCore

/// Twin of `MarketAdminTests.kt` (and, for the App Store words, of `AppStoreConnectTests.elm`).
final class MarketAdminTests: XCTestCase {
    private func product(apple: String = "org.rellm.app.x", amount: UInt32 = 500, currency: UInt32 = 840, id: String = "p1") -> Rellm_MarketProduct {
        var product = Rellm_MarketProduct()
        product.id = id
        product.amount = amount
        product.currency = currency
        product.appleProductID = apple
        product.appleAmount = MarketAdmin.appleAmount(amount)
        return product
    }

    private func status(_ state: String, price: Int64? = nil, apple: String = "org.rellm.app.x", screenshot: Bool? = nil) -> Rellm_AppleProductStatus {
        var status = Rellm_AppleProductStatus()
        status.marketProductID = "p1"
        status.appleProductID = apple
        status.state = state
        if let price { status.price = price }
        if let screenshot { status.hasReviewScreenshot_p = screenshot }
        return status
    }

    // MARK: App Store status

    func testAStatusSaysWhereItIsAndWhatToDo() {
        let missing = AppStoreAdmin.productStatus(product(), status("MISSING_METADATA", price: 590, screenshot: false))
        XCTAssertEqual(missing.state, "Missing information")
        XCTAssertEqual(missing.next, "Add a screenshot for App Review in App Store Connect, then submit it.")
        XCTAssertEqual(missing.price, "$5.90 in the US")
        XCTAssertTrue(missing.needsSubmitting)
        XCTAssertEqual(AppStoreAdmin.productStatus(product(), status("MISSING_METADATA", screenshot: true)).next,
                       "Open it in App Store Connect to see what App Review still needs.")
        XCTAssertEqual(AppStoreAdmin.productStatus(product(), status("APPROVED", price: 590)).state, "Approved")
        XCTAssertEqual(AppStoreAdmin.productStatus(product(), status("SOMETHING_NEW")).state, "Something new")
        let absent = AppStoreAdmin.productStatus(product(), status(""))
        XCTAssertEqual(absent.state, "Not in App Store Connect")
        XCTAssertNil(absent.price)
    }

    func testAPriceSaysHowItComparesWithTheMarkets() {
        func price(_ p: Int64?) -> String? { AppStoreAdmin.productStatus(product(), status("APPROVED", price: p)).price }
        XCTAssertEqual(price(nil), "No US price set")
        XCTAssertEqual(price(599), "$5.99 in the US (the Market price plus 18% is $5.90)")
        XCTAssertEqual(price(499), "$4.99 in the US, below the Market price plus 18% ($5.90): set the App Store price again")
        // One that is scheduled is on its way.
        var scheduled = status("APPROVED", price: 499)
        scheduled.nextPrice = 590
        scheduled.nextPriceStarts = "2027-02-01"
        XCTAssertEqual(AppStoreAdmin.productStatus(product(), scheduled).price, "$4.99 in the US, $5.90 from 2027-02-01")
        scheduled.clearPrice()
        XCTAssertEqual(AppStoreAdmin.productStatus(product(), scheduled).price, "No US price yet, $5.90 from 2027-02-01")
        XCTAssertFalse(AppStoreAdmin.canCreate(product(), statuses: [scheduled]))
    }

    func testOnlyAProductThatIsMissingOrUnpricedCanBeCreated() {
        XCTAssertTrue(AppStoreAdmin.canCreate(product(apple: ""), statuses: []))
        XCTAssertFalse(AppStoreAdmin.canCreate(product(apple: "", currency: 978), statuses: []), "Apple's prices come from a US one")
        XCTAssertFalse(AppStoreAdmin.canCreate(product(), statuses: []), "nothing is known about it yet")
        XCTAssertTrue(AppStoreAdmin.canCreate(product(), statuses: [status("")]))
        XCTAssertTrue(AppStoreAdmin.canCreate(product(), statuses: [status("MISSING_METADATA")]))
        XCTAssertFalse(AppStoreAdmin.canCreate(product(), statuses: [status("MISSING_METADATA", price: 590)]))
        XCTAssertFalse(AppStoreAdmin.canCreate(product(), statuses: [status("", apple: "another.id")]), "a status of the ID it had before")
        let delisted = MarketAdmin.delisting(product(apple: "", id: "p2"), true)
        XCTAssertEqual(AppStoreAdmin.creatable([product(apple: ""), delisted], statuses: []).map(\.id), ["p1"])
    }

    func testErrorsAreExplainedAndApplesReasonShown() {
        XCTAssertEqual(AppStoreAdmin.errorText("app_store_connect_rejected:subscription_price:409%20Bad%20thing%20(name)"),
                       "App Store Connect refused the request (subscription price, 409). Apple's reason: Bad thing (name)")
        XCTAssertTrue(AppStoreAdmin.errorText("app_store_connect_rejected:subscription:409").contains("(subscription, 409). Check the API key's access"))
        XCTAssertTrue(AppStoreAdmin.errorText("app_store_connect_busy").contains("hourly limit"))
        XCTAssertEqual(AppStoreAdmin.errorText("else"), "else")
        XCTAssertTrue(AppStoreAdmin.message(for: URLError(.timedOut)).contains("It may have finished"))
        XCTAssertEqual(AppStoreAdmin.message(for: RPCError(code: 3, message: "permission_ADMIN_required")), "Only the server's admins can do that.")
    }

    func testMovingAnAppsNotificationsIsAnnounced() {
        var app = Rellm_AppStoreApp()
        let here = "https://rellm.org/webhooks/apple"
        XCTAssertEqual(AppStoreAdmin.appStatus(here, app), "Its notifications aren't set up yet")
        app.notificationURL = here
        app.sandboxNotificationURL = here
        XCTAssertEqual(AppStoreAdmin.appStatus(here, app), "Its notifications come to this server")
        app.sandboxNotificationURL = "https://other/webhooks/apple"
        XCTAssertEqual(AppStoreAdmin.appStatus(here, app), "Its notifications go to https://other/webhooks/apple")
        XCTAssertEqual(AppStoreAdmin.useAppTitle(here, app), "Use This App, Moving Its Notifications Here")
    }

    func testLinksGoToTheAppOnlyWhenItsIDIsKnown() {
        XCTAssertEqual(AppStoreAdmin.productsLink(appId: "123", period: .monthly).url, "https://appstoreconnect.apple.com/apps/123/distribution/subscriptions")
        XCTAssertEqual(AppStoreAdmin.productsLink(appId: "123", period: .indefinite).url, "https://appstoreconnect.apple.com/apps/123/distribution/iaps")
        XCTAssertEqual(AppStoreAdmin.productsLink(appId: "../x", period: .monthly).url, "https://appstoreconnect.apple.com/apps")
    }

    func testSettingAPriceSaysWhatApplePicked() {
        var response = Rellm_SyncApplePriceResponse()
        response.price = 599
        response.requestedPrice = 590
        response.existingSubscribersKeepPrice = true
        XCTAssertEqual(AppStoreAdmin.priceSetText(response, currency: 840),
                       "Set to $5.99 in the US App Store (the closest price Apple sells above $5.90). People already subscribed keep their price.")
    }

    // MARK: The product form

    func testEditingAProductChangesOnlyWhatTheFormShows() {
        var original = product()
        original.type = .mediaStorage
        original.period = .annual
        original.soldCount = 3
        original.availableCount = 10
        original.mediaStorageSubscriptionDetails.allocationBytes = 5_000_000_001  // no whole number of any unit
        original = MarketAdmin.delisting(original, true)
        var draft = MarketProductDraft(original)
        XCTAssertNil(draft.problem)
        var onSaleUnsaid = original
        onSaleUnsaid.clearDelistedAt()
        XCTAssertEqual(draft.product(from: original), onSaleUnsaid, "opened and saved untouched, it is the same product")
        draft.amountText = " 700 "
        draft.slotsText = ""
        let edited = draft.product(from: original)
        XCTAssertEqual(edited.amount, 700)
        XCTAssertEqual(edited.availableCount, 0)
        XCTAssertEqual(edited.soldCount, 3)
        XCTAssertFalse(edited.hasDelistedAt || edited.relist, "an edit says nothing about being on sale")
        XCTAssertTrue(MarketAdmin.delisting(original, false).relist)
        XCTAssertEqual(edited.period, .annual)
    }

    func testEveryTypeOfProductRoundTrips() {
        var ai = product()
        ai.type = .aiGrants
        ai.aiGrantSubscriptionDetails.aiProviderID = "a1"
        ai.aiGrantSubscriptionDetails.modelNames = ["m1", "m2"]
        ai.aiGrantSubscriptionDetails.tokens = 1_000_000
        var hosting = product()
        hosting.type = .rellmHosting
        hosting.rellmHostingSubscriptionDetails.dbSizeBytes = 512 << 20
        hosting.rellmHostingSubscriptionDetails.objectStorageSizeBytes = 10 << 30
        hosting.rellmHostingSubscriptionDetails.additionalDescription = "More"
        var features = product()
        features.type = .permissionsAccess
        features.permissionsAccessSubscriptionDetails.name = "Sync"
        features.permissionsAccessSubscriptionDetails.description_p = "It syncs"
        features.permissionsAccessSubscriptionDetails.permissions = [.syncPostsToFacebook, .createEvents]
        var subdomain = product()
        subdomain.type = .subdomain
        subdomain.subdomainSubscriptionDetails = Rellm_SubdomainSubscriptionDetails()
        for original in [ai, hosting, features, subdomain] {
            let draft = MarketProductDraft(original)
            XCTAssertNil(draft.problem)
            XCTAssertEqual(draft.product(from: original), original)
        }
    }

    func testAFormSaysWhatIsMissing() {
        var draft = MarketProductDraft()
        XCTAssertEqual(draft.problem, "Enter the price as a whole number (cents).")
        draft.amountText = "5.00"
        XCTAssertNotNil(draft.problem, "a price is in cents, never guessed from a decimal")
        draft.amountText = "500"
        XCTAssertEqual(draft.problem, "Enter how much storage it gives.")
        draft.storage.text = "1.5"
        XCTAssertNil(draft.problem)
        XCTAssertEqual(draft.product().mediaStorageSubscriptionDetails.allocationBytes, 3 << 29)
        draft.slotsText = "many"
        XCTAssertNotNil(draft.problem)
        draft.slotsText = ""
        draft.type = .permissionsAccess
        XCTAssertEqual(draft.problem, "Enter a name.")
        draft.name = "Sync"
        XCTAssertEqual(draft.problem, "Add at least one permission.")
        draft.type = .aiGrants
        XCTAssertEqual(draft.problem, "Choose an AI provider.")
        draft.chooseProvider("a1")
        draft.toggleModel("m1")
        draft.aiTokensText = "10"
        XCTAssertNil(draft.problem)
        draft.chooseProvider("a2")
        XCTAssertEqual(draft.aiModels, [], "another provider's models are other models")
    }

    func testThePriceHintAddsEighteenPercentRoundedUp() {
        XCTAssertEqual(MarketAdmin.appleAmount(500), 590)
        XCTAssertEqual(MarketAdmin.appleAmount(501), 592)
        var draft = MarketProductDraft(product())
        XCTAssertEqual(draft.applePriceHint, "Set the App Store price to $5.90 (18% above $5.00, to cover Apple's 15% fee).")
        draft.appleProductId = " "
        XCTAssertNil(draft.applePriceHint)
    }

    func testAnAdminSeesEveryTypeInOrder() {
        var yearly = product(amount: 100, id: "y"), dear = product(amount: 900, id: "d"), cheap = product(amount: 200, id: "c")
        yearly.period = .annual
        dear.period = .monthly
        cheap.period = .monthly
        let sections = MarketAdmin.sections([yearly, dear, cheap])
        XCTAssertEqual(sections.map(\.title), ["Media Storage", "Extra Features", "AI Access", "Rellm Subdomains", "Rellm Hosting"])
        XCTAssertEqual(sections[0].products.map(\.id), ["c", "d", "y"])
        XCTAssertTrue(sections[1].products.isEmpty)
    }

    // MARK: Settings

    func testTheAppStoreFormSendsOnlyWhatChanged() {
        var opened = Rellm_ServerConfiguration()
        opened.marketSettings.appleConfig.appleBundleID = "org.rellm.app"
        opened.marketSettings.appleConfig.appleAppID = "123"
        opened.appStoreConnectConfig.connectIssuerID = "issuer"
        opened.appStoreConnectConfig.connectKeyID = "KEY1"
        opened.appStoreConnectConfig.connectPrivateKeySet = true
        let form = AppStoreSettingsDraft(opened)
        // Another admin has changed things since.
        var stored = opened
        stored.marketSettings.appleConfig.appleEnabled = true
        stored.appStoreConnectConfig.connectKeyID = "KEY2"
        var edited = form
        edited.allowSandbox = true
        var saved = stored
        edited.apply(to: &saved, opened: form)
        XCTAssertTrue(saved.marketSettings.appleConfig.appleEnabled)
        XCTAssertTrue(saved.marketSettings.appleConfig.appleAllowSandbox)
        XCTAssertEqual(saved.marketSettings.appleConfig.appleAppID, "123")
        XCTAssertEqual(saved.appStoreConnectConfig, stored.appStoreConnectConfig)
        edited.privateKey = " pem \n"
        edited.apply(to: &saved, opened: form)
        XCTAssertEqual(saved.appStoreConnectConfig.connectPrivateKey, "pem")
        XCTAssertFalse(saved.appStoreConnectConfig.connectPrivateKeySet, "output only")
        XCTAssertEqual(AppStoreSettingsDraft.keySummary(opened), "KEY1 (private key saved)")
        XCTAssertFalse(AppStoreSettingsDraft.hasKey(Rellm_ServerConfiguration()))
    }

    // MARK: A person's subscriptions

    func testAProfilesSubscriptionsSayWhatWasBilledAndWhatCanBeCanceled() {
        var subscription = Rellm_MarketSubscription()
        subscription.id = "s1"
        subscription.type = .mediaStorage
        subscription.period = .monthly
        subscription.amount = 500
        subscription.currency = 840
        subscription.state = .subscriptionActive
        var payment = Rellm_MarketPayment()
        payment.amount = 500
        payment.currency = 840
        payment.method.cardBrand = "visa"
        payment.method.cardLast4 = "4242"
        var refund = Rellm_MarketRefund()
        refund.amount = 500
        refund.currency = 840
        refund.method.viaAppStore = true
        refund.createdAt = .init(date: Date(timeIntervalSince1970: 200))
        // The server keeps a refund with the purchase it is for.
        var paid = Rellm_MarketPurchase()
        paid.createdAt = .init(date: Date(timeIntervalSince1970: 100))
        paid.marketPayments = [payment]
        paid.marketRefunds = [refund]
        subscription.billingHistory = [paid, Rellm_MarketPurchase()]
        let shown = ProfileSubscription(subscription)
        XCTAssertEqual(shown.title, "Media Storage · Monthly · $5.00")
        XCTAssertEqual(shown.billing.map(\.text), ["Refund $5.00 · App Store", "$5.00 · Visa •••• 4242"])
        XCTAssertEqual(shown.billing.map(\.date.timeIntervalSince1970), [200, 100])
        XCTAssertTrue(shown.canCancel)
        subscription.billedBy = .apple
        XCTAssertFalse(ProfileSubscription(subscription).canCancel)
        XCTAssertTrue(ProfileSubscription(subscription).managedByApple)
        subscription.state = .subscriptionCanceled
        XCTAssertFalse(ProfileSubscription(subscription).managedByApple)
    }

    func testAnAppStoreIDGivenWhileTheFormWasOpenStays() {
        let opened = product(apple: ""), created = product(apple: "org.rellm.app.new")
        var draft = MarketProductDraft(opened)
        draft.amountText = "700"
        XCTAssertEqual(draft.product(from: created, opened: opened).appleProductID, "org.rellm.app.new")
        XCTAssertEqual(draft.product(from: created, opened: opened).amount, 700)
        draft.appleProductId = " org.rellm.app.typed "
        XCTAssertEqual(draft.product(from: created, opened: opened).appleProductID, "org.rellm.app.typed")
        var cleared = MarketProductDraft(created)
        cleared.appleProductId = ""
        XCTAssertEqual(cleared.product(from: created, opened: created).appleProductID, "", "it can still be taken off")
    }

    func testASubdomainSaysWhyItIsOn() {
        var subdomain = Rellm_UserSubdomain()
        XCTAssertEqual(ProfileSubdomain(subdomain, host: "rellm.org").why, "Not enabled")
        XCTAssertNil(ProfileSubdomain(subdomain, host: "rellm.org").address)
        subdomain.settings.subdomain = "jon"
        subdomain.grantedByAdmin = true
        let shown = ProfileSubdomain(subdomain, host: "rellm.org")
        XCTAssertEqual(shown.address, "jon.rellm.org")
        XCTAssertEqual(shown.why, "Enabled by an admin")
        XCTAssertEqual(shown.adminActionTitle, "Withdraw Admin-Enabled Subdomain")
    }

    // MARK: Calls

    func testAPatientCallFindsThePortFirstAndIsSentOnce() async throws {
        let fake = SlowCreate()
        let rpc = RellmRPC(transport: fake)
        let accounts = AccountService(store: InMemorySecretStore(), rpc: rpc)
        let data = RellmDataSource(endpoint: ServerEndpoint("rellm.org")!, rpc: rpc, accounts: accounts)
        do {
            _ = try await data.createAppleProduct(productId: "p1")
            XCTFail("it timed out")
        } catch {}
        let sent = fake.sent
        XCTAssertEqual(sent.map(\.method), ["GetServiceVersion", "CreateAppleProduct"], "never started again at another port")
        XCTAssertEqual(sent.last?.timeout, RellmDataSource.appStoreCreatePatience)
    }
}

/// Answers `GetServiceVersion`, and lets every other call time out.
private final class SlowCreate: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [(method: String, timeout: TimeInterval)] = []
    var sent: [(method: String, timeout: TimeInterval)] { lock.withLock { log } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        guard url.path.hasPrefix("/rellm.Rellm/") else { return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!) }
        let method = url.lastPathComponent
        lock.withLock { log.append((method, request.timeoutInterval)) }
        guard method == "GetServiceVersion" else { throw URLError(.timedOut) }
        return (Data(), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["grpc-status": "12"])!)
    }
}
