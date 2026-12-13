package org.rellm.core.accounts

import kotlinx.coroutines.runBlocking
import org.rellm.core.HttpRequest
import org.rellm.core.HttpResponse
import org.rellm.core.HttpTransport
import org.rellm.core.RellmRpc
import rellm.Authentication
import rellm.ServerConfigurationOuterClass.AuthenticationFeature
import rellm.ServerConfigurationOuterClass.ContactProtocol
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** The text/email code sign-in: the web app's `ContactAuth` rules and the two-phase `Login` exchange. */
class ContactSignInTests {
    private class MemoryStore : SecretStore {
        var text: String? = null
        override fun read() = text
        override fun write(value: String?) { text = value }
    }

    @Test fun loginMethodsNeedTheFeatureAndAProvider() {
        val tel = ContactProtocol.CONTACT_PROTOCOL_TEL
        val mailto = ContactProtocol.CONTACT_PROTOCOL_MAILTO
        assertEquals(listOf(ContactLoginMethod.PASSWORD), ContactAuth.loginMethods(emptyList(), listOf(tel, mailto)))
        assertEquals(listOf(ContactLoginMethod.PASSWORD), ContactAuth.loginMethods(listOf(AuthenticationFeature.LOGIN_WITH_SMS, AuthenticationFeature.LOGIN_WITH_EMAIL), emptyList()))
        assertEquals(listOf(ContactLoginMethod.PASSWORD, ContactLoginMethod.SMS), ContactAuth.loginMethods(listOf(AuthenticationFeature.LOGIN_WITH_SMS), listOf(tel, mailto)))
        assertEquals(
            listOf(ContactLoginMethod.PASSWORD, ContactLoginMethod.SMS, ContactLoginMethod.EMAIL),
            ContactAuth.loginMethods(listOf(AuthenticationFeature.LOGIN_WITH_EMAIL, AuthenticationFeature.LOGIN_WITH_SMS), listOf(mailto, tel)),
        )
    }

    @Test fun phoneAndEmailRules() {
        assertEquals("+19195551234", ContactAuth.normalizePhone(" tel:+1 (919) 555-1234 "))
        assertTrue(ContactAuth.phoneLooksValid("+1 919.555.1234"))
        assertFalse(ContactAuth.phoneLooksValid("9195551234"))
        assertFalse(ContactAuth.phoneLooksValid("+0123456789"))
        assertFalse(ContactAuth.phoneLooksValid("+1234567"))
        assertEquals("a@b.co", ContactAuth.emailValue(" mailto:a@b.co "))
        assertTrue(ContactAuth.emailLooksValid("a@b.co"))
        assertFalse(ContactAuth.emailLooksValid("a@b"))
        assertFalse(ContactAuth.emailLooksValid("a@.co"))
        assertFalse(ContactAuth.emailLooksValid("a b@c.co"))
        assertFalse(ContactAuth.emailLooksValid("a@b@c.co"))
    }

    @Test fun sendingNeedsConsent() {
        assertFalse(ContactAuth.canSendCode(ContactLoginMethod.SMS, "+19195551234", false))
        assertTrue(ContactAuth.canSendCode(ContactLoginMethod.SMS, "+19195551234", true))
        assertFalse(ContactAuth.canSendCode(ContactLoginMethod.EMAIL, "+19195551234", true))
        assertFalse(ContactAuth.canSendCode(ContactLoginMethod.PASSWORD, "a@b.co", true))
    }

    @Test fun codesAndCountdowns() {
        assertEquals("123456", ContactAuth.sanitizeCode("12 34-5678"))
        assertTrue(ContactAuth.codeIsComplete("123456"))
        assertFalse(ContactAuth.codeIsComplete("12345"))
        assertEquals("9:41", ContactAuth.formatCountdown(581))
        assertEquals("0:00", ContactAuth.formatCountdown(-3))
        val now = 1_000_000L
        val challenge = VerificationChallenge(listOf("tel:+19195551234", "mailto:a@b.co"), now + 600_000, now + 59_200)
        assertEquals("+19195551234 and a@b.co", ContactAuth.sentToLabel(challenge.sentTo))
        assertEquals(60, ContactAuth.resendSecondsLeft(challenge, now))
        assertEquals(0, ContactAuth.resendSecondsLeft(challenge, now + 120_000))
        assertEquals("Code expires in 10:00.", ContactAuth.expiryNote(challenge, now))
        assertEquals("This code has expired. Send a new one.", ContactAuth.expiryNote(challenge, now + 601_000))
        assertNull(ContactAuth.expiryNote(VerificationChallenge(emptyList()), now))
        assertNotNull(ContactAuth.friendlyMessage("incorrect_code"))
        assertNull(ContactAuth.friendlyMessage("invalid_credentials"))
    }

