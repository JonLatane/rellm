package org.rellm.core.feed

import com.google.protobuf.Timestamp
import org.rellm.core.RpcException
import rellm.Market.MarketProduct
import rellm.Market.MarketSubscription
import rellm.Market.PurchasePeriod
import rellm.Market.PurchaseType
import rellm.Permissions.Permission
import rellm.ServerConfigurationOuterClass.AppStoreConnectConfig
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import rellm.Users
import java.time.Instant

/**
 * The Market's admin side: the product form, how products are grouped for an admin, and a person's subscriptions as an admin (or they themself) sees
 * them. The web app's `Components/Pages/MarketPage.elm` and the iOS app's `Feed/MarketAdmin.swift` do the same: keep the three in step.
 */
object MarketAdmin {
    /** The kinds of product there are, in the order the Market lists them. */
    val types = listOf(
        PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE, PurchaseType.PURCHASE_TYPE_PERMISSIONS_ACCESS, PurchaseType.PURCHASE_TYPE_AI_GRANTS,
        PurchaseType.PURCHASE_TYPE_SUBDOMAIN, PurchaseType.PURCHASE_TYPE_RELLM_HOSTING,
    )
    val periods = listOf(PurchasePeriod.PURCHASE_PERIOD_MONTHLY, PurchasePeriod.PURCHASE_PERIOD_ANNUAL, PurchasePeriod.PURCHASE_PERIOD_INDEFINITE)

    /** ISO 4217 numeric codes a product can be priced in. */
    val currencies = listOf(
        840 to "USD - US Dollar", 978 to "EUR - Euro", 826 to "GBP - British Pound", 124 to "CAD - Canadian Dollar",
        36 to "AUD - Australian Dollar", 392 to "JPY - Japanese Yen", 756 to "CHF - Swiss Franc",
    )

    fun label(type: PurchaseType): String = when (type) {
        PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE -> "Media Storage"
        PurchaseType.PURCHASE_TYPE_PERMISSIONS_ACCESS -> "Extra Features"
        PurchaseType.PURCHASE_TYPE_AI_GRANTS -> "AI Access"
        PurchaseType.PURCHASE_TYPE_SUBDOMAIN -> "Rellm Subdomains"
        PurchaseType.PURCHASE_TYPE_RELLM_HOSTING -> "Rellm Hosting"
        else -> "Other"
    }

    fun label(period: PurchasePeriod): String = when (period) {
        PurchasePeriod.PURCHASE_PERIOD_MONTHLY -> "Monthly"
        PurchasePeriod.PURCHASE_PERIOD_ANNUAL -> "Yearly"
        else -> "One-Time"
    }

    fun currencyLabel(code: Int): String = currencies.firstOrNull { it.first == code }?.second ?: code.toString()

    fun amountLabel(currency: Int): String = if (currency == 392) "Amount (whole units, no decimal: 500 = ¥500)" else "Amount (in cents: 500 = $5.00)"

    /** What the App Store listing should cost: 18% more, rounded up, to cover Apple's 15% (`apple_price` in the backend). */
    fun appleAmount(amount: Int): Int = (((amount.toLong() and 0xFFFFFFFFL) * 118 + 99) / 100).coerceAtMost(0xFFFFFFFFL).toInt()

    data class Section(val type: PurchaseType, val products: List<MarketProduct>) {
        val title: String get() = label(type)
    }

    /** Every kind of product, the empty ones included (an admin can add to them), each by period and then price. A kind this app doesn't know comes last, if there is any. */
    fun sections(products: List<MarketProduct>): List<Section> {
        fun sorted(list: List<MarketProduct>) = list.sortedWith(
            compareBy({ p -> periods.indexOf(p.period).let { if (it < 0) periods.size else it } }, { it.amount.toLong() and 0xFFFFFFFFL }, { it.id }),
        )
        val known = types.map { type -> Section(type, sorted(products.filter { it.type == type })) }
        val others = products.filter { it.type !in types }
        return if (others.isEmpty()) known else known + Section(others.first().type, sorted(others))
    }

