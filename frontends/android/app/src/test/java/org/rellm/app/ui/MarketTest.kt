package org.rellm.app.ui

import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Column
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.performTextReplacement
import com.google.protobuf.Timestamp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.rellm.app.FakeServer
import org.rellm.core.feed.PermissionSet
import rellm.AiProviders
import rellm.Market
import rellm.Market.MarketProduct
import rellm.Market.PurchasePeriod
import rellm.Market.PurchaseType
import rellm.Permissions.Permission
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import rellm.Users

/** The Market: what an admin can do with its products, what a buyer sees, and a person's subscriptions on their profile. */
class MarketTest : PageTest() {
    private fun product(id: String, type: PurchaseType = PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE, period: PurchasePeriod = PurchasePeriod.PURCHASE_PERIOD_MONTHLY) =
        MarketProduct.newBuilder().setId(id).setType(type).setPeriod(period).setAmount(500).setCurrency(840)

    private val storage = product("storage").setMediaStorageSubscriptionDetails(Market.MediaStorageSubscriptionDetails.newBuilder().setAllocationBytes(5L shl 30)).build()

    private fun market(vararg products: MarketProduct, apple: Boolean = false) {
        app // launched
        server.on("GetMarketProducts") { Market.GetMarketProductsResponse.newBuilder().addAllMarketProducts(products.toList()).build() }
        server.on("CreateMarketProduct") { MarketProduct.parseFrom(it.body).toBuilder().setId("made").build() }
        server.on("UpdateMarketProduct") { call -> MarketProduct.parseFrom(call.body).let { p -> if (p.relist) p.toBuilder().clearDelistedAt().clearRelist().build() else p } }
        if (apple) {
            val settings = FakeServer.configuration.marketSettings.toBuilder()
                .setAppleConfig(rellm.ServerConfigurationOuterClass.AppleConfig.newBuilder().setAppleEnabled(true).setAppleBundleId("org.test.app").setAppleAppId("123"))
            server.on("GetServerConfiguration") { FakeServer.configuration.toBuilder().setMarketSettings(settings).build() }
        }
    }

    private fun page() = show { ErrorHost { MarketPage() } }

    private fun sentProduct(after: Int = 0, method: String = "UpdateMarketProduct") = MarketProduct.parseFrom(nextCall(method, after).body)

    private fun choose(current: String, option: String) { tap(current); tap(hasText(option) and hasClickAction()) }

    private val save = hasText("Save") and hasClickAction()
    private val add = hasText("Add Product") and hasClickAction()

    @Test fun aNewStorageProductIsMade() {
        market()
        page()
        see("You have not added any products of this type yet.")
        tap("+ New Product")
        see("New Product")
        see("Enter the price as a whole number (cents).")
        assertFalse(enabled(add))
        fill("Amount", "750")
        see("Enter how much storage it gives.")
        fill("Available slots", "x")
        see("Available slots is a whole number")
        fill("Available slots", "12")
        tap("GB")
        tap(hasText("MB") and hasClickAction())
        fill("App Store product ID", "org.test.big")
        see("Set the App Store price to \$8.85")
        choose("Period: Monthly", "Yearly")
        // The size field has no label of its own.
        val fields = app.onAllNodes(androidx.compose.ui.test.hasSetTextAction())
        fields[fields.fetchSemanticsNodes().lastIndex].performTextReplacement("3")
        tap(add)
        val sent = sentProduct(method = "CreateMarketProduct")
        assertEquals(750, sent.amount)
        assertEquals(12, sent.availableCount)
        assertEquals(PurchasePeriod.PURCHASE_PERIOD_ANNUAL, sent.period)
        assertEquals(3L shl 20, sent.mediaStorageSubscriptionDetails.allocationBytes)
        assertEquals("org.test.big", sent.appleProductId)
        see("App Store product ID org.test.big")
    }

    @Test fun aProductIsEditedDelistedAndRelisted() {
        market(storage)
        page()
        tap("Edit")
        see("A product's type and period can't be changed.")
        server.refuse("UpdateMarketProduct", "amount_required")
        fill("Amount", "900")
        tap(save)
        see("Enter a price.")
        server.accept("UpdateMarketProduct")
        server.on("UpdateMarketProduct") { MarketProduct.parseFrom(it.body) }
        tap(save)
        assertEquals(900, sentProduct(1).amount)
        see("\$9.00")
        server.on("UpdateMarketProduct") { call ->
            val p = MarketProduct.parseFrom(call.body)
            if (p.relist) storage else storage.toBuilder().setDelistedAt(Timestamp.getDefaultInstance()).build()
        }
        tap("Delist")
        assertTrue(sentProduct(2).hasDelistedAt())
        see("Delisted")
        tap("Relist")
        assertTrue(sentProduct(3).relist)
        find(hasText("Delist") and hasClickAction())
        server.refuse("UpdateMarketProduct", "no", 7)
        tap("Delist")
        see("Only the server's admins can do that.")
    }

