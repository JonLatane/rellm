package org.rellm.app

import android.content.Context
import java.io.File

/**
 * The Play Store images job's made-up accounts (`org.rellm.core.accounts.DemoAccounts`). The job (`scripts/store/capture.py`) turns it on by
 * creating the marker file [MARKER] in the app's private files directory (`adb shell run-as <package> touch files/rellm-screenshot-demo`),
 * which only a *debuggable* build lets anyone do -- so a release build never has the mode, whatever is in its files. While it is on the app
 * keeps the accounts in memory (the Keystore is never read or written), sends nothing for them, and the Accounts panel says "Demo accounts".
 *
 * An admin can also turn it on from the Accounts panel's Debug tab ([Prefs.demoAccounts]), in any build: that is read once when the app
 * starts, and the panel is labeled the same way. Only the Debug tab (an admin's) sets it.
 */
object DemoMode {
    const val MARKER = "rellm-screenshot-demo"

    /** The screenshot job asked for it (a debuggable build with the marker file). */
    fun markerRequested(context: Context): Boolean = BuildConfig.DEBUG && File(context.filesDir, MARKER).exists()

    /** Either way of asking: the marker file, or the Debug tab's "Demo Accounts". */
    fun requested(context: Context, prefs: Prefs): Boolean = prefs.demoAccounts || markerRequested(context)
}
