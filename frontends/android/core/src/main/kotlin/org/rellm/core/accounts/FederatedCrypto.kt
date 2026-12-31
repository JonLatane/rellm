package org.rellm.core.accounts

import java.math.BigInteger
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.SecureRandom
import java.security.interfaces.ECPrivateKey
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPublicKeySpec
import java.security.spec.PKCS8EncodedKeySpec
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * How a Rellm server from before one-time sign-in codes ([BrowserSignInLink.Payload]) answers a sign-in: the hybrid encryption of the Elm web
 * app's federated sign-in (`Shared.FederatedAuth`, `public/index.html`'s `federatedAuthEncrypt`/
 * `federatedAuthDecrypt`), so a Rellm server's `/auth/to` page can hand this app a fresh token pair that nothing in between can read:
 * ephemeral ECDH on P-256, HKDF-SHA256 (empty salt, empty info) into an AES-256-GCM key, a 12-byte IV, the 16-byte tag after the ciphertext.
 * Keys travel as base64url: the public key as the raw uncompressed point (65 bytes), the private key as PKCS#8; a payload is
 * `ephemeralPublicKey.iv.ciphertext`, each part base64url. [FederatedCryptoTests] decrypts a payload made by the web app's own code.
 */
object FederatedCrypto {
    private val random = SecureRandom()
    private val curve: ECParameterSpec = AlgorithmParameters.getInstance("EC").run {
        init(ECGenParameterSpec("secp256r1"))
        getParameterSpec(ECParameterSpec::class.java)
    }
    private val urlEncoder = Base64.getUrlEncoder().withoutPadding()
    private val urlDecoder = Base64.getUrlDecoder()

    /** A fresh keypair: its public half goes in the `/auth/to` link, its private half stays on the device until the answer comes back. */
    class Keys(val publicKey: String, val privateKey: String)

    fun generateKeys(): Keys {
        val generator = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1"), random) }
        val pair = generator.generateKeyPair()
        return Keys(urlEncoder.encodeToString(rawPoint(pair.public as ECPublicKey)), urlEncoder.encodeToString(pair.private.encoded))
    }

    /** The plaintext [payload] encrypted to [publicKey] (what `/auth/to` does for the app; here for tests and round trips). */
    fun encrypt(publicKey: String, plaintext: String): String {
        val recipient = publicFromRaw(urlDecoder.decode(publicKey))
        val generator = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1"), random) }
        val ephemeral: KeyPair = generator.generateKeyPair()
        val iv = ByteArray(12).also { random.nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(Cipher.ENCRYPT_MODE, aesKey(ephemeral.private as ECPrivateKey, recipient), GCMParameterSpec(128, iv))
        }
        val sealed = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
        return listOf(rawPoint(ephemeral.public as ECPublicKey), iv, sealed).joinToString(".") { urlEncoder.encodeToString(it) }
    }

    /** The plaintext of [encoded] (`ephemeralPublicKey.iv.ciphertext`), or an [IllegalArgumentException] if it is malformed, for another key or altered. */
    fun decrypt(privateKey: String, encoded: String): String {
        val parts = encoded.split(".")
        require(parts.size == 3) { "Malformed encrypted account data." }
        try {
            val ephemeral = publicFromRaw(urlDecoder.decode(parts[0]))
            val iv = urlDecoder.decode(parts[1])
            require(iv.size == 12) { "Malformed encrypted account data." }
            val private = KeyFactory.getInstance("EC").generatePrivate(PKCS8EncodedKeySpec(urlDecoder.decode(privateKey))) as ECPrivateKey
            val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
                init(Cipher.DECRYPT_MODE, aesKey(private, ephemeral), GCMParameterSpec(128, iv))
            }
            return String(cipher.doFinal(urlDecoder.decode(parts[2])), Charsets.UTF_8)
        } catch (e: IllegalArgumentException) {
            throw e
        } catch (e: Exception) {
            // A payload for another key, or one that was changed on the way: the authentication tag fails. (Said alike for every cause.)
            throw IllegalArgumentException("The sign-in data could not be decrypted.")
        }
    }

    /** ECDH, then HKDF-SHA256 with an empty salt (RFC 5869: a string of zeros) and empty info -- the first output block is the AES-256 key. */
    private fun aesKey(private: ECPrivateKey, public: ECPublicKey): SecretKeySpec {
        val shared = KeyAgreement.getInstance("ECDH").run {
            init(private)
            doPhase(public, true)
            generateSecret()
        }
        val extract = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(ByteArray(32), "HmacSHA256")) }
        val prk = extract.doFinal(shared)
        val expand = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(prk, "HmacSHA256")) }
        return SecretKeySpec(expand.doFinal(byteArrayOf(1)), "AES")
    }

    private fun rawPoint(key: ECPublicKey): ByteArray {
        fun fixed(value: BigInteger): ByteArray {
            val bytes = value.toByteArray().let { if (it.size > 1 && it[0] == 0.toByte()) it.copyOfRange(1, it.size) else it }
            return ByteArray(32 - bytes.size) + bytes
        }
        return byteArrayOf(4) + fixed(key.w.affineX) + fixed(key.w.affineY)
    }

    private fun publicFromRaw(raw: ByteArray): ECPublicKey {
        require(raw.size == 65 && raw[0] == 4.toByte()) { "Malformed encrypted account data." }
        val point = ECPoint(BigInteger(1, raw.copyOfRange(1, 33)), BigInteger(1, raw.copyOfRange(33, 65)))
        return KeyFactory.getInstance("EC").generatePublic(ECPublicKeySpec(point, curve)) as ECPublicKey
    }
}
