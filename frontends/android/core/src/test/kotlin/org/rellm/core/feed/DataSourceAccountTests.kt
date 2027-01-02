package org.rellm.core.feed

import kotlinx.coroutines.runBlocking
import org.rellm.core.RpcException
import rellm.AiProviders
import rellm.Authentication
import rellm.InboxOuterClass
import rellm.Market
import rellm.MediaOuterClass
import rellm.Messages
import rellm.ServerConfigurationOuterClass
import rellm.Users
import rellm.VisibilityModeration
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun who(id: String) = MediaOuterClass.Author.newBuilder().setUserId(id).setUsername(id)

private fun message(id: String, group: String, at: Long, from: String = "you", read: Boolean = false): Messages.Message {
    val message = Messages.Message.newBuilder().setId(id).setBodyText("hello **$id**").setCreatedAt(stampAt(at)).setSender(who(from))
        .setMessagingGroup(Messages.MessagingGroup.newBuilder().setId(group).addMembers(who("me")).addMembers(who("you")))
    if (read) message.setCurrentUserRead(Messages.MessageRead.getDefaultInstance())
    return message.build()
}

private fun subscription(id: String, buyer: String = "me", notes: List<Market.FulfillmentNote> = emptyList()): Market.MarketSubscription =
    Market.MarketSubscription.newBuilder().setId(id).setBuyer(who(buyer)).setCreatedAt(stampAt(1)).setType(Market.PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE)
        .setMediaStorageSubscriptionDetails(
            Market.MediaStorageSubscriptionDetails.newBuilder().addAllFulfillmentNotes(notes).setFulfillmentStatus(Market.FulfillmentStatus.FULFILLMENT_STATUS_IN_PROGRESS),
        ).build()

class InboxCallTests {
    private fun inbox(fulfillment: Boolean = false): InboxOuterClass.Inbox {
        val inbox = InboxOuterClass.Inbox.newBuilder().addMessages(message("m2", "g", 20)).addMessages(message("m1", "g", 10, read = true))
            .addSubscriptions(subscription("s")).setFriendTagModeration(VisibilityModeration.Moderation.PENDING)
        if (fulfillment) inbox.addFulfillmentSubscriptions(subscription("f", "them"))
        return inbox.build()
    }

    @Test fun theSnapshotGroupsMessagesAndLearnsWhetherTheAccountIsAnAdmin() = runBlocking<Unit> {
        val server = FakeRellm()
        server.signIn("me")
        server.answer("GetInbox", inbox())
        server.answer("GetCurrentUser", Users.User.newBuilder().setId("me").addPermissions(rellm.Permissions.Permission.ADMIN).build())
        val source = server.source()
        val snapshot = source.inbox()
        assertEquals(listOf("m1", "m2"), snapshot.threads.single().messages.map { it.id })
        assertEquals(1, snapshot.unreadMessages)
        assertEquals("me", snapshot.viewerId)
        assertEquals(VisibilityModeration.Moderation.PENDING, snapshot.friendTagModeration)
        assertEquals(true, snapshot.isAdmin)
        assertEquals(listOf("s"), snapshot.subscriptions.map { it.id })
        assertNull(source.inbox(checkAdmin = false).isAdmin, "not asked, so not known")
        server.refuse("GetCurrentUser", 13)
        assertNull(source.inbox().isAdmin, "a failed look is not a no")
        assertNull(source.isAdminOrNull())
        server.answer("GetInbox", inbox(fulfillment = true))
        assertEquals(true, source.inbox(checkAdmin = false).isAdmin, "orders in the answer mean an admin asked")
    }