    @Test fun anAIProductPicksAProviderAndModels() {
        market()
        server.refuse("GetAIProviders", "broken")
        page()
        tap("+ New Product")
        choose("Type: Media Storage", "AI Access")
        see("The server refused: broken")
        server.on("GetAIProviders") {
            AiProviders.GetAIProvidersResponse.newBuilder().addProviders(AiProviders.AIProvider.newBuilder().setId("p1").setName("Robo"))
                .addAiModels(AiProviders.AIModel.newBuilder().setModelName("small").setProvider(AiProviders.AIProvider.newBuilder().setId("p1"))).build()
        }
        tap("Retry")
        tap("AI provider: Select an AI Provider")
        tap(hasText("Robo") and hasClickAction())
        fill("Amount", "100")
        see("Choose at least one model.")
        tap("small")
        fill("Tokens", "5000")
        tap(add)
        val sent = sentProduct(method = "CreateMarketProduct").aiGrantSubscriptionDetails
        assertEquals("p1", sent.aiProviderId)
        assertEquals(listOf("small"), sent.modelNamesList)
        assertEquals(5000, sent.tokens)
    }

    @Test fun anAIProductWithNoProvidersSaysSo() {
        market()
        page()
        tap("+ New Product")
        choose("Type: Media Storage", "AI Access")
        see("You have no AI providers configured yet.")
        tap("Cancel")
        assertFalse(shows("New Product\n"))
    }

    @Test fun hostingPermissionsAndSubdomainProductsHaveTheirOwnFields() {
        market()
        page()
        tap("+ New Product")
        fill("Amount", "100")
        choose("Type: Media Storage", "Extra Features")
        see("Enter a name.")
        fill("Name", "Uploader")
        fill("Description (Markdown)", "More things.")
        see("Add at least one permission.")
        tap("+ Add Permission")
        tap(hasText(PermissionSet.label(Permission.PUBLISH_POSTS_GLOBALLY)) and hasClickAction())
        tap("+ Add Permission")
        tap(hasText(PermissionSet.label(Permission.PUBLISH_EVENTS_GLOBALLY)) and hasClickAction())
        tap(hasContentDescription("Remove ${PermissionSet.label(Permission.PUBLISH_EVENTS_GLOBALLY)}"))
        tap(add)
        val permissions = sentProduct(method = "CreateMarketProduct").permissionsAccessSubscriptionDetails
        assertEquals("Uploader", permissions.name)
        assertEquals("More things.", permissions.description)
        assertEquals(listOf(Permission.PUBLISH_POSTS_GLOBALLY), permissions.permissionsList)

        tap("+ New Product")
        fill("Amount", "100")
        choose("Type: Media Storage", "Rellm Hosting")
        see("Enter the database and object storage sizes.")
        val sizes = app.onAllNodes(androidx.compose.ui.test.hasSetTextAction())
        // Price, slots, App Store ID, then the two sizes and the description.
        sizes[3].performTextReplacement("2")
        sizes[4].performTextReplacement("4")
        fill("Additional description", "Fast.")
        tap(add)
        val hosting = sentProduct(1, "CreateMarketProduct").rellmHostingSubscriptionDetails
        assertEquals(2L shl 30, hosting.dbSizeBytes)
        assertEquals(4L shl 30, hosting.objectStorageSizeBytes)
        assertEquals("Fast.", hosting.additionalDescription)

        tap("+ New Product")
        choose("Type: Media Storage", "Rellm Subdomains")
        see("A subdomain has no settings of its own")
    }

    private fun status(id: String, appleId: String, state: String) = Market.AppleProductStatus.newBuilder().setMarketProductId(id).setAppleProductId(appleId).setState(state)

