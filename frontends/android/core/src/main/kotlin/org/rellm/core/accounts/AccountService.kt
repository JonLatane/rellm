package org.rellm.core.accounts

import com.google.protobuf.Timestamp
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.rellm.core.RellmRpc
import org.rellm.core.RpcException
import org.rellm.core.ServerEndpoint
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import org.rellm.core.federation.BlueskyApi
import org.rellm.core.federation.BlueskyException
import org.rellm.core.federation.MastodonAdapter
import org.rellm.core.federation.MastodonApi
import org.rellm.core.federation.MastodonException
import org.rellm.core.federation.Pkce
import org.rellm.core.federation.get
import org.rellm.core.federation.text
import rellm.Authentication
import rellm.Messages
import rellm.Users

enum class AccountError { UNKNOWN_ACCOUNT, VERIFICATION_REQUIRED, NOT_SIGNED_IN, SESSION_ENDED, NO_PENDING_SIGN_IN, SIGN_IN_REFUSED, STORAGE_FAILED }

class AccountException(val error: AccountError) : Exception(error.name)

/** An OAuth sign-in in progress: what [AccountService.finishMastodon] needs once the browser comes back. */
@kotlinx.serialization.Serializable
data class MastodonAuthRequest(
    val instance: String, val clientId: String, val clientSecret: String?, val verifier: String, val state: String,
    val redirectUri: String, val authorizeUrl: String,
)

/**
 * Owns the account book and every token in it. Rellm: a refresh token (stored) mints short-lived access tokens, refreshed a minute
 * before they expire, once per account at a time; a renewed refresh token the server returns is stored; only `AccessToken` failing
 * `not_authorized` marks the account as needing a password -- network errors never sign you out. Mastodon: OAuth + PKCE. Bluesky:
 * handle + App Password, `refreshSession` rotates the refresh token.
 */