    /** The product with its place on the Market changed: off sale, or back on it. (The server keeps its own time.) */
    fun delisting(product: MarketProduct, delisted: Boolean): MarketProduct =
        product.toBuilder().apply { if (delisted) setDelistedAt(Timestamp.getDefaultInstance()) else setRelist(true) }.build()

    /** What a refused save of a product (or of a subscription, or a subdomain grant) means; null for what isn't about the Market. */
    fun message(error: Throwable): String? {
        if (error !is RpcException) return null
        if (error.isPermissionDenial) return "Only the server's admins can do that."
        return refusals[error.serverMessage.orEmpty()]
    }

    private val refusals = mapOf(
        "amount_required" to "Enter a price.",
        "currency_required" to "Choose a currency.",
        "name_required" to "Enter a name.",
        "details_do_not_match_type" to "The server doesn't take these details for this type of product.",
        "invalid_apple_product_id" to "An App Store product ID can only have letters, digits, periods and underscores.",
        "apple_product_id_taken" to "Another product already has that App Store product ID.",
        "permission_not_purchasable" to "One of these permissions can't be sold (moderation, admin and private-data permissions can't). Remove it and try again.",
        "manage_in_app_store" to "The App Store bills this subscription: only its owner can cancel it, in their App Store subscription settings.",
    )
}