    @Test fun theStreamsContentsAreTheSameInboxKeptCurrentByEvents() = runBlocking<Unit> {
        val server = FakeRellm()
        server.signIn("me")
        server.answer("GetInbox", inbox())
        val source = server.source()
        val contents = source.inboxContents()
        assertEquals(listOf("m2", "m1"), contents.messages.map { it.id })
        val added = source.apply(
            contents,
            InboxOuterClass.InboxEvent.newBuilder().setKind(InboxOuterClass.InboxEventKind.INBOX_EVENT_KIND_MESSAGE).setEntityId("m3").setMessage(message("m3", "g", 30)).build(),
        )
        assertEquals(listOf("m3", "m2", "m1"), added.messages.map { it.id })
        val removed = source.apply(added, InboxOuterClass.InboxEvent.newBuilder().setKind(InboxOuterClass.InboxEventKind.INBOX_EVENT_KIND_MESSAGE).setEntityId("m2").build())
        assertEquals(listOf("m3", "m1"), removed.messages.map { it.id })
        val tagged = source.apply(
            contents,
            InboxOuterClass.InboxEvent.newBuilder().setKind(InboxOuterClass.InboxEventKind.INBOX_EVENT_KIND_TAG).setEntityId("p")
                .setTag(rellm.Posts.Tag.newBuilder().setPostId("p").setTaggedUser(who("me"))).build(),
        )
        assertEquals(listOf("p"), tagged.tags.map { it.postId })
        val bought = source.apply(
            contents,
            InboxOuterClass.InboxEvent.newBuilder().setKind(InboxOuterClass.InboxEventKind.INBOX_EVENT_KIND_FULFILLMENT).setEntityId("f").setFulfillmentSubscription(subscription("f")).build(),
        )
        assertEquals(listOf("f"), bought.fulfillment.map { it.id })
        assertNull(source.snapshot(contents, null).isAdmin)
        assertEquals(true, source.snapshot(bought, null).isAdmin)
    }

    @Test fun aStreamNeedsAnAccountAndCanCheckTheTokenFirst() = runBlocking<Unit> {
        val server = FakeRellm()
        assertFailsWith<org.rellm.core.accounts.AccountException> { server.source().openInbox(null, false) }
    }

    @Test fun historyFollowsTheServersCursorAndReversesToOldestFirst() = runBlocking<Unit> {
        val server = FakeRellm()
        server.on("GetMessages") { body ->
            val request = Messages.GetMessagesRequest.parseFrom(body)
            if (request.pageCursor.isEmpty()) Messages.GetMessagesResponse.newBuilder().addMessages(message("c", "g", 3)).addMessages(message("b", "g", 2)).setHasNextPage(true).setNextPageCursor("next").build()
            else Messages.GetMessagesResponse.newBuilder().addMessages(message("b", "g", 2)).addMessages(message("a", "g", 1)).setHasNextPage(false).build()
        }
        val history = server.source().messageHistory("g")
        assertEquals(listOf("a", "b", "c"), history.messages.map { it.id })
        assertNull(history.older)
        assertEquals("next", Messages.GetMessagesRequest.parseFrom(server.bodies("GetMessages").last()).pageCursor)
    }

