import Foundation

/// What a Market admin sees about products in App Store Connect: links to the pages of it that matter, how a product stands
/// there, and what the server's refusals mean. The same words as the web app's `Components/AppStoreConnect.elm` and the Android
/// app's `feed/AppStoreAdmin.kt`: keep the three in step.
///
/// The addresses under an app (`appPage`) are the ones App Store Connect itself uses today; Apple documents none of them, so if
/// one moves, an admin lands on App Store Connect's own "not found" page.
enum AppStoreAdmin {
    static let usd: UInt32 = 840

    // MARK: Links

    struct Link: Equatable, Hashable, Sendable, Identifiable {
        var title: String
        var url: String
        var id: String { title + url }
    }

    /// A page of the app with Apple's numeric ID `appId` ("" = unknown: the list of apps).
    static func appPage(_ appId: String, _ page: String) -> String {
        guard !appId.isEmpty, appId.allSatisfy({ $0.isASCII && $0.isNumber }) else { return "https://appstoreconnect.apple.com/apps" }
        return "https://appstoreconnect.apple.com/apps/\(appId)/distribution/\(page)"
    }

    static let apiKeysLink = Link(title: "App Store Connect API keys", url: "https://appstoreconnect.apple.com/access/integrations/api")
    static let agreementsLink = Link(title: "Agreements with Apple (the Paid Apps Agreement has to be active)", url: "https://appstoreconnect.apple.com/business")
    static let notificationsHelpLink = Link(
        title: "Apple's help: server notification URLs",
        url: "https://developer.apple.com/help/app-store-connect/configure-in-app-purchase-settings/enter-server-urls-for-app-store-server-notifications")
    static let reviewHelpLink = Link(
        title: "Apple's help: submitting for review",
        url: "https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-in-app-purchase")

    static func appInfoLink(appId: String) -> Link {
        Link(title: "This app in App Store Connect (App Information has its server notification URLs)", url: appPage(appId, "info"))
    }

    /// Where a product is in App Store Connect: a one-time one under In-App Purchases, any other under Subscriptions.
    static func productsLink(appId: String, period: Rellm_PurchasePeriod) -> Link {
        period == .indefinite
            ? Link(title: "In-app purchases in App Store Connect", url: appPage(appId, "iaps"))
            : Link(title: "Subscriptions in App Store Connect", url: appPage(appId, "subscriptions"))
    }

    // MARK: Connecting the app

    /// Whether an app's notifications go somewhere other than `notificationURL`, so using it here takes them away from there.
    static func needsReplacing(_ notificationURL: String, _ app: Rellm_AppStoreApp) -> Bool {
        [app.notificationURL, app.sandboxNotificationURL].contains { !$0.isEmpty && $0 != notificationURL }
    }

    /// Where an app's server notifications go now, for an admin choosing one.
    static func appStatus(_ notificationURL: String, _ app: Rellm_AppStoreApp) -> String {
        if needsReplacing(notificationURL, app) {
            let elsewhere = !app.notificationURL.isEmpty && app.notificationURL != notificationURL ? app.notificationURL : app.sandboxNotificationURL
            return "Its notifications go to \(elsewhere)"
        }
        if app.notificationURL.isEmpty || app.sandboxNotificationURL.isEmpty { return "Its notifications aren't set up yet" }
        return "Its notifications come to this server"
    }

    static func useAppTitle(_ notificationURL: String, _ app: Rellm_AppStoreApp) -> String {
        needsReplacing(notificationURL, app) ? "Use This App, Moving Its Notifications Here" : "Use This App"
    }

    static func connectedText(_ response: Rellm_SetUpAppStoreResponse) -> String {
        "Connected to \(response.configuredBundleID). The App Store is on here, and the app's notifications come to \(response.notificationURL). "
            + "Next: \"Create In App Store\" on the products of the Market page."
    }

    // MARK: A product's status

    /// What the server last read about `product` in App Store Connect, unless it was about another App Store product ID.
    static func status(of product: Rellm_MarketProduct, in statuses: [Rellm_AppleProductStatus]) -> Rellm_AppleProductStatus? {
        statuses.first { $0.marketProductID == product.id && $0.appleProductID == product.appleProductID }
    }

