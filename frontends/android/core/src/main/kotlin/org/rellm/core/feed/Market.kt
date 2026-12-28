package org.rellm.core.feed

import rellm.Market
import java.time.Instant
import kotlin.math.pow

object ByteFormat {
    fun string(bytes: Long): String {
        val units = listOf("B", "KB", "MB", "GB", "TB", "PB")
        var value = bytes.toDouble()
        var unit = 0
        while (value >= 1024 && unit < units.lastIndex) { value /= 1024; unit++ }
        if (unit == 0) return "$bytes B"
        // One decimal, none when it would be ".0" ("2 GB", "1.5 GB").
        val rounded = Math.round(value * 10) / 10.0
        val text = if (rounded == Math.rint(rounded)) rounded.toLong().toString() else "%.1f".format(rounded)
        return "$text ${units[unit]}"
    }
}

object Money {
    private class Info(val symbol: String, val decimals: Int)

    // ISO 4217 numeric codes, as the server stores them.
    private val currencies = mapOf(
        840 to Info("$", 2), 978 to Info("€", 2), 826 to Info("£", 2), 392 to Info("¥", 0), 124 to Info("CA$", 2),
        36 to Info("A$", 2), 756 to Info("CHF ", 2), 156 to Info("CN¥", 2), 410 to Info("₩", 0), 356 to Info("₹", 2),
        484 to Info("MX$", 2), 986 to Info("R$", 2), 752 to Info("SEK ", 2), 578 to Info("NOK ", 2), 208 to Info("DKK ", 2),
        554 to Info("NZ$", 2), 702 to Info("S$", 2), 344 to Info("HK$", 2), 985 to Info("PLN ", 2),
    )

    fun format(amount: Int, currency: Int): String {
        val info = currencies[currency] ?: return "$amount (currency $currency)"
        val value = amount.toLong() and 0xFFFFFFFFL
        if (info.decimals == 0) return "${info.symbol}$value"
        val divisor = 10.0.pow(info.decimals).toLong()
        return "${info.symbol}${value / divisor}.${"%02d".format(value % divisor)}"
    }
}

enum class PurchaseKind(val title: String) {
    MEDIA_STORAGE("Media storage"), AI_GRANTS("AI access"), HOSTING("Rellm hosting"), PERMISSIONS("Account access"), SUBDOMAIN("Subdomain"), UNKNOWN("Product")
}

enum class PurchasePeriodKind(val suffix: String) { ONCE(""), ANNUAL(" / year"), MONTHLY(" / month") }

data class MarketProductItem(
    val id: String,
    val kind: PurchaseKind,
    val title: String,
    val summary: String,
    val amount: Int,
    val currency: Int,
    val period: PurchasePeriodKind,
    val available: Int?,
    val sold: Int,
    val delisted: Boolean,
) {
    val soldOut: Boolean get() = available?.let { sold >= it } ?: false

    /** Hosting asks for a domain and sizes: set up on the web. */
    val needsWebForm: Boolean get() = kind == PurchaseKind.HOSTING

    val price: String get() = Money.format(amount, currency) + period.suffix

    /** "3 of 10 left" for a limited product. */
    val stockText: String? get() = available?.let { "${maxOf(0, it - sold)} of $it left" }
}

data class SubscriptionItem(
    val id: String,
    val productId: String = "",
    val kind: PurchaseKind,
    val title: String,
    val summary: String,
    val state: State,
    val price: String,
    val renewsAt: Instant? = null,
    val billedByApple: Boolean = false,
) {
    enum class State { ACTIVE, ENDS_AT_RENEWAL, CANCELED }

    /** "Active · $5 / month · renews Mar 9" -- the row's detail line. */
    fun detail(zone: java.time.ZoneId = java.time.ZoneId.systemDefault()): String {
        val parts = mutableListOf(stateText, price)
        renewsAt?.let { parts += "${if (state == State.ACTIVE) "renews" else "ends"} ${java.time.format.DateTimeFormatter.ofPattern("MMM d, yyyy").format(it.atZone(zone))}" }
        return parts.joinToString(" · ")
    }

    companion object {
        /** Where a subscription bought in the iOS/macOS app is canceled (iOS: `SubscriptionItem.appStoreManagementURL`). */
        const val APP_STORE_MANAGEMENT_URL = "https://apps.apple.com/account/subscriptions"
    }

    val stateText: String get() = when (state) { State.ACTIVE -> "Active"; State.ENDS_AT_RENEWAL -> "Ends at renewal"; State.CANCELED -> "Canceled" }
}