    @Test fun emailSignInRequestShape() {
        val request = ContactAuth.loginRequest(ContactLogin.Email("a@b.co"), code = "", consent = false, deviceName = null)
        assertEquals("a@b.co", request.email.email)
        assertFalse(request.email.hasCode())
        assertFalse(request.email.hasDeviceName())
        assertFalse(request.email.consentToContact)
    }

    /** Answers `Login` and `GetServerConfiguration` over gRPC-Web, recording what `Login` was asked. */
    private class Server : HttpTransport {
        val logins = mutableListOf<Authentication.LoginRequest>()
        var configuration: ByteArray? = null

        private fun frame(flag: Int, payload: ByteArray) = byteArrayOf(flag.toByte()) + java.nio.ByteBuffer.allocate(4).putInt(payload.size).array() + payload
        private fun ok(message: ByteArray) = HttpResponse(200, mapOf("content-type" to "application/grpc-web+proto"), frame(0, message) + frame(0x80, "grpc-status: 0\r\n".toByteArray()))

        override suspend fun send(request: HttpRequest): HttpResponse {
            val body = request.body ?: ByteArray(0)
            val message = if (body.size >= 5) body.copyOfRange(5, body.size) else ByteArray(0)
            return when {
                request.url.endsWith("/rellm.Rellm/Login") -> {
                    val login = Authentication.LoginRequest.parseFrom(message).also { logins += it }
                    val response = Authentication.RefreshTokenResponse.newBuilder()
                    if (login.sms.hasCode()) {
                        response.setRefreshToken(Authentication.ExpirableToken.newBuilder().setToken("refresh-sms"))
                            .setAccessToken(Authentication.ExpirableToken.newBuilder().setToken("access-sms"))
                            .setUser(rellm.Users.User.newBuilder().setId("u7").setUsername("texter"))
                    } else {
                        response.setVerificationChallenge(Authentication.VerificationChallenge.newBuilder().addSentTo("tel:" + login.sms.phoneNumber))
                    }
                    ok(response.build().toByteArray())
                }
                request.url.endsWith("/rellm.Rellm/GetServerConfiguration") && configuration != null -> ok(configuration!!)
                else -> HttpResponse(404, emptyMap(), ByteArray(0))
            }
        }
    }

    /** Phase one answers with the challenge and adds no account; phase two, with the code, signs in. Both carry the consent, the normalized number and the device name; only the second carries the code. */
    @Test fun twoPhaseTextSignIn() = runBlocking {
        val server = Server()
        val accounts = AccountService(MemoryStore(), rpc = RellmRpc(server), deviceName = "Test Phone")
        val phone = ContactAuth.normalizePhone("+1 (919) 555-1234")

        val first = accounts.signIn("rellm.example", ContactLogin.Sms(phone), null, true)
        val challenge = (first as ContactSignInResult.Challenge).challenge
        assertEquals(listOf("tel:+19195551234"), challenge.sentTo)
        assertTrue(accounts.book.rellm.isEmpty())

        val second = accounts.signIn("rellm.example", ContactLogin.Sms(phone), "123456", true)
        val account = (second as ContactSignInResult.SignedIn).account
        assertEquals("texter", account.username)
        assertEquals("refresh-sms", account.refreshToken)
        assertEquals(listOf(account.id), accounts.book.rellm.map { it.id })

        assertEquals(2, server.logins.size)
        assertEquals(listOf("+19195551234", "+19195551234"), server.logins.map { it.sms.phoneNumber })
        assertEquals(listOf(true, true), server.logins.map { it.sms.consentToContact })
        assertEquals(listOf("Test Phone", "Test Phone"), server.logins.map { it.sms.deviceName })
        assertEquals(listOf(false, true), server.logins.map { it.sms.hasCode() })
        assertEquals("123456", server.logins[1].sms.code)
    }

    @Test fun loginMethodsAskTheServerAndFallBackToPassword() = runBlocking {
        val server = Server()
        val accounts = AccountService(MemoryStore(), rpc = RellmRpc(server))
        assertEquals(listOf(ContactLoginMethod.PASSWORD), accounts.loginMethods("rellm.example"))
        assertNull(accounts.discoveredLoginMethods("rellm.example"), "a server that couldn't be asked isn't remembered as password-only")
        server.configuration = rellm.ServerConfigurationOuterClass.ServerConfiguration.newBuilder()
            .addAuthenticationFeatures(AuthenticationFeature.LOGIN_WITH_PASSWORD).addAuthenticationFeatures(AuthenticationFeature.LOGIN_WITH_EMAIL)
            .addSupportedContactProtocols(ContactProtocol.CONTACT_PROTOCOL_MAILTO).build().toByteArray()
        assertEquals(listOf(ContactLoginMethod.PASSWORD, ContactLoginMethod.EMAIL), accounts.loginMethods("rellm.example"))
    }
}
