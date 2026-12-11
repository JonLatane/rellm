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
import org.rellm.app.ui.AppRoot

class MainActivity : ComponentActivity() {
    private lateinit var model: AppModel

    override fun onCreate(savedInstanceState: Bundle?) {
        setTheme(R.style.Theme_Rellm_Splash)
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        model = (application as RellmApplication).model
        model.start()
        handle(intent)
        // Each time the app comes back to the foreground, re-read the server's branding if it is a while old.
        lifecycleScope.launch { repeatOnLifecycle(Lifecycle.State.STARTED) { model.refreshIfStale() } }
        setContent { AppRoot(model) }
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
