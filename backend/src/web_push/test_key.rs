//! A throwaway RSA key for the specs that need a service-account file `FcmCredentials` can sign with. It is generated, never
//! committed, so no key in the repository can be mistaken for (or leaked as) a credential.

use std::sync::OnceLock;

use rsa::pkcs8::{EncodePrivateKey, LineEnding};
use rsa::RsaPrivateKey;

/// A fresh 2048-bit key as a PKCS#8 PEM (`-----BEGIN PRIVATE KEY-----`), made once per test process: key generation is slow in a
/// debug build, and every spec only needs *a* valid key.
pub fn pkcs8_pem() -> String {
    static KEY: OnceLock<String> = OnceLock::new();
    KEY.get_or_init(|| {
        let key = RsaPrivateKey::new(&mut rsa::rand_core::OsRng, 2048).expect("generate a test RSA key");
        key.to_pkcs8_pem(LineEnding::LF).expect("encode the test key").to_string()
    })
    .clone()
}

/// A fresh P-256 key as PKCS#8 DER (what an Apple `.p8` holds), made once per test process. For the specs that only need *a* signing key
/// (the APNs and App Store Connect settings); the Apple purchase specs keep their fixture chain, whose leaf key pairs with a committed certificate.
pub fn p256_pkcs8() -> Vec<u8> {
    static KEY: OnceLock<Vec<u8>> = OnceLock::new();
    KEY.get_or_init(|| {
        use ring::signature::{EcdsaKeyPair, ECDSA_P256_SHA256_FIXED_SIGNING};
        EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &ring::rand::SystemRandom::new()).expect("generate a test P-256 key").as_ref().to_vec()
    })
    .clone()
}