    @Test fun productsAreCreatedAndPricedInTheAppStore() {
        val sold = storage.toBuilder().setAppleProductId("org.test.storage").setAppleAmount(590).setPeriod(PurchasePeriod.PURCHASE_PERIOD_INDEFINITE).build()
        val a = product("a").setMediaStorageSubscriptionDetails(storage.mediaStorageSubscriptionDetails).build()
        val b = a.toBuilder().setId("b").build()
        market(sold, a, b, apple = true)
        server.on("GetAppleProductStatuses") {
            Market.GetAppleProductStatusesResponse.newBuilder().addStatuses(status("storage", "org.test.storage", "READY_TO_SUBMIT").setPrice(599)).build()
        }
        server.on("SyncApplePrice") { Market.SyncApplePriceResponse.newBuilder().setPrice(599).setRequestedPrice(590).build() }
        server.on("CreateAppleProduct") { call ->
            val id = Market.CreateAppleProductRequest.parseFrom(call.body).marketProductId
            Market.CreateAppleProductResponse.newBuilder().setMarketProduct((if (id == "a") a else b).toBuilder().setAppleProductId("org.test.$id")).build()
        }
        page()
        see("App Store: Ready to submit")
        see("\$5.99 in the US (the Market price plus 18% is \$5.90)")
        see("For a one-time product this replaces its whole price schedule")
        tap("Set App Store Price")
        see("Set to \$5.99 in the US App Store (the closest price Apple sells above \$5.90).")
        assertEquals("storage", Market.SyncApplePriceRequest.parseFrom(server.last("SyncApplePrice").body).marketProductId)
        tap("Create All 2 In App Store")
        see("App Store product ID org.test.b")
        see("Created in the App Store.")
        assertEquals(listOf("a", "b"), server.calls.filter { it.method == "CreateAppleProduct" }.map { Market.CreateAppleProductRequest.parseFrom(it.body).marketProductId })
        val asked = server.count("GetAppleProductStatuses")
        tap("Refresh App Store Status")
        nextCall("GetAppleProductStatuses", asked)
    }

    @Test fun whatTheAppStoreRefusesIsShownAndAMissingProductCanBeCreated() {
        val sold = storage.toBuilder().setAppleProductId("org.test.storage").setAppleAmount(590).build()
        val other = product("other").setMediaStorageSubscriptionDetails(storage.mediaStorageSubscriptionDetails).build()
        market(sold, other, apple = true)
        server.refuse("GetAppleProductStatuses", "app_store_connect_busy")
        server.refuse("SyncApplePrice", "app_store_product_not_found")
        server.refuse("CreateAppleProduct", "app_store_price_unavailable")
        page()
        see("Couldn't read the App Store status. Apple's hourly limit on requests is used up.")
        tap("Set App Store Price")
        see("App Store Connect has no app or product with these identifiers.")
        // It can be created now, being one the App Store doesn't have.
        tapTopmost(hasText("Create In App Store") and hasClickAction(), 2)
        see("Apple sells no price point at or above that price.")
        assertEquals(1, server.count("CreateAppleProduct"))
    }

    // What a buyer sees

    /** Before the app starts, so that it never learns the reader is an admin. */
    private fun subscriber() {
        server.on("GetCurrentUser") { FakeServer.reader.toBuilder().clearPermissions().build() }
        app.runOnUiThread { model.refreshAdminState() }
        app.waitUntil(15_000) { model.adminAccountIds.value.isEmpty() }
    }

    @Test fun aBuyerSeesProductsAndTheirSubscriptions() {
        val full = product("full").setAvailableCount(1).setSoldCount(1).setMediaStorageSubscriptionDetails(storage.mediaStorageSubscriptionDetails).build()
        subscriber()
        market(storage, full)
        fun subscription(id: String, apple: Boolean) = Market.MarketSubscription.newBuilder().setId(id).setType(PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE)
            .setPeriod(PurchasePeriod.PURCHASE_PERIOD_MONTHLY).setAmount(500).setCurrency(840)
            .setBilledBy(if (apple) Market.PaymentProvider.PAYMENT_PROVIDER_APPLE else Market.PaymentProvider.PAYMENT_PROVIDER_STRIPE).build()
        server.on("GetMarketSubscriptions") { Market.GetMarketSubscriptionsResponse.newBuilder().addMarketSubscriptions(subscription("s", true)).build() }
        page()
        see("Your Subscriptions")
        tap("Manage at Apple")
        see("Products")
        see("Sold out")
        tap("Buy on the web")
        see("Purchases are completed on ${FakeServer.HOST}")
        assertFalse(shows("+ New Product"))
    }

    @Test fun anEmptyOrBrokenMarketSaysSo() {
        subscriber()
        market()
        server.refuse("GetMarketProducts", "down")
        page()
        see("Server error")
        server.accept("GetMarketProducts")
        tap("Retry")
        see("Nothing for sale")
    }

    // A person's subscriptions on their profile

