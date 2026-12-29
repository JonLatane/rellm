import Foundation
import SwiftProtobuf

/// The Market's admin side: the product form, how products are grouped for an admin, and a person's subscriptions as an admin (or
/// they themself) sees them. The web app's `Components/Pages/MarketPage.elm` and the Android app's `feed/MarketAdmin.kt` do the
/// same: keep the three in step.
enum MarketAdmin {
    /// The kinds of product there are, in the order the Market lists them.
    static let types: [Rellm_PurchaseType] = [.mediaStorage, .permissionsAccess, .aiGrants, .subdomain, .rellmHosting]
    static let periods: [Rellm_PurchasePeriod] = [.monthly, .annual, .indefinite]

    /// ISO 4217 numeric codes a product can be priced in.
    static let currencies: [(code: UInt32, label: String)] = [
        (840, "USD - US Dollar"), (978, "EUR - Euro"), (826, "GBP - British Pound"), (124, "CAD - Canadian Dollar"),
        (36, "AUD - Australian Dollar"), (392, "JPY - Japanese Yen"), (756, "CHF - Swiss Franc"),
    ]

    static func label(_ type: Rellm_PurchaseType) -> String {
        switch type {
        case .mediaStorage: return "Media Storage"
        case .permissionsAccess: return "Extra Features"
        case .aiGrants: return "AI Access"
        case .subdomain: return "Rellm Subdomains"
        case .rellmHosting: return "Rellm Hosting"
        default: return "Other"
        }
    }

    static func label(_ period: Rellm_PurchasePeriod) -> String {
        switch period {
        case .monthly: return "Monthly"
        case .annual: return "Yearly"
        default: return "One-Time"
        }
    }

    static func currencyLabel(_ code: UInt32) -> String { currencies.first { $0.code == code }?.label ?? String(code) }

    static func amountLabel(currency: UInt32) -> String {
        currency == 392 ? "Amount (whole units, no decimal: 500 = ¥500)" : "Amount (in cents: 500 = $5.00)"
    }

    /// What the App Store listing should cost: 18% more, rounded up, to cover Apple's 15% (`apple_price` in the backend).
    static func appleAmount(_ amount: UInt32) -> UInt32 { UInt32(clamping: (UInt64(amount) * 118 + 99) / 100) }

    struct Section: Equatable, Sendable, Identifiable {
        var type: Rellm_PurchaseType
        var products: [Rellm_MarketProduct]
        var id: Int { type.rawValue }
        var title: String { MarketAdmin.label(type) }
    }

    /// Every kind of product, the empty ones included (an admin can add to them), each by period and then price. A kind this app
    /// doesn't know comes last, if there is any.
    static func sections(_ products: [Rellm_MarketProduct]) -> [Section] {
        func sorted(_ list: [Rellm_MarketProduct]) -> [Rellm_MarketProduct] {
            func order(_ product: Rellm_MarketProduct) -> Int { periods.firstIndex(of: product.period) ?? periods.count }
            return list.sorted { (order($0), $0.amount, $0.id) < (order($1), $1.amount, $1.id) }
        }
        var sections = types.map { type in Section(type: type, products: sorted(products.filter { $0.type == type })) }
        let others = products.filter { !types.contains($0.type) }
        if let first = others.first { sections.append(Section(type: first.type, products: sorted(others))) }
        return sections
    }

    /// The product with its place on the Market changed: off sale, or back on it. (The server keeps its own time.)
    static func delisting(_ product: Rellm_MarketProduct, _ delisted: Bool) -> Rellm_MarketProduct {
        var changed = product
        if delisted { changed.delistedAt = .init(date: Date(timeIntervalSince1970: 0)) } else { changed.relist = true }
        return changed
    }

    /// What to tell an admin when saving a product (or a subscription, or a subdomain grant) didn't go through.
    static func message(for error: Error) -> String {
        guard let rpc = error as? RPCError else { return WriteFailure.message(for: error) }
        if rpc.isPermissionDenial { return "Only the server's admins can do that." }
        return rpc.message.flatMap { refusals[$0] } ?? WriteFailure.message(for: error)
    }

    private static let refusals: [String: String] = [
        "amount_required": "Enter a price.",
        "currency_required": "Choose a currency.",
        "name_required": "Enter a name.",
        "details_do_not_match_type": "The server doesn't take these details for this type of product.",
        "invalid_apple_product_id": "An App Store product ID can only have letters, digits, periods and underscores.",
        "apple_product_id_taken": "Another product already has that App Store product ID.",
        "permission_not_purchasable": "One of these permissions can't be sold (moderation, admin and private-data permissions can't). Remove it and try again.",
        "manage_in_app_store": "The App Store bills this subscription: only its owner can cancel it, in their App Store subscription settings.",
    ]
}

