package org.rellm.app

import com.google.protobuf.MessageLite
import com.google.protobuf.Timestamp
import org.rellm.core.GrpcWeb
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpStream
import org.rellm.core.HttpTransport
import org.rellm.core.NetworkException
import rellm.Authentication
import rellm.Events
import rellm.Federation
import rellm.InboxOuterClass
import rellm.LocationOuterClass
import rellm.Market
import rellm.MediaOuterClass
import rellm.Messages
import rellm.Permissions.Permission
import rellm.Posts
import rellm.ServerConfigurationOuterClass
import rellm.ServerConfigurationOuterClass.CustomNavigationTab
import rellm.ServerConfigurationOuterClass.NavigationTab
import rellm.Users
import rellm.VisibilityModeration.Moderation
import rellm.VisibilityModeration.Visibility
import java.net.URI
import java.util.Collections

/**
 * A Rellm server in memory, for the UI tests: it answers the app's own server with a little of everything and any method it doesn't know with an
 * empty message, and nothing else on the network exists (every other host fails to connect). [calls] is what it was asked.
 */
class FakeServer : HttpTransport {
    /** A call as it arrived: the method and the request's bytes. */
    class Call(val method: String, val body: ByteArray, val token: String?)

    val calls: MutableList<Call> = Collections.synchronizedList(mutableListOf())

    private val deleted: MutableSet<String> = Collections.synchronizedSet(mutableSetOf())

    /** A deleted post as a real server keeps it, for its replies' sake. */
    private fun emptied(post: Posts.Post): Posts.Post = post.toBuilder().clearAuthor().clearTitle().clearContent().clearLink().clearMedia().build()

    /** What a test wants answered instead: by method, given the call (null is an empty answer). */
    private val answers = java.util.concurrent.ConcurrentHashMap<String, (Call) -> MessageLite?>()

    /** Refusals a test asked for, by method: the gRPC status and what the server says. */
    private val refusals = java.util.concurrent.ConcurrentHashMap<String, Pair<Int, String>>()

    /** What the rest of the network answers (a Mastodon instance, say); by default there is no such host. */
    @Volatile var web: ((HttpRequest) -> HttpResponse?)? = null

    fun on(method: String, handler: (Call) -> MessageLite?) { refusals.remove(method); answers[method] = handler }

    fun refuse(method: String, message: String, code: Int = 3) { refusals[method] = code to message }

    fun accept(method: String) { refusals.remove(method) }

    fun count(method: String): Int = synchronized(calls) { calls.count { it.method == method } }

    fun called(method: String): Boolean = synchronized(calls) { calls.any { it.method == method } }
    fun last(method: String): Call = synchronized(calls) { calls.last { it.method == method } }

    override suspend fun send(request: HttpRequest): HttpResponse {
        if (URI(request.url).host != HOST) return web?.invoke(request) ?: throw NetworkException("no such host in the tests")
        if (request.url.endsWith("/backend_host")) return HttpResponse(200, emptyMap(), HOST.toByteArray(), request.url)
        val call = received(request)
        refusals[call.method]?.let { (code, message) ->
            return HttpResponse(200, emptyMap(), frame(0x80, "grpc-status:$code\r\ngrpc-message:$message\r\n".toByteArray()), request.url)
        }
        return HttpResponse(200, emptyMap(), frame(0, answer(call)) + frame(0x80, "grpc-status:0\r\n".toByteArray()), request.url)
    }

    /** What the inbox stream says after its first snapshot, as a test puts it there ([push]). */
    private val frames = kotlinx.coroutines.channels.Channel<InboxOuterClass.InboxFrame>(kotlinx.coroutines.channels.Channel.UNLIMITED)

    /** The inbox is now [inbox]: the open stream says so. */
    fun push(inbox: InboxOuterClass.Inbox) { frames.trySend(InboxOuterClass.InboxFrame.newBuilder().setCursor(at(0)).setSnapshot(inbox).build()) }