/** The form for a new product, or for editing one. */
data class MarketProductDraft(
    val type: PurchaseType = PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE,
    val period: PurchasePeriod = PurchasePeriod.PURCHASE_PERIOD_MONTHLY,
    val amountText: String = "",
    val currency: Int = AppStoreAdmin.USD,
    val slotsText: String = "",
    val appleProductId: String = "",
    val storage: Size = Size(),
    val aiProviderId: String = "",
    val aiModels: List<String> = emptyList(),
    val aiTokensText: String = "",
    val databaseSize: Size = Size(),
    val objectStorageSize: Size = Size(),
    val hostingDescription: String = "",
    val name: String = "",
    val permissionsDescription: String = "",
    val permissions: List<Permission> = emptyList(),
) {
    /** A size typed as a number and a unit. */
    data class Size(val text: String = "", val unit: ByteUnit = ByteUnit.GIGABYTES) {
        val bytes: Long? get() = unit.bytesForText(text)

        companion object {
            fun of(bytes: Long): Size {
                if (bytes <= 0) return Size()
                val unit = listOf(ByteUnit.GIGABYTES, ByteUnit.MEGABYTES).firstOrNull { bytes >= it.bytes } ?: ByteUnit.KILOBYTES
                val value = bytes.toDouble() / unit.bytes
                // Every digit, so a size nobody touched is saved as it was.
                return Size(if (value == Math.rint(value)) value.toLong().toString() else value.toString(), unit)
            }
        }
    }

    val amount: Int? get() = amountText.trim().toUIntOrNull()?.takeIf { it > 0u }?.toInt()
    private val slots: Int? get() = if (slotsText.isBlank()) 0 else slotsText.trim().toUIntOrNull()?.toInt()
    private val tokens: Long get() = aiTokensText.trim().toLongOrNull()?.takeIf { it > 0 } ?: 0

    /** What the form still needs before it can be saved, if anything. */
    val problem: String?
        get() {
            if (amount == null) return "Enter the price as a whole number (${if (currency == 392) "yen" else "cents"})."
            if (slots == null) return "Available slots is a whole number; leave it blank for no limit."
            return when (type) {
                PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE -> if ((storage.bytes ?: 0) > 0) null else "Enter how much storage it gives."
                PurchaseType.PURCHASE_TYPE_AI_GRANTS -> when {
                    aiProviderId.isEmpty() -> "Choose an AI provider."
                    aiModels.isEmpty() -> "Choose at least one model."
                    tokens <= 0 -> "Enter how many tokens it gives."
                    else -> null
                }
                PurchaseType.PURCHASE_TYPE_RELLM_HOSTING ->
                    if ((databaseSize.bytes ?: 0) > 0 && (objectStorageSize.bytes ?: 0) > 0) null else "Enter the database and object storage sizes."
                PurchaseType.PURCHASE_TYPE_PERMISSIONS_ACCESS -> if (name.isBlank()) "Enter a name." else if (permissions.isEmpty()) "Add at least one permission." else null
                else -> null
            }
        }

    /** What the App Store should charge for it, while it has an App Store product ID. */
    val applePriceHint: String?
        get() {
            val amount = amount
            if (appleProductId.isBlank() || amount == null) return null
            return "Set the App Store price to ${Money.format(MarketAdmin.appleAmount(amount), currency)} " +
                "(18% above ${Money.format(amount, currency)}, to cover Apple's 15% fee)."
        }

    /** Another provider's models are other models. */
    fun choosingProvider(id: String) = if (id == aiProviderId) this else copy(aiProviderId = id, aiModels = emptyList())

    fun togglingModel(model: String) = copy(aiModels = if (model in aiModels) aiModels - model else aiModels + model)

    val addablePermissions: List<Permission> get() = PermissionSet.grantable.filter { it !in permissions }

    /**
     * The product to send: [existing] with what the form edits, so everything else about it (its ID, a field this app doesn't
     * know) stays. Its type and period are only chosen when it is made. [opened]: the product as the form was opened with it. An App Store product ID
     * nobody changed since stays [existing]'s: Create In App Store may have given it one while the form was open.
     */
    fun product(existing: MarketProduct = MarketProduct.getDefaultInstance(), opened: MarketProduct = existing): MarketProduct {
        val product = existing.toBuilder().setAmount(amount ?: 0).setCurrency(currency).setAvailableCount(slots ?: 0)
            // (Unset leaves it as it is, on sale or not: another page may have changed that.)
            .clearDelistedAt()
        if (appleProductId.trim() != opened.appleProductId) product.appleProductId = appleProductId.trim()
        // (A type or period a newer server has can't be set, only kept.)
        if (type != PurchaseType.UNRECOGNIZED) product.type = type
        if (period != PurchasePeriod.UNRECOGNIZED) product.period = period
        when (type) {
            PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE ->
                product.setMediaStorageSubscriptionDetails(product.mediaStorageSubscriptionDetails.toBuilder().setAllocationBytes(storage.bytes ?: 0))
            PurchaseType.PURCHASE_TYPE_AI_GRANTS -> product.setAiGrantSubscriptionDetails(
                product.aiGrantSubscriptionDetails.toBuilder().setAiProviderId(aiProviderId).clearModelNames().addAllModelNames(aiModels).setTokens(tokens),
            )
            PurchaseType.PURCHASE_TYPE_RELLM_HOSTING -> product.setRellmHostingSubscriptionDetails(
                product.rellmHostingSubscriptionDetails.toBuilder().setDbSizeBytes(databaseSize.bytes ?: 0).setObjectStorageSizeBytes(objectStorageSize.bytes ?: 0)
                    .setAdditionalDescription(hostingDescription),
            )
            PurchaseType.PURCHASE_TYPE_PERMISSIONS_ACCESS -> product.setPermissionsAccessSubscriptionDetails(
                product.permissionsAccessSubscriptionDetails.toBuilder().setName(name.trim()).setDescription(permissionsDescription)
                    .clearPermissions().addAllPermissions(permissions.filter { it != Permission.UNRECOGNIZED }),
            )
            PurchaseType.PURCHASE_TYPE_SUBDOMAIN -> product.setSubdomainSubscriptionDetails(product.subdomainSubscriptionDetails)
            else -> {}
        }
        return product.build()
    }

    companion object {
        fun of(product: MarketProduct): MarketProductDraft {
            val base = MarketProductDraft(
                type = product.type, period = product.period, amountText = product.amount.toUInt().toString(), currency = product.currency,
                slotsText = if (product.availableCount == 0) "" else product.availableCount.toUInt().toString(), appleProductId = product.appleProductId,
            )
            return when (product.detailsCase) {
                MarketProduct.DetailsCase.MEDIA_STORAGE_SUBSCRIPTION_DETAILS -> base.copy(storage = Size.of(product.mediaStorageSubscriptionDetails.allocationBytes))
                MarketProduct.DetailsCase.AI_GRANT_SUBSCRIPTION_DETAILS -> product.aiGrantSubscriptionDetails.let {
                    base.copy(aiProviderId = it.aiProviderId, aiModels = it.modelNamesList.toList(), aiTokensText = it.tokens.toString())
                }
                MarketProduct.DetailsCase.RELLM_HOSTING_SUBSCRIPTION_DETAILS -> product.rellmHostingSubscriptionDetails.let {
                    base.copy(databaseSize = Size.of(it.dbSizeBytes), objectStorageSize = Size.of(it.objectStorageSizeBytes), hostingDescription = it.additionalDescription)
                }
                MarketProduct.DetailsCase.PERMISSIONS_ACCESS_SUBSCRIPTION_DETAILS -> product.permissionsAccessSubscriptionDetails.let {
                    base.copy(name = it.name, permissionsDescription = it.description, permissions = it.permissionsList.toList())
                }
                else -> base
            }
        }
    }
}

