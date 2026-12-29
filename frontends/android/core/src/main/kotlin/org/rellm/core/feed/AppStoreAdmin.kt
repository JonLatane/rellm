package org.rellm.core.feed

import org.rellm.core.RpcException
import rellm.Market.AppStoreApp
import rellm.Market.AppleProductStatus
import rellm.Market.CreateAppleProductResponse
import rellm.Market.MarketProduct
import rellm.Market.PurchasePeriod
import rellm.Market.SetUpAppStoreResponse
import rellm.Market.SyncApplePriceResponse

/**
 * What a Market admin sees about products in App Store Connect: links to the pages of it that matter, how a product stands there, and what the
 * server's refusals mean. The same words as the web app's `Components/AppStoreConnect.elm` and the iOS app's `Feed/AppStoreAdmin.swift`: keep the
 * three in step.
 *
 * The addresses under an app ([appPage]) are the ones App Store Connect itself uses today; Apple documents none of them, so if one moves, an admin
 * lands on App Store Connect's own "not found" page.
 */
object AppStoreAdmin {
    const val USD = 840

    // Links

    data class Link(val title: String, val url: String)

    /** A page of the app with Apple's numeric ID [appId] ("" = unknown: the list of apps). */
    fun appPage(appId: String, page: String): String =
        if (appId.isEmpty() || !appId.all { it in '0'..'9' }) "https://appstoreconnect.apple.com/apps" else "https://appstoreconnect.apple.com/apps/$appId/distribution/$page"

    val apiKeysLink = Link("App Store Connect API keys", "https://appstoreconnect.apple.com/access/integrations/api")
    val agreementsLink = Link("Agreements with Apple (the Paid Apps Agreement has to be active)", "https://appstoreconnect.apple.com/business")
    val notificationsHelpLink = Link(
        "Apple's help: server notification URLs",
        "https://developer.apple.com/help/app-store-connect/configure-in-app-purchase-settings/enter-server-urls-for-app-store-server-notifications",
    )
    val reviewHelpLink = Link(
        "Apple's help: submitting for review",
        "https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-in-app-purchase",
    )

    fun appInfoLink(appId: String) = Link("This app in App Store Connect (App Information has its server notification URLs)", appPage(appId, "info"))

    /** Where a product is in App Store Connect: a one-time one under In-App Purchases, any other under Subscriptions. */
    fun productsLink(appId: String, period: PurchasePeriod) =
        if (period == PurchasePeriod.PURCHASE_PERIOD_INDEFINITE) Link("In-app purchases in App Store Connect", appPage(appId, "iaps"))
        else Link("Subscriptions in App Store Connect", appPage(appId, "subscriptions"))

    // Connecting the app

    /** Whether an app's notifications go somewhere other than [notificationUrl], so using it here takes them away from there. */
    fun needsReplacing(notificationUrl: String, app: AppStoreApp): Boolean =
        listOf(app.notificationUrl, app.sandboxNotificationUrl).any { it.isNotEmpty() && it != notificationUrl }

    /** Where an app's server notifications go now, for an admin choosing one. */
    fun appStatus(notificationUrl: String, app: AppStoreApp): String = when {
        needsReplacing(notificationUrl, app) -> "Its notifications go to " +
            if (app.notificationUrl.isNotEmpty() && app.notificationUrl != notificationUrl) app.notificationUrl else app.sandboxNotificationUrl
        app.notificationUrl.isEmpty() || app.sandboxNotificationUrl.isEmpty() -> "Its notifications aren't set up yet"
        else -> "Its notifications come to this server"
    }

    fun useAppTitle(notificationUrl: String, app: AppStoreApp): String =
        if (needsReplacing(notificationUrl, app)) "Use This App, Moving Its Notifications Here" else "Use This App"

    fun connectedText(response: SetUpAppStoreResponse): String =
        "Connected to ${response.configuredBundleId}. The App Store is on here, and the app's notifications come to ${response.notificationUrl}. " +
            "Next: \"Create In App Store\" on the products of the Market page."

    // A product's status

    /** What the server last read about [product] in App Store Connect, unless it was about another App Store product ID. */
    fun statusOf(product: MarketProduct, statuses: List<AppleProductStatus>): AppleProductStatus? =
        statuses.firstOrNull { it.marketProductId == product.id && it.appleProductId == product.appleProductId }