    private fun friendHolds(vararg subscriptions: Market.MarketSubscription, subdomain: Users.UserSubdomain? = null) {
        server.on("GetUsers") {
            val user = FakeServer.friend.toBuilder().addAllMarketSubscriptions(subscriptions.toList())
            subdomain?.let { user.setSubdomain(it) }
            Users.GetUsersResponse.newBuilder().addUsers(user).build()
        }
    }

    private fun section(isSelf: Boolean = false, isAdmin: Boolean = true) = show {
        Column(Modifier.verticalScroll(rememberScrollState())) { ErrorHost { Column { ProfileMarketSection(FakeServer.HOST, "friend", account.id, isSelf, isAdmin) } } }
    }

    private fun subscription(id: String, apple: Boolean = false, canceled: Boolean = false) = Market.MarketSubscription.newBuilder().setId(id)
        .setType(PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE).setPeriod(PurchasePeriod.PURCHASE_PERIOD_MONTHLY).setAmount(500).setCurrency(840)
        .setBilledBy(if (apple) Market.PaymentProvider.PAYMENT_PROVIDER_APPLE else Market.PaymentProvider.PAYMENT_PROVIDER_STRIPE)
        .setState(if (canceled) Market.MarketSubscriptionState.SUBSCRIPTION_CANCELED else Market.MarketSubscriptionState.SUBSCRIPTION_ACTIVE)
        .apply { if (canceled) setCanceledAt(Timestamp.newBuilder().setSeconds(1_700_000_000)).setServiceTerminatedAt(Timestamp.newBuilder().setSeconds(1_700_100_000)) }
        .addBillingHistory(
            Market.MarketPurchase.newBuilder().addMarketPayments(
                Market.MarketPayment.newBuilder().setAmount(500).setCurrency(840).setMethod(Market.MarketPaymentMethod.newBuilder().setCardBrand("visa").setCardLast4("4242")),
            ).addMarketRefunds(Market.MarketRefund.newBuilder().setAmount(100).setCurrency(840).setMethod(Market.MarketRefundMethod.newBuilder().setViaAppStore(true))),
        ).build()

    @Test fun anAdminCancelsAPersonsSubscriptionAndGrantsASubdomain() {
        app
        friendHolds(
            subscription("running"), subscription("over", canceled = true), subscription("apple", apple = true),
            subdomain = Users.UserSubdomain.newBuilder().setSubscribed(false).build(),
        )
        server.on("SetUserSubdomain") {
            Users.UserSubdomain.newBuilder().setEnabled(true).setGrantedByAdmin(Users.SetUserSubdomainRequest.parseFrom(it.body).enabled).build()
        }
        section()
        assertEquals(0, server.count("GetUsers"))
        tap("Subscriptions")
        see("Visa •••• 4242")
        see("Refund \$1.00 · App Store")
        see("service ended")
        see("Billed by the App Store: only its owner can cancel it.")
        see("Not enabled")
        tap("Cancel Subscription")
        see("It ends right away.")
        tap("Keep It")
        assertEquals(0, server.count("CancelMarketSubscription"))
        tap("Cancel Subscription")
        tapTopmost(hasText("Cancel Subscription") and hasClickAction())
        assertEquals("running", Market.MarketSubscription.parseFrom(nextCall("CancelMarketSubscription").body).id)
        tap("Enable Subdomain (No Subscription Needed)")
        val asked = Users.SetUserSubdomainRequest.parseFrom(nextCall("SetUserSubdomain").body)
        assertEquals("friend" to true, asked.userId to asked.enabled)
        server.refuse("CancelMarketSubscription", "manage_in_app_store")
        tap("Cancel Subscription")
        tapTopmost(hasText("Cancel Subscription") and hasClickAction())
        see("The App Store bills this subscription")
    }

    @Test fun oneOwnAppStoreSubscriptionLeadsToApple() {
        app
        friendHolds(subscription("apple", apple = true))
        section(isSelf = true, isAdmin = false)
        tap("Subscriptions")
        tap("Manage at Apple")
        assertEquals(org.rellm.core.feed.SubscriptionItem.APP_STORE_MANAGEMENT_URL, pageNav.externalLink)
    }

    @Test fun noSubscriptionsAndAFailedReadAreSaid() {
        app
        server.refuse("GetUsers", "down")
        section(isAdmin = false)
        tap("Subscriptions")
        see("Couldn't load the subscriptions.")
        friendHolds()
        server.accept("GetUsers")
        friendHolds()
        tap("Retry")
        see("No subscriptions.")
    }
}
