package org.rellm.core.accounts

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.CancellationException
import org.rellm.core.RpcException
import rellm.Messages

// Push notifications: the device registers its Firebase Cloud Messaging token with every Rellm server it is signed in to
// (`RegisterFcmDevice`), so a new message or fulfillment note reaches the phone while the app is closed -- the native counterpart of
// the web app's Web Push subscription and the iOS app's APNs registration (`PushRegistration.swift`; keep the two in step). Which
// accounts are registered is decided here, as a pure plan.

/** This install's FCM registration: the token Firebase handed the app and the app's package (what the server checks against `FCM_ALLOWED_PACKAGE_NAMES`). */
data class PushDevice(val token: String, val packageName: String)

sealed interface PushAction {
    data class Register(val accountId: String) : PushAction
    data class Unregister(val accountId: String) : PushAction
    /** The account has this launch's earlier token registered, and the token has changed: take the old one off. */
    data class Replace(val accountId: String, val oldToken: String) : PushAction
}

/** What this launch has told each server about the device, so a sync only sends what changed. */
data class PushRegistrations(
    val registered: Map<String, PushDevice> = emptyMap(),
    /**
     * The session (the account's refresh token) each registration was made under. The server ties a registration to the session that made it
     * and drops it when that session ends, so a new session -- the reader signed in again after a password reset or an expired session --
     * has no registration until it makes one, even for the same device token.
     */
    val sessions: Map<String, String> = emptyMap(),
    /** Accounts the server was told (or confirmed) it has no registration for. */
    val off: Set<String> = emptySet(),
) {
    /**
     * What to do so exactly the signed-in, switched-on accounts are registered with [device] ([enabled]: the reader's notification
     * setting). A switched-off account is unregistered too -- it stays signed in, but must not notify -- once per launch, since an
     * earlier launch may have registered it. An account whose session has ended can't be reached.
     */
    fun plan(accounts: List<RellmAccount>, device: PushDevice?, enabled: Boolean): List<PushAction> {
        if (device == null) return emptyList()
        val actions = mutableListOf<PushAction>()
        for (account in accounts) {
            if (account.needsPassword) continue
            if (enabled && account.enabled) {
                if (registered[account.id] != device || sessions[account.id] != account.refreshToken) {
                    val old = registered[account.id]
                    if (old != null && old.token != device.token) actions += PushAction.Replace(account.id, old.token)
                    actions += PushAction.Register(account.id)
                }
            } else if (account.id !in off) {
                actions += PushAction.Unregister(account.id)
            }
        }
        return actions
    }

    fun didRegister(accountId: String, device: PushDevice, session: String) =
        copy(registered = registered + (accountId to device), sessions = sessions + (accountId to session), off = off - accountId)
    fun didUnregister(accountId: String) = copy(registered = registered - accountId, sessions = sessions - accountId, off = off + accountId)
    /** An account that was signed out or removed. */
    fun forget(accountId: String) = copy(registered = registered - accountId, sessions = sessions - accountId, off = off - accountId)
}

/** The mutable side of push registration: what was told to whom, and the sign-out choreography that keeps a late registration from outliving it. */
internal class PushState {
    private val lock = Any()
    private var registrations = PushRegistrations()
    private var device: PushDevice? = null
    /** Bumped when an account's push registration is torn down (sign-out), so a registration that was still in flight can't be recorded afterwards as if it stood. */
    private val epochs = HashMap<String, Int>()
    /** The registration call being made for an account right now, so a sign-out can wait for it (a server write still in flight would otherwise land *after* the unregister and recreate the row). */
    private val registering = HashMap<String, CompletableDeferred<Boolean>>()
    /** Accounts being signed out: they start no new registration. */
    private val signingOut = HashSet<String>()

    fun snapshot(): PushRegistrations = synchronized(lock) { registrations }
    fun device(): PushDevice? = synchronized(lock) { device }
    /** Tokens this device has had that may still be registered on some server (replaced by Firebase, not yet taken off): a sign-out takes them off too. */
    private val stale = HashSet<String>()

    fun setDevice(value: PushDevice?) = synchronized(lock) {
        val previous = device
        if (previous != null && value != null && previous.token != value.token) stale += previous.token
        device = value
    }
    fun noteStale(token: String) = synchronized(lock) { stale += token }
    fun staleTokens(): List<String> = synchronized(lock) { stale.toList() }
    /** [token] is off every account's server: it needs no more retiring. */
    fun noteRetired(token: String) = synchronized(lock) { stale -= token }
    /** Every token of this device a sign-out must take off the account's server: the current one and any still waiting to be retired. */
    fun tokensToRemove(): List<String> = synchronized(lock) { listOfNotNull(device?.token) + stale.filter { it != device?.token } }
    fun epoch(accountId: String): Int = synchronized(lock) { epochs[accountId] ?: 0 }
    fun isSigningOut(accountId: String): Boolean = synchronized(lock) { accountId in signingOut }
    fun setRegistering(accountId: String, call: CompletableDeferred<Boolean>?) = synchronized(lock) { if (call == null) registering.remove(accountId) else registering[accountId] = call }
    fun noteUnregistered(accountId: String) = synchronized(lock) { registrations = registrations.didUnregister(accountId) }

    /** Records a registration only if the account's push state is still the one it was made under. */
    fun noteRegistered(accountId: String, device: PushDevice, session: String, epoch: Int) = synchronized(lock) {
        if ((epochs[accountId] ?: 0) == epoch) registrations = registrations.didRegister(accountId, device, session)
    }

    fun noteForgotten(accountId: String) = synchronized(lock) {
        epochs[accountId] = (epochs[accountId] ?: 0) + 1
        registrations = registrations.forget(accountId)
    }

