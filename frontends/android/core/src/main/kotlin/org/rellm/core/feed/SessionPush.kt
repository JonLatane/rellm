package org.rellm.core.feed

import java.time.Instant

/**
 * One push-notification registration a session made (`RefreshTokenMetadata.push_registrations`): where it delivers -- a browser's push
 * service, an app's bundle ID or package name -- never the secret endpoint or token, which the server doesn't send. The web app's
 * `Components.SessionPushRegistrations` and the iOS `SessionPushRegistration` say the same words.
 */
data class SessionPush(val kind: Kind, val target: String, val sandbox: Boolean, val createdAt: Instant?) {
    enum class Kind { WEB, APNS, FCM, OTHER }

    /** `Browser (fcm.googleapis.com)`, `iOS app (org.rellm.app, sandbox)`, `Android app (org.rellm.android)`. */
    val label: String get() {
        val name = when (kind) { Kind.WEB -> "Browser"; Kind.APNS -> "iOS app"; Kind.FCM -> "Android app"; Kind.OTHER -> "Device" }
        val details = listOfNotNull(target.trim().ifEmpty { null }, if (sandbox) "sandbox" else null)
        return if (details.isEmpty()) name else "$name (${details.joinToString(", ")})"
    }

    companion object {
        /** All of a session's registrations on one line, or null when it made none (nothing is shown then). */
        fun summary(registrations: List<SessionPush>): String? =
            if (registrations.isEmpty()) null else "Push notifications: " + registrations.joinToString("; ") { it.label }
    }
}
