package org.rellm.core.feed

import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.NetworkException
import org.rellm.core.RellmRpc
import org.rellm.core.RpcException
import org.rellm.core.ServerEndpoint
import rellm.Market.AppStoreApp
import rellm.Market.AppleProductStatus
import rellm.Market.MarketPayment
import rellm.Market.MarketPaymentMethod
import rellm.Market.MarketProduct
import rellm.Market.MarketPurchase
import rellm.Market.MarketRefund
import rellm.Market.MarketRefundMethod
import rellm.Market.MarketSubscription
import rellm.Market.MarketSubscriptionState
import rellm.Market.PaymentProvider
import rellm.Market.PurchasePeriod
import rellm.Market.PurchaseType
import rellm.Market.SyncApplePriceResponse
import rellm.Permissions.Permission
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import rellm.Users
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Twin of `MarketAdminTests.swift` (and, for the App Store words, of `AppStoreConnectTests.elm`). */
class MarketAdminTests {
    private fun product(apple: String = "org.rellm.app.x", amount: Int = 500, currency: Int = 840, id: String = "p1"): MarketProduct =
        MarketProduct.newBuilder().setId(id).setAmount(amount).setCurrency(currency).setAppleProductId(apple).setAppleAmount(MarketAdmin.appleAmount(amount)).build()

    private fun status(state: String, price: Long? = null, apple: String = "org.rellm.app.x", screenshot: Boolean? = null): AppleProductStatus =
        AppleProductStatus.newBuilder().setMarketProductId("p1").setAppleProductId(apple).setState(state).apply {
            if (price != null) setPrice(price)
            if (screenshot != null) setHasReviewScreenshot(screenshot)
        }.build()

    // App Store status

    @Test fun aStatusSaysWhereItIsAndWhatToDo() {
        val missing = AppStoreAdmin.productStatus(product(), status("MISSING_METADATA", 590, screenshot = false))
        assertEquals(AppStoreAdmin.ProductStatus("Missing information", "Add a screenshot for App Review in App Store Connect, then submit it.", "$5.90 in the US", true), missing)
        assertEquals("Open it in App Store Connect to see what App Review still needs.", AppStoreAdmin.productStatus(product(), status("MISSING_METADATA", screenshot = true)).next)
        assertEquals("Approved", AppStoreAdmin.productStatus(product(), status("APPROVED", 590)).state)
        assertEquals("Something new", AppStoreAdmin.productStatus(product(), status("SOMETHING_NEW")).state)
        assertEquals(AppStoreAdmin.ProductStatus("Not in App Store Connect", null, null, false), AppStoreAdmin.productStatus(product(), status("")))
    }

    @Test fun aPriceSaysHowItComparesWithTheMarkets() {
        fun price(p: Long?) = AppStoreAdmin.productStatus(product(), status("APPROVED", p)).price
        assertEquals("No US price set", price(null))
        assertEquals("$5.99 in the US (the Market price plus 18% is $5.90)", price(599))
        assertEquals("$4.99 in the US, below the Market price plus 18% ($5.90): set the App Store price again", price(499))
        // One that is scheduled is on its way.
        val scheduled = status("APPROVED", 499).toBuilder().setNextPrice(590).setNextPriceStarts("2027-02-01")
        assertEquals("$4.99 in the US, $5.90 from 2027-02-01", AppStoreAdmin.productStatus(product(), scheduled.build()).price)
        scheduled.clearPrice()
        assertEquals("No US price yet, $5.90 from 2027-02-01", AppStoreAdmin.productStatus(product(), scheduled.build()).price)
        assertFalse(AppStoreAdmin.canCreate(product(), listOf(scheduled.build())))
    }

