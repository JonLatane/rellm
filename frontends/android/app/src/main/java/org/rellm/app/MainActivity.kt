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
        handle(intent)
        // Background audio shows a media notification, which Android 13+ allows only with the notification permission: ask the first time audio starts.
        val askForNotifications = registerForActivityResult(androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) { }
        lifecycleScope.launch {
            model.wantsNotificationPermission.collect { wants ->
                if (wants && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED
                ) askForNotifications.launch(android.Manifest.permission.POST_NOTIFICATIONS)
                // Once per start of the app: a refusal is respected (Android stops showing the prompt after two).
                if (wants) model.wantsNotificationPermission.value = false
            }
        }
        // Each time the app comes back to the foreground, re-read the server's branding if it is a while old.
        lifecycleScope.launch { repeatOnLifecycle(Lifecycle.State.STARTED) { model.refreshIfStale() } }
        // A video playing when the app is left carries on in the system's Picture in Picture window (set up in advance on Android 12+, which enters it by itself).
        lifecycleScope.launch { snapshotFlow { model.video.progress.isPlaying to model.video.aspect }.collect { model.video.pipParams()?.let { p -> runCatching { setPictureInPictureParams(p) } } } }
        setContent { CompositionLocalProvider(LocalInPictureInPicture provides inPip) { AppRoot(model) } }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        inPip = isInPictureInPictureMode
        // Leaving the window with the activity no longer started means the window's own close button ended the video.
        model.video.onPipChanged(isInPictureInPictureMode, stopped = !isInPictureInPictureMode && !lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED))
    }

    /** Before Android 12 the system doesn't enter Picture in Picture on its own when the app is left: do it for a playing video. */
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) model.video.enterSystemPip(this)
    }

    override fun onStop() {
        super.onStop()
        // A video is paused when the app goes behind others (its place is kept) unless it is in the Picture in Picture window.
        if (!isInPictureInPictureMode) model.video.onAppStopped()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handle(intent)
    }

    /** The finish of a Mastodon sign-in arrives as `<application ID>:/oauth/mastodon?code=...`. */
    private fun handle(intent: Intent?) {
        val data = intent?.data ?: return
        if (data.scheme == packageName && data.path == "/oauth/mastodon") model.mastodonCallback(data)
    }
}
