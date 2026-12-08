import Foundation

/// "1.5 GB": MB and GB are binary (1024-based) everywhere in Rellm.
enum ByteFormat {
    static func string(_ bytes: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var value = Double(bytes)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        if unit == 0 { return "\(bytes) B" }
        // One decimal, none when it would be ".0" ("2 GB", "1.5 GB").
        let rounded = (value * 10).rounded() / 10
        let text = rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
        return "\(text) \(units[unit])"
    }
}

/// A price: the smallest unit of an ISO 4217 numeric currency (cents for USD; the whole unit for a zero-decimal
/// currency like JPY), as the market's products and subscriptions carry it.
enum Money {
    private static let currencies: [UInt32: (code: String, symbol: String, decimals: Int)] = [
        840: ("USD", "$", 2), 978: ("EUR", "€", 2), 826: ("GBP", "£", 2), 392: ("JPY", "¥", 0), 124: ("CAD", "CA$", 2),
        36: ("AUD", "A$", 2), 756: ("CHF", "CHF ", 2), 156: ("CNY", "CN¥", 2), 410: ("KRW", "₩", 0), 356: ("INR", "₹", 2),
        484: ("MXN", "MX$", 2), 986: ("BRL", "R$", 2), 752: ("SEK", "SEK ", 2), 578: ("NOK", "NOK ", 2), 208: ("DKK", "DKK ", 2),
        554: ("NZD", "NZ$", 2), 702: ("SGD", "S$", 2), 344: ("HKD", "HK$", 2), 985: ("PLN", "PLN ", 2),
    ]

    static func format(amount: UInt32, currency: UInt32) -> String {
        guard let info = currencies[currency] else { return "\(amount) (currency \(currency))" }
        if info.decimals == 0 { return "\(info.symbol)\(amount)" }
        let divisor = UInt32(pow(10, Double(info.decimals)))
        return "\(info.symbol)\(amount / divisor).\(String(format: "%02d", amount % divisor))"
    }
}

enum PurchaseKind: String, Sendable {
    case mediaStorage, aiGrants, hosting, permissions, subdomain, unknown

    var title: String {
        switch self {
        case .mediaStorage: return "Media storage"
        case .aiGrants: return "AI access"
        case .hosting: return "Rellm hosting"
        case .permissions: return "Account access"
        case .subdomain: return "Subdomain"
        case .unknown: return "Product"
        }
    }

    var systemImage: String {
        switch self {
        case .mediaStorage: return "externaldrive"
        case .aiGrants: return "sparkles"
        case .hosting: return "server.rack"
        case .permissions: return "key"
        case .subdomain: return "globe"
        case .unknown: return "bag"
        }
    }
}

enum PurchasePeriodKind: Sendable {
    case once, annual, monthly
    var suffix: String {
        switch self {
        case .once: return ""
        case .annual: return " / year"
        case .monthly: return " / month"
        }
    }
}

/// A product on a server's Market.
struct MarketProductItem: Identifiable, Equatable, Sendable {
    var id: String
    var kind: PurchaseKind
    var title: String
    var summary: String
    var amount: UInt32
    var currency: UInt32
    var period: PurchasePeriodKind
    /// `nil`: no limit.
    var available: Int?
    var sold: Int
    var soldOut: Bool { available.map { sold >= $0 } ?? false }
    var delisted: Bool
    /// The App Store product that sells this one, set by the server's admin; `nil` if it isn't sold in the app.
    var appleProductId: String? = nil
    /// What the App Store listing should cost: the regular price plus 18% (Apple keeps 15%), worked out by the server.
    var appleAmount: UInt32 = 0
    /// Hosting needs details (a domain, sizes, a contact) the app doesn't collect: it is bought on the web.
    var needsWebForm: Bool { kind == .hosting }

    /// Bought in the app, through the App Store. (Hosting is set up on the web, whatever the admin entered.)
    var soldInApp: Bool { appleProductId != nil && appleAmount > 0 && !needsWebForm }

    /// What it costs where it is bought: in the app, the App Store price (18% above the web price); elsewhere the regular one.
    var price: String {
        Money.format(amount: soldInApp ? appleAmount : amount, currency: currency) + period.suffix
    }
}

/// The reader's own subscription to a product.
struct SubscriptionItem: Identifiable, Equatable, Sendable {
    enum State: Sendable { case active, endsAtRenewal, canceled }
    var id: String
    /// The product it is a subscription to.
    var productId: String = ""
    var kind: PurchaseKind
    var title: String
    var summary: String
    var state: State
    var price: String
    var renewsAt: Date?
    /// Billed and cancelled by the App Store, not by the server: it is managed in the App Store's subscription settings.
    var billedByApple = false

    /// Where a person ends or changes an App Store subscription.
    static let appStoreManagementURL = URL(string: "https://apps.apple.com/account/subscriptions")!

    var stateText: String {
        switch state {
        case .active: return "Active"
        case .endsAtRenewal: return "Ends at renewal"
        case .canceled: return "Canceled"
        }
    }
}

extension Sequence where Element == SubscriptionItem {
    /// The App Store subscription to `productId` that is still running (active, or canceled but paid up): it is managed in the
    /// App Store's subscription settings, and buying it again from the app isn't offered.
    func appleSubscription(forProduct productId: String) -> SubscriptionItem? {
        first { $0.productId == productId && $0.billedByApple && $0.state != .canceled }
    }