/// The form for a new product, or for editing one.
struct MarketProductDraft: Equatable, Sendable {
    /// A size typed as a number and a unit.
    struct Size: Equatable, Sendable {
        var text = ""
        var unit: ByteUnit = .gigabytes

        init() {}
        init(bytes: UInt64) {
            guard bytes > 0 else { return }
            unit = [ByteUnit.gigabytes, .megabytes].first { bytes >= $0.bytes } ?? .kilobytes
            let value = Double(bytes) / Double(unit.bytes)
            // Every digit, so a size nobody touched is saved as it was.
            text = value == value.rounded() ? String(UInt64(value)) : String(value)
        }

        var bytes: UInt64? { unit.bytes(forText: text) }
    }

    var type: Rellm_PurchaseType = .mediaStorage
    var period: Rellm_PurchasePeriod = .monthly
    var amountText = ""
    var currency: UInt32 = AppStoreAdmin.usd
    var slotsText = ""
    var appleProductId = ""
    var storage = Size()
    var aiProviderId = ""
    var aiModels: [String] = []
    var aiTokensText = ""
    var databaseSize = Size()
    var objectStorageSize = Size()
    var hostingDescription = ""
    var name = ""
    var permissionsDescription = ""
    var permissions: [Rellm_Permission] = []

    init() {}

    init(_ product: Rellm_MarketProduct) {
        type = product.type
        period = product.period
        amountText = String(product.amount)
        currency = product.currency
        slotsText = product.availableCount == 0 ? "" : String(product.availableCount)
        appleProductId = product.appleProductID
        switch product.details {
        case .mediaStorageSubscriptionDetails(let d)?: storage = Size(bytes: d.allocationBytes)
        case .aiGrantSubscriptionDetails(let d)?:
            aiProviderId = d.aiProviderID
            aiModels = d.modelNames
            aiTokensText = String(d.tokens)
        case .rellmHostingSubscriptionDetails(let d)?:
            databaseSize = Size(bytes: d.dbSizeBytes)
            objectStorageSize = Size(bytes: d.objectStorageSizeBytes)
            hostingDescription = d.additionalDescription
        case .permissionsAccessSubscriptionDetails(let d)?:
            name = d.name
            permissionsDescription = d.description_p
            permissions = d.permissions
        default: break
        }
    }

    private static func number<T: FixedWidthInteger>(_ text: String, as _: T.Type) -> T? { T(text.trimmingCharacters(in: .whitespaces)) }

    var amount: UInt32? { Self.number(amountText, as: UInt32.self).flatMap { $0 > 0 ? $0 : nil } }
    private var slots: UInt32? { slotsText.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : Self.number(slotsText, as: UInt32.self) }

    /// What the form still needs before it can be saved, if anything.
    var problem: String? {
        if amount == nil { return "Enter the price as a whole number (\(currency == 392 ? "yen" : "cents"))." }
        if slots == nil { return "Available slots is a whole number; leave it blank for no limit." }
        switch type {
        case .mediaStorage: return (storage.bytes ?? 0) > 0 ? nil : "Enter how much storage it gives."
        case .aiGrants:
            if aiProviderId.isEmpty { return "Choose an AI provider." }
            if aiModels.isEmpty { return "Choose at least one model." }
            return (Self.number(aiTokensText, as: UInt64.self) ?? 0) > 0 ? nil : "Enter how many tokens it gives."
        case .rellmHosting:
            return (databaseSize.bytes ?? 0) > 0 && (objectStorageSize.bytes ?? 0) > 0 ? nil : "Enter the database and object storage sizes."
        case .permissionsAccess:
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a name." }
            return permissions.isEmpty ? "Add at least one permission." : nil
        default: return nil
        }
    }

    /// What the App Store should charge for it, while it has an App Store product ID.
    var applePriceHint: String? {
        guard !appleProductId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let amount else { return nil }
        return "Set the App Store price to \(Money.format(amount: MarketAdmin.appleAmount(amount), currency: currency)) "
            + "(18% above \(Money.format(amount: amount, currency: currency)), to cover Apple's 15% fee)."
    }

    /// Another provider's models are other models.
    mutating func chooseProvider(_ id: String) {
        guard id != aiProviderId else { return }
        aiProviderId = id
        aiModels = []
    }

