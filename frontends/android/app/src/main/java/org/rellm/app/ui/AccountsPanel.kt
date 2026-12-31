@file:OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)

package org.rellm.app.ui

import org.rellm.core.content.withoutImages
import org.rellm.core.content.MarkdownParser
import org.rellm.core.accounts.signUpTerms
import org.rellm.core.accounts.PolicyUpdate
import org.rellm.core.accounts.acceptPolicies
import org.rellm.core.accounts.policyUpdate
import org.rellm.core.accounts.pendingPolicyUpdate
import org.rellm.core.accounts.SignUpTerms
import androidx.lifecycle.repeatOnLifecycle
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.animation.core.animateFloat
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.material3.Surface
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateMap
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.platform.LocalAutofillManager
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.rellm.app.AppModel
import org.rellm.app.ui.NetworkMark.drawButterfly
import org.rellm.core.RpcException
import org.rellm.core.PredefinedPage
import org.rellm.core.ServerBranding
import org.rellm.core.accounts.AccountBook
import org.rellm.core.accounts.AccountError
import org.rellm.core.accounts.discoveredLoginMethods
import org.rellm.core.accounts.signIn
import org.rellm.core.accounts.AccountException
import org.rellm.core.accounts.AccountRow
import org.rellm.core.accounts.ServerChip
import org.rellm.core.content.ProfileRef
import org.rellm.core.federation.BlueskyException
import org.rellm.core.federation.MastodonException
import org.rellm.core.feed.AccountDetails
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.SignOutQuestion

/** The sheets over the app: Accounts, Messages, Starred and Create. */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
fun Panels(model: AppModel) {
    val nav = LocalNav.current
    val inbox = rememberInbox()
    val book by model.accounts.bookFlow.collectAsState()
    // The inbox is read in the background so the nav bar's badges stay current.
    val appActive = rememberAppActive()
    LaunchedEffect(appActive) { inbox.isActive = appActive }
    LaunchedEffect(book.rellm.map { it.id to (it.enabled && !it.needsPassword) }) { inbox.run() }
    TopPanel(nav.panel, onDismiss = { nav.closePanel() }) { panel ->
        when (panel) {
            Panel.ACCOUNTS -> AccountsPanel()
            Panel.MESSAGES -> MessagesPanel()
            Panel.STARRED -> StarredPanel()
            Panel.CREATE -> androidx.compose.runtime.key(nav.composeCount) { CreatePanel() }
        }
    }
}

/**
 * The panels (Accounts, Messages, Starred, Create) drop from just under the app bar as a card -- the iOS app's popovers -- over a dimmed page. They
 * spring open and fade shut, tapping outside or going back closes them, and a drag on the handle at the card's foot dismisses it. The card is
 * always built for as long as it is animating out, so closing is only the animation.
 */
@Composable
private fun TopPanel(target: Panel?, onDismiss: () -> Unit, content: @Composable (Panel) -> Unit) {
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    var shown by remember { mutableStateOf<Panel?>(null) }
    val visible = remember { androidx.compose.animation.core.MutableTransitionState(false) }
    LaunchedEffect(target) {
        if (target != null) { shown = target; visible.targetState = true } else visible.targetState = false
    }
    // Once the exit has played out, nothing is left composed.
    LaunchedEffect(visible.isIdle, visible.currentState) { if (visible.isIdle && !visible.currentState) shown = null }
    val panel = shown ?: return
    // A draft being written isn't thrown away by a stray tap outside: the composer has its own close button.
    val scrimDismisses = panel != Panel.CREATE
    androidx.compose.ui.window.Dialog(
        onDismissRequest = onDismiss,
        properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        val density = androidx.compose.ui.platform.LocalDensity.current
        val barBottom = with(density) { nav.barBottomPx.toDp() }
        androidx.compose.animation.core.updateTransition(visible, label = "panel").let { transition ->
            val scrim by transition.animateFloat({ tween(200) }, label = "scrim") { if (it) 0.28f else 0f }
            Box(
                Modifier.fillMaxSize().background(Color.Black.copy(alpha = scrim)).imePadding()
                    .clickable(interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, indication = null, enabled = scrimDismisses, onClick = onDismiss),
            ) {
                androidx.compose.animation.AnimatedVisibility(
                    visibleState = visible,
                    modifier = Modifier.align(Alignment.TopCenter).padding(top = barBottom + 6.dp, start = 8.dp, end = 8.dp, bottom = 8.dp).widthIn(max = 640.dp),
                    enter = androidx.compose.animation.slideInVertically(androidx.compose.animation.core.spring(dampingRatio = 0.82f, stiffness = 520f)) { -it / 4 } +
                        androidx.compose.animation.fadeIn(tween(140)) +
                        androidx.compose.animation.scaleIn(androidx.compose.animation.core.spring(dampingRatio = 0.82f, stiffness = 520f), initialScale = 0.96f, transformOrigin = androidx.compose.ui.graphics.TransformOrigin(0.5f, 0f)),
                    exit = androidx.compose.animation.slideOutVertically(tween(160)) { -it / 6 } + androidx.compose.animation.fadeOut(tween(140)) +
                        androidx.compose.animation.scaleOut(tween(160), targetScale = 0.97f, transformOrigin = androidx.compose.ui.graphics.TransformOrigin(0.5f, 0f)),
                ) {
                    Surface(
                        shape = RoundedCornerShape(22.dp), color = theme.background, contentColor = theme.text, shadowElevation = 14.dp,
                        modifier = Modifier.clickable(interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, indication = null) {},
                    ) {
                        Column(Modifier.fillMaxWidth()) {
                            Box(Modifier.weight(1f, fill = false)) { CompositionLocalProvider(LocalModel provides LocalModel.current, LocalNav provides nav) { ErrorHost { content(panel) } } }
                            var dragged by remember { mutableStateOf(0f) }
                            Box(
                                Modifier.fillMaxWidth().height(22.dp).pointerInput(Unit) {
                                    detectVerticalDragGestures(onDragStart = { dragged = 0f }, onDragEnd = { if (kotlin.math.abs(dragged) > 40.dp.toPx()) onDismiss() }) { _, delta -> dragged += delta }
                                },
                                Alignment.Center,
                            ) { Box(Modifier.size(width = 36.dp, height = 4.dp).clip(CircleShape).background(theme.muted.copy(alpha = 0.5f))) }
                        }
                    }
                }
            }
        }
    }
}

/** The avatars of the accounts that are signed in and switched on, overlapped (the web app's account menu). */
@Composable
fun AccountsMenuIcon(book: AccountBook, model: AppModel, maxShown: Int = 3, ring: Color = LocalAppTheme.current.onPrimary) {
    val rows = book.menuAccounts.take(maxShown)
    Row(horizontalArrangement = Arrangement.spacedBy((-10).dp)) {
        for (row in rows.reversed()) {
            when (row) {
                is AccountRow.Rellm -> book.rellm.firstOrNull { it.id == row.key }?.let { Avatar(it.avatarMediaId?.let { id -> org.rellm.core.ServerEndpoint(it.host)?.mediaUrl(id, "small")?.let(model::authorize) }, it.shownName, 28.dp, Modifier.border(1.5.dp, ring.copy(alpha = 0.8f), CircleShape)) }
                is AccountRow.Mastodon -> book.mastodon.firstOrNull { it.id == row.key }?.let { Avatar(it.avatarUrl, it.displayName ?: it.username, 28.dp, Modifier.border(1.5.dp, ring.copy(alpha = 0.8f), CircleShape)) }
                is AccountRow.Bluesky -> book.bluesky.firstOrNull { it.id == row.key }?.let { Avatar(it.avatarUrl, it.displayName ?: it.handle, 28.dp, Modifier.border(1.5.dp, ring.copy(alpha = 0.8f), CircleShape)) }
            }
        }
    }
}

// MARK: Looks

/** A server as its chips and account rows wear it: primary and navigation colors with the text colors that contrast with each. */
class ServerLook(val name: String, val host: String, val logoUrl: String?, val butterfly: Boolean, val primary: Color, val onPrimary: Color, val nav: Color, val onNav: Color) {
    companion object {
        const val NETWORK_NAV_COLOR = 0x808086L

        fun of(branding: ServerBranding, host: String, dark: Boolean, logoUrl: String?, butterfly: Boolean = false): ServerLook {
            val t = AppTheme(branding, dark)
            return ServerLook(branding.shortDisplayName(host), host, logoUrl, butterfly, t.primary, t.onPrimary, t.nav, t.onNav)
        }

        /** Mastodon and Bluesky have a brand color of their own and, in place of a navigation color, a medium grey. */
        fun network(name: String, host: String, color: Long, dark: Boolean, logoUrl: String? = null, butterfly: Boolean = false) =
            of(ServerBranding(name = name, shortName = name, primaryColor = color, navigationColor = NETWORK_NAV_COLOR), host, dark, logoUrl, butterfly)
    }
}

/** What the panel reads and does: signing in, creating accounts, connecting Mastodon and Bluesky, and managing what is connected. */
class AccountsController(private val app: AppModel) {
    var busy by mutableStateOf(false)
        private set
    var message by mutableStateOf<String?>(null)
    val details: SnapshotStateMap<String, AccountDetails> = mutableStateMapOf()
    val loadingDetails: SnapshotStateMap<String, Boolean> = mutableStateMapOf()

    suspend fun run(work: suspend () -> Unit): Boolean {
        busy = true; message = null
        return try { work(); true } catch (e: CancellationException) { throw e } catch (e: Exception) { message = describe(e); false } finally { busy = false }
    }

