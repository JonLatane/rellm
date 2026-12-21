package org.rellm.app

import android.content.Context
import java.io.File

/**
 * The Play Store images job's made-up accounts (`org.rellm.core.accounts.DemoAccounts`). The job (`scripts/store/capture.py`) turns it on by
 * creating the marker file [MARKER] in the app's private files directory (`adb shell run-as <package> touch files/rellm-screenshot-demo`),
 * which only a *debuggable* build lets anyone do -- so a release build never has the mode, whatever is in its files. While it is on the app
 * keeps the accounts in memory (the Keystore is never read or written), sends nothing for them, and the Accounts panel says "Demo accounts".
 */
object DemoMode {
    const val MARKER = "rellm-screenshot-demo"

    fun requested(context: Context): Boolean = BuildConfig.DEBUG && File(context.filesDir, MARKER).exists()
}