    /** Starts an account's push teardown (sign-out): no new registration begins, and one already on its way finishes first, so the unregister that follows is the last word on the server. */
    suspend fun beginTeardown(accountId: String) {
        val inFlight = synchronized(lock) {
            signingOut += accountId
            epochs[accountId] = (epochs[accountId] ?: 0) + 1
            registrations = registrations.forget(accountId)
            registering[accountId]
        }
        inFlight?.let { runCatching { it.await() } }
    }

    fun endTeardown(accountId: String) = synchronized(lock) { signingOut -= accountId }
}

/**
 * Registers [device] with every signed-in, switched-on Rellm account's server and unregisters it from the others (all of them when
 * [enabled] is false). Best effort: a server that can't be reached is tried again at the next sync (an account change, or the next
 * launch), and a failure never reaches the reader -- a missing push is not worth an error.
 * [retiring] are tokens an earlier launch (or an earlier rotation) registered, when Firebase has since handed out a different one: each is
 * taken off every signed-in account's server first, so the old row doesn't keep being pushed to. A token stays pending (here, for a
 * sign-out, and in the caller's own record) until *it* has been taken off every account -- a pass that retires one never forgets another.
 * Returns the tokens that no longer need retiring (taken off everywhere, or the current token itself), for the caller to forget.
 */
suspend fun AccountService.syncPush(device: PushDevice?, enabled: Boolean, retiring: Collection<PushDevice> = emptyList()): Set<String> {
    val state = push
    state.setDevice(device)
    for (old in retiring) if (old.token != device?.token) state.noteStale(old.token)
    val done = HashSet<String>()
    for (old in retiring) if (old.token == device?.token) done += old.token
    val pending = state.staleTokens().filter { it != device?.token }
    for (token in pending) {
        var everywhere = true
        // (An account whose session has ended can't be asked: the token stays pending until it signs in again -- or is removed.)
        for (account in book.rellm) if (account.needsPassword || !unregisterCall(token, account.id)) everywhere = false
        if (everywhere) { state.noteRetired(token); done += token }
    }
    for (action in state.snapshot().plan(book.rellm, device, enabled)) {
        if (device == null) return done
        when (action) {
            is PushAction.Register -> {
                // (Not for an account being signed out; and a sign-out waits for this call, `beginTeardown`.)
                if (state.isSigningOut(action.accountId)) continue
                val epoch = state.epoch(action.accountId)
                // (The session the call is made under, read before it: a sign-in that replaces it meanwhile must not be taken for registered.)
                val session = book.rellm.firstOrNull { it.id == action.accountId }?.refreshToken ?: continue
                val request = Messages.RegisterFcmDeviceRequest.newBuilder().setRegistrationToken(device.token).setPackageName(device.packageName).build()
                val call = CompletableDeferred<Boolean>()
                state.setRegistering(action.accountId, call)
                val registered = try { pushCall("RegisterFcmDevice", request, action.accountId) } finally { state.setRegistering(action.accountId, null) }
                call.complete(registered)
                // (Only if the session is still the one it was made under: a sign-in during the call replaced it, and the next sync registers under the new one.)
                if (registered && book.rellm.firstOrNull { it.id == action.accountId }?.refreshToken == session) state.noteRegistered(action.accountId, device, session, epoch)
            }
            // (A token that changed within this launch: the old one comes off the server before the new one goes on; if that fails it stays pending.)
            is PushAction.Replace -> if (action.oldToken !in pending && !unregisterCall(action.oldToken, action.accountId)) state.noteStale(action.oldToken)
            is PushAction.Unregister -> if (unregisterCall(device.token, action.accountId)) state.noteUnregistered(action.accountId)
        }
    }
    return done
}

/** Tells the account's server this device no longer takes pushes for it (sign-out); best effort. */
suspend fun AccountService.unregisterPush(accountId: String) {
    push.beginTeardown(accountId)
    try {
        val device = push.device() ?: return
        unregisterCall(device.token, accountId)
    } finally {
        push.endTeardown(accountId)
    }
}

/**
 * Takes a device token off an account's server. Removing a registration only ever *stops* notifications, so -- like a deliberate sign-out --
 * it reaches the server whatever its approval (a private server the reader switched off included), for this call only: the ordinary route
 * is tried first, and only an attempt that never reached the server is repeated with the approval.
 */
internal suspend fun AccountService.unregisterCall(token: String, accountId: String): Boolean {
    val host = book.rellm.firstOrNull { it.id == accountId }?.host ?: return false
    val endpoint = runCatching { requireEndpoint(host) }.getOrNull() ?: return false
    val request = Messages.UnregisterFcmDeviceRequest.newBuilder().setRegistrationToken(token).build()
    for (approving in listOf(false, true)) {
        try {
            val access = accessToken(accountId, approving)
            try {
                rpc.callUnit("UnregisterFcmDevice", request, endpoint, access, approving)
            } catch (e: RpcException) {
                // The server refused a token this side still thought good: one fresh token, as every other call does.
                if (!e.isInvalidAuthToken) throw e
                rpc.callUnit("UnregisterFcmDevice", request, endpoint, refreshedAccessToken(accountId, approving), approving)
            }
            return true
        } catch (e: CancellationException) {
            throw e
        } catch (e: RpcException) {
            return false // the server answered
        } catch (e: AccountException) {
            return false
        } catch (e: Exception) {
            continue
        }
    }
    return false
}

private suspend fun AccountService.pushCall(method: String, request: com.google.protobuf.MessageLite, accountId: String): Boolean {
    val host = book.rellm.firstOrNull { it.id == accountId }?.host ?: return false
    val endpoint = runCatching { requireEndpoint(host) }.getOrNull() ?: return false
    return try {
        perform(accountId) { token -> rpc.callUnit(method, request, endpoint, token) }
        true
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        false
    }
}
