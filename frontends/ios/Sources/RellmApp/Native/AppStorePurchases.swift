import StoreKit
import SwiftUI

/// Buying through the App Store (StoreKit 2), and handing what was bought to the server it was bought on.
///
/// The server prepares each purchase (`MakeMarketPurchase` with the App Store as provider): it names the App Store
/// product and issues a random token that goes into the transaction as `appAccountToken`. Once Apple has charged, the
/// app gives the signed transaction to that server (`RedeemAppleTransaction`), which checks Apple's signature itself and
/// starts the subscription. Renewals, refunds and cancellations arrive later in `Transaction.updates`, or as notifications
/// the server gets from Apple directly -- either way the server ends up with the same facts.
///
/// One app serves every Rellm server, so the transaction itself says nothing about which server it belongs to: the
/// ledger (`ApplePurchaseLedger`) remembers where each token was issued.
@MainActor
final class AppStorePurchases {
    /// How a purchase attempt ended.
    enum Outcome: Equatable {
        /// Paid, and the server has the subscription.
        case purchased
        /// Paid, but the server couldn't be reached: the transaction is kept and given to it again later, automatically.
        case paidServerPending
        case cancelled
        /// Waiting for someone else's approval (Ask to Buy, Strong Customer Authentication).
        case pending
        /// The App Store has no such product (not yet approved in App Store Connect, or a typo in the product ID).
        case productUnavailable
        case failed
    }

    private weak var session: NativeSession?
    private let defaults: UserDefaults
    private var ledger: ApplePurchaseLedger
    private var listeners: [Task<Void, Never>] = []
    private static let ledgerKey = "rellm.applePurchases.v1"

    init(session: NativeSession, defaults: UserDefaults = .standard) {
        self.session = session
        self.defaults = defaults
        ledger = defaults.data(forKey: Self.ledgerKey).flatMap { try? JSONDecoder().decode(ApplePurchaseLedger.self, from: $0) } ?? ApplePurchaseLedger()
    }

    /// Starts listening for transactions that finish outside a purchase the app is waiting on (renewals, Ask to Buy
    /// approvals, purchases interrupted by a relaunch) and gives the ones not yet handled to their servers. Call once the
    /// accounts have loaded.
    func start() {
        guard listeners.isEmpty else { return }
        listeners = [
            Task { [weak self] in
                for await update in StoreKit.Transaction.updates { await self?.redeem(update) }
            },
            Task { [weak self] in
                for await unfinished in StoreKit.Transaction.unfinished { await self?.redeem(unfinished) }
            },
        ]
    }

    /// Buys `purchase` (prepared by the server `host`, for the account `accountId`) with the App Store.
    func buy(_ purchase: ApplePurchase, host: String, accountId: String) async -> Outcome {
        guard let token = purchase.accountToken else { return .failed }
        do {
            let products = try await Product.products(for: [purchase.appleProductId])
            guard let product = products.first else { return .productUnavailable }
            // Remembered before the sheet opens: the transaction can finish after the app is gone.
            ledger.record(token: purchase.token, host: host, accountId: accountId)
            save()
            switch try await product.purchase(options: [.appAccountToken(token)]) {
            case .success(let verification):
                return await redeem(verification) ? .purchased : .paidServerPending
            case .userCancelled:
                return .cancelled
            case .pending:
                return .pending
            @unknown default:
                return .failed
            }
        } catch {
            return .failed
        }
    }

    /// Gives a transaction to the server it belongs to. Returns whether a server took it (the transaction is then finished,
    /// so StoreKit stops delivering it); on any other answer it stays unfinished and comes back at the next launch.
    @discardableResult
    private func redeem(_ result: VerificationResult<StoreKit.Transaction>) async -> Bool {
        // Apple's own check of the signature on this device; the server repeats it against Apple's root certificate.
        guard case .verified(let transaction) = result, let uuid = transaction.appAccountToken, let session else { return false }
        let token = uuid.uuidString.lowercased()
        let accounts = session.rellmAccounts.map { (host: $0.host, accountId: $0.id) }
        for candidate in ledger.candidates(forToken: token, accounts: accounts) {
            guard let data = session.dataSource(host: candidate.host, account: candidate.accountId) else { continue }
            do {
                _ = try await data.redeemAppleTransaction(signedTransaction: result.jwsRepresentation)
            } catch {
                switch AppleRedemptionFailure(error) {
                case .rejected:
                    // The server knows it and won't take it: asking another server changes nothing.
                    return false
                case .notForThisServer, .retryLater:
                    // Another server's purchase, or a server that couldn't answer: ask the next. Whatever stays
                    // unredeemed is delivered again at the next launch.
                    continue
                }
            }
            // Renewals carry the same token: remembering it again keeps them pointed at this server.
            ledger.record(token: token, host: candidate.host, accountId: candidate.accountId)
            save()
            await transaction.finish()
            session.marketChanged()
            return true
        }
        return false
    }

    private func save() {
        if let data = try? JSONEncoder().encode(ledger) { defaults.set(data, forKey: Self.ledgerKey) }
    }
}
