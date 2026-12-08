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
        case "apple_transaction_expired", "apple_transaction_invalid", "apple_sandbox_not_accepted", "apple_product_mismatch":
            self = .rejected
        default:
            self = .retryLater
        }
    }
}

/// Which server and account each App Store purchase was started on, kept on the device until it has been redeemed.
///
/// One App Store app serves every Rellm server, and a transaction arrives in `Transaction.updates` with nothing but the
/// token the server issued: this is how the app knows which server to hand it to. (A purchase made on another of the
/// reader's devices has no entry; the app then offers it to each server the reader is signed in to, see `candidates`.)
struct ApplePurchaseLedger: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var host: String
        var accountId: String
        var startedAt: Date
    }

    private(set) var entries: [String: Entry] = [:]

    /// Entries older than this are dropped: a purchase that was never completed leaves no trace for long.
    static let lifetime: TimeInterval = 30 * 24 * 3600

    private static func key(_ token: String) -> String { token.lowercased() }

    mutating func record(token: String, host: String, accountId: String, now: Date = Date()) {
        entries[Self.key(token)] = Entry(host: host, accountId: accountId, startedAt: now)
        prune(now: now)
    }

    func entry(forToken token: String) -> Entry? { entries[Self.key(token)] }

    mutating func remove(token: String) { entries[Self.key(token)] = nil }

    mutating func prune(now: Date = Date()) {
        entries = entries.filter { now.timeIntervalSince($0.value.startedAt) < Self.lifetime }
    }

    /// Where to offer a transaction carrying `token`: the server and account it was started on if known, otherwise each of
    /// `accounts` (the reader's signed-in accounts, as host + id pairs) in order.
    func candidates(forToken token: String, accounts: [(host: String, accountId: String)]) -> [(host: String, accountId: String)] {
        if let entry = entry(forToken: token) { return [(entry.host, entry.accountId)] }
        return accounts
    }
}