    suspend fun signIn(host: String, user: String, password: String, create: Boolean, accepting: SignUpTerms? = null) = run {
        val endpoint = org.rellm.core.ServerEndpoint(host) ?: throw FormError()
        if (create) app.accounts.createAccount(endpoint.host, user.trim(), password, accepting) else app.accounts.signIn(endpoint.host, user.trim(), password)
        // Only a server that took the login is worth remembering -- listed, not approved: a recommended one counts as approved (DestinationPolicy)
        // only while an account is signed in there.
        app.accounts.rememberServer(endpoint.host)
    }

    /** What the reader must accept before an account is made; null (with [message] saying why) if the server couldn't say. */
    suspend fun signUpTerms(host: String): SignUpTerms? {
        var terms: SignUpTerms? = null
        run {
            val endpoint = org.rellm.core.ServerEndpoint(host) ?: throw FormError()
            terms = app.accounts.signUpTerms(endpoint.host)
        }
        return terms
    }

    /** The ways each server lets people sign in (password, and text/email codes where it offers them); asked once per server and remembered only when answered. */
    val loginMethods: SnapshotStateMap<String, List<org.rellm.core.accounts.ContactLoginMethod>> = mutableStateMapOf()
    /** The code sent by the sign-in in progress, until it is used, resent or abandoned. */
    var codeChallenge by mutableStateOf<org.rellm.core.accounts.VerificationChallenge?>(null)
        private set
    /** The server and contact [codeChallenge] was sent for: it is only offered back for exactly those (editing the number or server must not reuse it). */
    private var challengedFor by mutableStateOf<Pair<String, org.rellm.core.accounts.ContactLogin>?>(null)

    /** The code sent by the sign-in in progress, only if it was sent to [contact] on [host]. */
    fun challengeFor(host: String, contact: org.rellm.core.accounts.ContactLogin): org.rellm.core.accounts.VerificationChallenge? =
        codeChallenge?.takeIf { challengedFor == (org.rellm.core.ServerEndpoint(host)?.host ?: host) to contact }

    fun clearChallenge() { codeChallenge = null; challengedFor = null }

    suspend fun discoverLoginMethods(host: String) {
        if (host in loginMethods) return
        app.accounts.discoveredLoginMethods(host)?.let { loginMethods[host] = it }
    }

    /**
     * One phase of a text/email code sign-in: no [code] asks the server to send one ([codeChallenge] is then set), a code signs in. True when this phase went through;
     * the server's code errors get the web app's wording ([org.rellm.core.accounts.ContactAuth.friendlyMessage]).
     */
    suspend fun codeSignIn(host: String, contact: org.rellm.core.accounts.ContactLogin, code: String?, consent: Boolean): Boolean {
        val endpoint = org.rellm.core.ServerEndpoint(host)
        if (endpoint == null) { message = describe(FormError()); return false }
        busy = true; message = null
        return try {
            when (val result = app.accounts.signIn(endpoint.host, contact, code, consent)) {
                is org.rellm.core.accounts.ContactSignInResult.Challenge -> { codeChallenge = result.challenge; challengedFor = endpoint.host to contact }
                is org.rellm.core.accounts.ContactSignInResult.SignedIn -> { clearChallenge(); app.accounts.rememberServer(endpoint.host) }
            }
            true
        } catch (e: CancellationException) { throw e } catch (e: Exception) {
            message = org.rellm.core.accounts.ContactAuth.friendlyMessage(e) ?: describe(e); false
        } finally { busy = false }
    }

    suspend fun addServer(host: String) = run {
        val endpoint = org.rellm.core.ServerEndpoint(host) ?: throw FormError()
        app.accounts.addServer(endpoint.host)
        app.accounts.update { it.withPaused(false, FeedSource(SourceKind.RELLM, endpoint.host)) }
    }

    fun removeServer(host: String) = app.accounts.update { it.withServerRemoved(host) }

    fun setPaused(paused: Boolean, source: FeedSource) =
        app.accounts.update { if (source.kind == SourceKind.BLUESKY) it.withBlueskyAppView(!paused) else it.withServerShown(!paused, source) }

    suspend fun browseMastodon(instance: String) = run {
        val endpoint = org.rellm.core.ServerEndpoint(instance) ?: throw FormError()
        // The reader adding it themself approves it (DestinationTrust), even if a recommendation added it first.
        app.accounts.update { it.withMastodonBrowsed(endpoint.host) }
    }

    fun stopBrowsingMastodon(host: String) = app.accounts.update { it.withMastodonBrowsingStopped(host) }
    fun stopBrowsingBluesky() = app.accounts.update { it.copy(browsedBluesky = null).withPaused(false, FeedSource.BLUESKY) }

    fun moveServer(key: String, delta: Int) { app.accounts.book.movingServer(key, delta, app.endpoint.host)?.let { b -> app.accounts.update { b } } }
    fun moveServerOnto(key: String, target: String) { app.accounts.book.movingServerOnto(key, target, app.endpoint.host)?.let { b -> app.accounts.update { b } } }
    fun moveAccount(key: String, delta: Int) { app.accounts.book.movingAccount(key, delta)?.let { b -> app.accounts.update { b } } }
    fun moveAccountOnto(key: String, target: String) { app.accounts.book.movingAccountOnto(key, target)?.let { b -> app.accounts.update { b } } }

    fun setEnabled(on: Boolean, id: String) = app.accounts.setEnabled(on, id)
    suspend fun signOut(id: String) { run { app.accounts.signOut(id) } }
    suspend fun disconnectMastodon(id: String) { run { app.accounts.disconnectMastodon(id) } }
    fun removeLocal(id: String) = app.accounts.remove(id)

    suspend fun connectBluesky(handle: String, appPassword: String) = run { app.accounts.connectBluesky(handle, appPassword) }

    /** Starts the Mastodon sign-in: the server's own authorize page opens in a Custom Tab, and the redirect lands in `MainActivity`. */
    suspend fun beginMastodon(instance: String, open: (String) -> Unit) = run {
        // The request is kept (encrypted) by the account service, so the redirect still finishes it if the app was ended while the browser was open.
        val request = app.accounts.beginMastodon(instance, "${org.rellm.app.BuildConfig.APPLICATION_ID}:/oauth/mastodon", app.branding.value.shortDisplayName(app.appName), null)
        open(request.authorizeUrl)
    }

    /**
     * Starts signing in through [server]'s own sign-in page (the web app's "Sign in from <server>"): the page opens in the reader's browser -- the
     * address is visible and their password manager matches the real host -- and its last link brings the answer back as a link to the app.
     */
    suspend fun beginBrowserSignIn(server: String, open: (String) -> Unit) = run { open(app.accounts.beginBrowserSignIn(server, app.endpoint.host).url) }

    /** The same through a view inside the app (the "Sign in Via Webview" debug option): the Accounts panel's web tab loads the page. */
    suspend fun beginWebSignIn(server: String) = run { app.webSignIn.value = app.accounts.beginBrowserSignIn(server, app.endpoint.host) }

    /** Finishes a browser sign-in from its returned link's payload; the stored one-time key is spent as it is read, so the exchange isn't cancelled half way. */
    suspend fun finishBrowserSignIn(payload: String): Boolean = run {
        val account = kotlinx.coroutines.withContext(kotlinx.coroutines.NonCancellable) { app.accounts.finishBrowserSignIn(payload) }
        app.accounts.rememberServer(account.host)
    }

    suspend fun finishMastodon(callback: android.net.Uri): Boolean = run {
        val query = callback.queryParameterNames.associateWith { callback.getQueryParameter(it).orEmpty() }
        // The stored request is spent as it is read, so the exchange itself is never cancelled half way (the panel closing, say).
        kotlinx.coroutines.withContext(kotlinx.coroutines.NonCancellable) { app.accounts.finishPendingMastodon(query) }
    }

    suspend fun loadDetails(account: org.rellm.core.accounts.RellmAccount) {
        loadingDetails[account.id] = true
        try { details[account.id] = app.dataSource(account.host, account.id).accountDetails() } catch (e: CancellationException) { throw e } catch (_: Exception) { } finally { loadingDetails.remove(account.id) }
    }

    class FormError : Exception()

    /** A short message fit to show, never one that echoes what the person typed. */
    fun describe(e: Throwable): String = when (e) {
        is RpcException -> when (e.serverMessage ?: "") {
            "not_authorized", "invalid_credentials" -> "That username or password isn't right."
            "too_many_attempts" -> "Too many attempts. Try again in a few minutes."
            "username_taken", "username_already_exists" -> "That username is taken."
            "invalid_username" -> "That isn't a valid username."
            "weak_password", "password_too_short" -> "Choose a longer password."
            "account_creation_disabled", "creating_accounts_disabled" -> "This server isn't accepting new accounts."
            else -> if (e.code == RpcException.UNAUTHENTICATED) "That username or password isn't right." else "The server couldn't do that."
        }
        is AccountException -> when (e.error) {
            AccountError.VERIFICATION_REQUIRED -> "This account needs a verification step the app doesn't support yet. Use the website to sign in once."
            AccountError.SESSION_ENDED, AccountError.NOT_SIGNED_IN -> "Sign in again."
            AccountError.UNKNOWN_ACCOUNT -> "That server isn't valid."
            AccountError.NO_PENDING_SIGN_IN -> "That sign-in had expired. Start connecting again."
            AccountError.SIGN_IN_REFUSED -> "That sign-in couldn't be used here. Start signing in again from this app."
            AccountError.STORAGE_FAILED -> "The app couldn't save this sign-in on your device, so it wasn't started. Try again."
        }
        is MastodonException -> when (e.kind) {
            MastodonException.Kind.INVALID_INSTANCE -> "That isn't a valid Mastodon server."
            MastodonException.Kind.UNAUTHORIZED -> "Mastodon didn't approve the sign-in."
            MastodonException.Kind.HTTP -> "That Mastodon server refused the request (error ${e.status})."
            else -> "Couldn't reach that Mastodon server."
        }
        is BlueskyException -> when (e.kind) {
            BlueskyException.Kind.INVALID_HANDLE -> "That isn't a valid Bluesky handle."
            BlueskyException.Kind.INVALID_CREDENTIALS, BlueskyException.Kind.EXPIRED_TOKEN -> "Bluesky didn't accept that handle and App Password."
            BlueskyException.Kind.UNSAFE_PDS -> "That account's server can't be used."
            BlueskyException.Kind.RATE_LIMITED -> "Bluesky says to slow down. Try again soon."
            BlueskyException.Kind.SESSION_ENDED -> "Connect that account again."
            else -> "Couldn't reach Bluesky."
        }
        is FormError -> "That isn't a valid server address."
        is java.io.IOException -> "Can't reach the server. Check your connection."
        else -> "Something went wrong."
    }
}