    @Test fun onlyAProductThatIsMissingOrUnpricedCanBeCreated() {
        assertTrue(AppStoreAdmin.canCreate(product(apple = ""), emptyList()))
        assertFalse(AppStoreAdmin.canCreate(product(apple = "", currency = 978), emptyList()), "Apple's prices come from a US one")
        assertFalse(AppStoreAdmin.canCreate(product(), emptyList()), "nothing is known about it yet")
        assertTrue(AppStoreAdmin.canCreate(product(), listOf(status(""))))
        assertTrue(AppStoreAdmin.canCreate(product(), listOf(status("MISSING_METADATA"))))
        assertFalse(AppStoreAdmin.canCreate(product(), listOf(status("MISSING_METADATA", 590))))
        assertFalse(AppStoreAdmin.canCreate(product(), listOf(status("", apple = "another.id"))), "a status of the ID it had before")
        val delisted = MarketAdmin.delisting(product(apple = "", id = "p2"), true)
        assertEquals(listOf("p1"), AppStoreAdmin.creatable(listOf(product(apple = ""), delisted), emptyList()).map { it.id })
    }

    @Test fun errorsAreExplainedAndApplesReasonShown() {
        assertEquals(
            "App Store Connect refused the request (subscription price, 409). Apple's reason: Bad thing (name+x)",
            AppStoreAdmin.errorText("app_store_connect_rejected:subscription_price:409%20Bad%20thing%20(name+x)"),
        )
        assertTrue("(subscription, 409). Check the API key's access" in AppStoreAdmin.errorText("app_store_connect_rejected:subscription:409"))
        assertTrue("hourly limit" in AppStoreAdmin.errorText("app_store_connect_busy"))
        assertEquals("100% else", AppStoreAdmin.errorText("100% else"), "text that isn't percent-encoded is left as it is")
        assertTrue("It may have finished" in AppStoreAdmin.message(NetworkException("timeout")).orEmpty())
        assertEquals("Only the server's admins can do that.", AppStoreAdmin.message(RpcException(3, "permission_ADMIN_required")))
        assertNull(AppStoreAdmin.message(RpcException(16, "not_authorized")))
        assertEquals("Another product already has that App Store product ID.", MarketAdmin.message(RpcException(3, "apple_product_id_taken")))
    }

    @Test fun movingAnAppsNotificationsIsAnnounced() {
        val here = "https://rellm.org/webhooks/apple"
        val app = AppStoreApp.getDefaultInstance()
        assertEquals("Its notifications aren't set up yet", AppStoreAdmin.appStatus(here, app))
        val ours = app.toBuilder().setNotificationUrl(here).setSandboxNotificationUrl(here).build()
        assertEquals("Its notifications come to this server", AppStoreAdmin.appStatus(here, ours))
        val theirs = ours.toBuilder().setSandboxNotificationUrl("https://other/webhooks/apple").build()
        assertEquals("Its notifications go to https://other/webhooks/apple", AppStoreAdmin.appStatus(here, theirs))
        assertEquals("Use This App, Moving Its Notifications Here", AppStoreAdmin.useAppTitle(here, theirs))
    }

    @Test fun linksGoToTheAppOnlyWhenItsIdIsKnown() {
        assertEquals("https://appstoreconnect.apple.com/apps/123/distribution/subscriptions", AppStoreAdmin.productsLink("123", PurchasePeriod.PURCHASE_PERIOD_MONTHLY).url)
        assertEquals("https://appstoreconnect.apple.com/apps/123/distribution/iaps", AppStoreAdmin.productsLink("123", PurchasePeriod.PURCHASE_PERIOD_INDEFINITE).url)
        assertEquals("https://appstoreconnect.apple.com/apps", AppStoreAdmin.productsLink("../x", PurchasePeriod.PURCHASE_PERIOD_MONTHLY).url)
    }

    @Test fun settingAPriceSaysWhatApplePicked() {
        val response = SyncApplePriceResponse.newBuilder().setPrice(599).setRequestedPrice(590).setExistingSubscribersKeepPrice(true).build()
        assertEquals("Set to $5.99 in the US App Store (the closest price Apple sells above $5.90). People already subscribed keep their price.", AppStoreAdmin.priceSetText(response, 840))
    }

    // The product form