    /** Whether "Create In App Store" has something to do for a product: it isn't there, or was left without a price. (Only a price in US dollars can be turned into Apple's.) */
    fun canCreate(product: MarketProduct, statuses: List<AppleProductStatus>): Boolean {
        if (product.currency != USD) return false
        if (product.appleProductId.isEmpty()) return true
        val status = statusOf(product, statuses) ?: return false
        return status.state.isEmpty() || (!status.hasPrice() && !status.hasNextPrice())
    }

    /** The products "Create All" is for: the ones on sale here that [canCreate]. */
    fun creatable(products: List<MarketProduct>, statuses: List<AppleProductStatus>): List<MarketProduct> =
        products.filter { !it.hasDelistedAt() && canCreate(it, statuses) }

    /**
     * [state]: where a product is on its way through App Review; [next]: what there is to do about it, if anything; [price]: its US price (nothing to
     * say of one that isn't there); [needsSubmitting]: Apple's page about submitting helps.
     */
    data class ProductStatus(val state: String, val next: String?, val price: String?, val needsSubmitting: Boolean)

    fun productStatus(product: MarketProduct, status: AppleProductStatus): ProductStatus {
        val (state, next) = when (status.state) {
            "" -> "Not in App Store Connect" to null
            "MISSING_METADATA" -> "Missing information" to
                if (status.hasHasReviewScreenshot() && !status.hasReviewScreenshot) "Add a screenshot for App Review in App Store Connect, then submit it."
                else "Open it in App Store Connect to see what App Review still needs."
            "READY_TO_SUBMIT" -> "Ready to submit" to "Submit it for review in App Store Connect (an app's first one goes with a new version of the app)."
            "WAITING_FOR_REVIEW" -> "Waiting for review" to null
            "IN_REVIEW" -> "In review" to null
            "DEVELOPER_ACTION_NEEDED" -> "Needs a change" to "App Review asked for something: see App Store Connect."
            "PENDING_BINARY_APPROVAL" -> "Waiting for the app's own approval" to null
            "APPROVED" -> "Approved" to null
            "DEVELOPER_REMOVED_FROM_SALE" -> "Removed from sale" to "It was taken off sale in App Store Connect."
            "REMOVED_FROM_SALE" -> "Removed from sale by Apple" to "See App Store Connect for the reason."
            "REJECTED" -> "Rejected" to "See App Store Connect for the reason."
            // One Apple has added since, in its own words.
            else -> status.state.lowercase().replace('_', ' ').replaceFirstChar(Char::uppercase) to null
        }
        return ProductStatus(state, next, if (status.state.isEmpty()) null else statusPrice(product, status), status.state in setOf("MISSING_METADATA", "READY_TO_SUBMIT"))
    }

    /**
     * The US price, and what the Market price comes to there when that is something else: Apple only sells at certain prices, so one a little above it
     * is as close as it gets, and one below it means the Market price has gone up since. A price that is scheduled is the one compared.
     */
    private fun statusPrice(product: MarketProduct, status: AppleProductStatus): String {
        if (!status.hasPrice() && !status.hasNextPrice()) return "No US price set"
        val shown = (if (status.hasPrice()) "${money(status.price, USD)} in the US" else "No US price yet") +
            (if (status.hasNextPrice()) ", ${money(status.nextPrice, USD)} from ${status.nextPriceStarts}" else "")
        val price = if (status.hasNextPrice()) status.nextPrice else status.price
        val wanted = product.appleAmount.toLong() and 0xFFFFFFFFL
        if (product.currency != USD || wanted == 0L || price == wanted) return shown
        return if (price < wanted) "$shown, below the Market price plus 18% (${money(wanted, USD)}): set the App Store price again"
        else "$shown (the Market price plus 18% is ${money(wanted, USD)})"
    }

    private fun money(amount: Long, currency: Int): String = Money.format(amount.coerceIn(0, 0xFFFFFFFFL).toInt(), currency)

    // What an action did

    fun createdText(response: CreateAppleProductResponse): String =
        if (response.alreadyExisted) "It was in the App Store already; anything missing was added." else "Created in the App Store."

    fun priceSetText(response: SyncApplePriceResponse, currency: Int): String =
        "Set to ${money(response.price, currency)} in the US App Store" +
            (if (response.price == response.requestedPrice) "" else " (the closest price Apple sells above ${money(response.requestedPrice, currency)})") +
            (if (response.existingSubscribersKeepPrice) ". People already subscribed keep their price." else ".")

