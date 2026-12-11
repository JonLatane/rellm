package org.rellm.core.accounts

import com.google.protobuf.Timestamp
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.rellm.core.RellmRpc
import org.rellm.core.RpcException
import org.rellm.core.ServerEndpoint
import org.rellm.core.federation.BlueskyApi
import org.rellm.core.federation.BlueskyException
import org.rellm.core.federation.MastodonAdapter
import org.rellm.core.federation.MastodonApi
import org.rellm.core.federation.MastodonException
import org.rellm.core.federation.Pkce
import org.rellm.core.federation.get
import org.rellm.core.federation.text
import rellm.Authentication
import rellm.Users

enum class AccountError { UNKNOWN_ACCOUNT, VERIFICATION_REQUIRED, NOT_SIGNED_IN, SESSION_ENDED }

class AccountException(val error: AccountError) : Exception(error.name)

/** An OAuth sign-in in progress: what [AccountService.finishMastodon] needs once the browser comes back. */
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
    private val deviceName: String? = null,
    private val now: () -> Long = System::currentTimeMillis,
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
    private val refreshes = HashMap<String, CompletableDeferred<String>>()
    private val lock = Mutex()

    // Persistence

    fun load() {
        try {
            val text = store.read() ?: return
            _book.value = json.decodeFromString(AccountBook.serializer(), text)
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
            save()
        }
    }

    // Rellm accounts

    suspend fun signIn(host: String, username: String, password: String): RellmAccount {
        val credentials = Authentication.UsernamePasswordLoginRequest.newBuilder().setUsername(username).setPassword(password)
        deviceName?.let { credentials.deviceName = it }
        val request = Authentication.LoginRequest.newBuilder().setUsernamePassword(credentials).build()
        val response = rpc.call("Login", request, endpoint(host)) { Authentication.RefreshTokenResponse.parseFrom(it) }
        return adopt(response, host)
    }

    suspend fun createAccount(host: String, username: String, password: String): RellmAccount {
        val request = Authentication.CreateAccountRequest.newBuilder().setUsername(username).setPassword(password)
        deviceName?.let { request.deviceName = it }
        val response = rpc.call("CreateAccount", request.build(), endpoint(host)) { Authentication.RefreshTokenResponse.parseFrom(it) }
        return adopt(response, host)
    }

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
            val existing = book.rellm.firstOrNull { it.id == account.id }
            if (existing != null) {
                account = account.copy(enabled = existing.enabled)
                book.copy(rellm = book.rellm.map { if (it.id == account.id) account else it })
            } else book.copy(rellm = book.rellm + account)
        }
        return account
    }

    /** A valid access token for the account: the stored one while it has a minute left, else a fresh one. */
    suspend fun accessToken(accountId: String): String {
        val account = book.rellm.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
        if (account.needsPassword) throw AccountException(AccountError.SESSION_ENDED)
        val token = account.accessToken
        val expiry = account.accessTokenExpiresAt
        if (token != null && expiry != null && expiry - now() > REFRESH_MARGIN_MS) return token
        return refresh(accountId)
    }

    private suspend fun refresh(accountId: String): String {
        val running: CompletableDeferred<String>
        val mine: Boolean
        lock.withLock {
            val existing = refreshes[accountId]
            if (existing != null) { running = existing; mine = false } else { running = CompletableDeferred(); refreshes[accountId] = running; mine = true }
        }
        if (!mine) return running.await()
        try {
            val account = book.rellm.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
            val token = refreshNow(account)
            running.complete(token)
            return token
        } catch (e: Throwable) {
            running.completeExceptionally(e)
            throw e
        } finally {
            lock.withLock { refreshes.remove(accountId) }
        }
    }

    private suspend fun refreshNow(account: RellmAccount): String {
        val request = Authentication.AccessTokenRequest.newBuilder().setRefreshToken(account.refreshToken)
        deviceName?.let { request.deviceName = it }
        try {
            val response = rpc.call("AccessToken", request.build(), endpoint(account.host)) { Authentication.AccessTokenResponse.parseFrom(it) }
            update { book ->
                book.copy(
                    rellm = book.rellm.map {
                        if (it.id != account.id) it else it.copy(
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
                update { book -> book.copy(rellm = book.rellm.map { if (it.id == account.id) it.copy(needsPassword = true, accessToken = null, accessTokenExpiresAt = null) else it }) }
                throw AccountException(AccountError.SESSION_ENDED)
            }
            throw e
        }
    }

    /** Runs [body] with the account's access token; if the server says the token is no good, gets a fresh one and tries once more. */
    suspend fun <T> perform(accountId: String, body: suspend (String) -> T): T {
        val token = accessToken(accountId)
        return try {
            body(token)
        } catch (e: RpcException) {
            if (e.isInvalidAuthToken) body(refresh(accountId)) else throw e
        }
    }

    suspend fun signOut(accountId: String) {
        val account = book.rellm.firstOrNull { it.id == accountId } ?: return
        if (!account.needsPassword) {
            runCatching {
                val token = accessToken(accountId)
                rpc.callUnit("DeleteRefreshToken", Authentication.DeleteRefreshTokenRequest.getDefaultInstance(), endpoint(account.host), token)
            }
        }
        update { it.copy(rellm = it.rellm.filter { a -> a.id != accountId }) }
    }

    /** Forgets an account whose user was just deleted (there is no session left to sign out of). */
    fun forgetRellm(accountId: String) = update { it.copy(rellm = it.rellm.filter { a -> a.id != accountId }) }

    /** Keeps the book's copy of an account's name, username and picture in step with what its owner just saved. */
    fun noteRellmProfile(accountId: String, username: String, displayName: String?, avatarMediaId: String?) = update {
        it.copy(rellm = it.rellm.map { a -> if (a.id == accountId) a.copy(username = username, displayName = displayName?.ifEmpty { null }, avatarMediaId = avatarMediaId) else a })
    }

    // Other accounts and servers

    fun setEnabled(enabled: Boolean, accountId: String) = update { it.withEnabled(enabled, accountId) }

    fun remove(accountId: String) = update { it.copy(mastodon = it.mastodon.filter { a -> a.id != accountId }, bluesky = it.bluesky.filter { a -> a.id != accountId }) }

    fun addServer(host: String) {
        val endpoint = ServerEndpoint(host) ?: return
        update { if (endpoint.host in it.extraServers) it else it.copy(extraServers = it.extraServers + endpoint.host) }
    }

    private fun endpoint(host: String) = ServerEndpoint(host) ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)

    // Mastodon

    suspend fun beginMastodon(rawInstance: String, redirectUri: String, clientName: String, website: String?): MastodonAuthRequest {
        val instance = ServerEndpoint(rawInstance)?.host ?: throw MastodonException(MastodonException.Kind.INVALID_INSTANCE)
        val app = mastodonApi.registerApp(instance, redirectUri, clientName, website)
        val verifier = Pkce.verifier()
        val state = Pkce.state()
        val url = MastodonApi.authorizeUrl(instance, app.clientId, redirectUri, Pkce.challenge(verifier), state) ?: throw MastodonException(MastodonException.Kind.INVALID_INSTANCE)
        return MastodonAuthRequest(instance, app.clientId, app.clientSecret, verifier, state, redirectUri, url)
    }

    /** Completes the sign-in from the redirect the browser handed back (`<scheme>:/oauth/mastodon?code=..&state=..`). */
    suspend fun finishMastodon(request: MastodonAuthRequest, callbackQuery: Map<String, String>): MastodonAccount {
        if (callbackQuery.containsKey("error")) throw MastodonException(MastodonException.Kind.UNAUTHORIZED)
        val code = callbackQuery["code"]?.takeIf { it.isNotEmpty() }
        if (callbackQuery["state"] != request.state || code == null) throw MastodonException(MastodonException.Kind.MALFORMED)
        val tokens = mastodonApi.exchangeCode(request.instance, request.clientId, request.clientSecret, code, request.verifier, request.redirectUri)
        val profile = mastodonApi.verifyCredentials(request.instance, tokens.accessToken)
        val username = profile["username"].text ?: throw MastodonException(MastodonException.Kind.MALFORMED)
        var account = MastodonAccount(
            instanceHost = request.instance, accountId = profile["id"].text, username = username, displayName = profile["display_name"].text,
            avatarUrl = MastodonAdapter.imageUrl(profile["avatar"].text), accessToken = tokens.accessToken, refreshToken = tokens.refreshToken,
            clientId = request.clientId, clientSecret = request.clientSecret,
        )
        update { book ->
            val existing = book.mastodon.firstOrNull { it.id == account.id }
            if (existing != null) {
                account = account.copy(enabled = existing.enabled)
                book.copy(mastodon = book.mastodon.map { if (it.id == account.id) account else it })
            } else book.copy(mastodon = book.mastodon + account)
        }
        return account
    }

    suspend fun <T> performMastodon(accountId: String, body: suspend (MastodonAccount) -> T): T {
        val account = book.mastodon.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
        if (account.needsReauth) throw AccountException(AccountError.SESSION_ENDED)
        try {
            return body(account)
        } catch (e: MastodonException) {
            if (e.kind != MastodonException.Kind.UNAUTHORIZED) throw e
        }
        // Another call may have refreshed this account while this one was in flight (an instance that invalidates a refresh token once
        // it is used would then reject a second refresh): use what is stored now, if it is newer.
        book.mastodon.firstOrNull { it.id == accountId }?.takeIf { it.accessToken != account.accessToken }?.let { current ->
            try { return body(current) } catch (e: MastodonException) {
                if (e.kind != MastodonException.Kind.UNAUTHORIZED) throw e
                markMastodonNeedsReauth(accountId, current.accessToken)
                throw AccountException(AccountError.SESSION_ENDED)
            }
        }
        val refreshToken = account.refreshToken
        if (refreshToken == null) {
            markMastodonNeedsReauth(accountId, account.accessToken)
            throw AccountException(AccountError.SESSION_ENDED)
        }
        try {
            val tokens = mastodonApi.refresh(account.instanceHost, account.clientId, account.clientSecret, refreshToken)
            update { b -> b.copy(mastodon = b.mastodon.map { if (it.id == accountId) it.copy(accessToken = tokens.accessToken, refreshToken = tokens.refreshToken) else it }) }
        } catch (e: MastodonException) {
            if (e.kind == MastodonException.Kind.UNAUTHORIZED || (e.kind == MastodonException.Kind.HTTP && e.status == 400)) {
                // A failed refresh only ends the account if nobody has replaced the credential meanwhile.
                markMastodonNeedsReauth(accountId, account.accessToken)
                throw AccountException(AccountError.SESSION_ENDED)
            }
            throw e
        }
        val refreshed = book.mastodon.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
        try { return body(refreshed) } catch (e: MastodonException) {
            if (e.kind == MastodonException.Kind.UNAUTHORIZED) {
                markMastodonNeedsReauth(accountId, refreshed.accessToken)
                throw AccountException(AccountError.SESSION_ENDED)
            }
            throw e
        }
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
        var account = BlueskyAccount(did = session.did, handle = session.handle, pdsHost = pds, accessJwt = session.accessJwt, refreshJwt = session.refreshJwt)
        runCatching { blueskyApi.profile(session.did, pds, session.accessJwt) }.getOrNull()?.let {
            account = account.copy(displayName = it["displayName"].text, avatarUrl = MastodonAdapter.imageUrl(it["avatar"].text))
        }
        update { book ->
            val existing = book.bluesky.firstOrNull { it.id == account.id }
            var next = if (existing != null) {
                account = account.copy(enabled = existing.enabled)
                book.copy(bluesky = book.bluesky.map { if (it.id == account.id) account else it })
            } else book.copy(bluesky = book.bluesky + account)
            // A newly connected account is on, and so the other Bluesky sources (accounts, the bsky.app server) are off.
            if (next.bluesky.firstOrNull { it.id == account.id }?.enabled == true) next = next.withEnabled(true, account.id)
            next
        }
        return account
    }

    suspend fun <T> performBluesky(accountId: String, body: suspend (BlueskyAccount) -> T): T {
        val account = book.bluesky.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
        if (account.needsReauth) throw AccountException(AccountError.SESSION_ENDED)
        try {
            return body(account)
        } catch (e: BlueskyException) {
            if (e.kind != BlueskyException.Kind.EXPIRED_TOKEN) throw e
        }
        val session = try {
            blueskyApi.refreshSession(account.pdsHost, account.refreshJwt)
        } catch (e: BlueskyException) {
            if (e.kind == BlueskyException.Kind.SESSION_ENDED) {
                update { b -> b.copy(bluesky = b.bluesky.map { if (it.id == accountId) it.copy(needsReauth = true) else it }) }
                throw AccountException(AccountError.SESSION_ENDED)
            }
            throw e
        }
        update { b -> b.copy(bluesky = b.bluesky.map { if (it.id == accountId) it.copy(accessJwt = session.accessJwt, refreshJwt = session.refreshJwt, handle = session.handle) else it }) }
        val refreshed = book.bluesky.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
        return body(refreshed)
    }

    companion object {
        const val REFRESH_MARGIN_MS = 60_000L
    }
}

internal fun Authentication.ExpirableToken.expiryMillis(): Long? = if (hasExpiresAt()) expiresAt.toMillis() else null

fun Timestamp.toMillis(): Long = seconds * 1000 + nanos / 1_000_000