private enum class AccountsTab(val title: String) { ACCOUNTS("Accounts & Servers"), WEB("\uD83C\uDF10"), SETTINGS("Settings"), DEBUG("Debug") }

/**
 * The Accounts panel's tabs, as the web app's: "Accounts & Servers", "Settings" and -- only while an enabled account is an admin -- "Debug". A web
 * icon tab joins them, right of the first, only while a sign-in through the server's own page runs inside the app (the "Sign in Via Webview" debug option).
 */
@Composable
fun AccountsPanel() {
    val model = LocalModel.current
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    val admins by model.adminHosts.collectAsState()
    var tab by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(AccountsTab.ACCOUNTS) }
    val webSignIn by model.webSignIn.collectAsState()
    // An admin gets Debug; so does a run on the made-up accounts that Debug itself asked for (nobody there is an admin, and the switch that ends it is on that tab).
    val showsDebug = admins.isNotEmpty() || model.prefs.demoAccounts || model.demoFromSetting
    val tabs = AccountsTab.entries.filter { (it != AccountsTab.WEB || webSignIn != null) && (it != AccountsTab.DEBUG || showsDebug) }
    LaunchedEffect(showsDebug) { if (!showsDebug && tab == AccountsTab.DEBUG) tab = AccountsTab.ACCOUNTS }
    // Starting a web sign-in shows its tab; it ends (done, cancelled) back on the accounts.
    LaunchedEffect(webSignIn != null) { tab = if (webSignIn != null) AccountsTab.WEB else if (tab == AccountsTab.WEB) AccountsTab.ACCOUNTS else tab }
    Column(Modifier.fillMaxWidth().heightIn(max = 640.dp)) {
        Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("Accounts", style = MaterialTheme.typography.titleMedium)
            // The Play Store images job's made-up accounts say what they are (`DemoMode`).
            if (model.demo) {
                Text("DEMO", Modifier.padding(start = 8.dp).background(Color(0xFFF57C00), RoundedCornerShape(50)).padding(horizontal = 7.dp, vertical = 2.dp),
                    color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.ExtraBold)
            }
            Spacer(Modifier.weight(1f))
            IconButton({ nav.closePanel() }) { Icon(Icons.Filled.Close, "Close") }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
            for (t in tabs) Column(Modifier.weight(if (t == AccountsTab.WEB) 0.4f else 1f).clickable { tab = t }.padding(top = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(t.title, fontSize = if (t == AccountsTab.WEB) 16.sp else 14.sp, fontWeight = if (tab == t) FontWeight.SemiBold else FontWeight.Normal, color = if (tab == t) theme.tint else theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Box(Modifier.padding(top = 8.dp).fillMaxWidth().size(width = 0.dp, height = 2.dp).background(if (tab == t) theme.tint else Color.Transparent))
            }
        }
        HorizontalDivider()
        when (tab) {
            AccountsTab.ACCOUNTS -> AccountsAndServers()
            AccountsTab.WEB -> WebSignInTab()
            AccountsTab.SETTINGS -> SettingsTab()
            AccountsTab.DEBUG -> DebugTab()
        }
    }
}

@Composable
private fun AccountsAndServers() {
    val model = LocalModel.current
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    val book by model.accounts.bookFlow.collectAsState()
    val brandings by model.otherBrandings.collectAsState()
    val unreachable by model.unreachable.collectAsState()
    val logos by model.mastodonLogos.collectAsState()
    val controller = remember { AccountsController(model) }
    val scope = rememberCoroutineScope()
    val context = androidx.compose.ui.platform.LocalContext.current
    val main = model.endpoint.host
    var form by remember { mutableStateOf(AddFormState(open = model.accounts.book.isEmpty)) }
    var expanded by remember { mutableStateOf<String?>(null) }
    val serverReorder = rememberReorderState()
    val accountReorder = rememberReorderState()
    val dark = theme.dark
    val servers = book.rellmServers(main)

    LaunchedEffect(servers) { model.refreshBrandings(servers) }
    val logoHosts = book.mastodonLogoHosts
    LaunchedEffect(logoHosts) { model.refreshMastodonLogos(logoHosts) }
    // The finish of a Mastodon sign-in arrives as a redirect to the app.
    val callback by model.mastodonCallback.collectAsState()
    LaunchedEffect(callback) {
        val uri = callback ?: return@LaunchedEffect
        // Cleared only once the exchange is over: clearing it first changes this effect's key and would cancel the exchange that is running.
        try { if (controller.finishMastodon(uri)) form = form.copy(instance = "", open = false) } finally { model.consumeMastodonCallback() }
    }

    // The finish of a sign-in through the server's own page (in the reader's browser) arrives as a link to the app.
    val browserSignIn by model.browserSignInLink.collectAsState()
    LaunchedEffect(browserSignIn) {
        val payload = browserSignIn ?: return@LaunchedEffect
        try { if (controller.finishBrowserSignIn(payload)) form = form.copy(password = "", username = "", open = false) } finally { model.consumeBrowserSignInLink() }
    }

    fun lookFor(host: String): ServerLook {
        val branding = if (host == main) model.branding.value else brandings[host] ?: ServerBranding.FALLBACK
        return ServerLook.of(branding, host, dark, branding.squareLogoMediaId(dark)?.let { org.rellm.core.ServerEndpoint(host)?.mediaUrl(it, "small") })
    }
    fun lookFor(chip: ServerChip): ServerLook = when (chip) {
        is ServerChip.Rellm -> lookFor(chip.host)
        is ServerChip.Mastodon -> ServerLook.network(chip.host, chip.host, 0x6364FF, dark, logos[chip.host])
        ServerChip.Bluesky -> ServerLook.network(if ((book.browsedBluesky ?: "bsky.app") == "bsky.app") "bsky.app" else book.browsedBluesky!!, book.browsedBluesky ?: "bsky.app", 0x0285FF, dark, butterfly = true)
    }

    Column(Modifier.fillMaxWidth()) {
        // Only the servers and accounts scroll: the way to add either stays at the bottom of the panel.
        LazyColumn(Modifier.weight(1f, fill = false), contentPadding = androidx.compose.foundation.layout.PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (model.demo) item("demo") {
                Text("Demo accounts: made up for this picture. None of them is a real account, and nothing is sent to any server for them.",
                    color = Color(0xFFF57C00), fontSize = 13.sp)
            }
            item("servers") {
                val chips = book.serverChips(main)
                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(chips, key = { it.key }) { chip ->
                        val index = chips.indexOf(chip)
                        val source = when (chip) { is ServerChip.Rellm -> FeedSource(SourceKind.RELLM, chip.host); is ServerChip.Mastodon -> FeedSource(SourceKind.MASTODON, chip.host); ServerChip.Bluesky -> FeedSource.BLUESKY }
                        val host = (chip as? ServerChip.Rellm)?.host
                        ServerChipView(
                            look = lookFor(chip), dragKey = chip.key,
                            enabled = if (source.kind == SourceKind.BLUESKY) book.blueskyAppViewOn else !book.isPaused(source),
                            setEnabled = { on -> controller.setPaused(!on, source) },
                            canMoveLeft = AccountBook.canMove(index, -1, chips.size, true), canMoveRight = AccountBook.canMove(index, 1, chips.size, true),
                            move = { controller.moveServer(chip.key, it) },
                            fixed = index == 0,
                            externalUrl = if (chip is ServerChip.Bluesky) null else "https://${host ?: (chip as ServerChip.Mastodon).host}".takeIf { host != main },
                            onRemove = when (chip) {
                                is ServerChip.Rellm -> if (chip.host != main && book.rellmAccounts(chip.host).isEmpty()) ({ controller.removeServer(chip.host) }) else null
                                is ServerChip.Mastodon -> ({ controller.stopBrowsingMastodon(chip.host) })
                                ServerChip.Bluesky -> ({ controller.stopBrowsingBluesky() })
                            },
                            disconnected = host != null && host != main && host in unreachable,
                            reconnect = host?.let { h -> { scope.launch { model.refreshBrandings(listOf(h), force = true) } } },
                            select = {
                                form = when (chip) {
                                    is ServerChip.Rellm -> form.copy(open = true, network = AddNetwork.RELLM, server = chip.host)
                                    is ServerChip.Mastodon -> form.copy(open = true, network = AddNetwork.MASTODON, instance = chip.host)
                                    ServerChip.Bluesky -> form.copy(open = true, network = AddNetwork.BLUESKY)
                                }
                            },
                            onOpenExternal = { nav.externalLink = it },
                            onInfo = host?.let { h -> { nav.closePanel(); nav.push(Route.ServerInfo(h)) } },
                            reorder = serverReorder, onDrop = { dragged, onto -> controller.moveServerOnto(dragged, onto) },
                            modifier = Modifier.animateItem(),
                        )
                    }
                }
            }
            if (!book.isEmpty) {
                item("divider") { HorizontalDivider() }
                val rows = book.accountRows
                items(rows, key = { it.key }) { row ->
                    val index = rows.indexOf(row)
                    AccountChip(
                        row, book, controller, expanded = expanded == row.key, toggle = { expanded = if (expanded == row.key) null else row.key },
                        canMoveUp = AccountBook.canMove(index, -1, rows.size, false), canMoveDown = AccountBook.canMove(index, 1, rows.size, false),
                        lookForHost = { lookFor(it) }, logos = logos, dark = dark, reorder = accountReorder,
                        modifier = Modifier.animateItem(),
                    )
                }
                // The way to the Sessions page (every account's devices together), last in the accounts list as on the web. Shown whenever there is any
                // Rellm account -- a switched-off one counts, its sessions are still signed in.
                if (book.rellm.isNotEmpty()) item("manage-sessions") {
                    Box(Modifier.fillMaxWidth().animateItem(), contentAlignment = Alignment.Center) {
                        TextButton({ nav.closePanel(); nav.push(Route.Sessions) }) { Text("Manage Sessions...", fontSize = 13.sp) }
                    }
                }
            }
        }
        HorizontalDivider()
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val formHost = org.rellm.core.ServerEndpoint(form.server)?.host ?: form.server.trim().lowercase()
            AddAccountOrServer(
                controller, form, { form = it }, servers, if (formHost in servers) lookFor(formHost) else lookFor(main), hasAccounts = !book.isEmpty,
                openUrl = { nav.externalLink = it },
            )
            controller.message?.takeIf { it.isNotEmpty() }?.let { Text(it, color = MaterialTheme.colorScheme.error, fontSize = 13.sp) }
        }
    }
}