    /// Whether "Create In App Store" has something to do for a product: it isn't there, or was left without a price. (Only a
    /// price in US dollars can be turned into Apple's.)
    static func canCreate(_ product: Rellm_MarketProduct, statuses: [Rellm_AppleProductStatus]) -> Bool {
        guard product.currency == usd else { return false }
        if product.appleProductID.isEmpty { return true }
        guard let status = status(of: product, in: statuses) else { return false }
        return status.state.isEmpty || (!status.hasPrice && !status.hasNextPrice)
    }

    /// The products "Create All" is for: the ones on sale here that `canCreate`.
    static func creatable(_ products: [Rellm_MarketProduct], statuses: [Rellm_AppleProductStatus]) -> [Rellm_MarketProduct] {
        products.filter { !$0.hasDelistedAt && canCreate($0, statuses: statuses) }
    }

    struct ProductStatus: Equatable, Sendable {
        /// Where it is on its way through App Review.
        var state: String
        /// What there is to do about it, if anything.
        var next: String?
        /// Its US price (nothing to say of a product that isn't there).
        var price: String?
        /// Apple's page about submitting helps.
        var needsSubmitting: Bool
    }

    static func productStatus(_ product: Rellm_MarketProduct, _ status: Rellm_AppleProductStatus) -> ProductStatus {
        let (state, next): (String, String?)
        switch status.state {
        case "": (state, next) = ("Not in App Store Connect", nil)
        case "MISSING_METADATA":
            let screenshotMissing = status.hasHasReviewScreenshot_p && !status.hasReviewScreenshot_p
            (state, next) = ("Missing information", screenshotMissing
                ? "Add a screenshot for App Review in App Store Connect, then submit it."
                : "Open it in App Store Connect to see what App Review still needs.")
        case "READY_TO_SUBMIT":
            (state, next) = ("Ready to submit", "Submit it for review in App Store Connect (an app's first one goes with a new version of the app).")
        case "WAITING_FOR_REVIEW": (state, next) = ("Waiting for review", nil)
        case "IN_REVIEW": (state, next) = ("In review", nil)
        case "DEVELOPER_ACTION_NEEDED": (state, next) = ("Needs a change", "App Review asked for something: see App Store Connect.")
        case "PENDING_BINARY_APPROVAL": (state, next) = ("Waiting for the app's own approval", nil)
        case "APPROVED": (state, next) = ("Approved", nil)
        case "DEVELOPER_REMOVED_FROM_SALE": (state, next) = ("Removed from sale", "It was taken off sale in App Store Connect.")
        case "REMOVED_FROM_SALE": (state, next) = ("Removed from sale by Apple", "See App Store Connect for the reason.")
        case "REJECTED": (state, next) = ("Rejected", "See App Store Connect for the reason.")
        // One Apple has added since, in its own words.
        default: (state, next) = (sentence(status.state), nil)
        }
        return ProductStatus(
            state: state, next: next, price: status.state.isEmpty ? nil : statusPrice(product, status),
            needsSubmitting: ["MISSING_METADATA", "READY_TO_SUBMIT"].contains(status.state))
    }