/** The admin's own AI providers and the models each offers, to choose from in the product form. */
data class AIProviderChoice(val id: String, val name: String, val models: List<String>)

/** A person's subscription as they, or an admin, see it on their profile. */
data class ProfileSubscription(
    val item: SubscriptionItem,
    /** "Media Storage · Monthly · $5.00". */
    val title: String,
    val canceledAt: Instant?,
    val endedAt: Instant?,
    val billing: List<Billing>,
) {
    /** [text]: "$5.00 · Visa •••• 4242", "Refund $5.00 · App Store". */
    data class Billing(val date: Instant, val text: String)

    val id: String get() = item.id

    /** The server can end it: it is running, and isn't Apple's to end. */
    val canCancel: Boolean get() = item.state == SubscriptionItem.State.ACTIVE && !item.billedByApple
    val managedByApple: Boolean get() = item.billedByApple && item.state != SubscriptionItem.State.CANCELED

    companion object {
        fun of(subscription: MarketSubscription): ProfileSubscription {
            fun line(amount: Int, currency: Int, card: String?) = Money.format(amount, currency) + (card?.let { " · $it" } ?: "")
            fun card(brand: String, last4: String, viaAppStore: Boolean) = if (viaAppStore) "App Store" else "${brand.replaceFirstChar(Char::uppercase)} •••• $last4"
            return ProfileSubscription(
                item = MarketAdapter.subscription(subscription),
                title = "${MarketAdmin.label(subscription.type)} · ${MarketAdmin.label(subscription.period)} · ${Money.format(subscription.amount, subscription.currency)}",
                canceledAt = if (subscription.hasCanceledAt()) subscription.canceledAt.toInstant() else null,
                endedAt = if (subscription.hasServiceTerminatedAt()) subscription.serviceTerminatedAt.toInstant() else null,
                // A refund is kept with the purchase it is for. (Newest first, as the purchases are.)
                billing = subscription.billingHistoryList.flatMap { purchase ->
                    purchase.marketRefundsList.map { refund ->
                        Billing(
                            (if (refund.hasCreatedAt()) refund.createdAt else purchase.createdAt).toInstant(),
                            "Refund " + line(refund.amount, refund.currency, if (refund.hasMethod()) refund.method.let { card(it.cardBrand, it.cardLast4, it.viaAppStore) } else null),
                        )
                    } + purchase.marketPaymentsList.map { paid ->
                        Billing(
                            (if (paid.hasCreatedAt()) paid.createdAt else purchase.createdAt).toInstant(),
                            line(paid.amount, paid.currency, if (paid.hasMethod()) paid.method.let { card(it.cardBrand, it.cardLast4, it.viaAppStore) } else null),
                        )
                    }
                },
            )
        }
    }
}

