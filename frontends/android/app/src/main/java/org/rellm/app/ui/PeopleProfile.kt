package org.rellm.app.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.SegmentedButton
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.core.content.MarkdownParser
import org.rellm.core.content.ProfileRef
import org.rellm.core.federation.array
import org.rellm.core.federation.get
import org.rellm.core.federation.int
import org.rellm.core.federation.text
import org.rellm.core.feed.FeedAuthor
import org.rellm.core.feed.FeedAuthorFilter
import androidx.compose.foundation.layout.Box
import androidx.compose.material3.TextButton
import org.rellm.core.feed.ContactDetail
import org.rellm.core.feed.FollowState
import org.rellm.core.feed.ProfileDetail
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.FeedUser
import org.rellm.core.feed.FeedExportTarget
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.RellmDataSource
import rellm.Users

/** The People tab's list: every active Rellm server's people, a page at a time from each, interleaved. */
class UsersModel(private val app: AppModel, private val listing: Users.UserListingType = Users.UserListingType.EVERYONE, private val relatedTo: Pair<String, String>? = null) {
    var users by mutableStateOf<List<FeedUser>>(emptyList())
        private set
    var loading by mutableStateOf(true)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    var search by mutableStateOf("")
        private set
    var hidden by mutableStateOf<Set<String>>(emptySet())
        private set
    var counts by mutableStateOf<Map<String, Int>>(emptyMap())
        private set

    private val next = HashMap<String, Int?>()
    private val perServer = HashMap<String, List<FeedUser>>()
    private var committed = ""
    private val scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Main.immediate)
    /** The requests that are out, by server. They belong to the *question* they were asked (this search, who the reader is on that server), not
     *  to the row that happened to trigger them: a new question cancels them, as the iOS app's `cancelUnwanted` does -- nothing else does. */
    private val requests = HashMap<String, kotlinx.coroutines.Job>()
    /** Bumped when one server starts over (and for all of them on a new search). */
    private val epochs = HashMap<String, Int>()
    private val busy = HashSet<String>()
    private val errors = LinkedHashMap<String, String>()
    /** How each server's people were read (`AccountBook.context`). */
    private var readAs: Map<String, List<String>> = emptyMap()

    val servers: List<String>
        get() = if (relatedTo != null) listOf(relatedTo.first) else app.accounts.book.let { book -> book.rellmServers(app.endpoint.host).filter { !book.isPaused(FeedSource(SourceKind.RELLM, it)) } }

    fun updateSearch(text: String) { search = text }
    fun remove(listId: String) { for ((host, list) in perServer.toList()) perServer[host] = list.filter { it.listId != listId }; publish() }
    fun commitSearch() { if (search != committed) reload() }
    fun toggle(host: String) { hidden = if (host in hidden) hidden - host else hidden + host; publish() }

    private fun contexts(): Map<String, List<String>> = servers.associateWith { app.accounts.book.context(FeedSource(SourceKind.RELLM, it)) }

    /** Forgets what one server sent and whatever is being asked of it. */
    private fun drop(host: String) {
        epochs[host] = (epochs[host] ?: 0) + 1
        requests.remove(host)?.cancel()
        busy.remove(host); next.remove(host); perServer.remove(host); errors.remove(host)
    }

    fun reload() {
        committed = search
        for (host in (readAs.keys + next.keys + perServer.keys + busy + errors.keys).toSet()) drop(host)
        readAs = contexts()
        servers.forEach { next[it] = 0 }
        publish()
        load(servers)
    }

    /** Accounts or servers changed: only the servers now read differently start over; the others' people stay. */
    fun accountsChanged() {
        val now = contexts()
        val changed = now.keys.filter { readAs[it] != now[it] }
        val removed = readAs.keys - now.keys
        if (changed.isEmpty() && removed.isEmpty()) return
        readAs = now
        for (host in changed + removed) drop(host)
        changed.forEach { next[it] = 0 }
        publish()
        load(changed)
    }

    fun more() {
        if (loading) return
        load(servers.filter { next[it] != null })
    }

    /** Each server in its own request, side by side (every answer is taken in on the main thread, checked against the question it was for). */
    private fun load(hosts: List<String>) {
        busy.addAll(hosts)
        loading = busy.isNotEmpty()
        error = errors.values.joinToString("\n").ifEmpty { null }
        for (host in hosts) {
            val mine = epochs[host] ?: 0
            requests[host] = scope.launch {
                loadPage(host, mine)
                if (mine == (epochs[host] ?: 0)) { busy.remove(host); loading = busy.isNotEmpty() }
            }
        }
    }

    val canLoadMore: Boolean get() = servers.any { next[it] != null }

    private suspend fun loadPage(host: String, mine: Int) {
        val page = next[host] ?: return
        fun current() = mine == (epochs[host] ?: 0)
        try {
            // A person's follow-request queue is theirs alone: read as the reader's own account with that user ID (never the server's first one,
            // which may be another person's), the same account `RequestAnswer` answers as -- and never as anyone else if it can no longer act.
            val ds = if (listing == Users.UserListingType.FOLLOW_REQUESTS && relatedTo != null) {
                val owner = app.accounts.book.ownRellmAccount(host, relatedTo.second)
                    ?: run {
                        // The owner signed out (or can no longer act): the queue they had read must not stay on screen under the error.
                        if (current()) { perServer.remove(host); publish() }
                        throw org.rellm.core.accounts.AccountException(org.rellm.core.accounts.AccountError.SESSION_ENDED)
                    }
                app.dataSource(host, owner.id)
            } else app.dataSource(host)
            val result = if (relatedTo != null) ds.relatedUsers(listing, relatedTo.second, committed.ifBlank { null }, page) else ds.users(listing, committed.ifBlank { null }, page)
            if (!current()) return
            perServer[host] = (perServer[host] ?: emptyList()) + result.users
            next[host] = if (result.hasMore) page + 1 else null
            publish()
        } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) {
            // Each server that failed says so, with why (a private address the reader hasn't added, a session to renew...).
            if (current()) {
                next[host] = null
                errors[host] = "$host: ${org.rellm.core.feed.FeedFailure.message(e)}"
                error = errors.values.joinToString("\n")
            }
        }
    }

    /** One from each server in turn, so a big server doesn't bury a small one. */
    private fun publish() {
        counts = perServer.mapValues { it.value.size }
        val lists = servers.filter { it !in hidden }.map { perServer[it] ?: emptyList() }
        val merged = ArrayList<FeedUser>()
        var i = 0
        while (lists.any { i < it.size }) { lists.forEach { if (i < it.size) merged += it[i] }; i++ }
        users = merged
    }
}

