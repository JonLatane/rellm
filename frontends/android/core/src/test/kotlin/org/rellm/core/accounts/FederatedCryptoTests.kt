package org.rellm.core.accounts

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotEquals

/** [FederatedCrypto] against the Elm web app's own code: [webPayload] was made by `public/index.html`'s `federatedAuthEncrypt` algorithm (WebCrypto, Node). */
class FederatedCryptoTests {
    private val webPublicKey = "BPigieZHCj-fbhOjQPXNQp3ySUnq9xVIcebdmfiXAX7WOsipFmkotiEWVrFck5KllEFi0L8bXnrIEr2nPCY5iKg"
    private val webPrivateKey = "MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgmzWSFlNfHyDHrT4lmYObw4QH77votfDhHIM88zjCIQuhRANCAAT4oInmRwo_n24To0D1zUKd8klJ6vcVSHHm3Zn4lwF-1jrIqRZpKLYhFlaxXJOSpZRBYtC_G156yBK9pzwmOYio"
    private val webPlaintext = "{\"server\":\"bullcity.social\",\"refreshToken\":{\"token\":\"refresh-token-value\",\"expiresAt\":null},\"accessToken\":{\"token\":\"access-token-value\",\"expiresAt\":1790000000000}}"
    private val webPayload = "BCA_qfIwFZbaC1egfjqEdg2iJdAGoVXtSVn08Dv1Geqg6nZfKDmfZ_xVbBQVQlBpMGIquB0ng50y-El6KXBlxEI.weeZJOHXNQsxeMgn.sP_2G_DwanGptBwW3xNyrGV6whgTCI5e1wY0ioyr7k-sUiSHcV_BUaEwwAEPYeYOaI6sAeRh2Mwy8QV1gmggAc0ttJKNyQl7eqd0wPHCiR8o1lTZFpgvazM6H8Jxe3mpUP57yE-exzXwg5Ib2ChP1P8IpZz4suy9ioSbZChjClixe7cc6VupP41Xyg9Pxm48OdCRqcAWtUh85Tbxqdq_kk94fufygVfSECL9eQ2VP0Eguls"

    @Test fun decryptsWhatTheWebAppEncrypted() {
        assertEquals(webPlaintext, FederatedCrypto.decrypt(webPrivateKey, webPayload))
    }

    @Test fun roundTripsThroughItsOwnKeys() {
        val keys = FederatedCrypto.generateKeys()
        val payload = FederatedCrypto.encrypt(keys.publicKey, "{\"server\":\"rellm.org\"}")
        assertEquals("{\"server\":\"rellm.org\"}", FederatedCrypto.decrypt(keys.privateKey, payload))
        assertNotEquals(payload, FederatedCrypto.encrypt(keys.publicKey, "{\"server\":\"rellm.org\"}"), "a fresh ephemeral key and IV every time")
        assertEquals(65, java.util.Base64.getUrlDecoder().decode(keys.publicKey).size)
    }

    @Test fun whatTheAppEncryptsTheWebFormatCanRead() {
        // The web side decrypts `ephemeralPublicKey.iv.ciphertext`: three dot-separated base64url parts, a 65-byte point and a 12-byte IV.
        val parts = FederatedCrypto.encrypt(webPublicKey, "x").split(".")
        assertEquals(3, parts.size)
        assertEquals(65, java.util.Base64.getUrlDecoder().decode(parts[0]).size)
        assertEquals(12, java.util.Base64.getUrlDecoder().decode(parts[1]).size)
        assertEquals("x", FederatedCrypto.decrypt(webPrivateKey, FederatedCrypto.encrypt(webPublicKey, "x")))
    }

    @Test fun refusesAPayloadForAnotherKeyOrAlteredOrMalformed() {
        val other = FederatedCrypto.generateKeys()
        assertFailsWith<IllegalArgumentException> { FederatedCrypto.decrypt(other.privateKey, webPayload) }
        val (ephemeral, iv, sealed) = webPayload.split(".")
        val flipped = sealed.dropLast(2) + (if (sealed.takeLast(2) == "AA") "BB" else "AA")
        assertFailsWith<IllegalArgumentException> { FederatedCrypto.decrypt(webPrivateKey, "$ephemeral.$iv.$flipped") }
        assertFailsWith<IllegalArgumentException> { FederatedCrypto.decrypt(webPrivateKey, "$ephemeral.$iv") }
        assertFailsWith<IllegalArgumentException> { FederatedCrypto.decrypt(webPrivateKey, "a.b.c") }
        assertFailsWith<IllegalArgumentException> { FederatedCrypto.decrypt(webPrivateKey, "") }
    }
}