    /// `SOME_STATE` as "Some state".
    private static func sentence(_ state: String) -> String {
        let words = state.lowercased().replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// The US price, and what the Market price comes to there when that is something else: Apple only sells at certain prices, so
    /// one a little above it is as close as it gets, and one below it means the Market price has gone up since. A price that is
    /// scheduled is the one compared.
    private static func statusPrice(_ product: Rellm_MarketProduct, _ status: Rellm_AppleProductStatus) -> String {
        guard status.hasPrice || status.hasNextPrice else { return "No US price set" }
        let shown = (status.hasPrice ? "\(money(status.price, usd)) in the US" : "No US price yet")
            + (status.hasNextPrice ? ", \(money(status.nextPrice, usd)) from \(status.nextPriceStarts)" : "")
        let price = status.hasNextPrice ? status.nextPrice : status.price
        let wanted = Int64(product.appleAmount)
        if product.currency != usd || wanted == 0 || price == wanted { return shown }
        return price < wanted
            ? "\(shown), below the Market price plus 18% (\(money(wanted, usd))): set the App Store price again"
            : "\(shown) (the Market price plus 18% is \(money(wanted, usd)))"
    }

    private static func money(_ amount: Int64, _ currency: UInt32) -> String {
        Money.format(amount: UInt32(clamping: amount), currency: currency)
    }

    // MARK: What an action did

    static func createdText(_ response: Rellm_CreateAppleProductResponse) -> String {
        response.alreadyExisted ? "It was in the App Store already; anything missing was added." : "Created in the App Store."
    }

    static func priceSetText(_ response: Rellm_SyncApplePriceResponse, currency: UInt32) -> String {
        "Set to \(money(response.price, currency)) in the US App Store"
            + (response.price == response.requestedPrice ? "" : " (the closest price Apple sells above \(money(response.requestedPrice, currency)))")
            + (response.existingSubscribersKeepPrice ? ". People already subscribed keep their price." : ".")
    }

    /// What replaces a one-time product's price schedule, said before "Set App Store Price" does it.
    static let priceNote = "Sets the US App Store price. For a one-time product this replaces its whole price schedule in App Store Connect (regional overrides and scheduled changes are removed)."

    /// Whether a price couldn't be set because the product isn't there: then it can be created.
    static func isMissing(_ error: Error) -> Bool { (error as? RPCError)?.message?.contains("app_store_product_not_found") ?? false }

    // MARK: Errors

    /// What a failed `SetUpAppStore`, `CreateAppleProduct`, `SyncApplePrice` or `GetAppleProductStatuses` means.
    static func message(for error: Error) -> String {
        if let rpc = error as? RPCError {
            if !rpc.isInvalidAuthToken, !rpc.isSessionEnded, !rpc.isPermissionDenial, rpc.code != RPCError.unimplemented, let text = rpc.message, !text.isEmpty {
                return errorText(text)
            }
            return rpc.isPermissionDenial ? "Only the server's admins can do that." : WriteFailure.message(for: error)
        }
        if error is URLError || error is RellmClientError {
            // The work goes on at the server (and Apple) when only the answer is lost.
            return "The connection was lost before the server answered. It may have finished: refresh the App Store status, and try again if anything is missing."
        }
        return WriteFailure.message(for: error)
    }

    static func errorText(_ encoded: String) -> String {
        // gRPC percent-encodes an error's text.
        let text = encoded.removingPercentEncoding ?? encoded
        if text.contains("app_store_connect_rejected") {
            let reason = rejectionReason(text)
            return "App Store Connect refused the request\(rejection(text))." + (reason.isEmpty
                ? " Check the API key's access (App Manager or Admin), that the Paid Apps Agreement is active (App Store Connect, Business, Agreements), and the product there."
                : " Apple's reason: \(reason)")
        }
        return meanings.first { text.contains($0.code) }?.text ?? text
    }

    private static let meanings: [(code: String, text: String)] = [
        ("app_store_connect_not_configured", "Add the App Store Connect API key on the server's Market tab (or with \"rellm deploy app_store_connect_key\") first."),
        ("apple_not_configured", "Connect the App Store on the server's Market tab first."),
        ("apple_price_needs_usd", "App Store prices are set from a US-dollar price: this product is priced in another currency."),
        ("app_store_product_not_found", "App Store Connect has no app or product with these identifiers."),
        ("app_store_product_mismatch", "App Store Connect already has a product with this ID, of another length or type. Give this product another App Store product ID (Edit), then try again."),
        ("app_store_app_not_found", "The API key's team has no app with this bundle ID. Choose the app on the server's Market tab."),
        ("app_store_notification_url_in_use", "The app's notifications go to another server."),
        ("app_store_needs_public_host", "Apple can't reach this server: it has no public address. Set its hosts on the CDN tab, or open this page at its public address."),
        ("app_store_price_unavailable", "Apple sells no price point at or above that price."),
        ("app_store_connect_busy", "Apple's hourly limit on requests is used up. Try again later: it goes on from where it stopped."),
        ("app_store_connect_unreachable", "App Store Connect couldn't be reached. Try again in a moment: it goes on from where it stopped."),
        ("apple_product_id_changed", "The product was edited meanwhile. Reload the page and try again."),
    ]

    private static func rejectedDetail(_ text: String) -> String {
        text.range(of: "app_store_connect_rejected").map { String(text[$0.upperBound...]) } ?? ""
    }

    /// The step and status in `app_store_connect_rejected:subscription_price:409 <Apple's reason>`, as " (subscription price, 409)".
    private static func rejection(_ text: String) -> String {
        let head = rejectedDetail(text).split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        let parts = head.split(separator: ":", omittingEmptySubsequences: false)
        return parts.count == 3 ? " (\(parts[1].replacingOccurrences(of: "_", with: " ")), \(parts[2]))" : ""
    }

    /// Apple's own words about a refusal, when it gave any.
    private static func rejectionReason(_ text: String) -> String {
        let parts = rejectedDetail(text).split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        return parts.count == 2 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }
}