    mutating func toggleModel(_ model: String) {
        if let index = aiModels.firstIndex(of: model) { aiModels.remove(at: index) } else { aiModels.append(model) }
    }

    var addablePermissions: [Rellm_Permission] { Rellm_Permission.grantable.filter { !permissions.contains($0) } }

    /// The product to send: `existing` with what the form edits, so everything else about it (its ID, a
    /// field this app doesn't know) stays. Its type and period are only chosen when it is made. `opened`: the product as the form
    /// was opened with it. An App Store product ID nobody changed since stays `existing`'s: Create In App Store may have given it
    /// one while the form was open.
    func product(from existing: Rellm_MarketProduct = Rellm_MarketProduct(), opened: Rellm_MarketProduct? = nil) -> Rellm_MarketProduct {
        var product = existing
        // (Unset leaves it as it is, on sale or not: another page may have changed that.)
        product.clearDelistedAt()
        product.type = type
        product.period = period
        product.amount = amount ?? 0
        product.currency = currency
        product.availableCount = slots ?? 0
        let appleId = appleProductId.trimmingCharacters(in: .whitespacesAndNewlines)
        if appleId != (opened ?? existing).appleProductID { product.appleProductID = appleId }
        switch type {
        case .mediaStorage: product.mediaStorageSubscriptionDetails.allocationBytes = storage.bytes ?? 0
        case .aiGrants:
            product.aiGrantSubscriptionDetails.aiProviderID = aiProviderId
            product.aiGrantSubscriptionDetails.modelNames = aiModels
            product.aiGrantSubscriptionDetails.tokens = Self.number(aiTokensText, as: UInt64.self) ?? 0
        case .rellmHosting:
            product.rellmHostingSubscriptionDetails.dbSizeBytes = databaseSize.bytes ?? 0
            product.rellmHostingSubscriptionDetails.objectStorageSizeBytes = objectStorageSize.bytes ?? 0
            product.rellmHostingSubscriptionDetails.additionalDescription = hostingDescription
        case .permissionsAccess:
            product.permissionsAccessSubscriptionDetails.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            product.permissionsAccessSubscriptionDetails.description_p = permissionsDescription
            product.permissionsAccessSubscriptionDetails.permissions = permissions
        case .subdomain: product.subdomainSubscriptionDetails = product.subdomainSubscriptionDetails
        default: break
        }
        return product
    }
}

/// The admin's own AI providers and the models each offers, to choose from in the product form.
struct AIProviderChoice: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var models: [String]
}

/// A person's subscription as they, or an admin, see it on their profile.
struct ProfileSubscription: Identifiable, Equatable, Sendable {
    struct Billing: Equatable, Sendable {
        var date: Date
        /// "$5.00 · Visa •••• 4242", "Refund $5.00 · App Store".
        var text: String
    }

    var item: SubscriptionItem
    /// "Media Storage · Monthly · $5.00".
    var title: String
    var canceledAt: Date?
    var endedAt: Date?
    var billing: [Billing]
    var id: String { item.id }

    /// The server can end it: it is running, and isn't Apple's to end.
    var canCancel: Bool { item.state == .active && !item.billedByApple }
    var managedByApple: Bool { item.billedByApple && item.state != .canceled }

    init(_ subscription: Rellm_MarketSubscription) {
        item = MarketAdapter.subscription(subscription)
        title = "\(MarketAdmin.label(subscription.type)) · \(MarketAdmin.label(subscription.period)) · \(Money.format(amount: subscription.amount, currency: subscription.currency))"
        canceledAt = subscription.hasCanceledAt ? subscription.canceledAt.date : nil
        endedAt = subscription.hasServiceTerminatedAt ? subscription.serviceTerminatedAt.date : nil
        billing = subscription.billingHistory.flatMap { purchase -> [Billing] in
            // A refund is kept with the purchase it is for. (Newest first, as the purchases are.)
            func line(_ amount: UInt32, _ currency: UInt32, card: String?) -> String {
                Money.format(amount: amount, currency: currency) + (card.map { " · \($0)" } ?? "")
            }
            func card(_ brand: String, _ last4: String, _ viaAppStore: Bool) -> String {
                viaAppStore ? "App Store" : "\(brand.prefix(1).uppercased())\(brand.dropFirst()) •••• \(last4)"
            }
            let refunds = purchase.marketRefunds.map { refund -> Billing in
                let method = refund.hasMethod ? card(refund.method.cardBrand, refund.method.cardLast4, refund.method.viaAppStore) : nil
                return Billing(date: (refund.hasCreatedAt ? refund.createdAt : purchase.createdAt).date,
                               text: "Refund " + line(refund.amount, refund.currency, card: method))
            }
            let payments = purchase.marketPayments.map { paid -> Billing in
                let method = paid.hasMethod ? card(paid.method.cardBrand, paid.method.cardLast4, paid.method.viaAppStore) : nil
                return Billing(date: (paid.hasCreatedAt ? paid.createdAt : purchase.createdAt).date, text: line(paid.amount, paid.currency, card: method))
            }
            return refunds + payments
        }
    }
}