    @Test fun editingAProductChangesOnlyWhatTheFormShows() {
        val original = MarketAdmin.delisting(
            product().toBuilder().setType(PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE).setPeriod(PurchasePeriod.PURCHASE_PERIOD_ANNUAL).setSoldCount(3).setAvailableCount(10)
                // No whole number of any unit.
                .setMediaStorageSubscriptionDetails(rellm.Market.MediaStorageSubscriptionDetails.newBuilder().setAllocationBytes(5_000_000_001)).build(),
            true,
        )
        val draft = MarketProductDraft.of(original)
        assertNull(draft.problem)
        assertEquals(original.toBuilder().clearDelistedAt().build(), draft.product(original), "opened and saved untouched, it is the same product")
        val edited = draft.copy(amountText = " 700 ", slotsText = "").product(original)
        assertEquals(700, edited.amount)
        assertEquals(0, edited.availableCount)
        assertEquals(3, edited.soldCount)
        assertFalse(edited.hasDelistedAt() || edited.relist, "an edit says nothing about being on sale")
        assertTrue(MarketAdmin.delisting(original, false).relist)
        assertEquals(PurchasePeriod.PURCHASE_PERIOD_ANNUAL, edited.period)
    }

    @Test fun everyTypeOfProductRoundTrips() {
        val originals = listOf(
            product().toBuilder().setType(PurchaseType.PURCHASE_TYPE_AI_GRANTS).setAiGrantSubscriptionDetails(
                rellm.Market.AIGrantSubscriptionDetails.newBuilder().setAiProviderId("a1").addModelNames("m1").addModelNames("m2").setTokens(1_000_000),
            ),
            product().toBuilder().setType(PurchaseType.PURCHASE_TYPE_RELLM_HOSTING).setRellmHostingSubscriptionDetails(
                rellm.Market.RellmHostingSubscriptionDetails.newBuilder().setDbSizeBytes(512L shl 20).setObjectStorageSizeBytes(10L shl 30).setAdditionalDescription("More"),
            ),
            product().toBuilder().setType(PurchaseType.PURCHASE_TYPE_PERMISSIONS_ACCESS).setPermissionsAccessSubscriptionDetails(
                rellm.Market.PermissionsAccessSubscriptionDetails.newBuilder().setName("Sync").setDescription("It syncs")
                    .addPermissions(Permission.SYNC_POSTS_TO_FACEBOOK).addPermissions(Permission.CREATE_EVENTS),
            ),
            product().toBuilder().setType(PurchaseType.PURCHASE_TYPE_SUBDOMAIN).setSubdomainSubscriptionDetails(rellm.Market.SubdomainSubscriptionDetails.getDefaultInstance()),
        ).map { it.build() }
        for (original in originals) {
            val draft = MarketProductDraft.of(original)
            assertNull(draft.problem)
            assertEquals(original, draft.product(original))
        }
    }

    @Test fun aFormSaysWhatIsMissing() {
        var draft = MarketProductDraft()
        assertEquals("Enter the price as a whole number (cents).", draft.problem)
        assertNotNull(draft.copy(amountText = "5.00").problem, "a price is in cents, never guessed from a decimal")
        draft = draft.copy(amountText = "500")
        assertEquals("Enter how much storage it gives.", draft.problem)
        val stored = draft.copy(storage = MarketProductDraft.Size("1.5"))
        assertNull(stored.problem)
        assertEquals(3L shl 29, stored.product().mediaStorageSubscriptionDetails.allocationBytes)
        assertNotNull(stored.copy(slotsText = "many").problem)
        val features = draft.copy(type = PurchaseType.PURCHASE_TYPE_PERMISSIONS_ACCESS)
        assertEquals("Enter a name.", features.problem)
        assertEquals("Add at least one permission.", features.copy(name = "Sync").problem)
        var ai = draft.copy(type = PurchaseType.PURCHASE_TYPE_AI_GRANTS)
        assertEquals("Choose an AI provider.", ai.problem)
        ai = ai.choosingProvider("a1").togglingModel("m1").copy(aiTokensText = "10")
        assertNull(ai.problem)
        assertEquals(emptyList(), ai.choosingProvider("a2").aiModels, "another provider's models are other models")
    }

