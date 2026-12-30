package org.rellm.app

import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.launch
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import android.content.res.Configuration
import org.rellm.app.ui.AppRoot
import org.rellm.app.ui.LocalInPictureInPicture

class MainActivity : ComponentActivity() {
    private lateinit var model: AppModel
    private var inPip by mutableStateOf(false)

    override fun onCreate(savedInstanceState: Bundle?) {
        setTheme(R.style.Theme_Rellm_Splash)
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        model = (application as RellmApplication).model
        model.start()
        // A launch intent is handled once: not again when the activity is recreated (rotation, a process brought back), nor when it is relaunched
        // from Recents -- where the intent is the original one, so a finished share would start another post, or an old link override where the
        // reader had got to.
        if (savedInstanceState == null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) handle(intent)
        // Background audio shows a media notification, which Android 13+ allows only with the notification permission: ask the first time audio starts.
        val askForNotifications = registerForActivityResult(androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) { model.push.refreshPermission() }
        // Asked once, ever: whatever the reader answers (or if they dismiss it) is respected, and choosing audio again doesn't ask again -- playback
        // works without it, and they can grant it in the system settings.
        val prompts = getSharedPreferences("prompts", MODE_PRIVATE)
        lifecycleScope.launch {
            model.wantsNotificationPermission.collect { wants ->
                if (wants && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !prompts.getBoolean(NOTIFICATIONS_ASKED, false) &&
                    checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED
                ) {
                    prompts.edit().putBoolean(NOTIFICATIONS_ASKED, true).apply()
                    askForNotifications.launch(android.Manifest.permission.POST_NOTIFICATIONS)
                }
                if (wants) model.wantsNotificationPermission.value = false
            }
        }
        // Push notifications need the same permission: asked once, the first time a signed-in account could use them; and whenever the reader switches
        // "Push Notifications" on without it (then even if asked before -- the system may answer without a dialog, and the setting says what to do).
        model.push.onWantsPermission = { model.wantsNotificationPermission.value = true }
        // An account that was already signed in when the activity started asked before this hook existed: ask again now.
        model.push.askIfNeeded()
        lifecycleScope.launch {
            model.push.askForPermissionNow.collect { now ->
                if (now) {
                    model.push.askForPermissionNow.value = false
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                        askForNotifications.launch(android.Manifest.permission.POST_NOTIFICATIONS)
                    }
                }
            }
        }
        // Each time the app comes back to the foreground, re-read the server's branding if it is a while old, and the notification permission (it can be changed in the system's settings).
        lifecycleScope.launch { repeatOnLifecycle(Lifecycle.State.STARTED) { model.push.refreshPermission(); model.refreshIfStale(); model.keepSessionsAlive() } }
        // A video playing when the app is left carries on in the system's Picture in Picture window (set up in advance on Android 12+, which enters it by itself).
        lifecycleScope.launch { snapshotFlow { Triple(model.video.progress.isPlaying, model.video.aspect, model.video.presented) }.collect { model.video.pipParams()?.let { p -> runCatching { setPictureInPictureParams(p) } } } }
        setContent { CompositionLocalProvider(LocalInPictureInPicture provides inPip) { AppRoot(model) } }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        inPip = isInPictureInPictureMode
        // Leaving the window with the activity no longer started means the window's own close button ended the video.
        model.video.onPipChanged(isInPictureInPictureMode, stopped = !isInPictureInPictureMode && !lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED))
    }

    /** Before Android 12 the system doesn't enter Picture in Picture on its own when the app is left: do it for a playing video. */
    /** Ctrl+1...Ctrl+9 open the first nine tabs and Ctrl+Shift+S shows or hides the sidebar (the iOS app's Cmd+1...9 and Ctrl+Cmd+S), with a keyboard attached. */
    override fun onKeyShortcut(keyCode: Int, event: android.view.KeyEvent): Boolean {
        if (!event.isCtrlPressed) return super.onKeyShortcut(keyCode, event)
        when {
            keyCode in android.view.KeyEvent.KEYCODE_1..android.view.KeyEvent.KEYCODE_9 && !event.isShiftPressed ->
                model.shortcuts.tryEmit(keyCode - android.view.KeyEvent.KEYCODE_1)
            keyCode == android.view.KeyEvent.KEYCODE_S && event.isShiftPressed -> model.shortcuts.tryEmit(org.rellm.app.SHORTCUT_SIDEBAR)
            else -> return super.onKeyShortcut(keyCode, event)
        }
        return true
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) model.video.enterSystemPip(this)
    }

    override fun onStart() {
        super.onStart()
        model.video.onAppStarted()
    }

    override fun onStop() {
        super.onStop()
        // A video is paused when the app goes behind others (its place is kept) unless it is in the Picture in Picture window.
        if (!isInPictureInPictureMode) model.video.onAppStopped()
        model.browser.pause()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handle(intent)
    }

    /**
     * What the system hands the app: the finish of a Mastodon sign-in (`<application ID>:/oauth/mastodon?code=...`), a link to a post or event on
     * this app's server, or something shared to it (text, a link, pictures, videos), which starts a post.
     */
    private fun handle(intent: Intent?) {
        intent ?: return
        val data = intent.data
        when (intent.action) {
            Intent.ACTION_VIEW -> {
                if (data == null) return
                if (data.scheme == packageName && data.path == "/oauth/mastodon") model.mastodonCallback(data)
                else if (data.scheme == "https") {
                    // The end of a sign-in through the server's own web page (`/auth/app/<payload>`) is the Accounts panel's, not a page to show.
                    val signIn = org.rellm.core.accounts.BrowserSignInLink.payload(data.toString(), model.endpoint.host)
                    if (signIn != null) model.browserSignInLink(signIn)
                    else if (intent.getBooleanExtra(org.rellm.app.push.PushNotifier.EXTRA_NOTIFICATION, false)) model.openNotification(data.toString())
                    else model.openIncomingLink(data.toString())
                }
            }
            Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> {
                // Any app can send to this activity: what it sends is read defensively -- text as any CharSequence (styled text too), files only
                // as URIs of the declared type -- and a malformed extra is a share with nothing in it, not a crash.
                val text = runCatching { intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString() }.getOrNull()?.takeIf { it.isNotBlank() }
                val files = runCatching {
                    if (intent.action == Intent.ACTION_SEND) listOfNotNull(androidx.core.content.IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, android.net.Uri::class.java))
                    else androidx.core.content.IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, android.net.Uri::class.java).orEmpty().filterNotNull()
                }.getOrDefault(emptyList())
                if (text != null || files.isNotEmpty()) model.shareIn(AppModel.SharedContent(text, files.take(10)))
            }
        }
    }

    private companion object {
        const val NOTIFICATIONS_ASKED = "notificationsAsked"
    }
}