/// A person's Rellm Subdomain as they, or an admin, see it.
struct ProfileSubdomain: Equatable, Sendable {
    /// `jon.bullcity.social`; nil while they hold none.
    var address: String?
    var enabled: Bool
    var grantedByAdmin: Bool
    var subscribed: Bool

    init(_ subdomain: Rellm_UserSubdomain, host: String) {
        address = subdomain.settings.subdomain.isEmpty ? nil : "\(subdomain.settings.subdomain).\(host)"
        enabled = subdomain.enabled
        grantedByAdmin = subdomain.grantedByAdmin
        subscribed = subdomain.subscribed
    }

    var why: String {
        switch (subscribed, grantedByAdmin) {
        case (true, true): return "Enabled by a subscription and by an admin"
        case (true, false): return "Enabled by a subscription"
        case (false, true): return "Enabled by an admin"
        case (false, false): return "Not enabled"
        }
    }

    var adminActionTitle: String { grantedByAdmin ? "Withdraw Admin-Enabled Subdomain" : "Enable Subdomain (No Subscription Needed)" }
}

/// What a person holds on the Market. The server sends it only to them and to its admins.
struct ProfileMarket: Equatable, Sendable {
    var subscriptions: [ProfileSubscription]
    var subdomain: ProfileSubdomain?
}

/// The App Store section of the server's Market settings: the app purchases come from, and the App Store Connect API key.
struct AppStoreSettingsDraft: Equatable, Sendable {
    var enabled: Bool
    var bundleId: String
    var allowSandbox: Bool
    var issuerId: String
    var keyId: String
    /// Write-only: blank keeps the saved one.
    var privateKey = ""

    init(_ configuration: Rellm_ServerConfiguration) {
        let apple = configuration.marketSettings.appleConfig
        let connect = configuration.appStoreConnectConfig
        enabled = apple.appleEnabled
        bundleId = apple.appleBundleID
        allowSandbox = apple.appleAllowSandbox
        issuerId = connect.connectIssuerID
        keyId = connect.connectKeyID
    }

    /// Writes what changed since the form was `opened` into the configuration as the server has it now, so a form left open can't
    /// write back older values of what it never touched. The API key is sent only if it was touched.
    func apply(to configuration: inout Rellm_ServerConfiguration, opened: AppStoreSettingsDraft) {
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if enabled != opened.enabled { configuration.marketSettings.appleConfig.appleEnabled = enabled }
        if trimmed(bundleId) != trimmed(opened.bundleId) { configuration.marketSettings.appleConfig.appleBundleID = trimmed(bundleId) }
        if allowSandbox != opened.allowSandbox { configuration.marketSettings.appleConfig.appleAllowSandbox = allowSandbox }
        if !trimmed(privateKey).isEmpty || trimmed(issuerId) != trimmed(opened.issuerId) || trimmed(keyId) != trimmed(opened.keyId) {
            var connect = Rellm_AppStoreConnectConfig()
            connect.connectIssuerID = trimmed(issuerId)
            connect.connectKeyID = trimmed(keyId)
            connect.connectPrivateKey = trimmed(privateKey)
            configuration.appStoreConnectConfig = connect
        }
    }

    /// Whether the server has a key to ask Apple with.
    static func hasKey(_ configuration: Rellm_ServerConfiguration) -> Bool {
        configuration.hasAppStoreConnectConfig && (configuration.appStoreConnectConfig.usingEnvironment || configuration.appStoreConnectConfig.connectPrivateKeySet)
    }

    static func keySummary(_ configuration: Rellm_ServerConfiguration) -> String {
        guard configuration.hasAppStoreConnectConfig else { return "None" }
        let connect = configuration.appStoreConnectConfig
        if connect.usingEnvironment { return "In use from the server's environment (rellm deploy app_store_connect_key)" }
        return connect.connectKeyID + (connect.connectPrivateKeySet ? " (private key saved)" : " (no private key)")
    }