    /// The subscription buying `productId` again would restore: canceled but paid up, still running. Mirrors the server
    /// (`get_resumable_market_subscription`): of several, the one that runs longest. Whether one is still running is the
    /// server's call (`state`), not this device's clock's.
    func resumable(forProduct productId: String) -> SubscriptionItem? {
        filter { $0.productId == productId && $0.state == .endsAtRenewal && !$0.billedByApple }
            .max { ($0.renewsAt ?? .distantPast) < ($1.renewsAt ?? .distantPast) }
    }
}

/// One AI model the reader may call (their own provider's, or one granted to them).
struct AIModelItem: Identifiable, Equatable, Sendable {
    var id: String { "\(provider)/\(name)" }
    var name: String
    var provider: String
    var granted: Bool
}

/// What the Accounts panel shows about a Rellm account beyond who it is: storage, subscriptions, AI models.
struct AccountDetails: Equatable, Sendable {
    var storageUsed: UInt64?
    /// `nil`: no limit set.
    var storageLimit: UInt64?
    var subscriptions: [SubscriptionItem] = []
    var aiModels: [AIModelItem] = []
    /// Each part that couldn't be loaded says so, and the others still show.
    var failed: Set<String> = []

    /// 0...1, for a bar; `nil` without a limit.
    var storageFraction: Double? {
        guard let used = storageUsed, let limit = storageLimit, limit > 0 else { return nil }
        return min(1, Double(used) / Double(limit))
    }

    var storageText: String? {
        guard let used = storageUsed else { return nil }
        if let limit = storageLimit, limit > 0 { return "\(ByteFormat.string(used)) of \(ByteFormat.string(limit)) used" }
        return "\(ByteFormat.string(used)) used"
    }
}

enum MarketAdapter {
    static func kind(_ type: Rellm_PurchaseType) -> PurchaseKind {
        switch type {
        case .mediaStorage: return .mediaStorage
        case .aiGrants: return .aiGrants
        case .rellmHosting: return .hosting
        case .permissionsAccess: return .permissions
        case .subdomain: return .subdomain
        default: return .unknown
        }
    }

    static func period(_ period: Rellm_PurchasePeriod) -> PurchasePeriodKind {
        switch period {
        case .annual: return .annual
        case .monthly: return .monthly
        default: return .once
        }
    }

    /// A product's own name and what it gives, from its `details`.
    static func describe(kind: PurchaseKind, storage: UInt64?, tokens: UInt64?, models: [String], permissionName: String?, permissionDescription: String?) -> (title: String, summary: String) {
        switch kind {
        case .mediaStorage:
            return (storage.map { "\(ByteFormat.string($0)) of media storage" } ?? kind.title, "More room for your uploads.")
        case .aiGrants:
            let what = models.isEmpty ? "AI models" : models.joined(separator: ", ")
            return ("AI access", tokens.map { "\($0) tokens on \(what)" } ?? what)
        case .permissions:
            let name = permissionName.flatMap { $0.isEmpty ? nil : $0 }
            return (name ?? kind.title, permissionDescription ?? "")
        case .hosting: return (kind.title, "Your own Rellm server, hosted for you. Set up on the web.")
        case .subdomain: return (kind.title, "Your own address on this server.")
        case .unknown: return (kind.title, "")
        }
    }

    static func product(_ product: Rellm_MarketProduct) -> MarketProductItem {
        let kind = kind(product.type)
        var storage: UInt64?
        var tokens: UInt64?
        var models: [String] = []
        var permissionName: String?
        var permissionDescription: String?
        switch product.details {
        case .mediaStorageSubscriptionDetails(let d)?: storage = d.allocationBytes
        case .aiGrantSubscriptionDetails(let d)?:
            tokens = d.tokens
            models = d.modelNames
        case .permissionsAccessSubscriptionDetails(let d)?:
            permissionName = d.name
            permissionDescription = d.description_p
        default: break
        }
        let text = describe(kind: kind, storage: storage, tokens: tokens, models: models, permissionName: permissionName, permissionDescription: permissionDescription)
        return MarketProductItem(
            id: product.id, kind: kind, title: text.title, summary: text.summary, amount: product.amount, currency: product.currency,
            period: period(product.period), available: product.availableCount == 0 ? nil : Int(product.availableCount),
            sold: Int(product.soldCount), delisted: product.hasDelistedAt,
            appleProductId: product.appleProductID.isEmpty ? nil : product.appleProductID, appleAmount: product.appleAmount)
    }

    static func subscription(_ subscription: Rellm_MarketSubscription) -> SubscriptionItem {
        let item = product(subscription.marketProduct)
        let state: SubscriptionItem.State
        switch subscription.state {
        case .subscriptionActive: state = .active
        case .subscriptionActiveButCanceled: state = .endsAtRenewal
        default: state = .canceled
        }
        let price = Money.format(amount: subscription.amount, currency: subscription.currency) + period(subscription.period).suffix
        return SubscriptionItem(
            id: subscription.id, productId: item.id, kind: kind(subscription.type), title: item.title, summary: item.summary, state: state, price: price,
            renewsAt: subscription.hasRenewsAt ? subscription.renewsAt.date : nil, billedByApple: subscription.billedBy == .apple)
    }
}