    @Test fun aServerWithoutACursorIsReadByTimeAndStopsWhenNothingNewArrives() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetMessages", Messages.GetMessagesResponse.newBuilder().addMessages(message("a", "g", 100)).setHasNextPage(true).build())
        val history = server.source().messageHistory("g")
        assertEquals(listOf("a"), history.messages.map { it.id })
        assertNull(history.older, "a page that brought nothing new ends it")
        assertEquals(101, Messages.GetMessagesRequest.parseFrom(server.bodies("GetMessages")[1]).sentBefore.seconds)
        server.answer("GetMessages", Messages.GetMessagesResponse.getDefaultInstance())
        assertEquals(emptyList(), server.source().messageHistory("g", RellmDataSource.HistoryCursor(before = Instant.ofEpochSecond(5))).messages)
    }

    @Test fun historyStopsAfterTenPagesAndSaysWhereToGoOn() = runBlocking<Unit> {
        val server = FakeRellm()
        var page = 0
        server.on("GetMessages") { Messages.GetMessagesResponse.newBuilder().addMessages(message("m${page++}", "g", 1000L - page)).setHasNextPage(true).setNextPageCursor("c$page").build() }
        val history = server.source().messageHistory("g")
        assertEquals(RellmDataSource.MAX_MESSAGE_PAGES, history.messages.size)
        assertEquals(RellmDataSource.HistoryCursor(pageCursor = "c10"), history.older)
    }

    @Test fun messagesAreSearchedSentAndMarked() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetMessages", Messages.GetMessagesResponse.newBuilder().addMessages(message("a", "g1", 1)).addMessages(message("b", "g2", 2)).build())
        server.answer("SendMessage", message("sent", "g1", 3, from = "me"))
        val source = server.source()
        assertEquals(listOf("g2", "g1"), source.searchMessages("hi").map { it.id })
        assertEquals("hi", Messages.GetMessagesRequest.parseFrom(server.body("GetMessages")).searchText)
        assertEquals("sent", source.sendMessage(listOf("you"), " ", "body").id)
        assertEquals("s", source.sendMessage(listOf("you"), "s", "body").let { Messages.SendMessageRequest.parseFrom(server.bodies("SendMessage").last()).subject })
        assertFalse(Messages.SendMessageRequest.parseFrom(server.bodies("SendMessage").first()).hasSubject())
        source.markMessages(listOf("a"), unread = true)
        val mark = Messages.MarkMessagesReadRequest.parseFrom(server.body("MarkMessagesRead"))
        assertEquals(listOf("a") to true, mark.messageIdsList to mark.unread)
    }

    @Test fun aNoteIsAppendedToTheOnesHeldAndTheAdminsMarkerIsKept() = runBlocking<Unit> {
        val server = FakeRellm()
        val old = Market.FulfillmentNote.newBuilder().setUserId("them").setNote("first").setCreatedAt(stampAt(2)).build()
        server.on("UpdateMarketSubscription") { Market.MarketSubscription.parseFrom(it) }
        val source = server.source()
        val held = source.adapter.fulfillmentThread(subscription("s", notes = listOf(old))).copy(adminNotesLastRead = Instant.ofEpochSecond(2))
        val saved = source.appendFulfillmentNote(held, "me", "second", Market.FulfillmentStatus.FULFILLMENT_STATUS_FULFILLED)
        assertEquals(listOf("first", "second"), saved.notes.map { it.text })
        assertEquals(Market.FulfillmentStatus.FULFILLMENT_STATUS_FULFILLED, saved.status)
        assertEquals(Instant.ofEpochSecond(2), saved.adminNotesLastRead)
        server.answer("UpdateMarketSubscription", subscription("s").toBuilder().setAdminNotesLastRead(stampAt(9)).build())
        assertEquals(Instant.ofEpochSecond(9), source.appendFulfillmentNote(held, "me", "x", saved.status).adminNotesLastRead)
        server.answer("MarkFulfillmentNotesRead", subscription("s"))
        source.markFulfillmentNotesRead(held, asAdmin = true)
        val mark = Market.MarkFulfillmentNotesReadRequest.parseFrom(server.body("MarkFulfillmentNotesRead"))
        assertEquals("s" to true, mark.marketSubscriptionId to mark.asHostAdmin)
    }
}

class MediaCallTests {
    private fun media(id: String) = MediaOuterClass.Media.newBuilder().setId(id)
        .addSizes(MediaOuterClass.MediaSize.newBuilder().setConversion(MediaOuterClass.MediaConversion.MEDIA_CONVERSION_ORIGINAL).setContentType("audio/mpeg"))

    @Test fun aListingIsAskedByKindOwnerAndWords() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetMedia", MediaOuterClass.GetMediaResponse.newBuilder().addMedia(media("m")).setHasNextPage(true).build())
        val source = server.source()
        val page = source.media(RellmDataSource.MediaRequest(MediaKind.AUDIO, "u", " song ", 3))
        assertTrue(page.hasMore)
        assertEquals(listOf("rellm.org/m"), page.items.map { it.id })
        val sent = MediaOuterClass.GetMediaRequest.parseFrom(server.body("GetMedia"))
        assertEquals(listOf("audio/*", "u", "song", "3"), listOf(sent.contentType, sent.userId, sent.searchText, sent.page.toString()))
        source.media(RellmDataSource.MediaRequest(MediaKind.OTHER, searchText = "  "))
        val plain = MediaOuterClass.GetMediaRequest.parseFrom(server.bodies("GetMedia").last())
        assertFalse(plain.hasContentType() || plain.hasSearchText())
    }

    @Test fun anItemIsReadSavedTrimmedAndDeleted() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetMedia", MediaOuterClass.GetMediaResponse.newBuilder().addMedia(media("other")).addMedia(media("m")).build())
        server.on("UpdateMedia") { MediaOuterClass.Media.parseFrom(it) }
        server.answer("DeleteMediaSizes", media("m").build())
        val source = server.source()
        assertEquals("m", source.mediaToEdit("m")?.id)
        assertNull(source.mediaToEdit("absent"))
        assertEquals("n", source.updateMedia(media("m").setName("n").build()).name)
        source.deleteMediaVersion("m", MediaOuterClass.MediaConversion.VIDEO_PREVIEW_THUMBNAIL_SMALL)
        val sent = MediaOuterClass.Media.parseFrom(server.body("DeleteMediaSizes"))
        assertEquals(MediaOuterClass.MediaConversion.VIDEO_PREVIEW_THUMBNAIL_SMALL, sent.getSizes(0).conversion)
        source.deleteMedia("m")
        assertEquals("m", MediaOuterClass.Media.parseFrom(server.body("DeleteMedia")).id)
    }
}

