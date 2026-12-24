package org.rellm.core.accounts

import java.net.URI

/**
 * The conversation a tapped push notification is about, read from the link the server puts in it (`web_push/mod.rs`):
 * `/messages?messaging_group=<id>#message-<id>` (a message), `/messages?fulfillment_order=<id>` (a note on an order an admin handles)
 * or `/<username>?subscription=<id>#subscriptions` (a note on the reader's own subscription). The iOS app's `NotificationTarget`.
 */
data class NotificationTarget(
    /** The server's frontend host (with any port), lowercased. */
    val host: String,
    val conversation: Conversation,
    /** The user the push was sent to (`to=`), when the server says: what tells two accounts on one server apart. */
    val recipientUserId: String? = null,
) {
    sealed interface Conversation {
        data class Messages(val groupId: String) : Conversation
        data class Subscription(val id: String, val admin: Boolean) : Conversation
    }

    /**
     * The account to open the conversation as, or null while that can't be told (the inbox may still say who has it). Only the
     * recipient's, when the link names one; on the link's own server first -- a server can name itself otherwise than the address
     * the reader signed in through, and then whoever has the conversation, or the only candidate.
     */
    fun <A> account(accounts: List<A>, host: (A) -> String, userId: (A) -> String, holds: (A) -> Boolean): A? {
        val meant = if (recipientUserId == null) accounts else accounts.filter { userId(it) == recipientUserId }
        val candidates = meant.filter { host(it).equals(this.host, ignoreCase = true) }.ifEmpty { meant }
        return candidates.firstOrNull(holds) ?: candidates.singleOrNull()
    }

    companion object {
        fun parse(link: String): NotificationTarget? {
            val uri = runCatching { URI(link.trim()) }.getOrNull() ?: return null
            val name = uri.host?.lowercase()
            if (uri.scheme != "https" || name.isNullOrEmpty()) return null
            val query = (uri.rawQuery ?: "").split("&").associate { it.substringBefore('=') to it.substringAfter('=', "") }
            // (The web app writes another server's ID as `<id>@<host>`.)
            fun value(key: String): String? = query[key]?.substringBefore('@')?.takeIf { id -> id.isNotEmpty() && id.all { it.isLetterOrDigit() || it == '-' || it == '_' } }
            val conversation = if (uri.path == "/messages") {
                value("messaging_group")?.let { Conversation.Messages(it) } ?: value("fulfillment_order")?.let { Conversation.Subscription(it, admin = true) }
            } else {
                value("subscription")?.let { Conversation.Subscription(it, admin = false) }
            }
            return conversation?.let { NotificationTarget(if (uri.port >= 0) "$name:${uri.port}" else name, it, value("to")) }
        }
    }
}