    static let sandboxNote = "Sandbox purchases (TestFlight, App Review) are free for anyone to make: leave this off on a live server except while testing."
    static let keyNote = "Optional. An App Store Connect API key (Users and Access, Integrations, App Store Connect API; role App Manager or Admin) lets this server connect itself to its app, create its products in the App Store and set their prices. The private key is never shown again once saved; leave it blank to keep the one saved. Clear all three fields to remove the key. Whoever runs the server can set the key up with \"rellm deploy app_store_connect_key\" instead; a key saved here is used in its place."
}

// MARK: Calls

extension RellmDataSource {
    /// How long to wait for a call that makes the server ask Apple something, and for one that has it create a subscription (about
    /// 175 countries' prices, one request each).
    static let appStorePatience: TimeInterval = 90
    static let appStoreCreatePatience: TimeInterval = 280

    /// Every product as the server has it, the delisted ones included.
    func adminProducts() async throws -> [Rellm_MarketProduct] {
        let response: Rellm_GetMarketProductsResponse = try await call("GetMarketProducts", Rellm_GetMarketProductsRequest())
        return response.marketProducts
    }

    func createProduct(_ product: Rellm_MarketProduct) async throws -> Rellm_MarketProduct { try await call("CreateMarketProduct", product) }
    func updateProduct(_ product: Rellm_MarketProduct) async throws -> Rellm_MarketProduct { try await call("UpdateMarketProduct", product) }

    /// The signed-in account's own AI providers, with the models each offers.
    func ownAIProviders() async throws -> [AIProviderChoice] {
        let response: Rellm_GetAIProvidersResponse = try await call("GetAIProviders", Rellm_User())
        return response.providers.map { provider in
            AIProviderChoice(id: provider.id, name: provider.name, models: response.aiModels.filter { $0.provider.id == provider.id }.map(\.modelName))
        }
    }

    /// Asks Apple anew each time, and Apple limits requests per hour: ask when an admin looks, never on a timer.
    func appleProductStatuses() async throws -> [Rellm_AppleProductStatus] {
        let response: Rellm_GetAppleProductStatusesResponse = try await call("GetAppleProductStatuses", Google_Protobuf_Empty(), patience: Self.appStorePatience)
        return response.statuses
    }

    func createAppleProduct(productId: String) async throws -> Rellm_CreateAppleProductResponse {
        var request = Rellm_CreateAppleProductRequest()
        request.marketProductID = productId
        return try await call("CreateAppleProduct", request, patience: Self.appStoreCreatePatience)
    }

    func syncApplePrice(productId: String) async throws -> Rellm_SyncApplePriceResponse {
        var request = Rellm_SyncApplePriceRequest()
        request.marketProductID = productId
        return try await call("SyncApplePrice", request, patience: Self.appStorePatience)
    }

    /// Lists the apps the server's API key can see (no `bundleId`), or connects the server to one of them.
    func setUpAppStore(bundleId: String = "", replacingNotificationURL: Bool = false) async throws -> Rellm_SetUpAppStoreResponse {
        var request = Rellm_SetUpAppStoreRequest()
        request.bundleID = bundleId
        request.replaceNotificationURL = replacingNotificationURL
        return try await call("SetUpAppStore", request, patience: Self.appStorePatience)
    }

    /// What a person holds on the Market, for them or an admin. (Anyone else is told nothing, which reads as nothing held.)
    func profileMarket(userId: String) async throws -> ProfileMarket? {
        var request = Rellm_GetUsersRequest()
        request.userID = userId
        let response: Rellm_GetUsersResponse = try await call("GetUsers", request)
        return response.users.first { $0.id == userId }.map { user in
            ProfileMarket(
                subscriptions: user.marketSubscriptions.map { ProfileSubscription($0) },
                subdomain: user.hasSubdomain ? ProfileSubdomain(user.subdomain, host: endpoint.host) : nil)
        }
    }

    /// Ends a subscription at the end of what has been paid for: the caller's own, or (an admin) anyone's.
    func cancelSubscription(id: String) async throws {
        var request = Rellm_MarketSubscription()
        request.id = id
        let _: Rellm_MarketSubscription = try await call("CancelMarketSubscription", request)
    }

    /// Lets a person have their subdomain without a subscription, or takes that back.
    func setSubdomain(userId: String, enabled: Bool) async throws -> ProfileSubdomain {
        var request = Rellm_SetUserSubdomainRequest()
        request.userID = userId
        request.enabled = enabled
        let response: Rellm_UserSubdomain = try await call("SetUserSubdomain", request)
        return ProfileSubdomain(response, host: endpoint.host)
    }
}