class MarketCallTests {
    private fun product(id: String, delisted: Boolean = false): Market.MarketProduct {
        val product = Market.MarketProduct.newBuilder().setId(id).setType(Market.PurchaseType.PURCHASE_TYPE_SUBDOMAIN)
        if (delisted) product.setDelistedAt(stampAt(1))
        return product.build()
    }

    @Test fun visitorsSeeOnlyListedProductsAndAdminsSeeAll() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetMarketProducts", Market.GetMarketProductsResponse.newBuilder().addMarketProducts(product("a")).addMarketProducts(product("b", delisted = true)).build())
        server.on("CreateMarketProduct") { Market.MarketProduct.parseFrom(it) }
        server.on("UpdateMarketProduct") { Market.MarketProduct.parseFrom(it) }
        val source = server.source()
        assertEquals(listOf("a"), source.products().map { it.id })
        assertEquals(listOf("a", "b"), source.adminProducts().map { it.id })
        assertEquals("n", source.createProduct(product("n")).id)
        assertEquals("u", source.updateProduct(product("u")).id)
        source.cancelSubscription("sub")
        assertEquals("sub", Market.MarketSubscription.parseFrom(server.body("CancelMarketSubscription")).id)
    }

    @Test fun callsThatAskAppleWaitLonger() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetServiceVersion", rellm.Federation.GetServiceVersionResponse.getDefaultInstance())
        val source = server.source()
        source.appleProductStatuses()
        source.createAppleProduct("p")
        source.syncApplePrice("p")
        source.setUpAppStore("com.x", replacingNotificationUrl = true)
        val waits = server.calls.associate { it.method to it.timeoutMs }
        assertEquals(RellmDataSource.APP_STORE_PATIENCE_MS, waits["GetAppleProductStatuses"])
        assertEquals(RellmDataSource.APP_STORE_CREATE_PATIENCE_MS, waits["CreateAppleProduct"])
        assertEquals(RellmDataSource.APP_STORE_PATIENCE_MS, waits["SyncApplePrice"])
        val setUp = Market.SetUpAppStoreRequest.parseFrom(server.body("SetUpAppStore"))
        assertEquals("com.x" to true, setUp.bundleId to setUp.replaceNotificationUrl)
    }

    @Test fun whatAPersonHoldsIsTheirSubscriptionsAndSubdomain() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer(
            "GetUsers",
            Users.GetUsersResponse.newBuilder().addUsers(
                Users.User.newBuilder().setId("u").addMarketSubscriptions(subscription("s")).setSubdomain(Users.UserSubdomain.newBuilder().setEnabled(true)),
            ).build(),
        )
        server.answer("SetUserSubdomain", Users.UserSubdomain.newBuilder().setEnabled(true).setGrantedByAdmin(true).build())
        val source = server.source()
        val held = source.profileMarket("u")!!
        assertEquals(listOf("s"), held.subscriptions.map { it.id })
        assertTrue(held.subdomain!!.enabled)
        assertNull(source.profileMarket("nobody"))
        assertTrue(source.setSubdomain("u", true).grantedByAdmin)
        val sent = Users.SetUserSubdomainRequest.parseFrom(server.body("SetUserSubdomain"))
        assertEquals("u" to true, sent.userId to sent.enabled)
    }

    @Test fun savingTheConfigurationChangesTheServersCurrentCopy() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetServerConfiguration", ServerConfigurationOuterClass.ServerConfiguration.newBuilder().setServerInfo(ServerConfigurationOuterClass.ServerInfo.newBuilder().setName("Old").setShortName("o")).build())
        server.on("ConfigureServer") { ServerConfigurationOuterClass.ServerConfiguration.parseFrom(it) }
        val saved = server.source().configureServer { it.serverInfo = it.serverInfo.toBuilder().setName("New").build() }
        assertEquals("New" to "o", saved.serverInfo.name to saved.serverInfo.shortName)
    }

    @Test fun aMarketThatDoesNotSayIsOpen() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer("GetServerConfiguration", ServerConfigurationOuterClass.ServerConfiguration.getDefaultInstance())
        assertTrue(server.source().marketEnabled())
        server.answer("GetServerConfiguration", ServerConfigurationOuterClass.ServerConfiguration.newBuilder().setMarketSettings(ServerConfigurationOuterClass.MarketSettings.newBuilder().setEnabled(false)).build())
        assertFalse(server.source().marketEnabled())
    }

    @Test fun anAccountsDetailsSayWhichPartsCouldNotBeRead() = runBlocking<Unit> {
        val server = FakeRellm()
        server.signIn("me")
        server.answer("GetCurrentUser", Users.User.newBuilder().setId("me").setMediaStorageBytesUsed(5).setMediaStorageLimitBytes(10).build())
        server.answer(
            "GetMarketSubscriptions",
            Market.GetMarketSubscriptionsResponse.newBuilder()
                .addMarketSubscriptions(subscription("on").toBuilder().setState(Market.MarketSubscriptionState.SUBSCRIPTION_ACTIVE))
                .addMarketSubscriptions(subscription("off").toBuilder().setState(Market.MarketSubscriptionState.SUBSCRIPTION_CANCELED)).build(),
        )
        val provider = AiProviders.AIProvider.newBuilder().setId("p").setName("Mine")
        server.answer(
            "GetAIProviders",
            AiProviders.GetAIProvidersResponse.newBuilder().addProviders(provider).addAiModels(AiProviders.AIModel.newBuilder().setModelName("m").setProvider(provider)).build(),
        )
        val source = server.source()
        val details = source.accountDetails()
        assertEquals(5L, details.storageUsed)
        assertEquals(10L, details.storageLimit)
        assertEquals(listOf("on"), details.subscriptions.map { it.id })
        assertEquals(listOf("Mine/m"), details.aiModels.map { it.id })
        assertTrue(details.failed.isEmpty())
        assertEquals(listOf(AIProviderChoice("p", "Mine", listOf("m"))), source.ownAIProviders())

        server.refuse("GetAIProviders", 13)
        server.refuse("GetMarketSubscriptions", 13)
        assertEquals(setOf("subscriptions", "ai"), source.accountDetails().failed)
        server.refuse("GetCurrentUser", 13)
        // Without the user there is nothing to ask the AI providers about.
        assertEquals(setOf("storage", "subscriptions"), source.accountDetails().failed)
    }
}

