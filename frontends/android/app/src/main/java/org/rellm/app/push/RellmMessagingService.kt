package org.rellm.app.push

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import org.rellm.app.RellmApplication
import org.rellm.core.accounts.PushPayload

/**
 * Firebase delivers here: a new registration token, and a data message from a Rellm server (a new message or subscription note). The server
 * sends data only (no `notification` block), so this always runs -- app open or closed -- and decides what to show.
 */
class RellmMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        (application as RellmApplication).model.push.tokenReceived(token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        val app = application as RellmApplication
        // With the app open the inbox stream has already updated the screen: a notification on top of it would only be noise (as on iOS).
        if (app.isInForeground) return
        // The reader switched "Push Notifications" off: a message already on its way (or a server that hasn't heard yet) shows nothing.
        if (!app.model.prefs.pushEnabled) return
        val payload = PushPayload.parse(message.data) ?: return
        PushNotifier.show(this, payload)
    }
}
