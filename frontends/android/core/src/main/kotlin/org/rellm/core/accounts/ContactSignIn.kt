package org.rellm.core.accounts

import org.rellm.core.RpcException
import org.rellm.core.ServerEndpoint
import rellm.Authentication
import rellm.ServerConfigurationOuterClass
import rellm.ServerConfigurationOuterClass.AuthenticationFeature
import rellm.ServerConfigurationOuterClass.ContactProtocol

// Signing in with a one-time code texted or emailed to a verified contact method -- the web app's `Shared.AccountsPanel.ContactAuth`, ported rule for rule
// (and the iOS app's `ContactSignIn.swift`). A login is two `Login` requests (see `LoginRequest` in `authentication.proto`): the first, with no code, makes
// the server send one and answers with only a `VerificationChallenge`; the second repeats it with the code and signs in.

/** How the reader signs in to a Rellm server. */
enum class ContactLoginMethod(val label: String) { PASSWORD("Password"), SMS("Text message"), EMAIL("Email") }

/** A phone number or email address to be sent a sign-in code. */
sealed interface ContactLogin {
    data class Sms(val phone: String) : ContactLogin
    data class Email(val address: String) : ContactLogin
}

/** A code has been sent (or, to keep it from telling which numbers have accounts, would have been). */
data class VerificationChallenge(
    /** The `tel:`/`mailto:` values the code went to. */
    val sentTo: List<String>, val expiresAtMillis: Long? = null, val resendAvailableAtMillis: Long? = null,
) {
    companion object {
        fun of(proto: Authentication.VerificationChallenge) = VerificationChallenge(
            proto.sentToList, if (proto.hasExpiresAt()) proto.expiresAt.toMillis() else null,
            if (proto.hasResendAvailableAt()) proto.resendAvailableAt.toMillis() else null,
        )
    }
}

/** What a code sign-in request came back with. */
sealed interface ContactSignInResult {
    /** The first phase: ask for the code. */
    data class Challenge(val challenge: VerificationChallenge) : ContactSignInResult
    data class SignedIn(val account: RellmAccount) : ContactSignInResult
}

/**
 * Where the add-account form offers to sign in or create an account by typing into the app: a password, or a texted or emailed code.
 * Only the app's own server, as on the web (`AccountsPanel.isMainServer`); any other is signed in to through its own page
 * ("Sign in from <server>"), so its password is never typed here. [otherHostsAllowed] is the Debug tab's override.
 */
object PasswordSignIn {
    fun isOffered(server: String, ownHost: String, otherHostsAllowed: Boolean): Boolean = otherHostsAllowed || server.equals(ownHost, ignoreCase = true)
}

object ContactAuth {
    /**
     * The login methods a server offers, in display order. Password is always offered (the proto treats `LOGIN_WITH_PASSWORD` as implied); text and email only
     * when the feature is on *and* the server can send that kind of message (`supported_contact_protocols`) -- an admin can list the feature before wiring up a
     * provider.
     */
    fun loginMethods(features: Collection<AuthenticationFeature>, protocols: Collection<ContactProtocol>): List<ContactLoginMethod> {
        val methods = mutableListOf(ContactLoginMethod.PASSWORD)
        if (AuthenticationFeature.LOGIN_WITH_SMS in features && ContactProtocol.CONTACT_PROTOCOL_TEL in protocols) methods += ContactLoginMethod.SMS
        if (AuthenticationFeature.LOGIN_WITH_EMAIL in features && ContactProtocol.CONTACT_PROTOCOL_MAILTO in protocols) methods += ContactLoginMethod.EMAIL
        return methods
    }

    private fun Char.isAsciiDigit() = this in '0'..'9'

    /** Codes are 6 digits: keep only digits (pasting "123 456" works) and cap the length. */
    fun sanitizeCode(raw: String): String = raw.filter { it.isAsciiDigit() }.take(6)

    fun codeIsComplete(code: String) = code.length == 6 && code.all { it.isAsciiDigit() }

    /** The phone number as the API wants it (E.164): spaces, dashes, dots, parentheses and a leading `tel:` dropped. */
    fun normalizePhone(raw: String): String {
        var text = raw.trim()
        if (text.lowercase().startsWith("tel:")) text = text.drop(4)
        return text.filter { it !in " -.() " }
    }