@Composable
fun PeoplePage(key: String) {
    val model = LocalModel.current
    val users = remember(key) { model.pageModel("people:$key") { UsersModel(model) } }
    UsersList(users, header = true)
}

@Composable
fun UsersList(users: UsersModel, header: Boolean, rowActions: (@Composable (FeedUser) -> Unit)? = null) {
    val model = LocalModel.current
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    val book by model.accounts.bookFlow.collectAsState()
    // Arriving on the page reads the list; a change of accounts or servers while on it reads only what that changes.
    LaunchedEffect(users) { users.reload() }
    LaunchedEffect(book) { users.accountsChanged() }
    LaunchedEffect(users.search) { delay(311); users.commitSearch() }
    val state = rememberLazyListState()
    LaunchedEffect(state, users.users.size) {
        androidx.compose.runtime.snapshotFlow { state.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }.collect { last -> if (last >= users.users.size - 4) users.more() }
    }
    Column(Modifier.fillMaxSize()) {
        if (header) PageSearchField(users.search, users::updateSearch, "Search people", Modifier.padding(horizontal = 12.dp, vertical = 8.dp))
        if (users.servers.size > 1) Row(Modifier.padding(horizontal = 12.dp).fillMaxWidth().fadingHorizontalScroll(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (host in users.servers) FilterChip(selected = host !in users.hidden, onClick = { users.toggle(host) }, label = { Text("$host · ${users.counts[host] ?: 0}") })
        }
        users.error?.let { ErrorLine(it, onRetry = users::reload) }
        if (users.users.isEmpty() && !users.loading && users.error == null) EmptyState("No people found")
        LazyColumn(Modifier.fillMaxSize(), state = state, contentPadding = androidx.compose.foundation.layout.PaddingValues(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(users.users, key = { it.listId }) { user ->
                Column(Modifier.animateItem(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    UserRow(user) { nav.openProfile(user.author.profile ?: ProfileRef.Rellm(user.author.name, user.source.host), model.endpoint.host) }
                    rowActions?.invoke(user)
                }
            }
            if (users.loading) item { Loading(Modifier.fillMaxWidth().padding(16.dp)) }
        }
    }
}

@Composable
fun UserRow(user: FeedUser, onClick: () -> Unit) {
    val theme = LocalAppTheme.current
    SourceCard(user.source, onClick = onClick) { t ->
        Row(Modifier.fillMaxWidth().padding(12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Avatar(user.author, 44.dp)
            Column(Modifier.weight(1f)) {
                Text(user.author.name, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(user.author.handle, fontSize = 12.sp, color = t.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (user.bio.isNotBlank()) Text(user.bio, fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 2.dp))
            }
            if (user.following == true) Text("Following", fontSize = 12.sp, color = theme.tint)
        }
    }
}

/** Followers / Following / Friends / Follow requests of one person. */
@Composable
fun UserListPage(route: Route.UserList) {
    val model = LocalModel.current
    val listing = when (route.kind) {
        UserListKind.FOLLOWERS -> Users.UserListingType.FOLLOWERS
        UserListKind.FOLLOWING -> Users.UserListingType.FOLLOWING
        UserListKind.FRIENDS -> Users.UserListingType.FRIENDS
        UserListKind.REQUESTS -> Users.UserListingType.FOLLOW_REQUESTS
    }
    val users = remember(route) { model.pageModel("users:${route.host}:${route.userId}:${route.kind}") { UsersModel(model, listing, route.host to route.userId) } }
    Column(Modifier.fillMaxSize()) {
        Text(route.kind.title, style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(start = 16.dp, top = 12.dp))
        UsersList(users, header = true, rowActions = if (route.kind == UserListKind.REQUESTS) { user -> RequestAnswer(route.host, route.userId, user, users) } else null)
    }
}

/** Approve or turn away someone's request to follow the reader. */
@Composable
private fun RequestAnswer(host: String, ownerId: String, user: FeedUser, users: UsersModel) {
    val model = LocalModel.current
    val scope = rememberCoroutineScope()
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    fun answer(approve: Boolean) {
        busy = true; error = null
        scope.launch {
            try {
                // The owner's queue is theirs alone: answered as the reader's own account with this user ID, never the server's active one (which may be another).
                val owner = model.accounts.book.ownRellmAccount(host, ownerId) ?: throw org.rellm.core.accounts.AccountException(org.rellm.core.accounts.AccountError.SESSION_ENDED)
                model.dataSource(host, owner.id).answerFollowRequest(user.author.id, owner.userId, approve)
                users.remove(user.listId)
            } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { error = writeFailure(e) } finally { busy = false }
        }
    }
    Column(Modifier.padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button({ answer(true) }, enabled = !busy) { Text("✓ Approve") }
            OutlinedButton({ answer(false) }, enabled = !busy) { Text("✕ Reject", color = MaterialTheme.colorScheme.error) }
        }
        ReportError(error) { error = null }
    }
}

/** What a profile page shows, from whichever network the person is on. */
private data class ProfileData(
    val name: String, val handle: String, val avatarUrl: String?, val bio: List<org.rellm.core.content.RichBlock>, val bioPlain: String,
    val counts: List<Pair<String, Int>>, val userId: String?, val follow: FollowState, val webUrl: String?, val filter: FeedAuthorFilter,
    val canFollow: Boolean, val followerLists: Boolean, val self: Boolean, val visibilityNote: String? = null,
    val approvesFollowers: Boolean = false, val email: ContactDetail? = null, val phone: ContactDetail? = null,
    /** The account the details were read as -- whose relationship to this person they show, so the one a follow or unfollow acts as. */
    val readAs: String? = null,
)

@Composable
fun ProfilePage(ref: ProfileRef) {
    val model = LocalModel.current
    val nav = LocalNav.current
    val book by model.accounts.bookFlow.collectAsState()
    val scope = rememberCoroutineScope()
    var data by remember(ref) { mutableStateOf<ProfileData?>(null) }
    var error by remember(ref) { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var reload by remember { mutableStateOf(0) }
    val host = (ref as? ProfileRef.Rellm)?.host ?: model.endpoint.host
    val source = when (ref) {
        is ProfileRef.Rellm -> FeedSource(SourceKind.RELLM, host)
        is ProfileRef.Mastodon -> FeedSource(SourceKind.MASTODON, ref.instance)
        is ProfileRef.Bluesky -> FeedSource.BLUESKY
    }
    LaunchedEffect(ref, book.context(source), reload) {
        if (data == null || reload > 0) error = null
        try { data = loadProfile(model, ref, host) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { error = org.rellm.core.feed.FeedFailure.message(e) }
    }
    val profile = data
    SourceThemed(source) {
        val theme = LocalAppTheme.current
        if (profile == null) {
            if (error != null) Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                // The reader's own profile still has its Edit button when its details couldn't be read.
                // (A link with only a username -- an author card -- is matched by it: it only decides whether a button is offered.)
                val own = (ref as? ProfileRef.Rellm)?.let { r ->
                    if (r.userId != null) book.ownRellmAccount(host, r.userId!!)
                    else book.rellm.firstOrNull { it.enabled && !it.needsPassword && it.host.equals(host, ignoreCase = true) && it.username.equals(r.username, ignoreCase = true) }
                }
                if (own != null) Button({ nav.push(Route.EditProfile(own.id)) }) { Text("Edit Profile") }
                ErrorLine(error!!, onRetry = { reload++ })
            } else Loading(Modifier.fillMaxSize())
            return@SourceThemed
        }
        val posts = remember(ref) { model.pageModel("profile:${source.id}:${profile.handle}") { PostsModel(model, filter = profile.filter) } }
        val events = remember(ref) { model.pageModel("profile-events:${source.id}:${profile.handle}") { EventsModel(model, filter = profile.filter, embedded = true, remembersLayout = false) } }
        // A Rellm person's linked profiles: read along with theirs while the reader has them on.
        val federated = remember(ref, profile.userId) {
            if (ref is ProfileRef.Rellm && profile.userId != null) model.pageModel("profile-federated:$host:${profile.userId}") { FederatedProfilesModel(model, host, profile.userId) } else null
        }
        LaunchedEffect(book, ref) { posts.start() }
        LaunchedEffect(federated) { federated?.load() }
        LaunchedEffect(federated?.authors) { federated?.authors?.let { posts.setFederated(it); events.setFederated(it) } }
        val hidesStarted = model.branding.collectAsState().value.hidesStartedOrLongEventsByDefault
        LaunchedEffect(hidesStarted) { events.applyFilterDefault(hidesStarted) }
        val header: @Composable () -> Unit = {
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    Avatar(profile.avatarUrl, profile.name, 72.dp)
                    Column(Modifier.weight(1f)) {
                        Text(profile.name, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                        Text(profile.handle, color = theme.muted, fontSize = 13.sp)
                    }
                }
                if (profile.bio.isNotEmpty()) RichText(profile.bio, rememberRichActions())
                else if (profile.bioPlain.isNotBlank()) Text(profile.bioPlain)
                profile.visibilityNote?.let { Text(it, color = theme.muted, fontSize = 12.sp) }
                if (profile.counts.isNotEmpty()) Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    for ((label, n) in profile.counts) {
                        val kind = when (label) { "Followers" -> UserListKind.FOLLOWERS; "Following" -> UserListKind.FOLLOWING; "Friends" -> UserListKind.FRIENDS; else -> null }
                        Column(Modifier.then(if (kind != null && profile.followerLists && profile.userId != null) Modifier.clickable { nav.push(Route.UserList(host, profile.userId, kind)) } else Modifier)) {
                            Text("$n", fontWeight = FontWeight.Bold); Text(label, fontSize = 12.sp, color = theme.muted)
                        }
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (profile.canFollow && profile.userId != null) {
                        fun act(work: suspend (org.rellm.core.feed.RellmDataSource, String) -> Unit): () -> Unit = {
                            busy = true; error = null
                            scope.launch {
                                try {
                                    // As the account the details were read as, even if the server's active account has changed since.
                                    val ds = model.dataSource(host, profile.readAs)
                                    val me = ds.activeAccount()?.userId ?: return@launch
                                    work(ds, me); reload++
                                } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { error = writeFailure(e) } finally { busy = false }
                            }
                        }
                        val follow = act { ds, me -> ds.follow(profile.userId, me) }
                        val unfollow = act { ds, me -> ds.unfollow(profile.userId, me) }
                        var menu by remember { mutableStateOf(false) }
                        when (profile.follow) {
                            FollowState.NONE, FollowState.FOLLOWED_BY, FollowState.SELF ->
                                Button(follow, enabled = !busy) { Text(if (profile.follow == FollowState.FOLLOWED_BY) "Follow Back" else "Follow") }
                            // Asking again cancels the request.
                            FollowState.REQUESTED -> OutlinedButton(unfollow, enabled = !busy) { Text("⏳︎ Requested") }
                            FollowState.FOLLOWING, FollowState.FRIENDS -> Box {
                                OutlinedButton({ menu = true }, enabled = !busy) { Text("✓ ${if (profile.follow == FollowState.FRIENDS) "Friends" else "Following"}") }
                                androidx.compose.material3.DropdownMenu(menu, { menu = false }) {
                                    androidx.compose.material3.DropdownMenuItem(text = { Text("Unfollow", color = MaterialTheme.colorScheme.error) }, onClick = { menu = false; unfollow() })
                                }
                            }
                        }
                    }
                    if (profile.canFollow && ref is ProfileRef.Rellm && profile.userId != null) OutlinedButton({
                        nav.compose(ComposerRequest.Message(host, listOf(FeedAuthor(profile.userId, source, profile.name, profile.handle, profile.avatarUrl, ref))))
                    }) { Text("Message") }
                    // The reader's own account with this user ID on this server: known from the book alone (the first account on a server isn't
                    // necessarily the one being looked at).
                    // (Only the account that *is* this person: another account on the same server would edit someone else's profile.)
                    val ownAccount = profile.userId?.let { book.ownRellmAccount(host, it) }
                    if (profile.self && ownAccount != null) Button({ nav.push(Route.EditProfile(ownAccount.id)) }) { Text("Edit Profile") }
                    if (profile.self && profile.approvesFollowers && profile.userId != null) OutlinedButton({ nav.push(Route.UserList(host, profile.userId, UserListKind.REQUESTS)) }) { Text("Follow Requests") }
                    profile.webUrl?.let { url ->
                        val context = androidx.compose.ui.platform.LocalContext.current
                        OutlinedButton({ context.startActivity(android.content.Intent.createChooser(android.content.Intent(android.content.Intent.ACTION_SEND).setType("text/plain").putExtra(android.content.Intent.EXTRA_TEXT, url), null)) }) { Text("Share") }
                        OutlinedButton({ nav.externalLink = url }) { Text("Open in Browser") }
                    }
                }
                if (profile.email != null || profile.phone != null) Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    profile.email?.let { e -> TextButton({ nav.externalLink = "mailto:${e.value}" }, contentPadding = androidx.compose.foundation.layout.PaddingValues(0.dp)) { Text("✉︎ ${e.value}") } }
                    profile.phone?.let { ph -> TextButton({ nav.externalLink = "tel:${ph.value.filter { it.isDigit() || it == '+' }}" }, contentPadding = androidx.compose.foundation.layout.PaddingValues(0.dp)) { Text("☎︎ ${ph.value}") } }
                }
                if (ref is ProfileRef.Rellm && profile.userId != null) {
                    // Who may see what this person holds on the Market: they themself, or an admin of their server.
                    val adminIds by model.adminAccountIds.collectAsState()
                    val own = book.ownRellmAccount(host, profile.userId)?.id
                    val actor = own ?: profile.readAs?.takeIf { it in adminIds }
                    if (actor != null) ProfileMarketSection(host, profile.userId, actor, isSelf = own != null, isAdmin = actor in adminIds)
                }
                ReportError(error) { error = null }
            }
            if (federated != null) FederatedProfilesSection(federated)
            // A person's events, then their posts, one under the other as in the web app (a Mastodon or Bluesky profile has no events).
            if (ref is ProfileRef.Rellm) {
                SectionHeader("Events", wholeTitleOnly = true) { EventFilterButtons(events); EventLayoutButtons(events) }
                LaunchedEffect(book, events.filter, model.contentRevision) { events.ensure() }
                Column(Modifier.fillMaxWidth()) {
                    if (events.loading) androidx.compose.material3.LinearProgressIndicator(Modifier.fillMaxWidth())
                    CountabilibarView(events.chips, events::toggle, events::toggle)
                    for (failed in events.failedHosts) ErrorLine(events.failureLine(failed), onRetry = events::reload)
                    EventsBody(events, Modifier.fillMaxWidth().height(460.dp))
                }
            }
            SectionHeader("Posts", wholeTitleOnly = true) { if (ref is ProfileRef.Rellm) PostsExportButton(FeedExportTarget.of(true, host, profile.userId, model.endpoint.host)) }
        }
        CompositionLocalProvider(LocalUnverifiedAuthors provides (posts.filter?.unverifiedKeys ?: emptySet())) {
            PostsList(posts, showHeader = false, extraHeader = { header() }, onRefresh = { federated?.load(force = true); if (ref is ProfileRef.Rellm) events.reload(); posts.reload() })
        }
    }
}

private suspend fun loadProfile(model: AppModel, ref: ProfileRef, host: String): ProfileData? {
    when (ref) {
        is ProfileRef.Rellm -> {
            // Read as the pinned account only while it can act: one switched off or signed out since would make the data source refuse before
            // asking, though the profile is readable without it. (And if its session turns out to be over, the read is made without it.)
            val pinned = ref.accountId?.takeIf { id -> model.accounts.book.rellm.any { it.id == id && it.host == host && it.enabled && !it.needsPassword } }
            // The account is noted *before* asking, so the relationship shown and the account Follow/Unfollow act as are the one whose token was sent.
            suspend fun lookup(account: String?): Triple<RellmDataSource, Users.User?, org.rellm.core.accounts.RellmAccount?> {
                val probe = model.dataSource(host, account)
                val viewer = probe.activeAccount()
                // An unpinned read is pinned to the account just noted, so a switch of the active account in between can't send another's token.
                val source = if (account == null && viewer != null) model.dataSource(host, viewer.id) else probe
                val id = ref.userId
                return Triple(source, if (id != null) source.userById(id) else source.user(ref.username), viewer)
            }
            val (ds, user, viewer) = try { lookup(pinned) } catch (e: org.rellm.core.accounts.AccountException) {
                if (pinned != null && e.error == org.rellm.core.accounts.AccountError.SESSION_ENDED) lookup(null) else throw e
            }
            if (user == null) throw IllegalStateException("No one by that name.")
            val author = ds.adapter.author(user)
            val self = viewer?.userId == user.id
            val counts = buildList {
                if (user.hasFollowerCount()) add("Followers" to user.followerCount)
                if (user.hasFollowingCount()) add("Following" to user.followingCount)
                if (user.hasFriendCount()) add("Friends" to user.friendCount)
                if (user.hasPostCount()) add("Posts" to user.postCount)
            }
            return ProfileData(
                name = author.name, handle = author.handle, avatarUrl = author.avatarUrl,
                bio = MarkdownParser(ds.endpoint.origin).parse(user.bio), bioPlain = "", counts = counts, userId = user.id,
                follow = FollowState.of(user, viewer?.userId),
                webUrl = ds.endpoint.url("/${user.username}"), filter = FeedAuthorFilter(rellmHost = host, rellmUserId = user.id),
                canFollow = viewer != null && !self, followerLists = true, self = self,
                approvesFollowers = user.defaultFollowModeration == rellm.VisibilityModeration.Moderation.PENDING,
                email = ProfileDetail.of(user).email, phone = ProfileDetail.of(user).phone, readAs = viewer?.id,
            )
        }
        is ProfileRef.Mastodon -> {
            val api = model.accounts.mastodonApi
            val json = api.lookupAccount(ref.username, ref.instance, null)
            val id = json["id"].text
            return ProfileData(
                name = json["display_name"].text ?: ref.username, handle = "@${ref.username}@${ref.instance}", avatarUrl = json["avatar"].text,
                bio = org.rellm.core.content.HtmlContentParser(base = "https://${ref.instance}").parse(json["note"].text ?: ""), bioPlain = "",
                counts = listOfNotNull(json["followers_count"].int?.let { "Followers" to it }, json["following_count"].int?.let { "Following" to it }, json["statuses_count"].int?.let { "Posts" to it }),
                userId = id, follow = FollowState.NONE, webUrl = json["url"].text, filter = FeedAuthorFilter(mastodonInstance = ref.instance, mastodonAccountId = id),
                canFollow = false, followerLists = false, self = false,
            )
        }
        is ProfileRef.Bluesky -> {
            val account = model.accounts.book.enabledBluesky.firstOrNull()
            val json = model.accounts.blueskyApi.profile(ref.handle, null, account?.accessJwt)
            return ProfileData(
                name = json["displayName"].text ?: ref.handle, handle = "@${json["handle"].text ?: ref.handle}", avatarUrl = json["avatar"].text,
                bio = emptyList(), bioPlain = json["description"].text ?: "",
                counts = listOfNotNull(json["followersCount"].int?.let { "Followers" to it }, json["followsCount"].int?.let { "Following" to it }, json["postsCount"].int?.let { "Posts" to it }),
                userId = json["did"].text, follow = FollowState.NONE, webUrl = "https://bsky.app/profile/${json["handle"].text ?: ref.handle}",
                filter = FeedAuthorFilter(blueskyActor = json["did"].text ?: ref.handle), canFollow = false, followerLists = false, self = false,
            )
        }
    }
}
