package org.rellm.core.federation

import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64

/** PKCE (RFC 7636) for Mastodon's OAuth: the app never sees the password, and a stolen code is useless without the verifier. */
object Pkce {
    private val random = SecureRandom()
    private val b64 = Base64.getUrlEncoder().withoutPadding()

    fun verifier(): String = randomToken(32)

    fun state(): String = randomToken(16)

    fun challenge(verifier: String): String = b64.encodeToString(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray(Charsets.US_ASCII)))

    private fun randomToken(bytes: Int): String = ByteArray(bytes).also(random::nextBytes).let(b64::encodeToString)
}