    /** E.164: `+`, then 8 to 15 digits, not starting with 0. */
    fun phoneLooksValid(raw: String): Boolean {
        val phone = normalizePhone(raw)
        if (!phone.startsWith("+")) return false
        val digits = phone.drop(1)
        return digits.length in 8..15 && digits.all { it.isAsciiDigit() } && digits.first() != '0'
    }

    fun emailValue(raw: String): String {
        val text = raw.trim()
        return if (text.lowercase().startsWith("mailto:")) text.drop(7) else text
    }

    /** Deliberately loose (the server is the judge): one `@`, something on each side, a dot inside the domain, no spaces. */
    fun emailLooksValid(raw: String): Boolean {
        val value = emailValue(raw)
        val parts = value.split('@')
        if (parts.size != 2 || parts[0].isEmpty() || value.contains(' ')) return false
        val domain = parts[1]
        return domain.contains('.') && !domain.startsWith(".") && !domain.endsWith(".")
    }

    /** Whether the phone/email typed for [method] can be sent a code: it looks right and the consent box is checked. */
    fun canSendCode(method: ContactLoginMethod, contact: String, consent: Boolean): Boolean {
        if (!consent) return false
        return when (method) {
            ContactLoginMethod.SMS -> phoneLooksValid(contact)
            ContactLoginMethod.EMAIL -> emailLooksValid(contact)
            ContactLoginMethod.PASSWORD -> false
        }
    }

    /** The request's contact value for a method, normalized as the server wants it; null for password. */
    fun contact(method: ContactLoginMethod, typed: String): ContactLogin? = when (method) {
        ContactLoginMethod.SMS -> ContactLogin.Sms(normalizePhone(typed))
        ContactLoginMethod.EMAIL -> ContactLogin.Email(emailValue(typed))
        ContactLoginMethod.PASSWORD -> null
    }

    /** The consent text under the phone/email field (the web app's `loginConsentCheckbox`). */
    fun consentText(method: ContactLoginMethod): String = when (method) {
        ContactLoginMethod.EMAIL -> "I agree to receive sign-in codes by email, including this one."
        else -> "I agree to receive sign-in codes by text message, including this one. Message and data rates may apply. Reply STOP to opt out."
    }

    /** "We sent a code to ..." -- the `tel:`/`mailto:` values, scheme dropped. */
    fun sentToLabel(sentTo: List<String>): String = sentTo.joinToString(" and ") { value ->
        when {
            value.startsWith("tel:") -> value.drop(4)
            value.startsWith("mailto:") -> value.drop(7)
            else -> value
        }
    }

    /** Whole seconds as `m:ss`; negative counts as zero. */
    fun formatCountdown(totalSeconds: Int): String {
        val seconds = maxOf(0, totalSeconds)
        return "${seconds / 60}:" + (seconds % 60).toString().padStart(2, '0')
    }

    private fun secondsUntil(targetMillis: Long, nowMillis: Long): Int = Math.ceil((targetMillis - nowMillis) / 1000.0).toInt()

    /** Whole seconds (rounded up) until a new code may be asked for; 0 once it may, or when the server didn't say. */
    fun resendSecondsLeft(challenge: VerificationChallenge, nowMillis: Long): Int {
        val available = challenge.resendAvailableAtMillis ?: return 0
        return maxOf(0, secondsUntil(available, nowMillis))
    }

    /** "Code expires in 9:41.", or a prompt for a new code once it has; null when the server gave no expiry. */
    fun expiryNote(challenge: VerificationChallenge, nowMillis: Long): String? {
        val expires = challenge.expiresAtMillis ?: return null
        val left = secondsUntil(expires, nowMillis)
        return if (left <= 0) "This code has expired. Send a new one." else "Code expires in ${formatCountdown(left)}."
    }

