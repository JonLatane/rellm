package org.rellm.core.accounts

import com.google.protobuf.Empty
import com.google.protobuf.Timestamp
import org.rellm.core.ServerEndpoint
import rellm.Authentication
import rellm.ServerConfigurationOuterClass
import rellm.Users

/**
 * Policies a signed-in account has yet to accept (`User.pending_policies`): what changed on its server since it last did.
 * (The iOS twin is `PolicyUpdate`.)
 */
data class PolicyUpdate(
    val accountId: String,
    val host: String,
    val username: String,
    val serverName: String,
    val sections: List<SignUpTerms.Section>,
    val privacyVersion: Timestamp?,
    val mediaVersion: Timestamp?,
) {
    companion object {
        /** Null when nothing pending has text to show. */
        fun of(
            account: RellmAccount,
            pending: Users.PendingPolicies,
            configuration: ServerConfigurationOuterClass.ServerConfiguration,
        ): PolicyUpdate? {
            val info = configuration.serverInfo
            val privacy = info.privacyPolicyUpdatedAt.takeIf { pending.hasPrivacyPolicyUpdatedAt() && info.hasPrivacyPolicyUpdatedAt() }
            val media = info.mediaPolicyUpdatedAt.takeIf { pending.hasMediaPolicyUpdatedAt() && info.hasMediaPolicyUpdatedAt() }
            val sections = listOfNotNull(
                privacy?.let { SignUpTerms.Section("Privacy Policy", info.privacyPolicy.trim()) },
                media?.let { SignUpTerms.Section("Media Policy", info.mediaPolicy.trim()) },
            ).filter { it.markdown.isNotEmpty() }
            if (sections.isEmpty()) return null
            return PolicyUpdate(account.id, account.host, account.username, info.name.ifBlank { account.host }, sections, privacy, media)
        }
    }
}

/** What this account has to accept, null when nothing. */
suspend fun AccountService.policyUpdate(accountId: String): PolicyUpdate? {
    val account = book.rellm.firstOrNull { it.id == accountId } ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
    val endpoint = ServerEndpoint(account.host) ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
    val user = perform(accountId) { token ->
        rpc.call("GetCurrentUser", Empty.getDefaultInstance(), endpoint, accessToken = token) { Users.User.parseFrom(it) }
    }
    if (!user.hasPendingPolicies()) return null
    val configuration = rpc.call("GetServerConfiguration", Empty.getDefaultInstance(), endpoint) {
        ServerConfigurationOuterClass.ServerConfiguration.parseFrom(it)
    }
    return PolicyUpdate.of(account, user.pendingPolicies, configuration)
}

/** The first signed-in, switched-on account with something to accept. A server that can't be asked is skipped. */
suspend fun AccountService.pendingPolicyUpdate(): PolicyUpdate? {
    if (isDemo) return null
    for (account in book.rellm.filter { it.enabled && !it.needsPassword }) {
        val update = try {
            policyUpdate(account.id)
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            null
        }
        if (update != null) return update
    }
    return null
}

/** Accepts the versions [update] showed. `policy_changed` (changed again meanwhile) is thrown like any other refusal. */
suspend fun AccountService.acceptPolicies(update: PolicyUpdate) {
    val endpoint = ServerEndpoint(update.host) ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
    val request = Authentication.AcceptPoliciesRequest.newBuilder()
    update.privacyVersion?.let { request.privacyPolicyUpdatedAt = it }
    update.mediaVersion?.let { request.mediaPolicyUpdatedAt = it }
    perform(update.accountId) { token ->
        rpc.call("AcceptPolicies", request.build(), endpoint, accessToken = token) { Users.User.parseFrom(it) }
    }
}
