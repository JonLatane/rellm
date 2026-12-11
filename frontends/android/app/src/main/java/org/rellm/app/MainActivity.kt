package org.rellm.app

import android.content.Intent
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
        // Each time the app comes back to the foreground, re-read the server's branding if it is a while old.
        lifecycleScope.launch { repeatOnLifecycle(Lifecycle.State.STARTED) { model.refreshIfStale() } }
        setContent { CompositionLocalProvider(LocalInPictureInPicture provides inPip) { AppRoot(model) } }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        inPip = isInPictureInPictureMode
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