// MARK: Server chips

/**
 * A square-ish chip for one server, as in the web app: on top, in its primary color, its logo and name with a reorder arrow to each side and
 * the host under them; below, in its navigation color, the switch that turns it on or off, a link to its site and a button to remove it.
 * Tapping the top fills the form's Server field. Long-press and drag it onto another to reorder (the first, the app's own server, stays put).
 */
@Composable
private fun ServerChipView(
    look: ServerLook, dragKey: String, enabled: Boolean, setEnabled: (Boolean) -> Unit, canMoveLeft: Boolean, canMoveRight: Boolean, move: (Int) -> Unit, fixed: Boolean,
    externalUrl: String?, onRemove: (() -> Unit)?, disconnected: Boolean, reconnect: (() -> Unit)?, select: () -> Unit, onOpenExternal: (String) -> Unit, onInfo: (() -> Unit)?,
    reorder: ReorderState, onDrop: (String, String) -> Unit, modifier: Modifier = Modifier,
) {
    Column(
        modifier.width(138.dp).clip(RoundedCornerShape(10.dp)).border(0.5.dp, Color.Gray.copy(alpha = 0.35f), RoundedCornerShape(10.dp)).alpha(if (enabled) 1f else 0.55f)
            .reorderable(reorder, key = dragKey, fixed = fixed, onDrop = onDrop),
    ) {
        Column(Modifier.fillMaxWidth().background(look.primary).clickable(onClick = select).padding(8.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                ChipArrow(Icons.Filled.ChevronLeft, canMoveLeft, "Move left", look.onPrimary) { move(-1) }
                Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    ServerLogo(look, 34.dp)
                    Text(look.name, color = look.onPrimary, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                ChipArrow(Icons.Filled.ChevronRight, canMoveRight, "Move right", look.onPrimary) { move(1) }
            }
            Text(look.host, color = look.onPrimary.copy(alpha = 0.85f), fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (disconnected) Text("Disconnected", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 10.sp, modifier = Modifier.clip(CircleShape).background(Color(0xFFD32F2F)).padding(horizontal = 6.dp, vertical = 1.dp))
        }
        Row(Modifier.fillMaxWidth().background(look.nav).padding(horizontal = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Switch(
                enabled, setEnabled, Modifier.size(width = 48.dp, height = 36.dp).padding(0.dp),
                colors = SwitchDefaults.colors(checkedTrackColor = if (look.primary == look.nav) Color(0xFF34C759) else look.primary, checkedThumbColor = look.onPrimary, uncheckedTrackColor = look.onNav.copy(alpha = 0.25f), uncheckedThumbColor = look.onNav, uncheckedBorderColor = look.onNav.copy(alpha = 0.4f)),
            )
            Box(Modifier.weight(1f))
            if (onInfo != null) IconButton(onInfo, Modifier.size(32.dp)) { Icon(Icons.Filled.Info, "Server info for ${look.name}", tint = look.onNav, modifier = Modifier.size(18.dp)) }
            if (disconnected && reconnect != null) IconButton(reconnect, Modifier.size(32.dp)) { Icon(Icons.Filled.Refresh, "Reconnect", tint = look.onNav, modifier = Modifier.size(18.dp)) }
            else if (externalUrl != null) IconButton({ onOpenExternal(externalUrl) }, Modifier.size(32.dp)) { Icon(Icons.AutoMirrored.Filled.OpenInNew, "Open ${look.host}", tint = look.onNav, modifier = Modifier.size(18.dp)) }
            if (onRemove != null) IconButton(onRemove, Modifier.size(32.dp)) { Icon(Icons.Filled.Close, "Remove ${look.name}", tint = look.onNav, modifier = Modifier.size(18.dp)) }
        }
    }
}

@Composable
private fun ChipArrow(icon: androidx.compose.ui.graphics.vector.ImageVector, visible: Boolean, label: String, tint: Color, onClick: () -> Unit) {
    // Always laid out (just faded when it can't be used), so a chip's width doesn't change with its place.
    IconButton(onClick, Modifier.size(28.dp).alpha(if (visible) 1f else 0f), enabled = visible) { Icon(icon, label, tint = tint, modifier = Modifier.size(20.dp)) }
}

/** A server's logo (or its first letter until it loads, or when it has none); Bluesky's butterfly is drawn. */
@Composable
private fun ServerLogo(look: ServerLook, size: androidx.compose.ui.unit.Dp) {
    Box(Modifier.size(size).clip(RoundedCornerShape(7.dp)), contentAlignment = Alignment.Center) {
        when {
            look.butterfly -> Canvas(Modifier.size(size * 0.84f)) { with(NetworkMark) { drawButterfly(look.onPrimary) } }
            look.logoUrl != null -> AsyncImage(look.logoUrl, null, Modifier.size(size), contentScale = ContentScale.Fit)
            else -> Box(Modifier.size(size).background(look.onPrimary.copy(alpha = 0.18f)), Alignment.Center) { Text(initialOf(look.name), color = look.onPrimary, fontWeight = FontWeight.Bold, fontSize = (size.value * 0.5f).sp) }
        }
    }
}

// MARK: Account chips

/**
 * One account, as in the web app: a row in its server's primary color with the account's name and, in the server's navigation color, which
 * server it is on; the switch that turns it on or off, up/down arrows to reorder it and a menu to sign out. It opens to show more.
 */
@Composable
private fun AccountChip(
    row: AccountRow, book: AccountBook, controller: AccountsController, expanded: Boolean, toggle: () -> Unit, canMoveUp: Boolean, canMoveDown: Boolean,
    lookForHost: (String) -> ServerLook, logos: Map<String, String>, dark: Boolean, reorder: ReorderState, modifier: Modifier,
) {
    val model = LocalModel.current
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    val id = row.key
    class Shown(val look: ServerLook, val title: String, val badge: String, val avatar: String?, val problem: String?, val enabled: Boolean, val removeQuestion: SignOutQuestion, val remove: () -> Unit, val profile: ProfileRef)
    val shown: Shown = when (row) {
        is AccountRow.Rellm -> {
            val a = book.rellm.firstOrNull { it.id == id } ?: return
            val look = lookForHost(a.host)
            Shown(look, a.shownName, "${a.host} | ${look.name}", a.avatarMediaId?.let { org.rellm.core.ServerEndpoint(a.host)?.mediaUrl(it, "small")?.let(model::authorize) },
                if (a.needsPassword) "Signed out. Sign in again below." else null, a.enabled, SignOutQuestion.account("${a.username}@${a.host}"), { scope.launch { controller.signOut(id) } }, ProfileRef.Rellm(a.username, a.host, userId = a.userId, accountId = a.id.takeIf { a.enabled && !a.needsPassword }))
        }
        is AccountRow.Mastodon -> {
            val a = book.mastodon.firstOrNull { it.id == id } ?: return
            Shown(ServerLook.network(a.instanceHost, a.instanceHost, 0x6364FF, dark, logos[a.instanceHost]), a.displayName?.takeIf { it.isNotEmpty() } ?: a.username, a.handle, a.avatarUrl,
                if (a.needsReauth) "Connect again below." else null, a.enabled, SignOutQuestion.disconnecting(a.handle), { scope.launch { controller.disconnectMastodon(id) } }, ProfileRef.Mastodon(a.username, a.instanceHost))
        }
        is AccountRow.Bluesky -> {
            val a = book.bluesky.firstOrNull { it.id == id } ?: return
            Shown(ServerLook.network("Bluesky", "bsky.app", 0x0285FF, dark, butterfly = true), a.displayName?.takeIf { it.isNotEmpty() } ?: a.handle, "@${a.handle}", a.avatarUrl,
                if (a.needsReauth) "Connect again below." else null, a.enabled, SignOutQuestion.disconnecting("@${a.handle}"), { controller.removeLocal(id) }, ProfileRef.Bluesky(a.did))
        }
    }
    val look = shown.look
    var confirming by remember { mutableStateOf(false) }
    Column(
        modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(look.primary.copy(alpha = if (shown.enabled) 1f else 0.55f)).animateContentSize()
            .reorderable(reorder, key = id, onDrop = { dragged, onto -> controller.moveAccountOnto(dragged, onto) }),
    ) {
        Row(Modifier.padding(8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Column {
                ChipArrowSmall(Icons.Filled.KeyboardArrowUp, canMoveUp, "Move up", look.onPrimary) { controller.moveAccount(id, -1) }
                ChipArrowSmall(Icons.Filled.KeyboardArrowDown, canMoveDown, "Move down", look.onPrimary) { controller.moveAccount(id, 1) }
            }
            Switch(shown.enabled, { controller.setEnabled(it, id) }, Modifier.size(width = 52.dp, height = 36.dp), colors = SwitchDefaults.colors(checkedTrackColor = look.nav, checkedThumbColor = look.onNav, uncheckedTrackColor = look.onPrimary.copy(alpha = 0.25f), uncheckedThumbColor = look.onPrimary, uncheckedBorderColor = look.onPrimary.copy(alpha = 0.4f)))
            Row(Modifier.weight(1f).clickable(onClick = toggle), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Avatar(shown.avatar, shown.title, 34.dp)
                Column(Modifier.weight(1f)) {
                    Text(shown.title, color = look.onPrimary, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (shown.problem != null) Text(shown.problem, color = look.onPrimary, fontSize = 11.sp, maxLines = 2)
                    else Text(shown.badge, color = look.onNav, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.clip(CircleShape).background(look.nav).padding(horizontal = 6.dp, vertical = 1.dp))
                }
                Icon(if (expanded) Icons.Filled.ExpandLess else Icons.Filled.ExpandMore, null, tint = look.onPrimary)
            }
            Box {
                IconButton({ confirming = true }, Modifier.size(32.dp)) { Icon(Icons.Filled.Close, "${shown.removeQuestion.action} ${shown.title}", tint = look.onPrimary, modifier = Modifier.size(18.dp)) }
                if (confirming) SignOutDialog(shown.removeQuestion, { confirming = false }, shown.remove)
            }
        }
        if (expanded) Column(Modifier.fillMaxWidth().background(LocalAppTheme.current.background.copy(alpha = 0.92f)).padding(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            OutlinedButton({ nav.closePanel(); nav.openProfile(shown.profile, model.endpoint.host) }) { Text("View Profile") }
            val account = (row as? AccountRow.Rellm)?.let { r -> book.rellm.firstOrNull { it.id == r.key } }
            // (Storage, subscriptions and AI models are the account's own: not for one that is off or signed out.)
            if (account != null && account.enabled && !account.needsPassword) RellmAccountDetails(account, controller)
        }
    }
}

@Composable
private fun ChipArrowSmall(icon: androidx.compose.ui.graphics.vector.ImageVector, visible: Boolean, label: String, tint: Color, onClick: () -> Unit) {
    IconButton(onClick, Modifier.size(width = 28.dp, height = 20.dp).alpha(if (visible) 1f else 0f), enabled = visible) { Icon(icon, label, tint = tint, modifier = Modifier.size(18.dp)) }
}

/** A Rellm account's storage, subscriptions and AI models, loaded when its row opens. */
@Composable
private fun RellmAccountDetails(account: org.rellm.core.accounts.RellmAccount, controller: AccountsController) {
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    LaunchedEffect(account.id) { controller.loadDetails(account) }
    val d = controller.details[account.id]
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        // Storage meter
        d?.storageText?.let { text ->
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("Media storage", fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                d.storageFraction?.let { LinearProgressIndicator(progress = { it.toFloat() }, Modifier.fillMaxWidth()) }
                Text(text, fontSize = 12.sp, color = theme.muted)
            }
        } ?: if (controller.loadingDetails[account.id] == true) Text("Loading…", fontSize = 12.sp, color = theme.muted) else Unit
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton({ nav.closePanel(); nav.push(Route.MyMedia) }) { Text("My Media") }
            val tabs = tabsOf(LocalModel.current.branding.collectAsState().value)
            val marketIndex = tabs.indexOfFirst { (it.target as? org.rellm.core.NavigationTab.Target.Page)?.page == PredefinedPage.MARKET }
            if (marketIndex >= 0) OutlinedButton({ nav.select(marketIndex) }) { Text("Market") }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton({ nav.closePanel(); nav.push(Route.EditProfile(account.id)) }) { Text("Edit Profile") }
            if (account.id in LocalModel.current.adminAccountIds.collectAsState().value) OutlinedButton({ nav.closePanel(); nav.push(Route.ServerSettings(account.host, account.id)) }) { Text("Server Settings") }
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text("Subscriptions", fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
            when {
                d?.failed?.contains("subscriptions") == true -> Text("Couldn't load subscriptions.", fontSize = 12.sp, color = theme.muted)
                d != null && d.subscriptions.isEmpty() -> Text("None", fontSize = 12.sp, color = theme.muted)
                d != null -> for (s in d.subscriptions) Row {
                    Column(Modifier.weight(1f)) {
                        Text(s.title, fontSize = 13.sp)
                        Text(when (s.state) { org.rellm.core.feed.SubscriptionItem.State.ACTIVE -> s.renewsAt?.let { "Renews ${formatDateTime(it)}" } ?: "Active"; org.rellm.core.feed.SubscriptionItem.State.ENDS_AT_RENEWAL -> s.renewsAt?.let { "Ends ${formatDateTime(it)}" } ?: "Ends at renewal"; else -> "Canceled" }, fontSize = 11.sp, color = theme.muted)
                    }
                    Text(s.price, fontSize = 12.sp, color = theme.muted)
                }
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text("AI models", fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
            when {
                d?.failed?.contains("ai") == true -> Text("Couldn't load AI models.", fontSize = 12.sp, color = theme.muted)
                d != null && d.aiModels.isEmpty() -> Text("None", fontSize = 12.sp, color = theme.muted)
                d != null -> for (m in d.aiModels) Row { Text(m.name, Modifier.weight(1f), fontSize = 13.sp); Text(if (m.granted) "Shared with you" else m.provider, fontSize = 11.sp, color = theme.muted) }
            }
        }
    }
}

// MARK: Add an account or a server

enum class AddNetwork(val title: String) { RELLM("Rellm"), MASTODON("Mastodon"), BLUESKY("Bluesky") }

/** The "Add Account/Server" form's fields, kept by the panel so a tapped server chip can fill them. */
data class AddFormState(
    val open: Boolean = false, val network: AddNetwork = AddNetwork.RELLM, val server: String = "", val username: String = "", val password: String = "",
    val instance: String = "", val handle: String = "", val appPassword: String = "",
    /** How a Rellm server is signed in to: its password, or a code texted/emailed to a verified contact (see `ContactAuth`). */
    val method: org.rellm.core.accounts.ContactLoginMethod = org.rellm.core.accounts.ContactLoginMethod.PASSWORD,
    val contact: String = "", val consent: Boolean = false, val code: String = "",
)

/**
 * The form the web app's panel has under its accounts: a button that opens it, then Rellm / Mastodon / Bluesky tabs with a back arrow.
 * Rellm: the Server field first (with a clear button); a server the app doesn't know yet offers "Add Server", one it knows opens
 * "Sign in from <server>" and -- for the app's own server only ([org.rellm.core.accounts.PasswordSignIn]) -- the Username and Password
 * fields and the Log In / Create Account buttons, tinted with that server's own colors.
 */
@Composable
private fun AddAccountOrServer(
    controller: AccountsController, state: AddFormState, setState: (AddFormState) -> Unit, servers: List<String>, look: ServerLook, hasAccounts: Boolean, openUrl: (String) -> Unit,
) {
    val scope = rememberCoroutineScope()
    val model = LocalModel.current
    fun normalized(text: String) = org.rellm.core.ServerEndpoint(text)?.host ?: text.trim().lowercase()
    // "Create Account" was tapped: the server's terms are up, and only accepting them makes the account.
    var pendingSignUp by remember { mutableStateOf<PendingSignUp?>(null) }
    val latestState by androidx.compose.runtime.rememberUpdatedState(state)
    val known = normalized(state.server) in servers
    val showsAddServer = !known && state.server.isNotBlank()
    val autofillManager = LocalAutofillManager.current
    pendingSignUp?.let { pending ->
        TermsDialog(
            title = pending.terms.serverName, subtitle = "Create ${pending.username} on ${pending.host}",
            sections = pending.terms.sections, host = pending.host, look = look,
            cancelTitle = "Cancel", onCancel = { pendingSignUp = null },
        ) {
            pendingSignUp = null
            scope.launch {
                if (controller.signIn(pending.host, pending.username, pending.password, create = true, accepting = pending.terms)) {
                    if (pending.fillable) autofillManager?.commit()
                    setState(latestState.copy(password = "", username = "", open = false))
                }
            }
        }
    }
    Column(Modifier.animateContentSize(tween(220))) {
        if (!state.open) {
            ThemedButton("Add Account/Server…", look, Modifier.fillMaxWidth()) { setState(state.copy(open = true)) }
        } else {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                if (hasAccounts) ThemedButton("←", look, filled = false, enabled = !controller.busy) { setState(state.copy(open = false)) }
                for (n in AddNetwork.entries) ThemedButton(n.title, look, Modifier.weight(1f), filled = state.network == n) { setState(state.copy(network = n)) }
            }
            Box(Modifier.padding(top = 10.dp)) {
                AnimatedContent(
                    state.network, label = "add-form",
                    transitionSpec = {
                        val dir = if (targetState.ordinal > initialState.ordinal) 1 else -1
                        (slideInHorizontally(tween(220)) { it * dir } + fadeIn()) togetherWith (slideOutHorizontally(tween(220)) { -it * dir } + fadeOut())
                    },
                ) { network ->
                    when (network) {
                        AddNetwork.RELLM -> Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            ClearableField("Server", state.server, { setState(state.copy(server = it, password = if (normalized(it) == normalized(state.server)) state.password else "")) }, KeyboardType.Uri, !controller.busy, ImeAction.Go) { scope.launch { if (controller.addServer(state.server)) setState(state.copy(server = normalized(state.server))) } }
                            if (showsAddServer) ThemedButton(if (controller.busy) "Checking…" else "Add Server", look, Modifier.fillMaxWidth(), nav = true, enabled = !controller.busy) {
                                scope.launch { if (controller.addServer(state.server)) setState(state.copy(server = normalized(state.server))) }
                            }
                            val server = normalized(state.server)
                            LaunchedEffect(server, known) { if (known) controller.discoverLoginMethods(server) }
                            val methods = controller.loginMethods[server] ?: listOf(org.rellm.core.accounts.ContactLoginMethod.PASSWORD)
                            val method = if (state.method in methods) state.method else org.rellm.core.accounts.ContactLoginMethod.PASSWORD
                            // A password or code is typed here only for the app's own server (or with the Debug switch on).
                            val offersPassword = known && org.rellm.core.accounts.PasswordSignIn.isOffered(server, model.endpoint.host, model.prefs.passwordSignInOnOtherHosts)
                            if (offersPassword && methods.size > 1) Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                for (m in methods) ThemedButton(m.label, look, Modifier.weight(1f), filled = method == m, enabled = !controller.busy) {
                                    controller.clearChallenge()
                                    setState(state.copy(method = m, code = ""))
                                }
                            }
                            if (known) BrowserSignInButtons(controller, server, look)
                            if (offersPassword && method != org.rellm.core.accounts.ContactLoginMethod.PASSWORD) CodeSignIn(controller, state, setState, method, server, look)
                            else if (offersPassword) {
                                val autofill = LocalAutofillManager.current
                                // The password manager sees only the app's associated sites, never the Server field: so a field is offered for filling only
                                // while the typed server is one of them (and the password is dropped when the server changes, above).
                                val fillable = server in org.rellm.app.BuildConfig.LOGIN_HOSTS.split(',')
                                OutlinedTextField(state.username, { setState(state.copy(username = it)) }, label = { Text("Username") }, singleLine = true, modifier = Modifier.fillMaxWidth().semantics { if (fillable) contentType = ContentType.Username }, keyboardOptions = KeyboardOptions(capitalization = androidx.compose.ui.text.input.KeyboardCapitalization.None, autoCorrectEnabled = false))
                                OutlinedTextField(state.password, { setState(state.copy(password = it)) }, label = { Text("Password") }, singleLine = true, visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password), modifier = Modifier.fillMaxWidth().semantics { if (fillable) contentType = ContentType.Password })
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    val ready = state.username.isNotEmpty() && state.password.isNotEmpty() && !controller.busy
                                    for (create in listOf(false, true)) ThemedButton(if (create) "Create Account" else "Log In", look, Modifier.weight(1f), filled = !create, enabled = ready) {
                                        scope.launch {
                                            val host = normalized(state.server)
                                            if (create) {
                                                val terms = controller.signUpTerms(host) ?: return@launch
                                                // Nothing comes up over a form that was changed while the server answered.
                                                val now = latestState
                                                if (normalized(now.server) != host || now.username != state.username || now.password != state.password) return@launch
                                                pendingSignUp = PendingSignUp(host, state.username, state.password, fillable, terms)
                                            } else if (controller.signIn(host, state.username, state.password, create = false)) {
                                                // Tells the password manager the form was submitted, so it offers to save (or update) the login for this host.
                                                if (fillable) autofill?.commit()
                                                setState(state.copy(password = "", username = "", open = false))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        AddNetwork.MASTODON -> Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            ClearableField("Server (e.g. mastodon.social)", state.instance, { setState(state.copy(instance = it)) }, KeyboardType.Uri, !controller.busy)
                            Text("Connect signs you in on your server's own page; the app never sees your password. Add Server only reads its public posts.", fontSize = 12.sp, color = LocalAppTheme.current.muted)
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                val ready = state.instance.isNotBlank() && !controller.busy
                                ThemedButton("Add Server", look, Modifier.weight(1f), nav = true, enabled = ready) { scope.launch { if (controller.browseMastodon(state.instance)) setState(state.copy(instance = "")) } }
                                ThemedButton("Connect", look, Modifier.weight(1f), enabled = ready) { scope.launch { controller.beginMastodon(state.instance, openUrl) } }
                            }
                        }
                        AddNetwork.BLUESKY -> Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            ClearableField("Handle (e.g. you.bsky.social)", state.handle, { setState(state.copy(handle = it)) }, KeyboardType.Email, !controller.busy)
                            OutlinedTextField(state.appPassword, { setState(state.copy(appPassword = it)) }, label = { Text("App Password") }, singleLine = true, visualTransformation = PasswordVisualTransformation(), modifier = Modifier.fillMaxWidth())
                            Text("Use an App Password, not your account password.", fontSize = 12.sp, color = LocalAppTheme.current.muted)
                            TextButton({ openUrl("https://bsky.app/settings/app-passwords") }) { Text("Create an App Password", fontSize = 12.sp) }
                            ThemedButton("Connect", look, Modifier.fillMaxWidth(), enabled = state.handle.isNotEmpty() && state.appPassword.isNotEmpty() && !controller.busy) {
                                scope.launch { if (controller.connectBluesky(state.handle, state.appPassword)) setState(state.copy(handle = "", appPassword = "", open = false)) }
                            }
                        }
                    }
                }
            }
        }
    }
}

/** A sign-up waiting on the reader's acceptance of the server's terms. */
private class PendingSignUp(val host: String, val username: String, val password: String, val fillable: Boolean, val terms: SignUpTerms)

/**
 * The server's description, privacy policy and media policy, to be read to the end before "Accept and Continue" creates the account
 * (the web app's `createAccountConfirmationModal`).
 */
@Composable
private fun TermsDialog(
    title: String, subtitle: String, sections: List<SignUpTerms.Section>, host: String, look: ServerLook,
    cancelTitle: String, onCancel: () -> Unit, dismissible: Boolean = true,
    error: String? = null, busy: Boolean = false, onAccept: () -> Unit,
) {
    val theme = LocalAppTheme.current
    val nav = LocalNav.current
    // Links in the terms open in the browser, not on a page hidden under this dialog.
    val actions = remember(nav) { RichActions(openLink = { nav.externalLink = it }, openProfile = {}, openHashtag = {}) }
    val scroll = rememberScrollState()
    var reachedEnd by remember(sections) { mutableStateOf(false) }
    // Before the text is measured there is "more to scroll" (`maxValue` is unknown), so this can't pass early; text that fits passes at once.
    LaunchedEffect(scroll.canScrollForward, scroll.maxValue) { if (scroll.maxValue != Int.MAX_VALUE && !scroll.canScrollForward) reachedEnd = true }
    androidx.compose.ui.window.Dialog(
        onDismissRequest = onCancel,
        properties = androidx.compose.ui.window.DialogProperties(dismissOnBackPress = dismissible, dismissOnClickOutside = dismissible),
    ) {
        Surface(shape = RoundedCornerShape(22.dp), color = theme.background, contentColor = theme.text) {
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Column {
                    Text(title, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                    Text(subtitle, fontSize = 12.sp, color = theme.muted)
                }
                HorizontalDivider()
                Column(Modifier.weight(1f, fill = false).verticalScroll(scroll), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    for (section in sections) Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        if (section.title.isNotEmpty()) Text(section.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                        // Images become their alt text: reading a server's terms fetches nothing from a host it chose.
                        RichText(MarkdownParser(org.rellm.core.ServerEndpoint(host)?.origin ?: "").parse(section.markdown).withoutImages(), actions)
                    }
                }
                HorizontalDivider()
                if (error != null) Text(error, color = MaterialTheme.colorScheme.error, fontSize = 13.sp)
                if (!reachedEnd) Text("Scroll to the end to continue.", fontSize = 12.sp, color = theme.muted)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    ThemedButton(cancelTitle, look, Modifier.weight(1f), filled = false, enabled = !busy, onClick = onCancel)
                    ThemedButton("Accept and Continue", look, Modifier.weight(1.6f), enabled = reachedEnd && !busy, onClick = onAccept)
                }
            }
        }
    }
}

/**
 * The policies a signed-in account has yet to accept, asked for whenever the app comes to the front and when the accounts
 * change. It can't be dismissed: the reader accepts, or turns the account off (it stays signed in, and is asked again when
 * switched back on).
 */
@Composable
fun PolicyPrompt(model: AppModel) {
    val book by model.accounts.bookFlow.collectAsState()
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    val scope = rememberCoroutineScope()
    var update by remember { mutableStateOf<PolicyUpdate?>(null) }
    // Bumped to ask again after an answer.
    var round by remember { androidx.compose.runtime.mutableIntStateOf(0) }
    val mainBranding by model.branding.collectAsState()
    val brandings by model.otherBrandings.collectAsState()
    // Why the last "Accept and Continue" didn't go through, and whether one is being sent.
    var error by remember { mutableStateOf<String?>(null) }
    var accepting by remember { mutableStateOf(false) }
    val sessions = book.rellm.map { listOf(it.id, it.refreshToken, it.enabled, it.needsPassword) }
    LaunchedEffect(sessions, round) {
        if (model.demo) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(androidx.lifecycle.Lifecycle.State.STARTED) {
            val shown = update
            val stillDue = shown != null && model.accounts.book.rellm.any { it.id == shown.accountId && it.enabled && !it.needsPassword }
            if (!stillDue) {
                error = null
                update = model.accounts.pendingPolicyUpdate()
            }
        }
    }
    val pending = update ?: return
    val dark = isDark()
    val branding = if (pending.host == model.endpoint.host) mainBranding else brandings[pending.host] ?: ServerBranding.FALLBACK
    // (Keyed: a changed policy starts again from its top.)
    androidx.compose.runtime.key(pending) {
        TermsDialog(
            title = pending.serverName, subtitle = "The policies changed. Accept them to keep using @${pending.username}.",
            sections = pending.sections, host = pending.host, look = ServerLook.of(branding, pending.host, dark, null),
            cancelTitle = "Turn Off Account", dismissible = false, error = error, busy = accepting,
            onCancel = {
                // Not while an acceptance is on its way: the server may still record it.
                if (!accepting) {
                    update = null
                    error = null
                    model.accounts.setEnabled(false, pending.accountId)
                    round++
                }
            },
        ) {
            if (!accepting) {
                accepting = true
                error = null
                // The prompt stays up until the server has the acceptance.
                scope.launch {
                    try {
                        model.accounts.acceptPolicies(pending)
                        // Only the prompt this answer was given on: another account's may have taken its place.
                        if (update == pending) update = null
                    } catch (e: kotlinx.coroutines.CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        // Changed again while it was on screen: put the new text up.
                        var fresh: PolicyUpdate? = null
                        var nothingLeft = false
                        if ((e as? RpcException)?.serverMessage == "policy_changed") {
                            try {
                                fresh = model.accounts.policyUpdate(pending.accountId)
                                nothingLeft = fresh == null // the policy was removed
                            } catch (again: kotlinx.coroutines.CancellationException) {
                                throw again
                            } catch (_: Exception) {
                            }
                        }
                        // (The prompt may have gone meanwhile: the account was switched off or removed.)
                        if (update == pending) {
                            if (fresh != null || nothingLeft) update = fresh
                            else error = "Couldn't save your answer. Check your connection and try again."
                        }
                    } finally {
                        accepting = false
                    }
                    // (A session found to be over while asking takes the prompt down.)
                    round++
                }
            }
        }
    }
}

/**
 * "Sign in from <server>…" (the web app's button of that name): signs in on the server's own page, in the reader's browser, so the password is
 * typed at the real address and never into the app -- and, with the "Sign in Via Webview" debug option on, a second, warned-against button does it
 * inside the app (the Accounts panel's web tab).
 */
@Composable
private fun BrowserSignInButtons(controller: AccountsController, server: String, look: ServerLook) {
    val nav = LocalNav.current
    val model = LocalModel.current
    val scope = rememberCoroutineScope()
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        // Not for the app's own server: the browser keeps a tap on the return link (same host as the page) in the browser instead of opening
        // the app, and the form above already gets this host's saved login from the password manager.
        if (!server.equals(model.endpoint.host, ignoreCase = true)) {
            ThemedButton("Sign in from $server…", look, Modifier.fillMaxWidth(), nav = true, enabled = !controller.busy) {
                scope.launch { controller.beginBrowserSignIn(server) { nav.browserLink = it } }
            }
            Text("Opens $server's own sign-in page in your browser, where your password manager knows it, then brings you back here. The app never sees your password.", fontSize = 12.sp, color = LocalAppTheme.current.muted)
        }
        // (Nor the web view for the app's own server: with no return link it could never finish -- see the note above.)
        if (model.prefs.signInViaWebView && !server.equals(model.endpoint.host, ignoreCase = true)) {
            OutlinedButton(
                { scope.launch { controller.beginWebSignIn(server) } }, Modifier.fillMaxWidth(), enabled = !controller.busy,
                colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.error),
            ) { Text("Sign in Via Webview") }
        }
    }
}

/** What the web sign-in tab says, in the warning color: typing a password into a view the app itself draws is the one thing this tab asks of the reader. */
private const val WEBVIEW_WARNING = "Entering important passwords in WebViews is always a bad idea, in any app."

/**
 * The web tab (only while a "Sign in Via Webview" sign-in is under way): the server's own sign-in page in a `WebView` inside the panel. It loads that
 * server's pages only, and the page's last link -- `https://<this app's host>/auth/app/<payload>` -- is caught here and finishes the sign-in. Its profile
 * (cookies, storage) is deleted when the tab goes away.
 */
@Composable
private fun WebSignInTab() {
    val model = LocalModel.current
    val theme = LocalAppTheme.current
    val request by model.webSignIn.collectAsState()
    val controller = remember { AccountsController(model) }
    val scope = rememberCoroutineScope()
    val current = request ?: return
    val serverAuthority = remember(current.server) { org.rellm.core.ServerEndpoint(current.server)?.host.orEmpty() }
    val returnHost = model.endpoint.host
    fun close() { model.accounts.cancelBrowserSignIn(); model.webSignIn.value = null }
    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(WEBVIEW_WARNING, color = MaterialTheme.colorScheme.error, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(current.server, Modifier.weight(1f), fontSize = 13.sp, color = theme.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            TextButton({ close() }) { Text("Cancel") }
        }
        controller.message?.let { Text(it, color = MaterialTheme.colorScheme.error, fontSize = 13.sp) }
        androidx.compose.runtime.key(current.url) {
            androidx.compose.ui.viewinterop.AndroidView(
                modifier = Modifier.fillMaxWidth().height(420.dp),
                factory = { context ->
                    android.webkit.WebView(context).apply {
                        // A profile of its own, thrown away with the tab: the cookies, local storage and caches the sign-in page writes (including a browser
                        // session, if "Also sign in here" is on) live only there, apart from every other `WebView` in the app and from the next sign-in.
                        tag = isolateInDisposableProfile(this)
                        settings.javaScriptEnabled = true
                        settings.domStorageEnabled = true
                        settings.allowFileAccess = false
                        settings.allowContentAccess = false
                        settings.setSupportMultipleWindows(false)
                        webViewClient = object : android.webkit.WebViewClient() {
                            override fun shouldOverrideUrlLoading(view: android.webkit.WebView, request: android.webkit.WebResourceRequest): Boolean {
                                val url = request.url.toString()
                                org.rellm.core.accounts.BrowserSignInLink.payload(url, returnHost)?.let { payload ->
                                    scope.launch { if (controller.finishBrowserSignIn(payload)) model.webSignIn.value = null }
                                    return true
                                }
                                // Only the server's own pages: nothing else is ever loaded in a view that has a password typed into it.
                                val own = request.url.scheme == "https" && request.url.authority?.lowercase() == serverAuthority
                                return !own
                            }
                        }
                        loadUrl(current.url)
                    }
                },
                onRelease = { forgetWebSignIn(it, current.url) },
            )
        }
    }
}

/**
 * Puts a sign-in `WebView` in a profile of its own (WebView 110+, `MULTI_PROFILE`) and returns the profile's name, or null where the system has none.
 * The name is unique per view, so a new sign-in never meets (or races the removal of) an earlier one's data.
 */
private fun isolateInDisposableProfile(view: android.webkit.WebView): String? {
    if (!androidx.webkit.WebViewFeature.isFeatureSupported(androidx.webkit.WebViewFeature.MULTI_PROFILE)) return null
    val name = "web-sign-in-" + java.util.UUID.randomUUID().toString().replace("-", "")
    return runCatching {
        androidx.webkit.ProfileStore.getInstance().getOrCreateProfile(name)
        androidx.webkit.WebViewCompat.setProfile(view, name)
        name
    }.getOrNull()
}

/**
 * Tears a sign-in `WebView` down and forgets what its page stored. With a disposable profile (see above) the whole profile is deleted -- every cookie
 * whatever its path or domain, local storage, caches -- and nothing else in the app is touched. Where the system has no profiles (an old WebView) the
 * page is first asked to empty its own `localStorage`/`sessionStorage` (it can only reach its own origin's), and the cookies the page's address can see
 * are expired by name on the host and its `Domain=` forms; that fallback shares the app's cookie manager and so cannot reach a cookie scoped to another
 * path or to a parent domain.
 */
private fun forgetWebSignIn(view: android.webkit.WebView, url: String) {
    val profile = view.tag as? String
    if (profile != null) {
        view.destroy()
        val store = androidx.webkit.ProfileStore.getInstance()
        // Emptied first, in case the system refuses to delete a profile that is still winding down.
        runCatching { store.getProfile(profile)?.let { it.cookieManager.removeAllCookies(null); it.webStorage.deleteAllData() } }
        runCatching { store.deleteProfile(profile) }
        return
    }
    val finish = {
        view.destroy()
        forgetWebSignInCookies(url)
    }
    runCatching { view.evaluateJavascript("try{localStorage.clear();sessionStorage.clear()}catch(e){}") { finish() } }.onFailure { finish() }
}

private fun forgetWebSignInCookies(url: String) {
    val uri = android.net.Uri.parse(url)
    val host = uri.host ?: return
    val cookies = android.webkit.CookieManager.getInstance()
    val origin = "https://${uri.authority ?: host}"
    val names = cookies.getCookie(origin)?.split(';')?.map { it.substringBefore('=').trim() }?.filter { it.isNotEmpty() }.orEmpty()
    for (name in names) {
        for (domain in listOf("", "; Domain=$host", "; Domain=.$host")) {
            cookies.setCookie(origin, "$name=; Max-Age=0; Path=/$domain")
        }
    }
    cookies.flush()
}

/** A text field with a clear button (the web app's `fieldClearButton`). */
@Composable
private fun ClearableField(label: String, value: String, onChange: (String) -> Unit, keyboard: KeyboardType, enabled: Boolean, ime: ImeAction = ImeAction.Default, onGo: () -> Unit = {}) {
    OutlinedTextField(
        value, onChange, Modifier.fillMaxWidth(), enabled = enabled, label = { Text(label) }, singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = keyboard, capitalization = androidx.compose.ui.text.input.KeyboardCapitalization.None, autoCorrectEnabled = false, imeAction = ime),
        keyboardActions = KeyboardActions(onGo = { onGo() }),
        trailingIcon = { if (value.isNotEmpty()) IconButton({ onChange("") }) { Icon(Icons.Filled.Close, "Clear") } },
    )
}

/** The form's buttons, in a server's colors: primary with its contrasting text (or, `nav`, the navigation color), or an outline of the primary color when not `filled`. */
@Composable
private fun ThemedButton(text: String, look: ServerLook, modifier: Modifier = Modifier, filled: Boolean = true, nav: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) {
    val fill = if (nav) look.nav else look.primary
    val on = if (nav) look.onNav else look.onPrimary
    Button(
        onClick, modifier, enabled = enabled, shape = RoundedCornerShape(9.dp),
        colors = ButtonDefaults.buttonColors(containerColor = if (filled) fill else Color.Transparent, contentColor = if (filled) on else fill, disabledContainerColor = if (filled) fill.copy(alpha = 0.45f) else Color.Transparent, disabledContentColor = (if (filled) on else fill).copy(alpha = 0.45f)),
        border = if (filled) null else BorderStroke(1.5.dp, fill.copy(alpha = if (enabled) 1f else 0.45f)),
    ) { Text(text, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 1) }
}

// MARK: Settings and Debug

/** Settings: the feed Posts starts on, and which networks' links embed. */
@Composable
private fun SettingsTab() {
    val model = LocalModel.current
    val prefs = model.prefs
    val branding by model.branding.collectAsState()
    val theme = LocalAppTheme.current
    var menu by remember { mutableStateOf(false) }
    val current = prefs.defaultFeed ?: branding.defaultFeedMode
    androidx.compose.foundation.lazy.LazyColumn(contentPadding = androidx.compose.foundation.layout.PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
        item { NotificationsSetting() }
        item {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("Browser", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                ToggleRow("In-App Browser", prefs.inAppBrowser) { on -> prefs.chooseInAppBrowser(on); if (!on) model.browser.unload() }
                Text("Links open in a browser inside the app, one swipe past the last tab.", fontSize = 12.sp, color = theme.muted)
                ToggleRow("In-App Browser History of Closed Tabs", prefs.keepsClosedTabHistory) { on -> prefs.chooseKeepsClosedTabHistory(on); if (!on) model.browser.forgetClosedHistory() }
                Text("Adds a History button listing the pages open and closed tabs have been to. Off, a tab's history goes when it is closed.", fontSize = 12.sp, color = theme.muted)
            }
        }
        item {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("Default Posts Feed", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                Box {
                    OutlinedButton({ menu = true }) { Text(current.postsTitle); Icon(Icons.Filled.ExpandMore, null) }
                    DropdownMenu(menu, { menu = false }) { for (m in org.rellm.core.FeedMode.entries) DropdownMenuItem({ Text(m.postsTitle) }, { prefs.chooseDefaultFeed(m); menu = false }) }
                }
                Text("Which feed Posts and Home start on. Until you choose, it follows ${branding.shortDisplayName("the server")}.", fontSize = 12.sp, color = theme.muted)
                if (prefs.defaultFeed != null) TextButton({ prefs.chooseDefaultFeed(null) }) { Text("Use the server's choice", fontSize = 12.sp) }
            }
        }
        item {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("Embeds", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                Text("Links to posts on these networks show the post itself under the text. Off, they stay plain links.", fontSize = 12.sp, color = theme.muted)
                for (n in org.rellm.core.content.EmbedNetwork.entries) ToggleRow("Embed ${n.title} Links", n !in prefs.disabledEmbeds) { prefs.setEmbedEnabled(n, it) }
            }
        }
        item {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("Events", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                ToggleRow("Open Events as a calendar", prefs.prefersCalendar) { prefs.choosePrefersCalendar(it) }
            }
        }
    }
}

/** Debug (admins): what feeds leave out by default (lasts until the app closes), and "Demo Accounts" (kept on the device, applies at the next start). */
@Composable
private fun DebugTab() {
    val model = LocalModel.current
    val prefs = model.prefs
    val theme = LocalAppTheme.current
    androidx.compose.foundation.lazy.LazyColumn(contentPadding = androidx.compose.foundation.layout.PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        item {
            ToggleRow("Demo Accounts", prefs.demoAccounts) { prefs.chooseDemoAccounts(it) }
            val what = "Replaces your accounts with made-up ones (a Rellm account on this server and another, a Mastodon one and a Bluesky one) so the Accounts panel can be shown or photographed. Nothing is sent to any server for them, your real accounts are not read, changed or signed out, and the panel is labeled \"Demo accounts\" while they are in use. Takes effect the next time the app starts: close it from the recent apps and open it again. Kept on this device."
            val now = when {
                model.demo && prefs.demoAccounts -> "Using the made-up accounts now. "
                model.demo -> "Still using the made-up accounts until the app is restarted. "
                prefs.demoAccounts -> "Off for now: your own accounts are in use until the app is restarted. "
                else -> ""
            }
            Text(now + what, fontSize = 12.sp, color = theme.muted)
        }
        item {
            ToggleRow("Show Posts linked to Custom Tabs", prefs.showFeaturedPosts) { prefs.showFeaturedPosts = it }
            Text("A post a server features in its own tabs, on Home or pinned is left out of that server's feeds, since it has a page of its own. Shown, it appears among the rest.", fontSize = 12.sp, color = theme.muted)
        }
        item {
            ToggleRow("Sign in Via Webview", prefs.signInViaWebView) { prefs.chooseSignInViaWebView(it) }
            Text("Adds a \"Sign in Via Webview\" button under \"Sign in from <server>…\" that signs in on the server's own page inside the app, in a web tab of this panel. Off by default and kept on this device.", fontSize = 12.sp, color = theme.muted)
            Text(WEBVIEW_WARNING, fontSize = 12.sp, color = MaterialTheme.colorScheme.error, fontWeight = FontWeight.SemiBold)
        }
        item {
            ToggleRow("Sign into other hosts with username/password", prefs.passwordSignInOnOtherHosts) { prefs.passwordSignInOnOtherHosts = it }
            Text("Off by default, and until the app closes. Other servers are signed in to through their own page (\"Sign in from <server>…\"); on, the add-account form also takes a password or code for them.", fontSize = 12.sp, color = theme.muted)
        }
        item {
            ToggleRow("Show Mastodon/Bluesky posts with sensitive media", prefs.showSensitiveMedia) { prefs.showSensitiveMedia = it }
            Text("Posts Mastodon flags \"sensitive\", or Bluesky puts any content label on, are hidden from feeds by default. Shown, they carry a warning over their media.", fontSize = 12.sp, color = theme.muted)
        }
    }
}


/** The text-message / email half of the Rellm sign-in form: phone or address and the consent box, then the code that was sent (with its expiry and a Resend countdown). */
@Composable
private fun CodeSignIn(controller: AccountsController, state: AddFormState, setState: (AddFormState) -> Unit, method: org.rellm.core.accounts.ContactLoginMethod, server: String, look: ServerLook) {
    val scope = rememberCoroutineScope()
    val muted = LocalAppTheme.current.muted
    val contact = org.rellm.core.accounts.ContactAuth.contact(method, state.contact)
    val challenge = contact?.let { controller.challengeFor(server, it) }
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedEffect(challenge) { while (challenge != null) { now = System.currentTimeMillis(); kotlinx.coroutines.delay(1000) } }
    if (contact == null) return
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (challenge == null) {
            val sms = method == org.rellm.core.accounts.ContactLoginMethod.SMS
            OutlinedTextField(
                state.contact, { setState(state.copy(contact = it)) }, label = { Text(if (sms) "Phone number (+1 919 555 1234)" else "Email address") }, singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = if (sms) KeyboardType.Phone else KeyboardType.Email, autoCorrectEnabled = false), modifier = Modifier.fillMaxWidth(),
            )
            Row(verticalAlignment = Alignment.CenterVertically) {
                androidx.compose.material3.Checkbox(state.consent, { setState(state.copy(consent = it)) })
                Text(org.rellm.core.accounts.ContactAuth.consentText(method), fontSize = 12.sp, color = muted)
            }
            ThemedButton(if (controller.busy) "Sending…" else "Send Code", look, Modifier.fillMaxWidth(),
                enabled = org.rellm.core.accounts.ContactAuth.canSendCode(method, state.contact, state.consent) && !controller.busy) {
                // (A code typed for another server or contact never carries over to the new one.)
                setState(state.copy(code = ""))
                scope.launch { controller.codeSignIn(server, contact, null, state.consent) }
            }
        } else {
            Text("We sent a code to ${org.rellm.core.accounts.ContactAuth.sentToLabel(challenge.sentTo)}.", fontSize = 13.sp)
            OutlinedTextField(
                state.code, { setState(state.copy(code = org.rellm.core.accounts.ContactAuth.sanitizeCode(it))) }, label = { Text("6-digit code") }, singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword), modifier = Modifier.fillMaxWidth(),
            )
            org.rellm.core.accounts.ContactAuth.expiryNote(challenge, now)?.let { Text(it, fontSize = 12.sp, color = muted) }
            ThemedButton(if (controller.busy) "Signing in…" else "Sign In", look, Modifier.fillMaxWidth(),
                enabled = org.rellm.core.accounts.ContactAuth.codeIsComplete(state.code) && !controller.busy) {
                scope.launch { if (controller.codeSignIn(server, contact, state.code, state.consent)) setState(state.copy(code = "", contact = "", consent = false, open = false)) }
            }
            val wait = org.rellm.core.accounts.ContactAuth.resendSecondsLeft(challenge, now)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                ThemedButton(if (wait > 0) "Resend in ${org.rellm.core.accounts.ContactAuth.formatCountdown(wait)}" else "Resend Code", look, Modifier.weight(1f), filled = false, enabled = wait == 0 && !controller.busy) {
                    setState(state.copy(code = ""))
                    scope.launch { controller.codeSignIn(server, contact, null, state.consent) }
                }
                ThemedButton("Back", look, Modifier.weight(1f), filled = false, enabled = !controller.busy) { controller.clearChallenge(); setState(state.copy(code = "")) }
            }
        }
    }
}