class AccountService(
    private val store: SecretStore,
    val rpc: RellmRpc = RellmRpc(),
    val mastodonApi: MastodonApi = MastodonApi(),
    val blueskyApi: BlueskyApi = BlueskyApi(),
    internal val deviceName: String? = null,
    private val now: () -> Long = System::currentTimeMillis,
    /** Where a Mastodon sign-in waits while the browser is away, so it survives the app's process being ended meanwhile (kept encrypted by the app). */
    private val pendingStore: SecretStore? = null,
    /** The same for a sign-in through the server's own web page ([beginBrowserSignIn]): the one-time private key waits here while the browser is away. */
    private val browserPendingStore: SecretStore? = null,
    /**
     * Demo mode ([DemoAccounts], the Play Store images job): the accounts are made-up and hold no real credentials, so nothing is ever sent for
     * them -- every token request reads as "no session" -- and nothing marks them signed out.
     */
    val isDemo: Boolean = false,
) {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val _book = MutableStateFlow(AccountBook())

    /** The account book, live. */
    val bookFlow: StateFlow<AccountBook> = _book.asStateFlow()
    val book: AccountBook get() = _book.value

    /** Secure storage couldn't be read or written: sign-ins won't last, and the app says so. */
    @Volatile var storageProblem = false
        private set
    private var writesBlocked = false
    /** One refresh at a time per account (and whether it runs with a sign-out's one-call approval): concurrent callers share it. */
    private val refreshes = HashMap<String, Pair<Boolean, CompletableDeferred<String>>>()
    private val lock = Mutex()
    /** What this launch has told each server about the push device (see `syncPush`). */
    internal val push = PushState()

    // Persistence

    /** Told of every new book, synchronously, as it is set (the app keeps `DestinationTrust` in step with it, before any call can need it). */
    var onChange: ((AccountBook) -> Unit)? = null

    fun load() {
        try {
            val text = store.read() ?: return
            _book.value = json.decodeFromString(AccountBook.serializer(), text).withOneAccountPerServer()
            onChange?.invoke(_book.value)
        } catch (e: Exception) {
            // Secure storage is unavailable, or the saved book is damaged. Keep going with an empty book, but never write over what
            // is stored (it may be readable again later), and let the app say sign-ins won't last.
            storageProblem = true
            writesBlocked = true
        }
    }

    private fun save() {
        if (writesBlocked) return
        try {
            store.write(json.encodeToString(AccountBook.serializer(), _book.value))
            storageProblem = false
        } catch (e: Exception) {
            // The in-memory book is still right and the next change retries.
            storageProblem = true
        }
    }

    fun update(change: (AccountBook) -> AccountBook) {
        synchronized(this) {
            _book.value = change(_book.value)
            onChange?.invoke(_book.value)
            save()
        }
    }

    // Rellm accounts

    suspend fun signIn(host: String, username: String, password: String): RellmAccount {
        val credentials = Authentication.UsernamePasswordLoginRequest.newBuilder().setUsername(username).setPassword(password)
        deviceName?.let { credentials.deviceName = it }
        val request = Authentication.LoginRequest.newBuilder().setUsernamePassword(credentials).build()
        val response = rpc.call("Login", request, endpoint(host), approving = true) { Authentication.RefreshTokenResponse.parseFrom(it) }
        return adopt(response, host)
    }

    suspend fun createAccount(host: String, username: String, password: String, accepting: SignUpTerms? = null): RellmAccount {
        val request = Authentication.CreateAccountRequest.newBuilder().setUsername(username).setPassword(password)
        deviceName?.let { request.deviceName = it }
        accepting?.privacyVersion?.let { request.acceptedPrivacyPolicyUpdatedAt = it }
        accepting?.mediaVersion?.let { request.acceptedMediaPolicyUpdatedAt = it }
        val response = rpc.call("CreateAccount", request.build(), endpoint(host), approving = true) { Authentication.RefreshTokenResponse.parseFrom(it) }
        return adopt(response, host)
    }

    internal fun adoptSignIn(response: Authentication.RefreshTokenResponse, host: String): RellmAccount = adopt(response, host)

    internal fun requireEndpoint(host: String): ServerEndpoint = endpoint(host)

    private fun adopt(response: Authentication.RefreshTokenResponse, host: String): RellmAccount {
        if (response.hasVerificationChallenge() || response.refreshToken.token.isEmpty()) throw AccountException(AccountError.VERIFICATION_REQUIRED)
        val user = response.user
        var account = RellmAccount(
            host = host, userId = user.id, username = user.username, displayName = user.realName.ifEmpty { null },
            avatarMediaId = if (user.hasAvatar()) user.avatar.id.ifEmpty { null } else null, refreshToken = response.refreshToken.token,
        )
        if (response.hasAccessToken()) {
            account = account.copy(accessToken = response.accessToken.token, accessTokenExpiresAt = response.accessToken.expiryMillis())
        }
        update { book ->
            val added = if (book.rellm.any { it.id == account.id }) {
                book.copy(rellm = book.rellm.map { if (it.id == account.id) account else it })
            } else {
                book.copy(rellm = book.rellm + account)
            }
            // Signing in switches the account on: its server with it (one a recommendation added switched off would otherwise read
            // nothing), and the server's other accounts off.
            added.withEnabled(true, account.id)
        }
        return account
    }

    /**
     * Renews every signed-in account's session that hasn't been for a day -- switched-off accounts too, which nothing else uses -- so none
     * expires while the app is still in use: a Rellm access token is asked for (the server renews a refresh token that is close to
     * expiring), a Bluesky session is refreshed, and so is a Mastodon account that was given a refresh token (the rest don't expire).
     * Best effort: an unreachable server is asked again next time.
     */
    suspend fun keepSessionsAlive() {
        if (isDemo) return
        val cutoff = now() - KEEP_ALIVE_MS
        coroutineScope {
            // (An access token's expiry is just after it was issued.)
            book.rellm.filter { !it.needsPassword && (it.accessTokenExpiresAt ?: 0) < cutoff }.forEach { launch { quietly { refresh(it.id) } } }
            book.mastodon.filter { !it.needsReauth && it.refreshToken != null && (it.refreshedAt ?: 0) < cutoff }
                .forEach { launch { quietly { refreshMastodon(it) } } }
            book.bluesky.filter { !it.needsReauth && (it.refreshedAt ?: 0) < cutoff }.forEach { launch { quietly { refreshBluesky(it) } } }
        }
    }

    private suspend fun quietly(body: suspend () -> Unit) {
        try {
            body()
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            // Asked again next time; a session that is over has been marked by the refresh itself.
        }
    }

    /** A valid access token for the account: the stored one while it has a minute left, else a fresh one. */
    /** [approving]: the reader's own sign-out, which may reach the account's server whatever its approval (`DestinationPolicy`), for this call only. */
    suspend fun accessToken(accountId: String, approving: Boolean = false): String {
        val account = book.rellm.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
        if (account.needsPassword || isDemo) throw AccountException(AccountError.SESSION_ENDED)
        val token = account.accessToken
        val expiry = account.accessTokenExpiresAt
        if (token != null && expiry != null && expiry - now() > REFRESH_MARGIN_MS) return token
        return refresh(accountId, approving)
    }

    /** The server turned a token down that this side still thought good: gets a fresh one now, for the next attempt. Best effort. */
    suspend fun refreshAfterRejection(accountId: String) {
        try { refresh(accountId) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) {}
    }

    internal suspend fun refreshedAccessToken(accountId: String, approving: Boolean = false): String = refresh(accountId, approving)

    private suspend fun refresh(accountId: String, approving: Boolean = false): String {
        if (isDemo) throw AccountException(AccountError.SESSION_ENDED)
        // In flight per *session*, not per account: a request of a newer sign-in never joins -- or inherits the failure or the credential of -- the
        // refresh of the session it replaced.
        val key = accountId + "\u0000" + (book.rellm.firstOrNull { it.id == accountId }?.refreshToken ?: "")
        val running: CompletableDeferred<String>
        val runningApproves: Boolean
        val mine: Boolean
        lock.withLock {
            val existing = refreshes[key]
            if (existing != null) {
                runningApproves = existing.first; running = existing.second; mine = false
            } else {
                runningApproves = approving; running = CompletableDeferred(); refreshes[key] = approving to running; mine = true
            }
        }
        if (!mine) {
            // A request that needs approval (a sign-out) joins an ordinary one, but if that one fails -- it may only have lacked the permission -- it
            // asks again itself, once the first has been cleared (a replacement somebody else already installed is joined by the retry). Anyone
            // whose refresh was abandoned by its owner (that caller went away) asks again too: the owner's cancellation isn't theirs.
            try {
                return running.await()
            } catch (e: RefreshAbandoned) {
                lock.withLock { if (refreshes[key]?.second === running) refreshes.remove(key) }
                return refresh(accountId, approving)
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e // this caller's own cancellation
            } catch (e: Exception) {
                if (!approving || runningApproves) throw e
                lock.withLock { if (refreshes[key]?.second === running) refreshes.remove(key) }
                return refresh(accountId, approving = true)
            }
        }
        try {
            val account = book.rellm.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
            val token = refreshNow(account, approving)
            running.complete(token)
            return token
        } catch (e: kotlinx.coroutines.CancellationException) {
            // Those waiting on it are still there: they don't inherit this caller's cancellation, they ask again.
            running.completeExceptionally(RefreshAbandoned())
            throw e
        } catch (e: Throwable) {
            running.completeExceptionally(e)
            throw e
        } finally {
            lock.withLock { if (refreshes[key]?.second === running) refreshes.remove(key) }
        }
    }

    private suspend fun refreshNow(account: RellmAccount, approving: Boolean): String {
        val request = Authentication.AccessTokenRequest.newBuilder().setRefreshToken(account.refreshToken)
        deviceName?.let { request.deviceName = it }
        try {
            val response = rpc.call("AccessToken", request.build(), endpoint(account.host), approving = approving) { Authentication.AccessTokenResponse.parseFrom(it) }
            update { book ->
                book.copy(
                    rellm = book.rellm.map {
                        // (Only the record this refresh was made for: a sign-in that replaced the session meanwhile has its own tokens, which an older
                        // session's answer must not overwrite.)
                        if (it.id != account.id || it.refreshToken != account.refreshToken) it else it.copy(
                            accessToken = response.accessToken.token, accessTokenExpiresAt = response.accessToken.expiryMillis(),
                            // A renewed refresh token (a sliding expiry) is returned only when there is one to store.
                            refreshToken = if (response.hasRefreshToken() && response.refreshToken.token.isNotEmpty()) response.refreshToken.token else it.refreshToken,
                        )
                    },
                )
            }
            return response.accessToken.token
        } catch (e: RpcException) {
            if (e.isSessionEnded) {
                update { book -> book.copy(rellm = book.rellm.map { if (it.id == account.id && it.refreshToken == account.refreshToken) it.copy(needsPassword = true, accessToken = null, accessTokenExpiresAt = null) else it }) }
                throw AccountException(AccountError.SESSION_ENDED)
            }
            throw e
        }
    }

    /**
     * Runs [body] with the account's access token; if the server says the token is no good, gets a fresh one and tries once more.
     * [approving]: the reader's own act on their own signed-in account (managing its devices), which may reach a paused private server for this call only.
     */
    suspend fun <T> perform(accountId: String, approving: Boolean = false, body: suspend (String) -> T): T {
        val token = accessToken(accountId, approving)
        return try {
            body(token)
        } catch (e: RpcException) {
            if (e.isInvalidAuthToken) body(refresh(accountId, approving)) else throw e
        }
    }

    suspend fun signOut(accountId: String) {
        val account = book.rellm.firstOrNull { it.id == accountId } ?: return
        push.beginTeardown(accountId)
        try {
            signOutBeginning(account)
        } finally {
            push.endTeardown(accountId)
            // A sign-in that replaced the session meanwhile had its push sync skipped while this sign-out was tearing the account down: ask again.
            if (book.rellm.any { it.id == accountId }) _pushResync.value += 1
        }
    }

    private val _pushResync = MutableStateFlow(0)
    /** Bumps when a sign-out ended and left a replacement session for the same account: push registrations must be synced again. */
    val pushResync: StateFlow<Int> = _pushResync.asStateFlow()

    private suspend fun signOutBeginning(account: RellmAccount) {
        val accountId = account.id
        // The reader's own deliberate sign-out reaches the account's server whatever its approval (a paused private one too), for this call only:
        // the session must end there, not just here. The ordinary route is tried first; only an attempt that never reached the server -- not one the
        // server answered -- is repeated with the one-call approval.
        if (!account.needsPassword) {
            // This device stops getting the account's pushes first, as thoroughly as the sign-out itself (the retry, the one-call approval, a fresh
            // token): a failure here is not worth refusing the sign-out, but the session ending below is what ultimately stops them.
            // (Including a token Firebase has since replaced that no sync has taken off yet.)
            for (token in push.tokensToRemove()) unregisterCall(token, accountId)
            for (approving in listOf(false, true)) {
                try {
                    suspend fun delete(token: String) =
                        rpc.callUnit("DeleteRefreshTokens", Authentication.DeleteRefreshTokensRequest.getDefaultInstance(), endpoint(account.host), token, approving)
                    try {
                        val token = accessToken(accountId, approving)
                        // A sign-in that replaced the account's session meanwhile has its own tokens, which this sign-out never revokes or forgets.
                        if (!stillThatSession(account)) return
                        delete(token)
                    } catch (e: RpcException) {
                        // The stored access token is no good (expired early, revoked): the session itself may still be live, so end it with a fresh one.
                        if (!e.isInvalidAuthToken) throw e
                        val token = refresh(accountId, approving)
                        if (!stillThatSession(account)) return
                        delete(token)
                    }
                    break
                } catch (e: kotlinx.coroutines.CancellationException) {
                    throw e
                } catch (e: RpcException) {
                    break // the server answered: asking again won't change it
                } catch (e: AccountException) {
                    break
                } catch (e: Exception) {
                    continue
                }
            }
        }
        // Only the record of the session that was ended: a sign-in that replaced it keeps its entry (and its registrations).
        if (!stillThatSession(account)) return
        update { it.copy(rellm = it.rellm.filter { a -> !(a.id == accountId && a.refreshToken == account.refreshToken) }) }
        push.noteForgotten(accountId)
    }

    private fun stillThatSession(account: RellmAccount) = book.rellm.any { it.id == account.id && it.refreshToken == account.refreshToken }

    /** A refresh whose caller went away before it finished: whoever was waiting on it asks again. */
    private class RefreshAbandoned : Exception("refresh abandoned")

    /** Forgets an account whose user was just deleted (there is no session left to sign out of). */
    fun forgetRellm(accountId: String) {
        update { it.copy(rellm = it.rellm.filter { a -> a.id != accountId }) }
        push.noteForgotten(accountId)
    }

    /** The refresh token of the account's current session (null: no such account). */
    fun refreshTokenFor(accountId: String): String? = book.rellm.firstOrNull { it.id == accountId }?.refreshToken

    /**
     * Keeps the book's copy of an account's name, username and picture in step with what its owner just saved. [session] is the refresh token the edit
     * began under ([refreshTokenFor]): if the account has signed in again since, the stored record belongs to the newer session and a response to the
     * older one is dropped.
     */
    fun noteRellmProfile(accountId: String, session: String?, username: String, displayName: String?, avatarMediaId: String?) = update { current ->
        val account = current.rellm.firstOrNull { it.id == accountId }
        if (account == null || account.refreshToken != session) current else current.withRellmIdentity(accountId, username, displayName, avatarMediaId) ?: current
    }

    // Other accounts and servers

    fun setEnabled(enabled: Boolean, accountId: String) = update { it.withEnabled(enabled, accountId) }

    fun remove(accountId: String) = update { it.copy(mastodon = it.mastodon.filter { a -> a.id != accountId }, bluesky = it.bluesky.filter { a -> a.id != accountId }) }

    /** The reader adding a server themself: that is approval (`DestinationPolicy`), even for one a recommendation had added before. */
    fun addServer(host: String) {
        val endpoint = ServerEndpoint(host) ?: return
        update { it.withServerAdded(endpoint.host) }
    }

    /** Lists a server a login or sign-up just reached, without approving it: a recommended one counts as approved only while signed in there. */
    fun rememberServer(host: String) {
        val endpoint = ServerEndpoint(host) ?: return
        update { it.withServerRemembered(endpoint.host) }
    }

    private fun endpoint(host: String) = ServerEndpoint(host) ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)

    // Sign-in through the server's own web page

    /** A browser sign-in in progress: open [url] in a browser; the app finishes it with the link the page returns ([finishBrowserSignIn]). */
    class BrowserSignInRequest(val server: String, val url: String)

    @kotlinx.serialization.Serializable
    private data class PendingBrowserSignIn(
        val server: String,
        val privateKey: String,
        val startedAt: Long,
        /** Null only for one started before an update of the app brought one-time codes. */
        val codeVerifier: String? = null,
    )

    @kotlinx.serialization.Serializable
    private data class FederatedToken(val token: String, val expiresAt: Long? = null)

    @kotlinx.serialization.Serializable
    private data class FederatedTokens(val server: String, val refreshToken: FederatedToken, val accessToken: FederatedToken)

    /**
     * Starts signing in to [rawServer] through that server's own web page (`/auth/to`, the web app's "Sign in from <server>"): the person
     * types their password into their own browser, at the server's real address, where a password manager matches it by host, and never
     * into the app. [returnHost] is where the page sends the answer back to: this app's own host, whose `/auth/app/...` links the app
     * claims. The link carries the hash of a fresh one-time secret (PKCE), which the page's one-time code will be good only with, and a
     * one-time public key, for a server from before those codes. The secrets are kept (encrypted, if [browserPendingStore] is given) until [finishBrowserSignIn], for up to [PENDING_SIGN_IN_MS]. Starting again replaces an earlier attempt.
     */
    fun beginBrowserSignIn(rawServer: String, returnHost: String): BrowserSignInRequest {
        val server = ServerEndpoint(rawServer) ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
        val returnTo = ServerEndpoint(returnHost) ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
        val keys = FederatedCrypto.generateKeys()
        val verifier = Pkce.verifier()
        // The secrets must be safely stored *before* the browser is sent off, or the answer could never be used.
        try {
            browserPendingStore?.write(json.encodeToString(PendingBrowserSignIn.serializer(), PendingBrowserSignIn(server.host, keys.privateKey, now(), verifier)))
        } catch (e: Exception) {
            throw AccountException(AccountError.STORAGE_FAILED)
        }
        return BrowserSignInRequest(server.host, server.url("/auth/to/${keys.publicKey}@${returnTo.host}?app=1&code_challenge=${Pkce.challenge(verifier)}"))
    }

    /** Whether a browser sign-in is waiting for its answer (within [PENDING_SIGN_IN_MS]), and for which server. */
    fun pendingBrowserSignInServer(): String? = readPendingBrowser()?.server

    private fun readPendingBrowser(): PendingBrowserSignIn? {
        val stored = runCatching { browserPendingStore?.read() }.getOrNull() ?: return null
        val pending = runCatching { json.decodeFromString(PendingBrowserSignIn.serializer(), stored) }.getOrNull()
        return pending?.takeIf { now() - it.startedAt in 0..PENDING_SIGN_IN_MS }
    }

    /** Forgets a browser sign-in that was started (the person closed the page, or cancelled). */
    fun cancelBrowserSignIn() { runCatching { browserPendingStore?.write(null) } }

    /**
     * Completes the sign-in from the link the server's page returned (`https://<this app's host>/auth/app/<payload>`), [payload] being the part
     * after `/auth/app/` ([BrowserSignInLink.Payload]): checks it is from the server asked for, trades its one-time code there for a session,
     * with the secret [beginBrowserSignIn] made, and adds the account. A payload that isn't this sign-in's -- one made for someone else, a
     * stale tab's, a forged one -- is refused and leaves the waiting sign-in alone; so does a server that couldn't be reached, so the link
     * can be tapped again.
     */
    suspend fun finishBrowserSignIn(payload: String): RellmAccount {
        val pending = requirePendingBrowser()
        return when (val answer = BrowserSignInLink.Payload.of(payload)) {
            is BrowserSignInLink.Payload.Code -> redeemBrowserSignIn(answer, pending)
            is BrowserSignInLink.Payload.Encrypted -> finishEncryptedBrowserSignIn(answer.text)
            null -> throw AccountException(AccountError.SIGN_IN_REFUSED)
        }
    }

    private fun requirePendingBrowser(): PendingBrowserSignIn = synchronized(this) {
        readPendingBrowser() ?: run {
            runCatching { browserPendingStore?.write(null) }
            throw AccountException(AccountError.NO_PENDING_SIGN_IN)
        }
    }

    private suspend fun redeemBrowserSignIn(answer: BrowserSignInLink.Payload.Code, pending: PendingBrowserSignIn): RellmAccount {
        // The secret goes only to the server the reader asked for: another one's code, relayed by it, would be a sign-in for it to take.
        val host = ServerEndpoint(answer.server)?.host
        val verifier = pending.codeVerifier
        if (host == null || host != pending.server || verifier == null) throw AccountException(AccountError.SIGN_IN_REFUSED)
        val request = Authentication.RedeemSignInCodeRequest.newBuilder().setCode(answer.code).setCodeVerifier(verifier)
        deviceName?.let { request.deviceName = it }
        val response = try {
            rpc.call("RedeemSignInCode", request.build(), endpoint(host), approving = true) { Authentication.RefreshTokenResponse.parseFrom(it) }
        } catch (e: RpcException) {
            if (e.serverMessage == "sign_in_code_invalid") throw AccountException(AccountError.SIGN_IN_REFUSED)
            throw e
        }
        // Used up -- unless the reader has started another one meanwhile, which is still waiting.
        synchronized(this) {
            if (readPendingBrowser()?.codeVerifier == verifier) runCatching { browserPendingStore?.write(null) }
        }
        return adopt(response, host)
    }

    /**
     * The answer of a server from before one-time codes: its page made the session, and handed over the tokens encrypted to the one-time key.
     * Who signed in is read from the server itself (`GetCurrentUser`).
     */
    private suspend fun finishEncryptedBrowserSignIn(payload: String): RellmAccount {
        // Reading the key, decrypting with it and spending it are one step under the lock: two callbacks arriving together (the tab's link and the
        // app link) can't both find the key and both use the payload -- the second finds no pending sign-in.
        val (pending, tokens) = synchronized(this) {
            val pending = requirePendingBrowser()
            val tokens = try {
                json.decodeFromString(FederatedTokens.serializer(), FederatedCrypto.decrypt(pending.privateKey, payload))
            } catch (e: Exception) {
                throw AccountException(AccountError.SIGN_IN_REFUSED)
            }
            // The key is spent from here on, whatever happens next.
            runCatching { browserPendingStore?.write(null) }
            pending to tokens
        }
        val host = ServerEndpoint(tokens.server)?.host
        if (host == null || host != pending.server || tokens.refreshToken.token.isEmpty() || tokens.accessToken.token.isEmpty()) {
            throw AccountException(AccountError.SIGN_IN_REFUSED)
        }
        val user = rpc.call("GetCurrentUser", com.google.protobuf.Empty.getDefaultInstance(), endpoint(host), accessToken = tokens.accessToken.token, approving = true) {
            Users.User.parseFrom(it)
        }
        fun expirable(token: FederatedToken): Authentication.ExpirableToken = Authentication.ExpirableToken.newBuilder().setToken(token.token).apply {
            token.expiresAt?.let { setExpiresAt(Timestamp.newBuilder().setSeconds(it / 1000).setNanos(((it % 1000) * 1_000_000).toInt())) }
        }.build()
        val response = Authentication.RefreshTokenResponse.newBuilder().setUser(user)
            .setRefreshToken(expirable(tokens.refreshToken)).setAccessToken(expirable(tokens.accessToken)).build()
        return adopt(response, host)
    }

    // Mastodon

    suspend fun beginMastodon(rawInstance: String, redirectUri: String, clientName: String, website: String?): MastodonAuthRequest {
        val instance = ServerEndpoint(rawInstance)?.host ?: throw MastodonException(MastodonException.Kind.INVALID_INSTANCE)
        // The reader typed this instance in to sign in to it: that approves it for their network for these calls (it may be self-hosted there),
        // before there is an account to approve it. (A Bluesky PDS gets no such approval: it is found through the account's DID, not chosen.)
        val app = mastodonApi.registerApp(instance, redirectUri, clientName, website, approving = true)
        val verifier = Pkce.verifier()
        val state = Pkce.state()
        val url = MastodonApi.authorizeUrl(instance, app.clientId, redirectUri, Pkce.challenge(verifier), state) ?: throw MastodonException(MastodonException.Kind.INVALID_INSTANCE)
        return MastodonAuthRequest(instance, app.clientId, app.clientSecret, verifier, state, redirectUri, url).also { savePending(it) }
    }

    @kotlinx.serialization.Serializable
    private data class PendingMastodon(val request: MastodonAuthRequest, val startedAt: Long)

    private fun savePending(request: MastodonAuthRequest) {
        // Best effort: without it the sign-in still finishes if the app stays alive, and starting again always works.
        runCatching { pendingStore?.write(json.encodeToString(PendingMastodon.serializer(), PendingMastodon(request, now()))) }
    }

    /**
     * Completes the sign-in the browser just handed back, from the request [beginMastodon] stored -- usable once (it is removed as it is read,
     * whatever the outcome: an authorization code can't be redeemed twice) and for [PENDING_SIGN_IN_MS] after it began.
     */
    suspend fun finishPendingMastodon(callbackQuery: Map<String, String>): MastodonAccount {
        // The saved request is used up only by the callback it was made for (its `state`): a stale tab's or a forged callback -- any app can open
        // this redirect -- is refused and leaves a newer sign-in waiting for its own. An expired or unreadable one is cleared.
        val pending = synchronized(this) {
            val stored = runCatching { pendingStore?.read() }.getOrNull()
            val pending = stored?.let { runCatching { json.decodeFromString(PendingMastodon.serializer(), it) }.getOrNull() }
            if (pending == null || now() - pending.startedAt !in 0..PENDING_SIGN_IN_MS) {
                if (stored != null) runCatching { pendingStore?.write(null) }
                throw AccountException(AccountError.NO_PENDING_SIGN_IN)
            }
            if (callbackQuery["state"] != pending.request.state) throw MastodonException(MastodonException.Kind.MALFORMED)
            runCatching { pendingStore?.write(null) }
            pending
        }
        return finishMastodon(pending.request, callbackQuery)
    }

    /** Completes the sign-in from the redirect the browser handed back (`<scheme>:/oauth/mastodon?code=..&state=..`). */
    suspend fun finishMastodon(request: MastodonAuthRequest, callbackQuery: Map<String, String>): MastodonAccount {
        if (callbackQuery.containsKey("error")) throw MastodonException(MastodonException.Kind.UNAUTHORIZED)
        val code = callbackQuery["code"]?.takeIf { it.isNotEmpty() }
        if (callbackQuery["state"] != request.state || code == null) throw MastodonException(MastodonException.Kind.MALFORMED)
        val tokens = mastodonApi.exchangeCode(request.instance, request.clientId, request.clientSecret, code, request.verifier, request.redirectUri, approving = true)
        val profile = mastodonApi.verifyCredentials(request.instance, tokens.accessToken, approving = true)
        val username = profile["username"].text ?: throw MastodonException(MastodonException.Kind.MALFORMED)
        var account = MastodonAccount(
            instanceHost = request.instance, accountId = profile["id"].text, username = username, displayName = profile["display_name"].text,
            avatarUrl = MastodonAdapter.imageUrl(profile["avatar"].text), accessToken = tokens.accessToken, refreshToken = tokens.refreshToken,
            clientId = request.clientId, clientSecret = request.clientSecret, refreshedAt = now(),
        )
        update { book ->
            val added = if (book.mastodon.any { it.id == account.id }) {
                book.copy(mastodon = book.mastodon.map { if (it.id == account.id) account else it })
            } else {
                book.copy(mastodon = book.mastodon + account)
            }
            // Signing in switches the account on: its instance with it, and the instance's other accounts off.
            added.withEnabled(true, account.id)
        }
        return account
    }

    /** One refresh at a time per account (Mastodon, Bluesky): a rotated refresh token is spent once it is used, so a second caller must wait and then use what the first stored. */
    private val refreshGates = HashMap<String, Mutex>()
    private fun gate(accountId: String): Mutex = synchronized(refreshGates) { refreshGates.getOrPut(accountId) { Mutex() } }

    suspend fun <T> performMastodon(accountId: String, body: suspend (MastodonAccount) -> T): T {
        val account = book.mastodon.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
        if (account.needsReauth || isDemo) throw AccountException(AccountError.SESSION_ENDED)
        try {
            return body(account)
        } catch (e: MastodonException) {
            if (e.kind != MastodonException.Kind.UNAUTHORIZED) throw e
        }
        // The token was refused.
        val usable = try {
            refreshMastodon(account)
        } catch (e: AccountException) {
            if (e.error == AccountError.SESSION_ENDED) markMastodonNeedsReauth(accountId, account.accessToken)
            throw e
        }
        try { return body(usable) } catch (e: MastodonException) {
            if (e.kind == MastodonException.Kind.UNAUTHORIZED) {
                markMastodonNeedsReauth(accountId, usable.accessToken)
                throw AccountException(AccountError.SESSION_ENDED)
            }
            throw e
        }
    }

    /**
     * The account with tokens newer than [stale]'s. Refreshes run one at a time and re-read the live credentials inside the gate: a call that
     * waited finds the earlier call's new tokens and uses them instead of spending the old refresh token a second time. A refused refresh
     * doesn't mark the account: the access token may still work ([keepSessionsAlive] refreshes ahead of need), so only a caller whose access
     * token was refused does that.
     */
    private suspend fun refreshMastodon(stale: MastodonAccount): MastodonAccount = gate(stale.id).withLock {
        val accountId = stale.id
        val live = book.mastodon.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
        if (live.needsReauth) throw AccountException(AccountError.SESSION_ENDED)
        if (live.accessToken != stale.accessToken) return@withLock live
        val refreshToken = live.refreshToken
        if (refreshToken == null) {
            markMastodonNeedsReauth(accountId, live.accessToken)
            throw AccountException(AccountError.SESSION_ENDED)
        }
        try {
            val tokens = mastodonApi.refresh(live.instanceHost, live.clientId, live.clientSecret, refreshToken)
            update { b ->
                b.copy(mastodon = b.mastodon.map {
                    if (it.id == accountId && it.accessToken == live.accessToken) {
                        it.copy(accessToken = tokens.accessToken, refreshToken = tokens.refreshToken ?: refreshToken, refreshedAt = now())
                    } else it
                })
            }
        } catch (e: MastodonException) {
            if (e.kind == MastodonException.Kind.UNAUTHORIZED || (e.kind == MastodonException.Kind.HTTP && e.status == 400)) {
                throw AccountException(AccountError.SESSION_ENDED)
            }
            throw e
        }
        book.mastodon.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
    }

    private fun markMastodonNeedsReauth(accountId: String, token: String) = update { b ->
        b.copy(mastodon = b.mastodon.map { if (it.id == accountId && it.accessToken == token) it.copy(needsReauth = true) else it })
    }

    suspend fun disconnectMastodon(accountId: String) {
        val account = book.mastodon.firstOrNull { it.id == accountId } ?: return
        if (!account.needsReauth) mastodonApi.revoke(account.instanceHost, account.clientId, account.clientSecret, account.accessToken)
        remove(accountId)
    }

    // Bluesky

    suspend fun connectBluesky(rawHandle: String, appPassword: String): BlueskyAccount {
        val handle = BlueskyApi.normalizeHandle(rawHandle) ?: throw BlueskyException(BlueskyException.Kind.INVALID_HANDLE)
        val pds = blueskyApi.resolvePds(handle)
        val session = blueskyApi.createSession(pds, handle, appPassword)
        var account = BlueskyAccount(did = session.did, handle = session.handle, pdsHost = pds, accessJwt = session.accessJwt, refreshJwt = session.refreshJwt, refreshedAt = now())
        runCatching { blueskyApi.profile(session.did, pds, session.accessJwt) }.getOrNull()?.let {
            account = account.copy(displayName = it["displayName"].text, avatarUrl = MastodonAdapter.imageUrl(it["avatar"].text))
        }
        update { book ->
            val added = if (book.bluesky.any { it.id == account.id }) {
                book.copy(bluesky = book.bluesky.map { if (it.id == account.id) account else it })
            } else {
                book.copy(bluesky = book.bluesky + account)
            }
            // Signing in switches the account on, and so the other Bluesky sources (accounts, the bsky.app server) off.
            added.withEnabled(true, account.id)
        }
        return account
    }

    suspend fun <T> performBluesky(accountId: String, body: suspend (BlueskyAccount) -> T): T {
        val account = book.bluesky.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
        if (account.needsReauth || isDemo) throw AccountException(AccountError.SESSION_ENDED)
        try {
            return body(account)
        } catch (e: BlueskyException) {
            if (e.kind != BlueskyException.Kind.EXPIRED_TOKEN) throw e
        }
        val usable = refreshBluesky(account)
        return body(usable)
    }

    /** As [refreshMastodon]: a session newer than [stale], refreshing (which rotates the refresh token) if the stored one still is it. */
    private suspend fun refreshBluesky(stale: BlueskyAccount): BlueskyAccount = gate(stale.id).withLock {
        val accountId = stale.id
        val live = book.bluesky.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
        if (live.needsReauth) throw AccountException(AccountError.SESSION_ENDED)
        if (live.accessJwt != stale.accessJwt) return@withLock live
        val session = try {
            blueskyApi.refreshSession(live.pdsHost, live.refreshJwt)
        } catch (e: BlueskyException) {
            if (e.kind == BlueskyException.Kind.SESSION_ENDED) {
                // Only if the credential that was rejected is still the stored one.
                update { b -> b.copy(bluesky = b.bluesky.map { if (it.id == accountId && it.refreshJwt == live.refreshJwt) it.copy(needsReauth = true) else it }) }
                throw AccountException(AccountError.SESSION_ENDED)
            }
            throw e
        }
        update { b ->
            b.copy(bluesky = b.bluesky.map {
                if (it.id == accountId && it.refreshJwt == live.refreshJwt) {
                    it.copy(accessJwt = session.accessJwt, refreshJwt = session.refreshJwt, handle = session.handle, refreshedAt = now())
                } else it
            })
        }
        book.bluesky.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
    }

    companion object {
        /** How long a session may go unused before [keepSessionsAlive] renews it. */
        const val KEEP_ALIVE_MS = 24 * 60 * 60_000L
        const val REFRESH_MARGIN_MS = 60_000L
        /** How long a Mastodon sign-in waits for the browser to come back. */
        const val PENDING_SIGN_IN_MS = 15 * 60_000L
    }
}

internal fun Authentication.ExpirableToken.expiryMillis(): Long? = if (hasExpiresAt()) expiresAt.toMillis() else null

fun Timestamp.toMillis(): Long = seconds * 1000 + nanos / 1_000_000