/** A person's Rellm Subdomain as they, or an admin, see it. [address]: `jon.bullcity.social`; null while they hold none. */
data class ProfileSubdomain(val address: String?, val enabled: Boolean, val grantedByAdmin: Boolean, val subscribed: Boolean) {
    val why: String
        get() = when {
            subscribed && grantedByAdmin -> "Enabled by a subscription and by an admin"
            subscribed -> "Enabled by a subscription"
            grantedByAdmin -> "Enabled by an admin"
            else -> "Not enabled"
        }

    val adminActionTitle: String get() = if (grantedByAdmin) "Withdraw Admin-Enabled Subdomain" else "Enable Subdomain (No Subscription Needed)"

    companion object {
        fun of(subdomain: Users.UserSubdomain, host: String) = ProfileSubdomain(
            subdomain.settings.subdomain.takeIf { it.isNotEmpty() }?.let { "$it.$host" }, subdomain.enabled, subdomain.grantedByAdmin, subdomain.subscribed,
        )
    }
}

/** What a person holds on the Market. The server sends it only to them and to its admins. */
data class ProfileMarket(val subscriptions: List<ProfileSubscription>, val subdomain: ProfileSubdomain?)

/** The App Store section of the server's Market settings: the app purchases come from, and the App Store Connect API key ([privateKey] is write-only: blank keeps the saved one). */
data class AppStoreSettingsDraft(
    val enabled: Boolean, val bundleId: String, val allowSandbox: Boolean, val issuerId: String, val keyId: String, val privateKey: String = "",
) {
    /**
     * Writes what changed since the form was [opened] into the configuration as the server has it now, so a form left open can't write back older values
     * of what it never touched. The API key is sent only if it was touched.
     */
    fun apply(configuration: ServerConfiguration.Builder, opened: AppStoreSettingsDraft) {
        val apple = configuration.marketSettings.appleConfig.toBuilder()
        if (enabled != opened.enabled) apple.appleEnabled = enabled
        if (bundleId.trim() != opened.bundleId.trim()) apple.appleBundleId = bundleId.trim()
        if (allowSandbox != opened.allowSandbox) apple.appleAllowSandbox = allowSandbox
        configuration.marketSettings = configuration.marketSettings.toBuilder().setAppleConfig(apple).build()
        if (privateKey.isNotBlank() || issuerId.trim() != opened.issuerId.trim() || keyId.trim() != opened.keyId.trim()) {
            configuration.appStoreConnectConfig = AppStoreConnectConfig.newBuilder().setConnectIssuerId(issuerId.trim()).setConnectKeyId(keyId.trim()).setConnectPrivateKey(privateKey.trim()).build()
        }
    }

    companion object {
        fun of(configuration: ServerConfiguration): AppStoreSettingsDraft {
            val apple = configuration.marketSettings.appleConfig
            val connect = configuration.appStoreConnectConfig
            return AppStoreSettingsDraft(apple.appleEnabled, apple.appleBundleId, apple.appleAllowSandbox, connect.connectIssuerId, connect.connectKeyId)
        }

        /** Whether the server has a key to ask Apple with. */
        fun hasKey(configuration: ServerConfiguration): Boolean =
            configuration.hasAppStoreConnectConfig() && configuration.appStoreConnectConfig.let { it.usingEnvironment || it.connectPrivateKeySet }

        fun keySummary(configuration: ServerConfiguration): String {
            if (!configuration.hasAppStoreConnectConfig()) return "None"
            val connect = configuration.appStoreConnectConfig
            if (connect.usingEnvironment) return "In use from the server's environment (rellm deploy app_store_connect_key)"
            return connect.connectKeyId + if (connect.connectPrivateKeySet) " (private key saved)" else " (no private key)"
        }

        const val SANDBOX_NOTE = "Sandbox purchases (TestFlight, App Review) are free for anyone to make: leave this off on a live server except while testing."
        const val KEY_NOTE = "Optional. An App Store Connect API key (Users and Access, Integrations, App Store Connect API; role App Manager or Admin) lets this server connect itself to its app, create its products in the App Store and set their prices. The private key is never shown again once saved; leave it blank to keep the one saved. Clear all three fields to remove the key. Whoever runs the server can set the key up with \"rellm deploy app_store_connect_key\" instead; a key saved here is used in its place."
    }
}
