package org.rellm.app.push

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import org.rellm.app.BuildConfig
import org.rellm.app.MainActivity
import org.rellm.app.R
import org.rellm.core.accounts.NotificationTarget
import org.rellm.core.accounts.PushPayload

/** Draws a push as a system notification; tapping it opens the conversation its link names, else the link, in the app. */
object PushNotifier {
    /**
     * The plain `/messages` page of the app's own server when [url] points at a `/messages` page (`?...` or `#...` stripped), else null.
     * Messages lists every account's conversations on any server, so the tap is handed the app's own host -- always one the app knows --
     * rather than the push's: a server that names itself differently from the address the reader signed in through would otherwise send
     * the tap to the browser with the conversation selection gone.
     */
    internal fun messagesPage(url: String, ownHost: String): String? {
        val uri = runCatching { java.net.URI(url) }.getOrNull() ?: return null
        if (uri.scheme != "https" || uri.host.isNullOrEmpty() || (uri.path ?: "").trimEnd('/') != "/messages") return null
        return "https://$ownHost/messages"
    }

    /** Marks the intent of a tapped notification, whose link names a conversation to open. */
    const val EXTRA_NOTIFICATION = "org.rellm.app.NOTIFICATION"

    private const val CHANNEL = "messages"
    private const val TAG = "push"

    fun show(context: Context, payload: PushPayload) {
        val manager = NotificationManagerCompat.from(context)
        if (!manager.areNotificationsEnabled()) return
        if (android.os.Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        ensureChannel(context)

        // An explicit intent to this app's own activity: the link is data for the app to route (or hand to the browser), never somewhere else to start.
        val open = Intent(context, MainActivity::class.java).apply {
            // (A push with no usable link still opens Messages -- what every push is about -- on the app's own server.)
            // (A link naming a conversation is kept whole: `Nav.openNotification` reads it. Any other `/messages` link is the plain page.)
            val link = payload.url?.let { url -> if (NotificationTarget.parse(url) != null) url else messagesPage(url, BuildConfig.SERVER_HOST) ?: url }
                ?: "https://${BuildConfig.SERVER_HOST}/messages"
            putExtra(EXTRA_NOTIFICATION, true)
            action = Intent.ACTION_VIEW
            data = Uri.parse(link)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val id = (payload.url ?: payload.title).hashCode()
        val tap = PendingIntent.getActivity(context, id, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val appName = context.getString(R.string.app_name)
        // On the lock screen: the fact of a message, not its text.
        val publicVersion = NotificationCompat.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_stat_notify).setContentTitle(appName).setContentText("New message").build()
        val notification = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_notify)
            .setContentTitle(payload.title.ifEmpty { appName })
            .setContentText(payload.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(payload.body))
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(tap)
            .build()
        runCatching { manager.notify(TAG, id, notification) }
    }

    private fun ensureChannel(context: Context) {
        if (android.os.Build.VERSION.SDK_INT < 26) return
        val manager = context.getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL) != null) return
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "Messages", NotificationManager.IMPORTANCE_HIGH).apply { description = "New messages and subscription updates" })
    }
}
