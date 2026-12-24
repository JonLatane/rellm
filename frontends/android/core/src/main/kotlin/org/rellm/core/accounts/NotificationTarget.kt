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
     * The account to open the conversation as, or null while that can't be told (the inbox may still say who has it). User and
     * conversation IDs mean something only on the server that sent the push, so: only the recipient's accounts, when the link
     * names one, and of those only the ones on that server -- signed in at the link's host; else at a server that says the
     * link's host is its public address ([frontendHost]); else on a subdomain or parent domain of it (a user's own site).
     * Never an unrelated server's. Then whoever has the conversation, or the only one.
     */
    fun <A> account(accounts: List<A>, host: (A) -> String, userId: (A) -> String, frontendHost: (A) -> String?, holds: (A) -> Boolean): A? {
        val meant = if (recipientUserId == null) accounts else accounts.filter { userId(it) == recipientUserId }
        fun name(account: A) = host(account).lowercase()
        val onServer = meant.filter { name(it) == this.host }
            .ifEmpty { meant.filter { frontendHost(it)?.lowercase() == this.host } }
            .ifEmpty { meant.filter { name(it).endsWith(".${this.host}") || this.host.endsWith(".${name(it)}") } }
        return onServer.firstOrNull(holds) ?: onServer.singleOrNull()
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
