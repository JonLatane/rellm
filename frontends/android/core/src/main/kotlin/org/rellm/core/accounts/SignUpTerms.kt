package org.rellm.core.accounts

import org.rellm.core.ServerEndpoint
import rellm.ServerConfigurationOuterClass

/**
 * What someone agrees to before making an account on a server: its description, privacy policy and media policy, as the web app's Create Account
 * confirmation shows them. A blank one is left out. (The iOS twin is `SignUpTerms`.)
 */
data class SignUpTerms(val serverName: String, val sections: List<Section>) {
    /** [title] is empty for the description, which has no heading. */
    data class Section(val title: String, val markdown: String)

    companion object {
        fun of(configuration: ServerConfigurationOuterClass.ServerConfiguration, host: String): SignUpTerms {
            val info = configuration.serverInfo
            val sections = listOf("" to info.description, "Privacy Policy" to info.privacyPolicy, "Media Policy" to info.mediaPolicy)
                .filter { it.second.isNotBlank() }
                .map { Section(it.first, it.second.trim()) }
            return SignUpTerms(info.name.ifBlank { host }, sections)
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
