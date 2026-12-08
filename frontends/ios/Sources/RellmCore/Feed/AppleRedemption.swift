import Foundation

/// A purchase the server has prepared for the App Store: the product to buy and the token that ties the App Store
/// transaction back to this buyer (`appAccountToken`, a UUID the server issued).
struct ApplePurchase: Equatable, Sendable {
    var appleProductId: String
    /// The server's token, lower-case (it is how the server finds the buyer, product and hosting details again).
    var token: String

    /// The token as StoreKit wants it (`Product.PurchaseOption.appAccountToken`), or `nil` if the server sent something else.
    var accountToken: UUID? { UUID(uuidString: token) }
}

/// What a server's refusal of a transaction means for the app.
enum AppleRedemptionFailure: Equatable, Sendable {
    /// This server doesn't know the transaction (another server's purchase, another account's, or its App Store setup is
    /// off): try the next server. Nothing is wrong with the transaction.
    case notForThisServer
    /// The server looked and won't take it, now or ever (expired, a sandbox receipt on a production server, a changed
    /// product): retrying changes nothing.
    case rejected
    /// Anything else (no network, a signed-out account, a server hiccup): the transaction is kept and tried again later.
    case retryLater

    init(_ error: any Error) {
        guard let error = error as? RPCError else {
            self = .retryLater
            return
        }
        switch error.message {
        case "apple_purchase_unknown", "apple_transaction_not_yours", "apple_not_configured", "apple_transaction_wrong_app":
            self = .notForThisServer
        case "apple_transaction_expired", "apple_transaction_invalid", "apple_sandbox_not_accepted", "apple_product_mismatch", "apple_transaction_revoked":
            self = .rejected
        default:
            self = .retryLater
        }
    }
}

/// Which server and account each App Store purchase was started on, kept on the device until it has been redeemed.
///
/// One App Store app serves every Rellm server, and a transaction arrives in `Transaction.updates` with nothing but the
/// token the server issued: this is how the app knows which server to hand it to. A transaction nobody remembers (a
/// purchase made on another of the reader's devices, or one older than `lifetime`) is never offered to any server: the
/// signed receipt identifies the Apple account, so it only goes to the server that started the purchase.
struct ApplePurchaseLedger: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var host: String
        var accountId: String
        var startedAt: Date
        /// A server has taken a transaction of this purchase: the entry stays so that renewals (which can be a year apart) still
        /// find their server, and is only dropped if that server says it won't take one.
        var redeemed: Bool

        init(host: String, accountId: String, startedAt: Date, redeemed: Bool = false) {
            self.host = host
            self.accountId = accountId
            self.startedAt = startedAt
            self.redeemed = redeemed
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            host = try values.decode(String.self, forKey: .host)
            accountId = try values.decode(String.self, forKey: .accountId)
            startedAt = try values.decode(Date.self, forKey: .startedAt)
            // Entries saved before this field existed were all written at a purchase's start or a redemption: keep them for the
            // full lifetime either way.
            redeemed = try values.decodeIfPresent(Bool.self, forKey: .redeemed) ?? false
        }
    }

    private(set) var entries: [String: Entry] = [:]

    /// A purchase that was never completed is forgotten after this long. (The server keeps
    /// an unredeemed purchase open for as long.)
    static let lifetime: TimeInterval = 60 * 24 * 3600

    private static func key(_ token: String) -> String { token.lowercased() }

    mutating func record(token: String, host: String, accountId: String, redeemed: Bool = false, now: Date = Date()) {
        entries[Self.key(token)] = Entry(host: host, accountId: accountId, startedAt: now, redeemed: redeemed)
        prune(now: now)
    }

    func entry(forToken token: String) -> Entry? { entries[Self.key(token)] }

    mutating func remove(token: String) { entries[Self.key(token)] = nil }

    mutating func prune(now: Date = Date()) {
        // Only purchases nobody has completed expire: a redeemed one is the route its renewals take, however far apart they are.
        entries = entries.filter { $0.value.redeemed || now.timeIntervalSince($0.value.startedAt) < Self.lifetime }
    }

    /// Where to hand a transaction carrying `token`: the server and account the purchase was started on, or nowhere.
    func destination(forToken token: String) -> (host: String, accountId: String)? {
        entry(forToken: token).map { ($0.host, $0.accountId) }
    }
}