data class AIModelItem(val name: String, val provider: String, val granted: Boolean) {
    val id: String get() = "$provider/$name"
}

data class AccountDetails(
    val storageUsed: Long? = null,
    val storageLimit: Long? = null,
    val subscriptions: List<SubscriptionItem> = emptyList(),
    val aiModels: List<AIModelItem> = emptyList(),
    val failed: Set<String> = emptySet(),
) {
    val storageFraction: Double? get() = if (storageUsed != null && storageLimit != null && storageLimit > 0) minOf(1.0, storageUsed.toDouble() / storageLimit) else null

    val storageText: String?
        get() {
            val used = storageUsed ?: return null
            return if (storageLimit != null && storageLimit > 0) "${ByteFormat.string(used)} of ${ByteFormat.string(storageLimit)} used" else "${ByteFormat.string(used)} used"
        }
}

object MarketAdapter {
    fun kind(type: Market.PurchaseType) = when (type) {
        Market.PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE -> PurchaseKind.MEDIA_STORAGE
        Market.PurchaseType.PURCHASE_TYPE_AI_GRANTS -> PurchaseKind.AI_GRANTS
        Market.PurchaseType.PURCHASE_TYPE_RELLM_HOSTING -> PurchaseKind.HOSTING
        Market.PurchaseType.PURCHASE_TYPE_PERMISSIONS_ACCESS -> PurchaseKind.PERMISSIONS
        Market.PurchaseType.PURCHASE_TYPE_SUBDOMAIN -> PurchaseKind.SUBDOMAIN
        else -> PurchaseKind.UNKNOWN
    }

    fun period(period: Market.PurchasePeriod) = when (period) {
        Market.PurchasePeriod.PURCHASE_PERIOD_ANNUAL -> PurchasePeriodKind.ANNUAL
        Market.PurchasePeriod.PURCHASE_PERIOD_MONTHLY -> PurchasePeriodKind.MONTHLY
        else -> PurchasePeriodKind.ONCE
    }

    fun product(p: Market.MarketProduct): MarketProductItem {
        val kind = kind(p.type)
        val (title, summary) = when (kind) {
            PurchaseKind.MEDIA_STORAGE -> {
                val bytes = if (p.hasMediaStorageSubscriptionDetails()) p.mediaStorageSubscriptionDetails.allocationBytes else null
                (bytes?.let { "${ByteFormat.string(it)} of media storage" } ?: kind.title) to "More room for your uploads."
            }
            PurchaseKind.AI_GRANTS -> {
                val d = if (p.hasAiGrantSubscriptionDetails()) p.aiGrantSubscriptionDetails else null
                val what = d?.modelNamesList?.takeIf { it.isNotEmpty() }?.joinToString(", ") ?: "AI models"
                "AI access" to (d?.let { "${it.tokens} tokens on $what" } ?: what)
            }
            PurchaseKind.PERMISSIONS -> {
                val d = if (p.hasPermissionsAccessSubscriptionDetails()) p.permissionsAccessSubscriptionDetails else null
                (d?.name?.takeIf { it.isNotEmpty() } ?: kind.title) to (d?.description ?: "")
            }
            PurchaseKind.HOSTING -> kind.title to "Your own Rellm server, hosted for you. Set up on the web."
            PurchaseKind.SUBDOMAIN -> kind.title to "Your own address on this server."
            PurchaseKind.UNKNOWN -> kind.title to ""
        }
        return MarketProductItem(
            p.id, kind, title, summary, p.amount, p.currency, period(p.period), if (p.availableCount == 0) null else p.availableCount, p.soldCount, p.hasDelistedAt(),
        )
    }

    fun subscription(s: Market.MarketSubscription): SubscriptionItem {
        val item = product(s.marketProduct)
        val state = when (s.state) {
            Market.MarketSubscriptionState.SUBSCRIPTION_ACTIVE -> SubscriptionItem.State.ACTIVE
            Market.MarketSubscriptionState.SUBSCRIPTION_ACTIVE_BUT_CANCELED -> SubscriptionItem.State.ENDS_AT_RENEWAL
            else -> SubscriptionItem.State.CANCELED
        }
        return SubscriptionItem(
            s.id, item.id, kind(s.type), item.title, item.summary, state, Money.format(s.amount, s.currency) + period(s.period).suffix,
            if (s.hasRenewsAt()) s.renewsAt.toInstant() else null, s.billedBy == Market.PaymentProvider.PAYMENT_PROVIDER_APPLE,
        )
    }
}
