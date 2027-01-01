package org.rellm.core.feed

import com.google.protobuf.Empty
import com.google.protobuf.MessageLite
import com.google.protobuf.Timestamp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.withLock
import org.rellm.core.RellmRpc
import org.rellm.core.DestinationRefusedException
import org.rellm.core.RpcException
import org.rellm.core.ServerEndpoint
import org.rellm.core.accounts.AccountError
import org.rellm.core.accounts.AccountException
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.content.MarkdownParser
import rellm.Authentication
import rellm.Events
import rellm.Federation
import rellm.Market
import rellm.MediaOuterClass
import rellm.Messages
import rellm.Permissions
import rellm.Posts
import rellm.ServerConfigurationOuterClass
import rellm.Users
import rellm.VisibilityModeration
import java.time.Instant

/**
 * Everything the app asks one Rellm server: reads and writes, as the account it was made for (or anonymously). Every call acts as the
 * data source's account; the server refuses what needs an account when there is none.
 */
class RellmDataSource(
    val endpoint: ServerEndpoint,
    val rpc: RellmRpc,
    val accounts: AccountService,
    /** Act as this account and no other (a thread of the Messages page, a profile being edited). Null: the host's first enabled account. */
    val accountId: String? = null,
    /** Never sign in: the server's public content. */
    val anonymous: Boolean = false,
    /**
     * Let an account that is switched off (still signed in) act, when [accountId] names it: for managing that account's own signed-in devices,
     * which switching an account off doesn't end. Browsing and everything else leaves it false, so a switched-off account is never used to read
     * or post. It never lets another account, or a guest, stand in.
     */
    val includesSwitchedOff: Boolean = false,
) {
    val source = FeedSource(SourceKind.RELLM, endpoint.host)
    val adapter = RellmAdapter(endpoint)

    /** The adapter for posts and events that are about to be asked for, which says so in each ([FeedPost.readAt]). */
    fun adapterNow() = RellmAdapter(endpoint, Instant.now())

    fun activeAccount(): RellmAccount? {
        if (anonymous) return null
        val book = accounts.book
        if (accountId != null) return book.rellm.firstOrNull { it.id == accountId && it.host == endpoint.host && (it.enabled || includesSwitchedOff) && !it.needsPassword }
        return book.activeRellmAccount(endpoint.host)
    }

    /** [patienceMs]: how long to wait for a call the server itself takes long over ([RellmRpc.call]). */
    suspend fun <R> call(method: String, request: MessageLite, patienceMs: Long? = null, parse: (ByteArray) -> R): R {
        val account = activeAccount()
        if (account != null) {
            try {
                return try {
                    accounts.perform(account.id) { token -> rpc.call(method, request, endpoint, token, patienceMs = patienceMs, parse = parse) }
                } catch (e: kotlinx.coroutines.CancellationException) {
                    throw e
                } catch (e: Exception) {
                    // Managing a switched-off account's own devices (includesSwitchedOff) is the reader's deliberate act on a session that is still
                    // theirs, so it reaches that account's server whatever its approval (a paused private one too), for this call only -- as a sign-out
                    // does: the ordinary route first, repeated with the one-call approval only when the guard refused it before anything was sent (never after a request went out: a lost answer
                    // must not be repeated, since the first attempt may have done its work).
                    if (!includesSwitchedOff || account.enabled || e !is DestinationRefusedException) throw e
                    accounts.perform(account.id, approving = true) { token -> rpc.call(method, request, endpoint, token, approving = true, patienceMs = patienceMs, parse = parse) }
                }
            } catch (e: AccountException) {
                // The session is over (the Accounts panel will say so); the server's public content is still readable.
                if (e.error != AccountError.SESSION_ENDED || accountId != null) throw e
            }
        } else if (accountId != null) {
            // Asked to act as one account that can't: never as another, and never anonymously.
            throw AccountException(AccountError.SESSION_ENDED)
        }
        return rpc.call(method, request, endpoint, null, patienceMs = patienceMs, parse = parse)
    }

    private suspend fun callUnit(method: String, request: MessageLite) { call(method, request) { } }

    // Posts

    data class PostsRequest(
        val listing: Posts.PostListingType = Posts.PostListingType.ALL_ACCESSIBLE_POSTS,
        val page: Int = 0,
        val authorUserId: String? = null,
        val excludedAuthorUserIds: List<String> = emptyList(),
        val searchText: String? = null,
        val publishedOrCreatedBefore: Instant? = null,
    )

    data class PostsResult(val posts: List<FeedPost>, val hasMore: Boolean)

    suspend fun posts(options: PostsRequest): PostsResult {
        val request = Posts.GetPostsRequest.newBuilder().setListingType(options.listing).setPage(options.page)
        options.authorUserId?.let { request.authorUserId = it }
        request.addAllExcludedAuthorUserIds(options.excludedAuthorUserIds)
        options.publishedOrCreatedBefore?.let { request.publishedOrCreatedBefore = it.toTimestamp() }
        if (!options.searchText.isNullOrEmpty()) {
            request.searchText = options.searchText
            if (options.listing == Posts.PostListingType.ALL_ACCESSIBLE_POSTS) request.listingType = Posts.PostListingType.TEXT_SEARCH
        }
        val adapter = adapterNow()
        val response = call("GetPosts", request.build()) { Posts.GetPostsResponse.parseFrom(it) }
        return PostsResult(response.postsList.map(adapter::post), hasNextPage(if (response.hasHasNextPage()) response.hasNextPage else null, response.postsCount, PAGE_SIZE))
    }

    suspend fun post(id: String): FeedPost? {
        val adapter = adapterNow()
        val response = call("GetPosts", Posts.GetPostsRequest.newBuilder().setPostId(id).build()) { Posts.GetPostsResponse.parseFrom(it) }
        return response.postsList.firstOrNull()?.let(adapter::post)
    }

    // Events

    data class EventsRequest(
        val listing: Events.EventListingType = Events.EventListingType.ALL_ACCESSIBLE_EVENTS,
        val startsAfter: Instant? = null,
        val endsAfter: Instant? = null,
        val startsBefore: Instant? = null,
        val endsBefore: Instant? = null,
        val authorUserId: String? = null,
        val excludedAuthorUserIds: List<String> = emptyList(),
        val searchText: String? = null,
    )

    /**
     * [coveredUntil]: every matching event that starts before it (and ends after the request's `endsAfter`) is in [events];
     * [Instant.MAX] when the server had nothing more, null when nothing can be said.
     */
    data class EventsResult(val events: List<FeedEvent>, val isComplete: Boolean, val coveredUntil: Instant? = null)

    /** Reads every page (up to 10) of the events a calendar needs, in start order. */
    suspend fun eventsListing(options: EventsRequest): EventsResult {
        val events = mutableListOf<FeedEvent>()
        // A listing is in start order (a search is in relevance order): everything before the latest start is in hand.
        fun reached(): Instant? = if (options.searchText?.trim().isNullOrEmpty()) events.maxOfOrNull { it.startsAt } else null
        for (page in 0 until MAX_EVENT_PAGES) {
            val request = eventsRequest(options).setPage(page).build()
            val adapter = adapterNow()
            val response = try {
                call("GetEvents", request) { Events.GetEventsResponse.parseFrom(it) }
            } catch (e: Exception) {
                // A later page failing keeps what the earlier ones brought (flagged incomplete); the first failing is an error.
                if (page == 0 || e is CancellationException) throw e
                return EventsResult(events, false, reached())
            }
            val pageEvents = response.eventsList.flatMap(adapter::events)
            events += pageEvents
            // An older server ignores `page` (it would answer page 0 again), so it is not paged: a full answer may be cut short.
            if (!response.hasHasNextPage()) {
                val complete = response.eventsCount < EVENTS_PAGE_SIZE
                return EventsResult(events, complete, if (complete) Instant.MAX else reached())
            }
            if (!response.hasNextPage) return EventsResult(events, true, Instant.MAX)
            // Listing pages come in start order and the server does not apply `starts_before`: once a page reaches past it,
            // later pages hold only events the caller would discard. (A search is in relevance order, so it reads on.)
            val before = options.startsBefore
            val last = pageEvents.maxOfOrNull { it.startsAt }
            if (request.searchText.isEmpty() && before != null && last?.isAfter(before) == true) return EventsResult(events, true, last)
        }
        return EventsResult(events, false, reached())
    }

    suspend fun events(options: EventsRequest): List<FeedEvent> = eventsListing(options).events

    private fun eventsRequest(options: EventsRequest): Events.GetEventsRequest.Builder {
        val request = Events.GetEventsRequest.newBuilder().setListingType(options.listing)
        val filter = Events.TimeFilter.newBuilder()
        options.startsAfter?.let { filter.startsAfter = it.toTimestamp() }
        options.endsAfter?.let { filter.endsAfter = it.toTimestamp() }
        // (`startsBefore` is not sent: the listing stops itself once past it, which keeps `coveredUntil` exact.)
        options.endsBefore?.let { filter.endsBefore = it.toTimestamp() }
        request.timeFilter = filter.build()
        options.authorUserId?.let { request.authorUserId = it }
        request.addAllExcludedAuthorUserIds(options.excludedAuthorUserIds)
        val text = options.searchText?.trim()
        if (!text.isNullOrEmpty()) {
            request.searchText = text
            if (options.listing == Events.EventListingType.ALL_ACCESSIBLE_EVENTS) request.listingType = Events.EventListingType.EVENT_TEXT_SEARCH
        }
        return request
    }

    // Users

    data class UsersResult(val users: List<FeedUser>, val hasMore: Boolean)

    /** One user by id with the profiles they link to (to cross-check a linked profile on another server). Null when no such user. */
    suspend fun federatedProfileInfo(userId: String): FederatedProfileInfo? {
        val user = call("GetUsers", Users.GetUsersRequest.newBuilder().setUserId(userId).build()) { Users.GetUsersResponse.parseFrom(it) }.usersList.firstOrNull() ?: return null
        return FederatedProfileInfo(adapter.author(user), user.username, user.realName, user.federatedProfilesList.map { FederatedAccountRef(it.host, it.userId) })
    }

    /** The profiles the user `userId` links to (empty when no such user, or none). */
    suspend fun federatedAccounts(userId: String): List<FederatedAccountRef> = federatedProfileInfo(userId)?.federatedProfiles.orEmpty()

    /** Links the signed-in account's profile to another account's (`FederateProfile` always acts on the caller's own). */
    suspend fun federate(account: FederatedAccountRef) {
        call("FederateProfile", Federation.FederatedAccount.newBuilder().setHost(account.host).setUserId(account.userId).build()) { Federation.FederatedAccount.parseFrom(it) }
    }

    /** The inverse: removes the link from the signed-in account's profile. */
    suspend fun defederate(account: FederatedAccountRef) {
        call("DefederateProfile", Federation.FederatedAccount.newBuilder().setHost(account.host).setUserId(account.userId).build()) { Empty.parseFrom(it) }
    }

    /**
     * Every event of the listing for each of `authors` on this server, as one list (a profile and the linked profiles that share a server).
     * One author or none is just [eventsListing]; with several, one that can't be read leaves the rest (all failing is the failure), and the
     * answer is complete only if every part was.
     */
    suspend fun eventsListing(options: EventsRequest, authors: List<String>): EventsResult {
        if (authors.size <= 1) return eventsListing(authors.firstOrNull()?.let { options.copy(authorUserId = it) } ?: options)
        val events = mutableListOf<FeedEvent>()
        var complete = true
        var until: Instant? = Instant.MAX
        var answered = false
        var failure: Exception? = null
        val seen = HashSet<String>()
        for (id in authors) {
            try {
                val result = eventsListing(options.copy(authorUserId = id))
                answered = true
                complete = complete && result.isComplete
                until = until?.let { so -> result.coveredUntil?.let { minOf(so, it) } }
                events += result.events.filter { seen.add(it.id) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failure = failure ?: e
                complete = false
                until = null
            }
        }
        if (!answered && failure != null) throw failure
        return EventsResult(events, complete, until)
    }

    suspend fun users(listing: Users.UserListingType = Users.UserListingType.EVERYONE, search: String? = null, page: Int = 0): UsersResult {
        val request = Users.GetUsersRequest.newBuilder().setListingType(listing).setPage(page)
        // `search_text` is only read by the `*_TEXT_SEARCH` listings: sent with `EVERYONE` it is ignored.
        val text = search?.trim()
        if (!text.isNullOrEmpty()) {
            request.searchText = text
            if (listing == Users.UserListingType.EVERYONE) request.listingType = Users.UserListingType.USERS_TEXT_SEARCH
        }
        return usersResult(call("GetUsers", request.build()) { Users.GetUsersResponse.parseFrom(it) })
    }

    private fun usersResult(r: Users.GetUsersResponse) =
        UsersResult(r.usersList.map(adapter::user), hasNextPage(if (r.hasHasNextPage()) r.hasNextPage else null, r.usersCount, USERS_PAGE_SIZE))

    suspend fun userById(userId: String): Users.User? =
        call("GetUsers", Users.GetUsersRequest.newBuilder().setUserId(userId).build()) { Users.GetUsersResponse.parseFrom(it) }.usersList.firstOrNull { it.id == userId }

    suspend fun user(username: String): Users.User? =
        call("GetUsers", Users.GetUsersRequest.newBuilder().setUsername(username).build()) { Users.GetUsersResponse.parseFrom(it) }.usersList.firstOrNull()

    suspend fun relatedUsers(listing: Users.UserListingType, userId: String, search: String? = null, page: Int = 0): UsersResult {
        // `search_text` is only read by the `*_TEXT_SEARCH` listings, so a search moves to its own listing.
        val text = search?.trim().orEmpty()
        val searching = if (text.isEmpty()) listing else when (listing) {
            Users.UserListingType.FOLLOWERS -> Users.UserListingType.FOLLOWERS_TEXT_SEARCH
            Users.UserListingType.FOLLOWING -> Users.UserListingType.FOLLOWING_TEXT_SEARCH
            Users.UserListingType.FRIENDS -> Users.UserListingType.FRIENDS_TEXT_SEARCH
            Users.UserListingType.FOLLOW_REQUESTS -> Users.UserListingType.FOLLOW_REQUESTS_TEXT_SEARCH
            else -> listing
        }
        val request = Users.GetUsersRequest.newBuilder().setListingType(searching).setUserId(userId).setPage(page)
        if (text.isNotEmpty()) request.searchText = text
        return usersResult(call("GetUsers", request.build()) { Users.GetUsersResponse.parseFrom(it) })
    }

    // The viewer

    data class Viewer(val userId: String, val username: String, val realName: String, val permissions: Set<Permissions.Permission>, val friendTagModeration: VisibilityModeration.Moderation) {
        val isAdmin: Boolean get() = Permissions.Permission.ADMIN in permissions
        fun canEdit(authorId: String) = isAdmin || authorId == userId
        fun can(permission: Permissions.Permission) = isAdmin || permission in permissions
    }

    suspend fun currentUser(): Users.User = call("GetCurrentUser", Empty.getDefaultInstance()) { Users.User.parseFrom(it) }

    suspend fun viewer(): Viewer = currentUser().let { Viewer(it.id, it.username, it.realName, it.permissionsList.toSet(), it.friendTagModeration) }

    // Post threads and writes

    data class PostThread(val post: FeedPost, val editable: EditablePost, val replies: List<PostThread>) {
        /** Tells posts apart on a page. What the server knows the post by is [EditablePost.id]. */
        val id: String get() = post.id
        val replyTotal: Int get() = replies.fold(replies.size) { a, r -> a + r.replyTotal }
    }

    data class EditablePost(
        val id: String, val authorId: String, val title: String, val content: String, val link: String,
        val visibility: VisibilityModeration.Visibility?, val moderation: VisibilityModeration.Moderation, val mediaIds: List<String>, val replyToPostId: String?,
        /** An event's or occasion's own post: `MODERATE_EVENTS` moderates it as well as `MODERATE_POSTS` (the server's `UpdatePost` rule). */
        val isEventPost: Boolean = false,
    ) {
        constructor(post: Posts.Post) : this(
            post.id, if (post.hasAuthor()) post.author.userId else "", if (post.hasTitle()) post.title else "", if (post.hasContent()) post.content else "",
            if (post.hasLink()) post.link else "", post.visibility.takeIf { it != VisibilityModeration.Visibility.VISIBILITY_UNKNOWN && it != VisibilityModeration.Visibility.UNRECOGNIZED },
            post.moderation, post.mediaList.map { it.id }, if (post.hasReplyToPostId()) post.replyToPostId else null,
            post.context == Posts.PostContext.EVENT || post.context == Posts.PostContext.OCCASION,
        )
    }

    /** A post and its replies, for the post page. */
    suspend fun thread(postId: String, depth: Int = 4): PostThread? = coroutineScope {
        val postRequest = Posts.GetPostsRequest.newBuilder().setPostId(postId).build()
        val repliesRequest = postRequest.toBuilder().setReplyDepth(maxOf(1, depth)).build()
        val adapter = adapterNow()
        val found = async { call("GetPosts", postRequest) { Posts.GetPostsResponse.parseFrom(it) } }
        val replies = async { call("GetPosts", repliesRequest) { Posts.GetPostsResponse.parseFrom(it) } }
        val post = found.await().postsList.firstOrNull { it.id == postId } ?: return@coroutineScope null
        thread(post.toBuilder().clearReplies().addAllReplies(replies.await().postsList).build(), adapter)
    }

    private fun thread(post: Posts.Post, adapter: RellmAdapter): PostThread =
        PostThread(adapter.post(post), EditablePost(post), post.repliesList.sortedBy { it.createdAt.seconds * 1_000_000_000 + it.createdAt.nanos }.map { thread(it, adapter) })

    data class PostDraft(
        val title: String = "", val content: String = "", val link: String = "", val visibility: VisibilityModeration.Visibility = VisibilityModeration.Visibility.GLOBAL_PUBLIC,
        val replyToPostId: String? = null, val mediaIds: List<String> = emptyList(), val taggedUserIds: List<String> = emptyList(),
    ) {
        val isEmpty: Boolean get() = listOf(title, content, link).all { it.isBlank() } && mediaIds.isEmpty()

        fun proto(context: Posts.PostContext = Posts.PostContext.POST, authorId: String? = null): Posts.Post {
            val post = Posts.Post.newBuilder().setContext(if (replyToPostId == null) context else Posts.PostContext.REPLY)
            title.trim().takeIf { it.isNotEmpty() }?.let { post.title = it }
            content.trim().takeIf { it.isNotEmpty() }?.let { post.content = it }
            link.trim().takeIf { it.isNotEmpty() }?.let { post.link = it }
            replyToPostId?.let { post.replyToPostId = it }
            post.visibility = visibility
            mediaIds.forEach { post.addMedia(MediaOuterClass.MediaReference.newBuilder().setId(it)) }
            taggedUserIds.filter { it != authorId }.forEach { post.addTags(Posts.Tag.newBuilder().setTaggedUser(MediaOuterClass.Author.newBuilder().setUserId(it))) }
            return post.build()
        }
    }

    suspend fun createPost(draft: PostDraft, authorId: String? = null): FeedPost =
        adapterNow().post(call("CreatePost", draft.proto(authorId = authorId)) { Posts.Post.parseFrom(it) })

    suspend fun currentPost(id: String): Posts.Post {
        val request = Posts.GetPostsRequest.newBuilder().setPostId(id).setReplyDepth(0).build()
        val post = call("GetPosts", request) { Posts.GetPostsResponse.parseFrom(it) }.postsList.firstOrNull() ?: throw RpcException(RpcException.NOT_FOUND, "post_not_found")
        return post.toBuilder().clearReplies().clearTags().build()
    }

    suspend fun updatePost(edited: EditablePost): FeedPost {
        val post = currentPost(edited.id).toBuilder().setTitle(edited.title).setContent(edited.content).setLink(edited.link)
        edited.visibility?.let { post.visibility = it }
        post.clearMedia()
        edited.mediaIds.forEach { post.addMedia(MediaOuterClass.MediaReference.newBuilder().setId(it)) }
        return adapterNow().post(call("UpdatePost", post.build()) { Posts.Post.parseFrom(it) })
    }

    /** Changes the moderation status only (an admin or a moderator). */
    suspend fun moderate(postId: String, to: VisibilityModeration.Moderation) {
        // `moderation_only` makes a server that knows it apply only the decision, so a moderator or Admin can never put an older copy of the
        // title, content or media over what the author edited meanwhile. The post is still read and sent whole: a server that predates the flag
        // ignores it and would treat a bare request's omitted content as empty -- so if it can't be read, nothing is sent at all.
        val base = currentPost(postId).toBuilder()
        call("UpdatePost", base.setModeration(to).setModerationOnly(true).build()) { }
    }

    suspend fun deletePost(id: String) {
        call("DeletePost", Posts.Post.newBuilder().setId(id).build()) { }
    }

    // Events

    data class OccasionDetail(
        val id: String, val post: FeedPost, val startsAt: Instant, val endsAt: Instant, val timeZoneId: String?, val location: String,
        val allowsRsvps: Boolean?, val maxAttendees: Int?, val goingAttendees: Int, val interestedAttendees: Int, val myRsvp: RsvpItem?,
    )

    data class EventDetail(
        val id: String, val post: FeedPost, val editable: EditablePost, val occasions: List<OccasionDetail>,
        val allowsRsvps: Boolean, val allowsAnonymousRsvps: Boolean, val maxAttendees: Int?, val permalink: String?,
    ) {
        /** Whether this date takes RSVPs: its own setting if it has one, else the event's (the server's own resolution, and the web app's `rsvpsAllowed`). */
        fun rsvpsOpen(occasion: OccasionDetail): Boolean = occasion.allowsRsvps ?: allowsRsvps
    }

    suspend fun eventDetail(eventId: String): EventDetail? {
        val request = Events.GetEventsRequest.newBuilder().setPostId(eventId).build()
        val adapter = adapterNow()
        return call("GetEvents", request) { Events.GetEventsResponse.parseFrom(it) }.eventsList.firstOrNull()?.let { eventDetail(adapter, it) }
    }

    private fun eventDetail(adapter: RellmAdapter, event: Events.Event): EventDetail {
        val info = if (event.hasInfo()) event.info else null
        val occasions = event.occasionsList.map { occasion ->
            val own = if (occasion.hasPost()) occasion.post else event.post
            val rsvp = if (occasion.hasInfo() && occasion.info.hasRsvpInfo()) occasion.info.rsvpInfo else null
            val starts = occasion.startsAt.toInstant()
            OccasionDetail(
                own.id, adapter.post(own), starts, maxOf(occasion.endsAt.toInstant(), starts), if (occasion.hasTimezone()) occasion.timezone else null,
                if (occasion.hasLocation()) occasion.location.uniformlyFormattedAddress else "",
                if (rsvp?.hasAllowsRsvps() == true) rsvp.allowsRsvps else null, if (rsvp?.hasMaxAttendees() == true) rsvp.maxAttendees else null,
                rsvp?.goingAttendees ?: 0, rsvp?.interestedAttendees ?: 0, if (occasion.hasCurrentUserRsvp()) rsvpItem(occasion.currentUserRsvp) else null,
            )
        }
        return EventDetail(
            event.post.id, adapter.post(event.post), EditablePost(event.post), occasions,
            // With no setting at either level the server says no.
            if (info?.hasAllowsRsvps() == true) info.allowsRsvps else false, if (info?.hasAllowsAnonymousRsvps() == true) info.allowsAnonymousRsvps else false,
            if (info?.hasMaxAttendees() == true) info.maxAttendees else null, endpoint.url("/event/${event.post.id}"),
        )
    }

    data class EventDraft(
        val post: PostDraft = PostDraft(), val startsAt: Instant, val endsAt: Instant, val timeZoneId: String, val location: String = "", val allowsRsvps: Boolean = true,
    ) {
        val isValid: Boolean get() = post.title.isNotBlank() && !endsAt.isBefore(startsAt)

        fun proto(authorId: String? = null): Events.Event {
            val occasion = Events.Occasion.newBuilder().setStartsAt(startsAt.toTimestamp()).setEndsAt(endsAt.toTimestamp()).setTimezone(timeZoneId)
            location.trim().takeIf { it.isNotEmpty() }?.let { occasion.location = rellm.LocationOuterClass.Location.newBuilder().setUniformlyFormattedAddress(it).build() }
            return Events.Event.newBuilder()
                .setPost(post.proto(Posts.PostContext.EVENT, authorId).toBuilder().setContext(Posts.PostContext.EVENT))
                .setInfo(Events.EventInfo.newBuilder().setAllowsRsvps(allowsRsvps)).addOccasions(occasion).build()
        }
    }

    suspend fun createEvent(draft: EventDraft, authorId: String? = null): EventDetail =
        eventDetail(adapterNow(), call("CreateEvent", draft.proto(authorId)) { Events.Event.parseFrom(it) })

    suspend fun deleteEvent(id: String) {
        call("DeleteEvent", Events.Event.newBuilder().setPost(Posts.Post.newBuilder().setId(id)).build()) { }
    }

    suspend fun currentEvent(id: String): Events.Event {
        val request = Events.GetEventsRequest.newBuilder().setPostId(id).build()
        val event = call("GetEvents", request) { Events.GetEventsResponse.parseFrom(it) }.eventsList.firstOrNull() ?: throw RpcException(RpcException.NOT_FOUND, "event_not_found")
        return event.toBuilder().apply { post = event.post.toBuilder().clearReplies().clearTags().build() }.build()
    }

    /** Whether RSVPs are on, for the whole event. Starts from the event as it is, so its post and the rest of its info are sent back unchanged. */
    suspend fun updateEventDetails(eventId: String, allowsRsvps: Boolean, allowsAnonymousRsvps: Boolean, maxAttendees: Int?): EventDetail {
        val current = currentEvent(eventId)
        val info = (if (current.hasInfo()) current.info.toBuilder() else Events.EventInfo.newBuilder())
            .setAllowsRsvps(allowsRsvps).setAllowsAnonymousRsvps(allowsAnonymousRsvps)
        if (maxAttendees != null) info.maxAttendees = maxOf(0, maxAttendees) else info.clearMaxAttendees()
        val event = current.toBuilder().clearOccasions().setInfo(info).build()
        return eventDetail(adapterNow(), call("UpdateEventDetails", event) { Events.Event.parseFrom(it) })
    }

    /** Changes one occasion's time, place and/or title, starting from the occasion as it is. */
    suspend fun updateOccasion(
        eventId: String, occasionId: String, startsAt: Instant, endsAt: Instant, timeZoneId: String?, location: String, title: String? = null,
    ): EventDetail {
        val current = currentEvent(eventId)
        val found = current.occasionsList.firstOrNull { it.post.id == occasionId } ?: throw RpcException(RpcException.NOT_FOUND, "occasion_not_found")
        val occasion = found.toBuilder()
        occasion.post = found.post.toBuilder().clearReplies().clearTags().apply { title?.let { setTitle(it) } }.build()
        occasion.eventId = eventId
        occasion.startsAt = startsAt.toTimestamp()
        occasion.endsAt = maxOf(endsAt, startsAt).toTimestamp()
        timeZoneId?.let { occasion.timezone = it }
        val address = location.trim()
        if (address.isEmpty()) occasion.clearLocation()
        else occasion.location = rellm.LocationOuterClass.Location.newBuilder().setUniformlyFormattedAddress(address).build()
        val event = Events.Event.newBuilder().setPost(Posts.Post.newBuilder().setId(eventId)).addOccasions(occasion).build()
        return eventDetail(adapterNow(), call("UpdateOccasions", event) { Events.Event.parseFrom(it) })
    }

    /** The post of the occasion [occasionId] as a template for another date: the fields a new occasion post takes, without its ID, replies or tags. */
    private fun occasionPostCopy(event: Events.Event, occasionId: String): Posts.Post {
        val source = event.occasionsList.firstOrNull { it.hasPost() && it.post.id == occasionId }?.post ?: return Posts.Post.getDefaultInstance()
        val copy = Posts.Post.newBuilder().setVisibility(source.visibility)
        if (source.hasTitle()) copy.title = source.title
        if (source.hasLink()) copy.link = source.link
        if (source.hasContent()) copy.content = source.content
        for (media in source.mediaList) copy.addMedia(MediaOuterClass.MediaReference.newBuilder().setId(media.id))
        return copy.build()
    }

    /** Adds [count] more occasions after the last one, [every] apart, with its length and place. */
    suspend fun addOccasions(detail: EventDetail, count: Int, every: Recurrence): EventDetail {
        val last = detail.occasions.lastOrNull() ?: return detail
        if (count <= 0) return detail
        val length = java.time.Duration.between(last.startsAt, last.endsAt)
        val event = Events.Event.newBuilder().setPost(Posts.Post.newBuilder().setId(detail.id))
        val sourcePost = occasionPostCopy(currentEvent(detail.id), last.id)
        every.startsAfter(last.startsAt, count, last.timeZoneId).forEach { start ->
            val occasion = Events.Occasion.newBuilder().setEventId(detail.id).setStartsAt(start.toTimestamp()).setEndsAt(start.plus(length).toTimestamp())
            // The new date's own post starts as a copy of the source date's (its visibility, title, link, description and media), with no ID so the server makes a new one;
            // without it the server would make a globally public one with nothing set.
            occasion.post = sourcePost
            last.timeZoneId?.let { occasion.timezone = it }
            if (last.location.isNotEmpty()) occasion.location = rellm.LocationOuterClass.Location.newBuilder().setUniformlyFormattedAddress(last.location).build()
            event.addOccasions(occasion)
        }
        return eventDetail(adapterNow(), call("CreateNewOccasions", event.build()) { Events.Event.parseFrom(it) })
    }

    /** Deletes one occasion and nothing else (`DeleteOccasion` names just that date and its event). */
    suspend fun deleteOccasion(occasionId: String, from: EventDetail): EventDetail {
        val occasion = Events.Occasion.newBuilder().setEventId(from.id).setPost(Posts.Post.newBuilder().setId(occasionId)).build()
        return eventDetail(adapterNow(), call("DeleteOccasion", occasion) { Events.Event.parseFrom(it) })
    }

    // RSVPs

    enum class RsvpChoice(val label: String, val proto: Events.RsvpStatus) {
        GOING("Going", Events.RsvpStatus.GOING), INTERESTED("Interested", Events.RsvpStatus.INTERESTED), NOT_GOING("Not Going", Events.RsvpStatus.NOT_GOING);

        companion object {
            fun of(status: Events.RsvpStatus) = entries.firstOrNull { it.proto == status }
        }
    }

    data class RsvpItem(
        val id: String, val occasionId: String, val userId: String?, val name: String, val avatarUrl: String?, val choice: RsvpChoice?,
        val requested: Boolean, val guests: Int, val publicNote: String, val privateNote: String,
    )

    data class RsvpSummary(val items: List<RsvpItem>, val going: Int, val interested: Int, val notGoing: Int)

    fun rsvpItem(rsvp: Events.Rsvp): RsvpItem {
        var name = "Guest"
        var userId: String? = null
        var avatar: String? = null
        when (rsvp.attendeeCase) {
            Events.Rsvp.AttendeeCase.USER_ATTENDEE -> {
                val user = rsvp.userAttendee
                userId = user.userId
                name = if (user.hasRealName() && user.realName.isNotEmpty()) user.realName else if (user.hasUsername()) user.username else "Someone"
                if (user.hasAvatar()) avatar = adapter.mediaUrl(user.avatar, "small")
            }
            Events.Rsvp.AttendeeCase.ANONYMOUS_ATTENDEE -> name = rsvp.anonymousAttendee.name.ifEmpty { "Guest" }
            else -> {}
        }
        return RsvpItem(rsvp.id, rsvp.occasionId, userId, name, avatar, RsvpChoice.of(rsvp.status), rsvp.status == Events.RsvpStatus.REQUESTED, rsvp.numberOfGuests, rsvp.publicNote, rsvp.privateNote)
    }

    suspend fun rsvps(occasionId: String): RsvpSummary {
        val response = call("GetRsvps", Events.GetRsvpsRequest.newBuilder().setOccasionId(occasionId).build()) { Events.Rsvps.parseFrom(it) }
        return RsvpSummary(response.rsvpsList.map(::rsvpItem), response.goingAttendees, response.interestedAttendees, response.notGoingCount)
    }

    suspend fun setRsvp(occasionId: String, existing: RsvpItem?, choice: RsvpChoice, guests: Int = 1, publicNote: String? = null, privateNote: String? = null): RsvpItem {
        // The server finds the RSVP by *who is attending* in the request, so the signed-in user goes in as the attendee, as the web app does.
        val attendeeId = activeAccount()?.userId ?: throw AccountException(AccountError.SESSION_ENDED)
        val mine = existing?.takeIf { it.userId == attendeeId }
        val rsvp = Events.Rsvp.newBuilder()
        mine?.let { rsvp.id = it.id }
        rsvp.userAttendee = Events.UserAttendee.newBuilder().setUserId(attendeeId).build()
        rsvp.occasionId = occasionId
        rsvp.status = choice.proto
        // The number of people coming, the reader included: the server refuses fewer than one.
        rsvp.numberOfGuests = maxOf(1, guests)
        rsvp.publicNote = publicNote ?: mine?.publicNote ?: ""
        rsvp.privateNote = privateNote ?: mine?.privateNote ?: ""
        return rsvpItem(call("UpsertRsvp", rsvp.build()) { Events.Rsvp.parseFrom(it) })
    }

    suspend fun deleteRsvp(item: RsvpItem) {
        val attendeeId = item.userId ?: activeAccount()?.userId ?: throw AccountException(AccountError.SESSION_ENDED)
        val rsvp = Events.Rsvp.newBuilder().setId(item.id).setOccasionId(item.occasionId).setUserAttendee(Events.UserAttendee.newBuilder().setUserId(attendeeId)).build()
        call("DeleteRsvp", rsvp) { }
    }

    // Following and profiles

    enum class FollowOutcome { FOLLOWING, REQUESTED }

    suspend fun follow(userId: String, viewerId: String): FollowOutcome {
        val follow = Users.Follow.newBuilder().setUserId(viewerId).setTargetUserId(userId).build()
        val response = call("CreateFollow", follow) { Users.Follow.parseFrom(it) }
        return if (response.targetUserModeration == VisibilityModeration.Moderation.PENDING) FollowOutcome.REQUESTED else FollowOutcome.FOLLOWING
    }

    suspend fun unfollow(userId: String, viewerId: String) {
        call("DeleteFollow", Users.Follow.newBuilder().setUserId(viewerId).setTargetUserId(userId).build()) { }
    }

    suspend fun answerFollowRequest(followerId: String, viewerId: String, approve: Boolean) {
        val follow = Users.Follow.newBuilder().setUserId(followerId).setTargetUserId(viewerId)
            .setTargetUserModeration(if (approve) VisibilityModeration.Moderation.APPROVED else VisibilityModeration.Moderation.REJECTED).build()
        call("UpdateFollow", follow) { }
    }

    /** Saves the signed-in user's own profile fields (display name, bio). */
    suspend fun updateProfile(realName: String, bio: String, visibility: VisibilityModeration.Visibility? = null): Users.User {
        val user = currentUser().toBuilder().setRealName(realName).setBio(bio)
        visibility?.let { user.visibility = it }
        return call("UpdateUser", user.build()) { Users.User.parseFrom(it) }
    }

    /** The picture of a user as this server serves it (private pictures still need `model.authorize`). */
    fun avatarUrl(user: Users.User): String? = if (user.hasAvatar()) adapter.mediaUrl(user.avatar, "medium") else null

    suspend fun ownProfile(): ProfileDetail = ProfileDetail.of(currentUser())

    /** Saves a change to the signed-in user's profile, starting from a fresh copy of the user (never one a page has been holding). */
    suspend fun updateProfile(change: ProfileChange): ProfileDetail {
        val user = currentUser().toBuilder()
        change.apply(user)
        return ProfileDetail.of(call("UpdateUser", user.build()) { Users.User.parseFrom(it) })
    }

    /** Sends a code to the phone (`tel:`) or email (`mailto:`) saved on the profile. */
    suspend fun startVerification(value: String) {
        call("StartContactMethodVerification", Users.ContactMethod.newBuilder().setValue(value).build()) { }
    }

    suspend fun verify(value: String, code: String) {
        call("VerifyContactMethod", Users.VerifyContactMethodRequest.newBuilder().setValue(value).setCode(code.trim()).build()) { }
    }

    /**
     * Sets a new password. An account that has one proves it with [current]; one that doesn't confirms a code sent to a verified
     * contact (the first try, with no code, is what sends it).
     */
    suspend fun changePassword(userId: String, current: String?, new: String, code: String?): PasswordChangeOutcome {
        val request = Authentication.ResetPasswordRequest.newBuilder().setUserId(userId).setPassword(new)
        if (!current.isNullOrEmpty()) request.currentPassword = current
        if (!code.isNullOrEmpty()) request.verificationCode = code
        return try {
            call("ResetPassword", request.build()) { }
            PasswordChangeOutcome.CHANGED
        } catch (e: RpcException) {
            when (e.serverMessage) {
                "verification_required" -> PasswordChangeOutcome.NEEDS_CODE
                "verification_could_not_be_sent" -> PasswordChangeOutcome.CODE_COULD_NOT_BE_SENT
                else -> throw e
            }
        }
    }

    /**
     * Deletes the signed-in user's own account. The whole user is sent, as the web app does: a server from before only the ID was read refuses one
     * with a blank username.
     */
    suspend fun deleteAccount(userId: String) {
        val user = currentUser()
        if (user.id != userId) throw RpcException(RpcException.PERMISSION_DENIED, null)
        call("DeleteUser", user) { }
    }

    /** Whether friends (mutual follows) may tag the signed-in user without asking: `UNMODERATED` is yes, `PENDING` asks first. */
    suspend fun setFriendTagModeration(moderation: VisibilityModeration.Moderation): Users.User =
        call("UpdateUser", currentUser().toBuilder().setFriendTagModeration(moderation).build()) { Users.User.parseFrom(it) }

    // Messages and tags

    data class MessageItem(
        val id: String, val sender: FeedAuthor?, val groupId: String, val members: List<FeedAuthor>, val subject: String?,
        val body: List<org.rellm.core.content.RichBlock>, val rawBody: String, val createdAt: Instant, val read: Boolean,
    )

    data class MessageThread(val id: String, val members: List<FeedAuthor>, val messages: List<MessageItem>) {
        val last: MessageItem get() = messages.last()
        val unreadCount: Int get() = messages.count { !it.read }
        val subject: String? get() = messages.asReversed().firstNotNullOfOrNull { it.subject?.takeIf { s -> s.isNotEmpty() } }

        /** The other people (everyone but the viewer); a conversation with oneself lists oneself. */
        fun others(viewerId: String?): List<FeedAuthor> = members.filter { it.id != viewerId }.ifEmpty { members }

        companion object {
            /** Messages grouped by conversation, the most recently active first. */
            fun group(messages: List<MessageItem>): List<MessageThread> =
                messages.groupBy { it.groupId }.map { (id, list) ->
                    val sorted = list.sortedBy { it.createdAt }
                    MessageThread(id, list.firstOrNull { it.members.isNotEmpty() }?.members ?: sorted.mapNotNull { it.sender }, sorted)
                }.sortedByDescending { it.last.createdAt }
        }
    }

    data class TagItem(val postId: String, val taggedUser: FeedAuthor, val taggedBy: FeedAuthor?, val moderation: VisibilityModeration.Moderation, val post: FeedPost?, val createdAt: Instant)

    data class InboxSnapshot(
        val threads: List<MessageThread>, val tags: List<TagItem>, val friendTagModeration: VisibilityModeration.Moderation, val viewerId: String,
        /** The reader's own subscriptions, each with its chat with the host admins (newest first). */
        val subscriptions: List<FulfillmentThread> = emptyList(),
        /** Admins only: every subscription on the server, seen from the host admin's side. */
        val fulfillment: List<FulfillmentThread> = emptyList(),
        /** Whether the account is an admin of its server (null: not known -- not asked this time, or the lookup failed; keep what was learned). */
        val isAdmin: Boolean? = null,
    ) {
        val unreadMessages: Int get() = threads.sumOf { it.unreadCount }
        val pendingTags: Int get() = tags.count { it.moderation == VisibilityModeration.Moderation.PENDING }
        /** Notes on the reader's own subscriptions they haven't read (the buyer's marker). */
        val unreadSubscriptionNotes: Int get() = subscriptions.sumOf { it.unreadCount(viewerId, asAdmin = false) }
        /** Notes on any subscription the reader, as an admin, hasn't read (their own marker). */
        val unreadFulfillmentNotes: Int get() = fulfillment.sumOf { it.unreadCount(viewerId, asAdmin = true) }
    }

    fun message(m: Messages.Message): MessageItem = MessageItem(
        m.id, if (m.hasSender()) adapter.author(m.sender) else null, if (m.hasMessagingGroup()) m.messagingGroup.id else m.id,
        if (m.hasMessagingGroup()) m.messagingGroup.membersList.map(adapter::author) else emptyList(), if (m.hasSubject() && m.subject.isNotEmpty()) m.subject else null,
        MarkdownParser(endpoint.origin).parse(m.bodyText).map { it.resolvingLocalHost(endpoint.host) }, m.bodyText, m.createdAt.toInstant(), m.hasCurrentUserRead(),
    )

    fun tagItem(t: Posts.Tag) = TagItem(t.postId, adapter.author(t.taggedUser), if (t.hasTaggedBy()) adapter.author(t.taggedBy) else null, t.moderation, if (t.hasPost()) adapter.post(t.post) else null, t.createdAt.toInstant())

    /** Messages, tags and subscription chats in one read (the `GetInbox` snapshot); the app asks again on a timer instead of holding the stream open. */
    suspend fun inbox(checkAdmin: Boolean = true): InboxSnapshot {
        val response = call("GetInbox", rellm.InboxOuterClass.GetInboxRequest.getDefaultInstance()) { rellm.InboxOuterClass.Inbox.parseFrom(it) }
        // Orders in the answer mean an admin asked; with none, the account's permissions say (an admin of a quiet server still has a Fulfillment tab to open) --
        // looked up only when asked to, and null when that fails, never "not an admin".
        val isAdmin: Boolean? = when {
            response.fulfillmentSubscriptionsCount > 0 -> true
            checkAdmin -> try { viewer().isAdmin } catch (e: CancellationException) { throw e } catch (_: Exception) { null }
            else -> null
        }
        return InboxSnapshot(
            MessageThread.group(response.messagesList.map(::message)), response.tagsList.map(::tagItem), response.friendTagModeration, activeAccount()?.userId ?: "",
            response.subscriptionsList.map(adapter::fulfillmentThread), response.fulfillmentSubscriptionsList.map(adapter::fulfillmentThread), isAdmin,
        )
    }

    // The inbox stream (`StreamInbox`): the same data as `GetInbox`, kept current by events.

    /** A whole `Inbox` -- a stream's first frame -- as the contents the events then change. */
    fun contents(inbox: rellm.InboxOuterClass.Inbox): InboxContents = InboxContents(
        inbox.messagesList.map(::message), inbox.tagsList.map(::tagItem), inbox.friendTagModeration,
        inbox.subscriptionsList.map(adapter::fulfillmentThread), inbox.fulfillmentSubscriptionsList.map(adapter::fulfillmentThread),
    )

    /** One change; the entity is read again at delivery by the server, so an event without one means it was removed or is no longer visible. */
    fun apply(contents: InboxContents, event: rellm.InboxOuterClass.InboxEvent): InboxContents = contents.applying(
        event.kind, event.entityId,
        message = if (event.hasMessage()) message(event.message) else null,
        tag = if (event.hasTag()) tagItem(event.tag) else null,
        subscription = if (event.hasSubscription()) adapter.fulfillmentThread(event.subscription) else null,
        fulfillmentSubscription = if (event.hasFulfillmentSubscription()) adapter.fulfillmentThread(event.fulfillmentSubscription) else null,
    )

    /** The whole inbox in one read (`GetInbox`): what a pull-to-refresh asks for, and what a server without `StreamInbox` is polled with. */
    suspend fun inboxContents(): InboxContents = contents(call("GetInbox", rellm.InboxOuterClass.GetInboxRequest.getDefaultInstance()) { rellm.InboxOuterClass.Inbox.parseFrom(it) })

    /** What the Messages panel shows for [contents]. [isAdmin] is what is known of the account's permissions (null: not known). */
    fun snapshot(contents: InboxContents, isAdmin: Boolean?): InboxSnapshot = InboxSnapshot(
        MessageThread.group(contents.messages), contents.tags, contents.friendTagModeration, activeAccount()?.userId ?: "",
        contents.subscriptions, contents.fulfillment, if (contents.fulfillment.isNotEmpty()) true else isAdmin,
    )

    /** Whether the account is an admin of its server; null when that can't be learned right now. */
    suspend fun isAdminOrNull(): Boolean? = try { viewer().isAdmin } catch (e: CancellationException) { throw e } catch (_: Exception) { null }

    /**
     * Opens the account's inbox stream, resuming from [resumeFrom] (the cursor of the last frame heard) when the app still holds what came before it.
     * [verifyToken] first asks for the account with a cheap request, which refreshes the access token if the server no longer honors it (after a stream
     * ended `Unauthenticated`), instead of reusing a token that only looks good.
     */
    suspend fun openInbox(resumeFrom: Timestamp?, verifyToken: Boolean): InboxConnection {
        val account = activeAccount() ?: throw AccountException(AccountError.SESSION_ENDED)
        if (verifyToken) currentUser()
        val request = rellm.InboxOuterClass.StreamInboxRequest.newBuilder().apply { if (resumeFrom != null) setResumeFrom(resumeFrom) }.build()
        val stream = accounts.perform(account.id) { token -> rpc.openStream("StreamInbox", request, endpoint, token) }
        return object : InboxConnection {
            override suspend fun next(): rellm.InboxOuterClass.InboxFrame? = stream.next()?.let { rellm.InboxOuterClass.InboxFrame.parseFrom(it) }
            override fun close() = stream.close()
        }
    }

    /**
     * Adds a note (attributed to the account acting, `userId`) with `status`, through `UpdateMarketSubscription`'s append-only contract: the notes
     * last fetched go back verbatim plus the new one. Returns the thread as saved.
     */
    suspend fun appendFulfillmentNote(thread: FulfillmentThread, userId: String, text: String, status: rellm.Market.FulfillmentStatus): FulfillmentThread {
        val note = rellm.Market.FulfillmentNote.newBuilder().setUserId(userId).setNote(text).setFulfillmentStatus(status).build()
        val updated = thread.subscription.withChat(thread.subscription.chat().notes + note, status)
        val response = call("UpdateMarketSubscription", updated) { rellm.Market.MarketSubscription.parseFrom(it) }
        val saved = adapter.fulfillmentThread(response)
        // An admin listing's own marker isn't part of the answer to a save: keep what was held.
        return if (!response.hasAdminNotesLastRead()) saved.copy(adminNotesLastRead = thread.adminNotesLastRead) else saved
    }

    /** Stamps the chat read -- the buyer's marker, or (an admin on the Fulfillment tab) the acting admin's own. */
    suspend fun markFulfillmentNotesRead(thread: FulfillmentThread, asAdmin: Boolean): FulfillmentThread {
        val request = rellm.Market.MarkFulfillmentNotesReadRequest.newBuilder().setMarketSubscriptionId(thread.id).setAsHostAdmin(asAdmin).build()
        return adapter.fulfillmentThread(call("MarkFulfillmentNotesRead", request) { rellm.Market.MarketSubscription.parseFrom(it) })
    }

    data class MessageHistory(val messages: List<MessageItem>, val older: HistoryCursor?)

    data class HistoryCursor(val pageCursor: String? = null, val before: Instant? = null)

    /** A conversation's messages, oldest first, reading up to 10 pages (200 each); `older` continues where this stopped. */
    suspend fun messageHistory(groupId: String, start: HistoryCursor? = null): MessageHistory {
        val messages = mutableListOf<MessageItem>()
        val seen = HashSet<String>()
        var cursor = start
        for (i in 0 until MAX_MESSAGE_PAGES) {
            val request = Messages.GetMessagesRequest.newBuilder().setListingType(Messages.MessageListingType.PERSONAL_MESSAGES).setMessageGroupId(groupId)
            cursor?.pageCursor?.let { request.pageCursor = it } ?: cursor?.before?.let { request.sentBefore = it.toTimestamp() }
            val response = call("GetMessages", request.build()) { Messages.GetMessagesResponse.parseFrom(it) }
            val page = response.messagesList.map(::message)
            val fresh = page.filter { seen.add(it.id) }
            messages += fresh
            if (!response.hasHasNextPage() || !response.hasNextPage) { cursor = null; break }
            if (response.hasNextPageCursor()) {
                cursor = HistoryCursor(pageCursor = response.nextPageCursor)
            } else if (fresh.isNotEmpty()) {
                // Without the server's cursor a page that brings nothing new can't advance: stop rather than ask again.
                cursor = HistoryCursor(before = Instant.ofEpochSecond(page.minOf { it.createdAt }.epochSecond + 1))
            } else { cursor = null; break }
        }
        // The server's order is exact (`created_at`, then `id`, newest first), and kept across pages: reversing it is what puts messages
        // sharing a second in their real order.
        return MessageHistory(messages.reversed(), cursor)
    }

    suspend fun searchMessages(text: String): List<MessageThread> {
        val request = Messages.GetMessagesRequest.newBuilder().setListingType(Messages.MessageListingType.PERSONAL_MESSAGES_TEXT_SEARCH).setSearchText(text).build()
        return MessageThread.group(call("GetMessages", request) { Messages.GetMessagesResponse.parseFrom(it) }.messagesList.map(::message))
    }

    suspend fun sendMessage(toUserIds: List<String>, subject: String?, body: String): MessageItem {
        val request = Messages.SendMessageRequest.newBuilder().addAllToUserIds(toUserIds).setBodyText(body)
        if (!subject.isNullOrBlank()) request.subject = subject
        return message(call("SendMessage", request.build()) { Messages.Message.parseFrom(it) })
    }

    suspend fun markMessages(ids: List<String>, unread: Boolean) {
        call("MarkMessagesRead", Messages.MarkMessagesReadRequest.newBuilder().addAllMessageIds(ids).setUnread(unread).build()) { }
    }

    suspend fun answerTag(tag: TagItem, approve: Boolean) {
        val proto = Posts.Tag.newBuilder().setPostId(tag.postId).setTaggedUser(MediaOuterClass.Author.newBuilder().setUserId(tag.taggedUser.id))
            .setModeration(if (approve) VisibilityModeration.Moderation.APPROVED else VisibilityModeration.Moderation.REJECTED).build()
        call("UpdateTag", proto) { }
    }

    suspend fun setTags(postId: String, userIds: List<String>): List<FeedTag> =
        call("SetPostTags", Posts.SetPostTagsRequest.newBuilder().setPostId(postId).addAllTaggedUserIds(userIds).build()) { Posts.Post.parseFrom(it) }.tagsList.map(adapter::tag)

    // Media

    data class MediaRequest(val kind: MediaKind? = null, val userId: String? = null, val searchText: String? = null, val page: Int = 0)

    data class MediaPage(val items: List<MediaItem>, val hasMore: Boolean)

    suspend fun media(options: MediaRequest): MediaPage {
        val request = MediaOuterClass.GetMediaRequest.newBuilder().setPage(options.page)
        options.kind?.contentTypeFilter?.let { request.contentType = it }
        options.userId?.let { request.userId = it }
        options.searchText?.trim()?.takeIf { it.isNotEmpty() }?.let { request.searchText = it }
        val response = call("GetMedia", request.build()) { MediaOuterClass.GetMediaResponse.parseFrom(it) }
        val mediaAdapter = MediaAdapter(endpoint)
        return MediaPage(response.mediaList.map(mediaAdapter::item), response.hasNextPage)
    }

    suspend fun deleteMedia(id: String) {
        call("DeleteMedia", MediaOuterClass.Media.newBuilder().setId(id).build()) { }
    }

    /** One media item as the server describes it now, for the editor (whoever may see it: its owner, an admin). */
    suspend fun mediaToEdit(id: String): MediaOuterClass.Media? =
        call("GetMedia", MediaOuterClass.GetMediaRequest.newBuilder().setMediaId(id).build()) { MediaOuterClass.GetMediaResponse.parseFrom(it) }.mediaList.firstOrNull { it.id == id }

    /** Saves the editor's changes ([MediaDraft.request]): name, description, visibility and *all* of the metadata are replaced. */
    suspend fun updateMedia(request: MediaOuterClass.Media): MediaOuterClass.Media = call("UpdateMedia", request) { MediaOuterClass.Media.parseFrom(it) }

    /** Deletes one stored copy of a file. The server refuses to delete the last one. */
    suspend fun deleteMediaVersion(id: String, conversion: MediaOuterClass.MediaConversion): MediaOuterClass.Media {
        val size = MediaOuterClass.MediaSize.newBuilder().setConversion(conversion)
        return call("DeleteMediaSizes", MediaOuterClass.Media.newBuilder().setId(id).addSizes(size).build()) { MediaOuterClass.Media.parseFrom(it) }
    }

    // Market

    suspend fun products(): List<MarketProductItem> =
        call("GetMarketProducts", Market.GetMarketProductsRequest.getDefaultInstance()) { Market.GetMarketProductsResponse.parseFrom(it) }
            .marketProductsList.map(MarketAdapter::product).filter { !it.delisted }

    // Market administration

    /** Every product as the server has it, the delisted ones included. */
    suspend fun adminProducts(): List<Market.MarketProduct> =
        call("GetMarketProducts", Market.GetMarketProductsRequest.getDefaultInstance()) { Market.GetMarketProductsResponse.parseFrom(it) }.marketProductsList

    suspend fun createProduct(product: Market.MarketProduct): Market.MarketProduct = call("CreateMarketProduct", product) { Market.MarketProduct.parseFrom(it) }

    suspend fun updateProduct(product: Market.MarketProduct): Market.MarketProduct = call("UpdateMarketProduct", product) { Market.MarketProduct.parseFrom(it) }

    /** The signed-in account's own AI providers, with the models each offers. */
    suspend fun ownAIProviders(): List<AIProviderChoice> {
        val response = call("GetAIProviders", Users.User.getDefaultInstance()) { rellm.AiProviders.GetAIProvidersResponse.parseFrom(it) }
        return response.providersList.map { p -> AIProviderChoice(p.id, p.name, response.aiModelsList.filter { it.provider.id == p.id }.map { it.modelName }) }
    }

    /** Asks Apple anew each time, and Apple limits requests per hour: ask when an admin looks, never on a timer. */
    suspend fun appleProductStatuses(): List<Market.AppleProductStatus> =
        call("GetAppleProductStatuses", Empty.getDefaultInstance(), APP_STORE_PATIENCE_MS) { Market.GetAppleProductStatusesResponse.parseFrom(it) }.statusesList

    suspend fun createAppleProduct(productId: String): Market.CreateAppleProductResponse =
        call("CreateAppleProduct", Market.CreateAppleProductRequest.newBuilder().setMarketProductId(productId).build(), APP_STORE_CREATE_PATIENCE_MS) { Market.CreateAppleProductResponse.parseFrom(it) }

    suspend fun syncApplePrice(productId: String): Market.SyncApplePriceResponse =
        call("SyncApplePrice", Market.SyncApplePriceRequest.newBuilder().setMarketProductId(productId).build(), APP_STORE_PATIENCE_MS) { Market.SyncApplePriceResponse.parseFrom(it) }

    /** Lists the apps the server's API key can see (no [bundleId]), or connects the server to one of them. */
    suspend fun setUpAppStore(bundleId: String = "", replacingNotificationUrl: Boolean = false): Market.SetUpAppStoreResponse =
        call("SetUpAppStore", Market.SetUpAppStoreRequest.newBuilder().setBundleId(bundleId).setReplaceNotificationUrl(replacingNotificationUrl).build(), APP_STORE_PATIENCE_MS) { Market.SetUpAppStoreResponse.parseFrom(it) }

    /** What a person holds on the Market, for them or an admin. (Anyone else is told nothing, which reads as nothing held.) */
    suspend fun profileMarket(userId: String): ProfileMarket? = userById(userId)?.let { user ->
        ProfileMarket(user.marketSubscriptionsList.map(ProfileSubscription::of), if (user.hasSubdomain()) ProfileSubdomain.of(user.subdomain, endpoint.host) else null)
    }

    /** Ends a subscription at the end of what has been paid for: the caller's own, or (an admin) anyone's. */
    suspend fun cancelSubscription(id: String) = callUnit("CancelMarketSubscription", Market.MarketSubscription.newBuilder().setId(id).build())

    /** Lets a person have their subdomain without a subscription, or takes that back. */
    suspend fun setSubdomain(userId: String, enabled: Boolean): ProfileSubdomain =
        ProfileSubdomain.of(call("SetUserSubdomain", Users.SetUserSubdomainRequest.newBuilder().setUserId(userId).setEnabled(enabled).build()) { Users.UserSubdomain.parseFrom(it) }, endpoint.host)

    /** Reads the configuration afresh, lets [edit] change it, and saves it (`ConfigureServer` replaces the whole configuration). The saved configuration comes back. */
    suspend fun configureServer(edit: (ServerConfigurationOuterClass.ServerConfiguration.Builder) -> Unit): ServerConfigurationOuterClass.ServerConfiguration =
        // One save at a time from this app: two sections' Save buttons pressed together would otherwise read the same snapshot and each write
        // back the other's old copy. (Between two *admins* there is still a window between the read and the write -- the call has no revision to
        // check, here or in any other client.)
        configureLock.withLock {
            val builder = serverConfiguration().toBuilder()
            edit(builder)
            call("ConfigureServer", builder.build()) { ServerConfigurationOuterClass.ServerConfiguration.parseFrom(it) }
        }

    /** Whether the server's Market is open (a server that doesn't say is taken to be open). */
    suspend fun marketEnabled(): Boolean = serverConfiguration().let { !it.hasMarketSettings() || it.marketSettings.enabled }

    suspend fun mySubscriptions(): List<SubscriptionItem> {
        val request = Market.GetMarketSubscriptionsRequest.newBuilder().setRequestType(Market.GetMarketSubscriptionsRequestType.GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_PURCHASE).build()
        return call("GetMarketSubscriptions", request) { Market.GetMarketSubscriptionsResponse.parseFrom(it) }.marketSubscriptionsList.map(MarketAdapter::subscription)
    }

    suspend fun serverConfiguration(): ServerConfigurationOuterClass.ServerConfiguration =
        call("GetServerConfiguration", Empty.getDefaultInstance()) { ServerConfigurationOuterClass.ServerConfiguration.parseFrom(it) }

    /** Storage, subscriptions and AI models of the signed-in account; each part that can't be read says so in `failed`. */
    suspend fun accountDetails(): AccountDetails {
        var details = AccountDetails()
        var userId: String? = null
        try {
            val user = currentUser()
            userId = user.id
            details = details.copy(storageUsed = user.mediaStorageBytesUsed, storageLimit = if (user.hasMediaStorageLimitBytes()) user.mediaStorageLimitBytes else null)
        } catch (e: CancellationException) { throw e } catch (e: Exception) { details = details.copy(failed = details.failed + "storage") }
        try {
            details = details.copy(subscriptions = mySubscriptions().filter { it.state != SubscriptionItem.State.CANCELED })
        } catch (e: CancellationException) { throw e } catch (e: Exception) { details = details.copy(failed = details.failed + "subscriptions") }
        if (userId != null) {
            try {
                val response = call("GetAIProviders", Users.User.newBuilder().setId(userId).build()) { rellm.AiProviders.GetAIProvidersResponse.parseFrom(it) }
                details = details.copy(aiModels = response.aiModelsList.map { AIModelItem(it.modelName, it.provider.name, it.hasGrant()) })
            } catch (e: CancellationException) { throw e } catch (e: Exception) { details = details.copy(failed = details.failed + "ai") }
        }
        return details
    }

    // Sessions

    data class SessionItem(
        val id: Long, val deviceName: String, val isThisDevice: Boolean, val lastActive: Instant?, val createdAt: Instant?,
        /** The push notifications this session registered (they end with it). */
        val push: List<SessionPush> = emptyList(),
    ) {
        /**
         * Whether it has not been active for a month (30 days). Never this device, nor one whose server doesn't say when it was last active: when it
         * signed in says nothing about whether it is still in use.
         */
        fun isInactive(now: Instant = Instant.now()): Boolean =
            !isThisDevice && lastActive != null && java.time.Duration.between(lastActive, now) > java.time.Duration.ofDays(30)

        /** Its name on screen. */
        val shownName: String get() = deviceName.ifBlank { "Unnamed device" }

        companion object {
            /** This device first, then the most recently active. */
            val ORDER: Comparator<SessionItem> = compareByDescending<SessionItem> { it.isThisDevice }.thenByDescending { it.lastActive ?: it.createdAt ?: Instant.EPOCH }
        }
    }

    private fun sessionItem(it: Authentication.RefreshTokenMetadata) = SessionItem(
        it.id, if (it.hasDeviceName()) it.deviceName else "", it.isThisDevice,
        if (it.hasLastActiveAt()) it.lastActiveAt.toInstant() else null, if (it.hasCreatedAt()) it.createdAt.toInstant() else null,
        it.pushRegistrationsList.map { push ->
            SessionPush(
                when (push.channel) {
                    Authentication.SessionPushRegistration.Channel.WEB -> SessionPush.Kind.WEB
                    Authentication.SessionPushRegistration.Channel.APNS -> SessionPush.Kind.APNS
                    Authentication.SessionPushRegistration.Channel.FCM -> SessionPush.Kind.FCM
                    else -> SessionPush.Kind.OTHER
                },
                push.target, push.sandbox, if (push.hasCreatedAt()) push.createdAt.toInstant() else null,
            )
        },
    )

    suspend fun sessions(): List<SessionItem> {
        val response = call("GetCurrentUserRefreshTokens", Empty.getDefaultInstance()) { Authentication.UserRefreshTokensResponse.parseFrom(it) }
        return response.refreshTokensList.map {
            sessionItem(it)
        }.sortedWith(SessionItem.ORDER)
    }

    /** One account and its sessions, as an admin sees them ([accountSessions]). */
    data class AccountSessionsItem(val author: FeedAuthor, val lastActive: Instant?, val sessions: List<SessionItem>) { val id: String get() = author.id }

    /** Every account with sessions on a server, most recently active first; [hasMore]: more accounts have sessions than were asked for. */
    data class AccountSessionsListing(val accounts: List<AccountSessionsItem>, val hasMore: Boolean)

    /** Admins only: every account with sessions on the server and its sessions (read-only; the web app's `/sessions` Admin tab). [limit]: at most this many accounts (the server's default is 100, its maximum 500). */
    suspend fun accountSessions(limit: Int = 100): AccountSessionsListing {
        val response = call("GetAccountSessions", Authentication.GetAccountSessionsRequest.newBuilder().setLimit(limit).build()) { Authentication.GetAccountSessionsResponse.parseFrom(it) }
        return AccountSessionsListing(
            response.accountsList.map { entry ->
                AccountSessionsItem(
                    adapter.author(entry.user), if (entry.hasLastActiveAt()) entry.lastActiveAt.toInstant() else null,
                    entry.sessionsList.map { sessionItem(it) }.sortedWith(SessionItem.ORDER),
                )
            },
            response.hasMore,
        )
    }

    /** Admins only: the panics and errors the server recorded. */
    suspend fun serverFailures(): ServerFailuresListing {
        val response = call("GetServerFailures", ServerConfigurationOuterClass.GetServerFailuresRequest.getDefaultInstance()) { ServerConfigurationOuterClass.GetServerFailuresResponse.parseFrom(it) }
        return ServerFailuresListing(response.failuresList.map(ServerFailureItem::of), response.hasMore)
    }

    suspend fun signOutSession(id: Long) = signOutSessions(listOf(id))

    private suspend fun signOutSessions(ids: List<Long>) {
        call("DeleteRefreshTokens", Authentication.DeleteRefreshTokensRequest.newBuilder().addAllIds(ids).build()) { }
    }

    suspend fun signOutOtherSessions() {
        call("DeleteRefreshTokens", Authentication.DeleteRefreshTokensRequest.newBuilder().setOthers(true).build()) { }
    }

    /**
     * Signs out the devices not active for a month. The list is read again first, so it goes by what the server says now, not by one that may have
     * been on screen for a while; a device that is already gone counts as signed out.
     */
    suspend fun signOutInactiveSessions(now: Instant = Instant.now()) {
        val ids = sessions().filter { it.isInactive(now) }.map { it.id }
        if (ids.isEmpty()) return // (No IDs at all would mean *this* session.)
        // (Not found: every one of them is gone already.)
        try { signOutSessions(ids) } catch (e: RpcException) { if (e.code != RpcException.NOT_FOUND) throw e }
    }

    suspend fun renameSession(id: Long?, name: String) {
        val request = Authentication.UpdateRefreshTokenRequest.newBuilder().setDeviceName(name)
        id?.let { request.id = it }
        call("UpdateRefreshToken", request.build()) { }
    }

    companion object {
        /**
         * How long to wait for a call that makes the server ask Apple something, and for one that has it create a subscription (about 175 countries'
         * prices, one request each).
         */
        const val APP_STORE_PATIENCE_MS = 90_000L
        const val APP_STORE_CREATE_PATIENCE_MS = 280_000L
        const val PAGE_SIZE = 200
        const val USERS_PAGE_SIZE = 1000
        const val EVENTS_PAGE_SIZE = 1000
        const val MAX_EVENT_PAGES = 10
        const val MAX_MESSAGE_PAGES = 10
        private val configureLock = kotlinx.coroutines.sync.Mutex()

        /** The server says whether another page follows; only one that predates the field is guessed at from the size of the page. */
        fun hasNextPage(reported: Boolean?, count: Int, pageSize: Int): Boolean = reported ?: (count >= pageSize)
    }
}
