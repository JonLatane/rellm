package org.rellm.app.push

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.app.NotificationManagerCompat
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.FirebaseMessaging
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.rellm.app.BuildConfig
import org.rellm.app.Prefs
import org.rellm.core.accounts.AccountService
import org.rellm.core.accounts.PushDevice
import org.rellm.core.accounts.syncPush

/**
 * Push notifications on this device: asks Firebase for this install's token and keeps it registered (`RegisterFcmDevice`) with the server of every
 * signed-in, switched-on Rellm account -- and unregistered from the rest -- so a new message or fulfillment note reaches the phone while the app is
 * closed. The iOS app's `PushCenter`; which accounts get what is `AccountService.syncPush`'s pure plan.
 *
 * A build without a Firebase app (see `brand.properties`) has no push at all: [available] is false and nothing here touches Firebase.
 */
class PushCenter(private val context: Context, private val accounts: AccountService, private val prefs: Prefs, private val scope: CoroutineScope) {
    /** Whether this build can receive pushes (its brand has a Firebase app). */
    val available: Boolean = BuildConfig.FIREBASE_PROJECT_ID.isNotEmpty() && BuildConfig.FIREBASE_APP_ID.isNotEmpty() &&
        BuildConfig.FIREBASE_API_KEY.isNotEmpty() && BuildConfig.FIREBASE_SENDER_ID.isNotEmpty()

    /** Whether the system lets the app post notifications now (Android 13+ asks; any version lets the reader turn them off in the system's settings). */
    var notificationsAllowed by mutableStateOf(readAllowed())
        private set

    /** Set when the reader just switched pushes on without the permission: the activity asks for it even if it asked before (the system may then say no without a dialog). */
    val askForPermissionNow = MutableStateFlow(false)

    private val store = context.getSharedPreferences("push", Context.MODE_PRIVATE)
    private val mutex = Mutex()
    @Volatile private var token: String? = null
    private var started = false

    fun start() {
        if (!available || started) return
        started = true
        try {
            // (No google-services plugin: the brand's own values, so a build with none never loads Firebase's configuration.)
            if (FirebaseApp.getApps(context).isEmpty()) {
                FirebaseApp.initializeApp(
                    context,
                    FirebaseOptions.Builder()
                        .setProjectId(BuildConfig.FIREBASE_PROJECT_ID)
                        .setApplicationId(BuildConfig.FIREBASE_APP_ID)
                        .setApiKey(BuildConfig.FIREBASE_API_KEY)
                        .setGcmSenderId(BuildConfig.FIREBASE_SENDER_ID)
                        .build(),
                )
            }
            // The token is asked of Firebase at every launch (it can change), even while pushes are off, so an unregister that failed earlier can be retried.
            FirebaseMessaging.getInstance().token.addOnCompleteListener { if (it.isSuccessful) tokenReceived(it.result) }
        } catch (e: Exception) {
            // No Play services, or a malformed brand value: no push on this device; the rest of the app is unaffected. (Only the kind is logged.)
            android.util.Log.w(TAG, "push unavailable: ${e.javaClass.simpleName}")
            return
        }
        // Accounts signed in or out, switched on or off, their session ended, or a new session started under the same account (its refresh token
        // changed: a registration belongs to the session that made it): registrations follow.
        scope.launch {
            accounts.bookFlow
                .map { book -> book.rellm.map { listOf(it.id, it.enabled, it.needsPassword, it.refreshToken) } }
                .distinctUntilChanged()
                .collect { sync(); askIfNeeded() }
        }
        // A sign-out that ended on an account a newer sign-in had taken over: that sign-in's sync was skipped while the sign-out ran.
        scope.launch { accounts.pushResync.drop(1).collect { sync() } }
    }

    /** Firebase handed out a (new) token. The one it replaced is taken off the servers (it is remembered until that has been tried). */
    fun tokenReceived(newToken: String) {
        if (!available || newToken.isBlank()) return
        val previous = store.getString(KEY_TOKEN, null)
        if (previous != null && previous != newToken) synchronized(storeLock) { store.edit().putStringSet(KEY_RETIRING, retiringTokens() + previous).apply() }
        store.edit().putString(KEY_TOKEN, newToken).apply()
        token = newToken
        sync()
    }

    /** The reader's "Push Notifications" switch. */
    fun setEnabled(on: Boolean) {
        prefs.choosePushEnabled(on)
        refreshPermission()
        if (on && !notificationsAllowed) askForPermissionNow.value = true
        sync()
    }

    /** The app came back to the foreground, or the permission question was answered: read the permission again (it can change in the system's settings). */
    fun refreshPermission() {
        val allowed = readAllowed()
        if (allowed != notificationsAllowed) { notificationsAllowed = allowed; sync() }
    }

    private fun readAllowed(): Boolean = NotificationManagerCompat.from(context).areNotificationsEnabled()

    /** Whether a first-time permission prompt is worth showing: pushes can reach an account and the system would otherwise drop them. */
    fun wantsPermission(): Boolean = available && prefs.pushEnabled && !notificationsAllowed && accounts.book.rellm.any { it.enabled && !it.needsPassword }

    fun askIfNeeded() { if (wantsPermission()) onWantsPermission?.invoke() }

    /** Told when a signed-in account makes the permission worth asking for (the activity asks, once ever). */
    var onWantsPermission: (() -> Unit)? = null

    private fun sync() {
        if (!available) return
        scope.launch {
            mutex.withLock {
                val current = token ?: store.getString(KEY_TOKEN, null)
                val device = current?.let { PushDevice(it, context.packageName) }
                val retiring = retiringTokens().map { PushDevice(it, context.packageName) }
                val retired = accounts.syncPush(device, enabled = prefs.pushEnabled && notificationsAllowed, retiring = retiring)
                // Each is remembered until every server has let go of *it*: one that couldn't be reached is asked again at the next sync, whatever else rotated since.
                if (retired.isNotEmpty()) synchronized(storeLock) { store.edit().putStringSet(KEY_RETIRING, retiringTokens() - retired).apply() }
            }
        }
    }

    /** Guards the read-modify-write of the persisted retiring set: a token Firebase hands out mid-sync must not be erased by that sync's own write. */
    private val storeLock = Any()

    private fun retiringTokens(): Set<String> = synchronized(storeLock) { store.getStringSet(KEY_RETIRING, null)?.toSet() ?: emptySet() }

    private companion object {
        const val TAG = "Push"
        const val KEY_TOKEN = "token"
        const val KEY_RETIRING = "retiring_tokens"
    }
}
