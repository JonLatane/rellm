package org.rellm.app.ui

import android.content.Intent
import android.provider.Settings
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * The "Push Notifications" setting (the Accounts panel's Settings tab, and the Settings page): whether new messages and subscription updates reach
 * this device while the app is closed. Nothing is shown for a build without a Firebase app. With the system's permission refused, it says so and
 * leads to the system's settings, where it can be given.
 */
@Composable
fun NotificationsSetting() {
    val model = LocalModel.current
    if (!model.push.available) return
    val prefs = model.prefs
    val context = LocalContext.current
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text("Notifications", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        ToggleRow("Push Notifications", prefs.pushEnabled) { model.push.setEnabled(it) }
        Text("New messages and subscription updates on the accounts that are switched on, even while the app is closed.", fontSize = 12.sp, color = LocalAppTheme.current.muted)
        if (prefs.pushEnabled && !model.push.notificationsAllowed) {
            Text("Notifications are turned off for this app in the system's settings.", fontSize = 12.sp, color = LocalAppTheme.current.muted)
            TextButton({
                runCatching {
                    context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                }
            }) { Text("Open Settings", fontSize = 12.sp, fontWeight = FontWeight.Medium) }
        }
    }
}
