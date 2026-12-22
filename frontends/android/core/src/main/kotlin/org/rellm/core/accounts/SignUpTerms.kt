package org.rellm.core.accounts

import org.rellm.core.ServerEndpoint
import rellm.ServerConfigurationOuterClass

/**
 * What someone agrees to before making an account on a server: its description, privacy policy and media policy, as the web app's Create Account
 * confirmation shows them. A blank one is left out. (The iOS twin is `SignUpTerms`.)
 */
data class SignUpTerms(
    val serverName: String,
    val sections: List<Section>,
    /** The versions shown, recorded with the new account. */
    val privacyVersion: com.google.protobuf.Timestamp? = null,
    val mediaVersion: com.google.protobuf.Timestamp? = null,
) {
    /** [title] is empty for the description, which has no heading. */
    data class Section(val title: String, val markdown: String)

    companion object {
        fun of(configuration: ServerConfigurationOuterClass.ServerConfiguration, host: String): SignUpTerms {
            val info = configuration.serverInfo
            val sections = listOf("" to info.description, "Privacy Policy" to info.privacyPolicy, "Media Policy" to info.mediaPolicy)
                .filter { it.second.isNotBlank() }
                .map { Section(it.first, it.second.trim()) }
            return SignUpTerms(
                info.name.ifBlank { host }, sections,
                info.privacyPolicyUpdatedAt.takeIf { info.hasPrivacyPolicyUpdatedAt() },
                info.mediaPolicyUpdatedAt.takeIf { info.hasMediaPolicyUpdatedAt() },
            )
        }
    }
}

/** Asked of the server the reader is about to sign up on, so like `CreateAccount` it is one approved call. Throws if the server can't say: no account without the terms. */
suspend fun AccountService.signUpTerms(host: String): SignUpTerms {
    val endpoint = ServerEndpoint(host) ?: throw AccountException(AccountError.UNKNOWN_ACCOUNT)
    val configuration = rpc.call("GetServerConfiguration", com.google.protobuf.Empty.getDefaultInstance(), endpoint, approving = true) {
        ServerConfigurationOuterClass.ServerConfiguration.parseFrom(it)
    }
    return SignUpTerms.of(configuration, endpoint.host)
}