    /** What replaces a one-time product's price schedule, said before "Set App Store Price" does it. */
    const val PRICE_NOTE = "Sets the US App Store price. For a one-time product this replaces its whole price schedule in App Store Connect (regional overrides and scheduled changes are removed)."

    /** Whether a price couldn't be set because the product isn't there: then it can be created. */
    fun isMissing(error: Throwable): Boolean = (error as? RpcException)?.serverMessage?.contains("app_store_product_not_found") ?: false

    // Errors

    /** What a failed `SetUpAppStore`, `CreateAppleProduct`, `SyncApplePrice` or `GetAppleProductStatuses` means; null for what isn't about the App Store (a session that ended, no connection at all). */
    fun message(error: Throwable): String? = when {
        error is RpcException && error.isPermissionDenial -> "Only the server's admins can do that."
        error is RpcException && error.code == RpcException.UNIMPLEMENTED -> "This server doesn't support that yet."
        error is RpcException && (error.code == RpcException.UNAUTHENTICATED || error.serverMessage.isNullOrEmpty()) -> null
        error is RpcException -> errorText(error.serverMessage.orEmpty())
        // The work goes on at the server (and Apple) when only the answer is lost.
        error is java.io.IOException || (error is org.rellm.core.ClientException && error !is org.rellm.core.DestinationRefusedException) ->
            "The connection was lost before the server answered. It may have finished: refresh the App Store status, and try again if anything is missing."
        else -> null
    }

    fun errorText(encoded: String): String {
        // gRPC percent-encodes an error's text ('+' is itself).
        val text = try { java.net.URLDecoder.decode(encoded.replace("+", "%2B"), "UTF-8") } catch (e: IllegalArgumentException) { encoded }
        if (REJECTED in text) {
            val reason = rejectionReason(text)
            return "App Store Connect refused the request${rejection(text)}." +
                if (reason.isEmpty()) " Check the API key's access (App Manager or Admin), that the Paid Apps Agreement is active (App Store Connect, Business, Agreements), and the product there."
                else " Apple's reason: $reason"
        }
        return meanings.firstOrNull { it.first in text }?.second ?: text
    }

    private const val REJECTED = "app_store_connect_rejected"

    private val meanings = listOf(
        "app_store_connect_not_configured" to "Add the App Store Connect API key on the server's Market tab (or with \"rellm deploy app_store_connect_key\") first.",
        "apple_not_configured" to "Connect the App Store on the server's Market tab first.",
        "apple_price_needs_usd" to "App Store prices are set from a US-dollar price: this product is priced in another currency.",
        "app_store_product_not_found" to "App Store Connect has no app or product with these identifiers.",
        "app_store_product_mismatch" to "App Store Connect already has a product with this ID, of another length or type. Give this product another App Store product ID (Edit), then try again.",
        "app_store_app_not_found" to "The API key's team has no app with this bundle ID. Choose the app on the server's Market tab.",
        "app_store_notification_url_in_use" to "The app's notifications go to another server.",
        "app_store_needs_public_host" to "Apple can't reach this server: it has no public address. Set its hosts on the CDN tab, or open this page at its public address.",
        "app_store_price_unavailable" to "Apple sells no price point at or above that price.",
        "app_store_connect_busy" to "Apple's hourly limit on requests is used up. Try again later: it goes on from where it stopped.",
        "app_store_connect_unreachable" to "App Store Connect couldn't be reached. Try again in a moment: it goes on from where it stopped.",
        "apple_product_id_changed" to "The product was edited meanwhile. Reload the page and try again.",
    )

    private fun rejectedDetail(text: String) = text.substringAfter(REJECTED, "")

    /** The step and status in `app_store_connect_rejected:subscription_price:409 <Apple's reason>`, as " (subscription price, 409)". */
    private fun rejection(text: String): String {
        val parts = rejectedDetail(text).substringBefore(' ').split(':')
        return if (parts.size == 3) " (${parts[1].replace('_', ' ')}, ${parts[2]})" else ""
    }

    /** Apple's own words about a refusal, when it gave any. */
    private fun rejectionReason(text: String): String = rejectedDetail(text).substringAfter(' ', "").trim()
}