    /** The only stream is the inbox's: what is in it, and then what a test [push]es. */
    override suspend fun open(request: HttpRequest, idleTimeoutMs: Long): HttpStream {
        if (URI(request.url).host != HOST) throw NetworkException("no such host in the tests")
        received(request)
        val snapshot = InboxOuterClass.InboxFrame.newBuilder().setCursor(at(0)).setSnapshot(inbox).build()
        return object : HttpStream {
            private var sent = false
            override val status = 200
            override fun header(name: String): String? = null
            override suspend fun read(): ByteArray? = if (sent) frame(0, frames.receive().toByteArray()) else frame(0, snapshot.toByteArray()).also { sent = true }
            override fun close() {}
        }
    }

    private fun received(request: HttpRequest): Call {
        val body = request.body ?: ByteArray(0)
        return Call(request.url.substringAfterLast('/'), body.copyOfRange(minOf(5, body.size), body.size), request.headers["Authorization"]).also { calls += it }
    }

    private fun frame(flag: Int, payload: ByteArray): ByteArray = GrpcWeb.requestBody(payload).also { it[0] = flag.toByte() }

    private fun answer(call: Call): ByteArray {
        answers[call.method]?.let { return it(call)?.toByteArray() ?: ByteArray(0) }
        return usual(call)
    }

    private fun usual(call: Call): ByteArray = when (call.method) {
        "GetServiceVersion" -> Federation.GetServiceVersionResponse.newBuilder().setVersion("1.2.3-test").build()
        "GetServerConfiguration" -> configuration
        "ConfigureServer" -> ServerConfigurationOuterClass.ServerConfiguration.parseFrom(call.body)
        "AccessToken" -> Authentication.AccessTokenResponse.newBuilder().setAccessToken(Authentication.ExpirableToken.newBuilder().setToken("access").setExpiresAt(at(15))).build()
        "Login" -> Authentication.RefreshTokenResponse.newBuilder().setRefreshToken(Authentication.ExpirableToken.newBuilder().setToken("refresh"))
            .setAccessToken(Authentication.ExpirableToken.newBuilder().setToken("access").setExpiresAt(at(15))).setUser(reader).build()
        "GetCurrentUser" -> reader
        "GetUsers" -> {
            val asked = Users.GetUsersRequest.parseFrom(call.body)
            Users.GetUsersResponse.newBuilder().setHasNextPage(false).addAllUsers(
                listOf(reader, friend).filter { (!asked.hasUsername() || it.username == asked.username) && (!asked.hasUserId() || it.id == asked.userId) },
            ).build()
        }
        "UpdateUser" -> Users.User.parseFrom(call.body)
        "GetPosts" -> {
            val asked = Posts.GetPostsRequest.parseFrom(call.body)
            val posts = if (!asked.hasPostId()) listOf(post, picturePost) else if (asked.replyDepth > 0) listOf(reply) else listOf(post, picturePost, tabPost, event.post).filter { it.id == asked.postId }
            Posts.GetPostsResponse.newBuilder().setHasNextPage(false).addAllPosts(posts.map { if (it.id in deleted) emptied(it) else it }).build()
        }
        "DeletePost" -> Posts.Post.parseFrom(call.body).also { deleted += it.id }
        "CreatePost" -> Posts.Post.parseFrom(call.body).toBuilder().setId("created").setAuthor(author(reader)).setCreatedAt(at(0)).build()
        "StarPost" -> post.toBuilder().setCurrentUserStarredAt(at(0)).build()
        "GetEvents" -> Events.GetEventsResponse.newBuilder().setHasNextPage(false).addEvents(event).build()
        "GetRsvps" -> Events.Rsvps.newBuilder().build()
        "UpsertRsvp" -> Events.Rsvp.parseFrom(call.body).toBuilder().setId("rsvp").build()
        "GetMedia" -> MediaOuterClass.GetMediaResponse.newBuilder().addAllMedia(media).build()
        "GetInbox" -> inbox
        "GetMessages" -> Messages.GetMessagesResponse.newBuilder().setHasNextPage(false).addMessages(message).build()
        "SendMessage" -> message.toBuilder().setId("sent").setSender(author(reader)).setBodyText(Messages.SendMessageRequest.parseFrom(call.body).bodyText).build()
        "GetMarketProducts" -> Market.GetMarketProductsResponse.newBuilder().addMarketProducts(product).build()
        "GetCurrentUserRefreshTokens" -> Authentication.UserRefreshTokensResponse.newBuilder().addAllRefreshTokens(sessions).build()
        "GetAccountSessions" -> Authentication.GetAccountSessionsResponse.newBuilder()
            .addAccounts(Authentication.AccountSessions.newBuilder().setUser(author(friend)).addAllSessions(sessions)).build()
        else -> null
    }?.toByteArray() ?: ByteArray(0)