    /** Friendly wording for the server's SMS/email error codes; null for anything else, so callers fall back to their own. */
    fun friendlyMessage(code: String): String? = when (code) {
        "incorrect_code" -> "That code isn't right. Check it and try again."
        "verification_expired" -> "That code has expired. Send a new one."
        "too_many_attempts" -> "Too many wrong codes. Send a new code and try again."
        "verification_recently_sent" -> "A code was just sent. Wait a minute before asking for another."
        "no_verification_in_progress" -> "No code is waiting for that. Send a new one."
        "login_with_sms_not_enabled" -> "This server doesn't allow signing in by text message."
        "login_with_email_not_enabled" -> "This server doesn't allow signing in by email."
        "contact_consent_not_granted" -> "Check the box to agree to receive a verification code."
        "email_must_be_a_valid_address", "invalid_email_address" -> "That email address doesn't look right."
        "too_many_verification_requests" -> "Too many codes requested. Wait a while and try again."
        "multiple_accounts_for_contact" -> "More than one account uses that phone number or email. Sign in with your username and password instead."
        "value_must_be_a_tel_or_mailto_url" -> "That phone number or email address doesn't look right."
        "verification_not_configured" -> "This server can't send text messages right now."
        "email_verification_not_configured" -> "This server can't send email right now."
        "sms_email_login_not_implemented_yet" -> "This server doesn't support signing in this way yet."
        "login_request_required" -> "Something went wrong with that request. Please try again."
        else -> null
    }

    /** [friendlyMessage] for what a failed request says, when it is a code the server uses for this. */
    fun friendlyMessage(error: Throwable): String? = (error as? RpcException)?.serverMessage?.let(::friendlyMessage)

    /** The `Login` request for a code sign-in: the first phase without [code], the second with it. [consent] goes on both. */
    fun loginRequest(contact: ContactLogin, code: String?, consent: Boolean, deviceName: String?): Authentication.LoginRequest {
        val login = Authentication.LoginRequest.newBuilder()
        when (contact) {
            is ContactLogin.Sms -> {
                val sms = Authentication.SMSLoginRequest.newBuilder().setPhoneNumber(contact.phone).setConsentToContact(consent)
                if (!code.isNullOrEmpty()) sms.code = code
                if (deviceName != null) sms.deviceName = deviceName
                login.sms = sms.build()
            }
            is ContactLogin.Email -> {
                val email = Authentication.EmailLoginRequest.newBuilder().setEmail(contact.address).setConsentToContact(consent)
                if (!code.isNullOrEmpty()) email.code = code
                if (deviceName != null) email.deviceName = deviceName
                login.email = email.build()
            }
        }
        return login.build()
    }
}

/**
 * Signs in with a one-time code texted or emailed to a verified contact method: with no [code] the server sends one and this answers
 * [ContactSignInResult.Challenge]; repeated with the code, it signs in. [consent] is the form's "I agree to receive sign-in codes" box, sent on both phases.
 */
suspend fun AccountService.signIn(host: String, contact: ContactLogin, code: String?, consent: Boolean): ContactSignInResult {
    val login = ContactAuth.loginRequest(contact, code, consent, deviceName)
    val response = rpc.call("Login", login, requireEndpoint(host), approving = true) { Authentication.RefreshTokenResponse.parseFrom(it) }
    if (response.hasVerificationChallenge() && response.refreshToken.token.isEmpty()) {
        return ContactSignInResult.Challenge(VerificationChallenge.of(response.verificationChallenge))
    }
    return ContactSignInResult.SignedIn(adoptSignIn(response, host))
}

/** The ways a server lets people sign in ([ContactAuth.loginMethods]); a server that can't say offers the password alone. */
suspend fun AccountService.loginMethods(host: String): List<ContactLoginMethod> = discoveredLoginMethods(host) ?: listOf(ContactLoginMethod.PASSWORD)

/** The same, but null when the server couldn't be asked (a timeout, being cancelled): a caller that remembers the answer remembers only a real one. */
suspend fun AccountService.discoveredLoginMethods(host: String): List<ContactLoginMethod>? {
    val endpoint = ServerEndpoint(host) ?: return null
    val configuration = try {
        rpc.call("GetServerConfiguration", com.google.protobuf.Empty.getDefaultInstance(), endpoint, approving = true) {
            ServerConfigurationOuterClass.ServerConfiguration.parseFrom(it)
        }
    } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { return null }
    return ContactAuth.loginMethods(configuration.authenticationFeaturesList, configuration.supportedContactProtocolsList)
}