    @Test fun thePriceHintAddsEighteenPercentRoundedUp() {
        assertEquals(590, MarketAdmin.appleAmount(500))
        assertEquals(592, MarketAdmin.appleAmount(501))
        val draft = MarketProductDraft.of(product())
        assertEquals("Set the App Store price to $5.90 (18% above $5.00, to cover Apple's 15% fee).", draft.applePriceHint)
        assertNull(draft.copy(appleProductId = " ").applePriceHint)
    }

    @Test fun anAdminSeesEveryTypeInOrder() {
        fun of(id: String, amount: Int, period: PurchasePeriod) = product(amount = amount, id = id).toBuilder().setPeriod(period).build()
        val sections = MarketAdmin.sections(listOf(of("y", 100, PurchasePeriod.PURCHASE_PERIOD_ANNUAL), of("d", 900, PurchasePeriod.PURCHASE_PERIOD_MONTHLY), of("c", 200, PurchasePeriod.PURCHASE_PERIOD_MONTHLY)))
        assertEquals(listOf("Media Storage", "Extra Features", "AI Access", "Rellm Subdomains", "Rellm Hosting"), sections.map { it.title })
        assertEquals(listOf("c", "d", "y"), sections[0].products.map { it.id })
        assertTrue(sections[1].products.isEmpty())
    }

    // Settings

    @Test fun theAppStoreFormSendsOnlyWhatChanged() {
        val opened = ServerConfiguration.newBuilder().apply {
            marketSettings = marketSettings.toBuilder().setEnabled(true).setAppleConfig(marketSettings.appleConfig.toBuilder().setAppleBundleId("org.rellm.app").setAppleAppId("123")).build()
            appStoreConnectConfig = appStoreConnectConfig.toBuilder().setConnectIssuerId("issuer").setConnectKeyId("KEY1").setConnectPrivateKeySet(true).build()
        }.build()
        val form = AppStoreSettingsDraft.of(opened)
        // Another admin has changed things since.
        val stored = opened.toBuilder().apply {
            marketSettings = marketSettings.toBuilder().setAppleConfig(marketSettings.appleConfig.toBuilder().setAppleEnabled(true)).build()
            appStoreConnectConfig = appStoreConnectConfig.toBuilder().setConnectKeyId("KEY2").build()
        }.build()
        val edited = form.copy(allowSandbox = true)
        val saved = stored.toBuilder().also { edited.apply(it, form) }.build()
        assertTrue(saved.marketSettings.enabled)
        assertTrue(saved.marketSettings.appleConfig.appleEnabled)
        assertTrue(saved.marketSettings.appleConfig.appleAllowSandbox)
        assertEquals("123", saved.marketSettings.appleConfig.appleAppId)
        assertEquals(stored.appStoreConnectConfig, saved.appStoreConnectConfig)
        val rekeyed = stored.toBuilder().also { edited.copy(privateKey = " pem \n").apply(it, form) }.build()
        assertEquals("pem", rekeyed.appStoreConnectConfig.connectPrivateKey)
        assertFalse(rekeyed.appStoreConnectConfig.connectPrivateKeySet, "output only")
        assertEquals("KEY1 (private key saved)", AppStoreSettingsDraft.keySummary(opened))
        assertFalse(AppStoreSettingsDraft.hasKey(ServerConfiguration.getDefaultInstance()))
    }

    // A person's subscriptions