    companion object {
        /** The app's own server (the tests build the default brand). */
        val HOST: String = BuildConfig.SERVER_HOST

        private fun at(minutes: Long): Timestamp = Timestamp.newBuilder().setSeconds(System.currentTimeMillis() / 1000 + minutes * 60).build()

        private fun author(user: Users.User): MediaOuterClass.Author =
            MediaOuterClass.Author.newBuilder().setUserId(user.id).setUsername(user.username).setRealName(user.realName).build()

        /** The person using the app, an admin of its server. */
        val reader: Users.User = Users.User.newBuilder().setId("reader").setUsername("riley").setRealName("Riley Reader").setBio("Reads *everything*.")
            .addPermissions(Permission.ADMIN).setVisibility(Visibility.GLOBAL_PUBLIC).setModeration(Moderation.UNMODERATED)
            .setDefaultFollowModeration(Moderation.UNMODERATED).setFollowerCount(3).setFollowingCount(2).setFriendCount(1).build()
        val friend: Users.User = Users.User.newBuilder().setId("friend").setUsername("frankie").setRealName("Frankie Friend").setBio("Plays **bass**.")
            .setVisibility(Visibility.GLOBAL_PUBLIC).setModeration(Moderation.UNMODERATED).setDefaultFollowModeration(Moderation.UNMODERATED).build()

        private fun image(id: String): MediaOuterClass.MediaReference =
            MediaOuterClass.MediaReference.newBuilder().setId(id).setName("A picture").addSizes(size("image/png")).build()

        private fun size(type: String): MediaOuterClass.MediaSize =
            MediaOuterClass.MediaSize.newBuilder().setConversion(MediaOuterClass.MediaConversion.MEDIA_CONVERSION_ORIGINAL).setContentType(type).setSizeBytes(2048).setAspectRatio(1.5f).build()

        private fun postOf(id: String, title: String, content: String): Posts.Post.Builder = Posts.Post.newBuilder().setId(id).setTitle(title).setContent(content)
            .setAuthor(author(friend)).setVisibility(Visibility.GLOBAL_PUBLIC).setModeration(Moderation.UNMODERATED).setCreatedAt(at(-60)).setPublishedAt(at(-60)).setLastActivityAt(at(-60))

        val post: Posts.Post = postOf(
            "post", "Bass lines", "# The *low* end\n\nSome **bold** words, `code` and [a link](https://example.com).\n\n- one\n- two\n\n> Quoted\n\n| a | b |\n|---|---|\n| 1 | 2 |",
        ).setResponseCount(1).setReplyCount(1).build()
        val picturePost: Posts.Post = postOf("pictures", "Two pictures", "From last night.").addMedia(image("image")).addMedia(image("image2")).build()
        /** The one a tab of the server's shows. */
        val tabPost: Posts.Post = postOf("tab", "House rules", "Shoes off.").build()
        val reply: Posts.Post = postOf("reply", "", "Nice one!").clearTitle().setReplyToPostId("post").setContext(Posts.PostContext.REPLY).build()
        val event: Events.Event = Events.Event.newBuilder()
            .setPost(postOf("event", "Jazz night", "Bring a chair.").setContext(Posts.PostContext.EVENT))
            .setInfo(Events.EventInfo.newBuilder().setAllowsRsvps(true).setAllowsAnonymousRsvps(true))
            .setOccasionCount(1)
            .addOccasions(
                Events.Occasion.newBuilder().setEventId("event").setPost(postOf("occasion", "", "").clearTitle().clearContent().setContext(Posts.PostContext.OCCASION))
                    .setStartsAt(at(60)).setEndsAt(at(180)).setLocation(LocationOuterClass.Location.newBuilder().setUniformlyFormattedAddress("1 Main Street")),
            ).build()

        private fun mediaOf(id: String, name: String, type: String): MediaOuterClass.Media = MediaOuterClass.Media.newBuilder().setId(id).setName(name)
            .setAuthor(author(reader)).setVisibility(Visibility.GLOBAL_PUBLIC).setModeration(Moderation.UNMODERATED).setProcessed(true)
            .setCreatedAt(at(-60)).setUpdatedAt(at(-60)).addSizes(size(type)).build()
        val media = listOf(mediaOf("image", "Stage picture", "image/png"), mediaOf("track", "Slow blues", "audio/mpeg"), mediaOf("video", "Encore", "video/mp4"))

        val message: Messages.Message = Messages.Message.newBuilder().setId("message").setSender(author(friend)).setBodyText("Are you coming tonight?").setCreatedAt(at(-5))
            .setMessagingGroup(Messages.MessagingGroup.newBuilder().setId("group").addMembers(author(friend)).addMembers(author(reader)).setCreatedAt(at(-5))).build()
        private val inbox: InboxOuterClass.Inbox = InboxOuterClass.Inbox.newBuilder().addMessages(message)
            .addTags(
                Posts.Tag.newBuilder().setPostId("post").setTaggedUser(author(reader)).setTaggedBy(author(friend)).setModeration(Moderation.PENDING)
                    .setCreatedAt(at(-30)).setPost(post),
            ).build()

        private val product: Market.MarketProduct = Market.MarketProduct.newBuilder().setId("product").setType(Market.PurchaseType.PURCHASE_TYPE_MEDIA_STORAGE)
            .setPeriod(Market.PurchasePeriod.PURCHASE_PERIOD_MONTHLY).setAmount(500).setCurrency(840).setAvailableCount(10).setCreatedAt(at(-60))
            .setMediaStorageSubscriptionDetails(Market.MediaStorageSubscriptionDetails.newBuilder().setAllocationBytes(5L shl 30)).build()

        private val sessions = listOf(
            Authentication.RefreshTokenMetadata.newBuilder().setId(1).setDeviceName("This phone").setIsThisDevice(true).setCreatedAt(at(-600)).setLastActiveAt(at(-1)).build(),
            Authentication.RefreshTokenMetadata.newBuilder().setId(2).setDeviceName("Old laptop").setCreatedAt(at(-90_000)).setLastActiveAt(at(-80_000)).build(),
        )

        /** Every page the app has is a tab of this server, and so is a post. */
        val configuration: ServerConfigurationOuterClass.ServerConfiguration = ServerConfigurationOuterClass.ServerConfiguration.newBuilder()
            .setServerInfo(
                ServerConfigurationOuterClass.ServerInfo.newBuilder().setName("The Test Server").setShortName("Test Server").setDescription("A server for **tests**.")
                    .setPrivacyPolicy("We keep nothing.").setMediaPolicy("Be kind.")
                    .setColors(ServerConfigurationOuterClass.ServerColors.newBuilder().setPrimary(0x1565C0).setNavigation(0xB23B3B)),
            )
            .setMarketSettings(ServerConfigurationOuterClass.MarketSettings.newBuilder().setEnabled(true))
            .setCustomTabs(
                ServerConfigurationOuterClass.CustomNavigationTabSet.newBuilder().addAllTabs(
                    listOf(
                        NavigationTab.EVENTS_TAB to "events", NavigationTab.POSTS_TAB to "posts", NavigationTab.PEOPLE_TAB to "people", NavigationTab.ABOUT_TAB to "about",
                        NavigationTab.MARKET_TAB to "market", NavigationTab.MEDIA_TAB to "media", NavigationTab.VIDEO_TAB to "video", NavigationTab.AUDIO_TAB to "audio",
                        NavigationTab.IMAGES_TAB to "images",
                    ).map { (tab, path) -> CustomNavigationTab.newBuilder().setTab(tab).setPath(path).build() } +
                        CustomNavigationTab.newBuilder().setPostId(tabPost.id).setTitle("Rules").setPath("rules").build(),
                ),
            ).build()
    }
}