class SessionCallTests {
    private fun session(id: Long, device: String = "d", thisDevice: Boolean = false, active: Long? = null) =
        Authentication.RefreshTokenMetadata.newBuilder().setId(id).setDeviceName(device).setIsThisDevice(thisDevice).also { if (active != null) it.setLastActiveAt(stampAt(active)) }

    @Test fun sessionsAreThisDeviceThenTheMostRecentlyActive() = runBlocking<Unit> {
        val server = FakeRellm()
        val push = { channel: Authentication.SessionPushRegistration.Channel ->
            Authentication.SessionPushRegistration.newBuilder().setChannel(channel).setTarget("t").setSandbox(true).setCreatedAt(stampAt(1))
        }
        server.answer(
            "GetCurrentUserRefreshTokens",
            Authentication.UserRefreshTokensResponse.newBuilder()
                .addRefreshTokens(session(1, active = 10)).addRefreshTokens(session(2, active = 50))
                .addRefreshTokens(
                    session(3, "", thisDevice = true).addPushRegistrations(push(Authentication.SessionPushRegistration.Channel.WEB))
                        .addPushRegistrations(push(Authentication.SessionPushRegistration.Channel.APNS)).addPushRegistrations(push(Authentication.SessionPushRegistration.Channel.FCM))
                        .addPushRegistrations(push(Authentication.SessionPushRegistration.Channel.CHANNEL_UNKNOWN)),
                ).build(),
        )
        val sessions = server.source().sessions()
        assertEquals(listOf(3L, 2L, 1L), sessions.map { it.id })
        assertEquals("Unnamed device", sessions.first().shownName)
        assertEquals(listOf(SessionPush.Kind.WEB, SessionPush.Kind.APNS, SessionPush.Kind.FCM, SessionPush.Kind.OTHER), sessions.first().push.map { it.kind })
        assertTrue(sessions.first().push.first().sandbox)
    }