    @Test fun aProfilesSubscriptionsSayWhatWasBilledAndWhatCanBeCanceled() {
        fun at(seconds: Long) = com.google.protobuf.Timestamp.newBuilder().setSeconds(seconds).build()
        val payment = MarketPayment.newBuilder().setAmount(500).setCurrency(840).setMethod(MarketPaymentMethod.newBuilder().setCardBrand("visa").setCardLast4("4242"))
        val refund = MarketRefund.newBuilder().setAmount(500).setCurrency(840).setMethod(MarketRefundMethod.newBuilder().setViaAppStore(true)).setCreatedAt(at(200))
        val subscription = MarketSubscription.newBuilder().setId("s1").setType(PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE).setPeriod(PurchasePeriod.PURCHASE_PERIOD_MONTHLY)
            .setAmount(500).setCurrency(840).setState(MarketSubscriptionState.SUBSCRIPTION_ACTIVE)
            // The server keeps a refund with the purchase it is for.
            .addBillingHistory(MarketPurchase.newBuilder().setCreatedAt(at(100)).addMarketPayments(payment).addMarketRefunds(refund))
            .addBillingHistory(MarketPurchase.getDefaultInstance()).build()
        val shown = ProfileSubscription.of(subscription)
        assertEquals("Media Storage · Monthly · $5.00", shown.title)
        assertEquals(listOf("Refund $5.00 · App Store", "$5.00 · Visa •••• 4242"), shown.billing.map { it.text })
        assertEquals(listOf(200L, 100L), shown.billing.map { it.date.epochSecond })
        assertTrue(shown.canCancel)
        val apple = subscription.toBuilder().setBilledBy(PaymentProvider.PAYMENT_PROVIDER_APPLE).build()
        assertFalse(ProfileSubscription.of(apple).canCancel)
        assertTrue(ProfileSubscription.of(apple).managedByApple)
        assertFalse(ProfileSubscription.of(apple.toBuilder().setState(MarketSubscriptionState.SUBSCRIPTION_CANCELED).build()).managedByApple)
    }

    @Test fun anAppStoreIdGivenWhileTheFormWasOpenStays() {
        val opened = product(apple = "")
        val created = product(apple = "org.rellm.app.new")
        val draft = MarketProductDraft.of(opened).copy(amountText = "700")
        assertEquals("org.rellm.app.new", draft.product(created, opened).appleProductId)
        assertEquals(700, draft.product(created, opened).amount)
        assertEquals("org.rellm.app.typed", draft.copy(appleProductId = " org.rellm.app.typed ").product(created, opened).appleProductId)
        assertEquals("", MarketProductDraft.of(created).copy(appleProductId = "").product(created, created).appleProductId, "it can still be taken off")
    }

    @Test fun aSubdomainSaysWhyItIsOn() {
        val none = ProfileSubdomain.of(Users.UserSubdomain.getDefaultInstance(), "rellm.org")
        assertEquals("Not enabled", none.why)
        assertNull(none.address)
        val granted = ProfileSubdomain.of(
            Users.UserSubdomain.newBuilder().setGrantedByAdmin(true).setSettings(rellm.ServerConfigurationOuterClass.SubdomainSettings.newBuilder().setSubdomain("jon")).build(), "rellm.org",
        )
        assertEquals("jon.rellm.org", granted.address)
        assertEquals("Enabled by an admin", granted.why)
        assertEquals("Withdraw Admin-Enabled Subdomain", granted.adminActionTitle)
    }

    // Calls

    @Test fun aPatientCallFindsThePortFirstAndIsSentOnce() = runBlocking {
        val sent = mutableListOf<Pair<String, Long>>()
        // Answers `GetServiceVersion`, and lets every other call time out.
        val rpc = RellmRpc(object : HttpTransport {
            override suspend fun send(request: HttpRequest): HttpResponse {
                val method = request.url.substringAfter("/rellm.Rellm/", "")
                if (method.isEmpty()) return HttpResponse(404, emptyMap(), ByteArray(0))
                sent += method to request.timeoutMs
                if (method != "GetServiceVersion") throw NetworkException("timeout")
                return HttpResponse(200, mapOf("grpc-status" to "12"), ByteArray(0))
            }
        })
        assertFailsWith<Exception> {
            rpc.call("CreateAppleProduct", com.google.protobuf.Empty.getDefaultInstance(), ServerEndpoint("rellm.org")!!, patienceMs = RellmDataSource.APP_STORE_CREATE_PATIENCE_MS) { }
        }
        assertEquals(listOf("GetServiceVersion", "CreateAppleProduct"), sent.map { it.first }, "never started again at another port")
        assertEquals(RellmDataSource.APP_STORE_CREATE_PATIENCE_MS, sent.last().second)
    }
}