    @Test fun signingOutTheInactiveOnesReadsTheListFirstAndNeverSendsAnEmptyList() = runBlocking<Unit> {
        val server = FakeRellm()
        val now = Instant.ofEpochSecond(10_000_000)
        val old = now.epochSecond - 40 * 86_400
        server.answer(
            "GetCurrentUserRefreshTokens",
            Authentication.UserRefreshTokensResponse.newBuilder().addRefreshTokens(session(1, thisDevice = true, active = old)).addRefreshTokens(session(2, active = old)).addRefreshTokens(session(3)).build(),
        )
        val source = server.source()
        source.signOutInactiveSessions(now)
        assertEquals(listOf(2L), Authentication.DeleteRefreshTokensRequest.parseFrom(server.body("DeleteRefreshTokens")).idsList)
        server.refuse("DeleteRefreshTokens", RpcException.NOT_FOUND)
        source.signOutInactiveSessions(now)
        server.refuse("DeleteRefreshTokens", 13)
        assertFailsWith<RpcException> { source.signOutInactiveSessions(now) }
        server.calls.clear()
        server.answer("GetCurrentUserRefreshTokens", Authentication.UserRefreshTokensResponse.newBuilder().addRefreshTokens(session(1, thisDevice = true, active = old)).build())
        source.signOutInactiveSessions(now)
        assertEquals(listOf("GetCurrentUserRefreshTokens"), server.methods)
    }

    @Test fun oneOrTheOthersAreSignedOutAndADeviceRenamed() = runBlocking<Unit> {
        val server = FakeRellm()
        val source = server.source()
        source.signOutSession(4)
        source.signOutOtherSessions()
        source.renameSession(4, "Phone")
        source.renameSession(null, "Mine")
        val deletes = server.bodies("DeleteRefreshTokens").map { Authentication.DeleteRefreshTokensRequest.parseFrom(it) }
        assertEquals(listOf(4L), deletes[0].idsList)
        assertTrue(deletes[1].others)
        val renames = server.bodies("UpdateRefreshToken").map { Authentication.UpdateRefreshTokenRequest.parseFrom(it) }
        assertEquals(4L to "Phone", renames[0].id to renames[0].deviceName)
        assertFalse(renames[1].hasId())
    }

    @Test fun anAdminSeesEveryAccountsSessions() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer(
            "GetAccountSessions",
            Authentication.GetAccountSessionsResponse.newBuilder().setHasMore(true).addAccounts(
                Authentication.AccountSessions.newBuilder().setUser(who("u")).setLastActiveAt(stampAt(8)).addSessions(session(1, active = 1)).addSessions(session(2, active = 8)),
            ).build(),
        )
        val listing = server.source().accountSessions(limit = 7)
        assertTrue(listing.hasMore)
        val account = listing.accounts.single()
        assertEquals("u", account.id)
        assertEquals(Instant.ofEpochSecond(8), account.lastActive)
        assertEquals(listOf(2L, 1L), account.sessions.map { it.id })
        assertEquals(7, Authentication.GetAccountSessionsRequest.parseFrom(server.body("GetAccountSessions")).limit)
    }

    @Test fun recordedFailuresAreReadWithTheirSource() = runBlocking<Unit> {
        val server = FakeRellm()
        server.answer(
            "GetServerFailures",
            ServerConfigurationOuterClass.GetServerFailuresResponse.newBuilder().setHasMore(true).addFailures(
                ServerConfigurationOuterClass.ServerFailure.newBuilder().setId("1").setSource(ServerConfigurationOuterClass.ServerFailureSource.SERVER_FAILURE_RPC).setComponent("GetPosts").setMessage("boom").setLastAt(stampAt(3)),
            ).build(),
        )
        val listing = server.source().serverFailures()
        assertTrue(listing.hasMore)
        val failure = listing.failures.single()
        assertEquals("API: GetPosts", failure.title)
        assertNotNull(failure.lastAt)
        assertNull(failure.firstAt)
    }
}

class OccasionListTests {
    @Test fun noDatesAskedForIsNoCall() = runBlocking<Unit> {
        val server = FakeRellm()
        assertEquals(emptyList(), server.source().occasions(emptyList()))
        assertTrue(server.calls.isEmpty())
        server.answer("GetEvents", rellm.Events.GetEventsResponse.getDefaultInstance())
        server.source().occasions(listOf("o"))
        assertEquals(listOf("o"), rellm.Events.GetEventsRequest.parseFrom(server.body("GetEvents")).occasionPostIdsList)
    }
}
