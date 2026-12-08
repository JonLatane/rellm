//! Verifies the signed payloads Apple sends for App Store purchases: StoreKit 2 transactions (`jwsRepresentation`, what the
//! native app hands to `RedeemAppleTransaction`) and App Store Server Notifications V2 (`signedPayload`, `POST /webhooks/apple`).
//! Both are compact JWS (`header.payload.signature`, ES256) whose header carries the signing certificate chain in `x5c`
//! (leaf, intermediate, root). Nothing is trusted until:
//!
//! 1. the chain leads to Apple's own root (`Apple Root CA - G3`, compiled in -- a root the header supplies is only compared with
//!    it, never believed): the intermediate is signed by that root and the leaf by the intermediate, all within their validity;
//! 2. the leaf and the intermediate carry Apple's marker extensions (`1.2.840.113635.100.6.11.1` "Mac App Store Receipt
//!    Signing" on the leaf, `1.2.840.113635.100.6.2.1` on the intermediate) -- what makes it an App Store signing certificate and not
//!    some other certificate Apple issued;
//! 3. the JWS signature verifies under the leaf's key.
//!
//! This is the same procedure as Apple's own App Store Server Library. No network access and no secret is involved.

use std::time::{SystemTime, UNIX_EPOCH};

use base64::prelude::{BASE64_STANDARD, BASE64_URL_SAFE_NO_PAD};
use base64::Engine;
use ring::signature::{UnparsedPublicKey, ECDSA_P256_SHA256_FIXED};
use serde_json::Value;
use x509_parser::certificate::X509Certificate;
use x509_parser::oid_registry::asn1_rs::{oid, Oid};
use x509_parser::prelude::FromDer;
use x509_parser::time::ASN1Time;

/// `Apple Root CA - G3` (SHA-256 `63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179`), DER, from
/// <https://www.apple.com/certificateauthority/AppleRootCA-G3.cer>.
const APPLE_ROOT_CA_G3: &[u8] = include_bytes!("apple_root_ca_g3.cer");

const LEAF_MARKER: Oid<'static> = oid!(1.2.840 .113635 .100 .6 .11 .1);
const INTERMEDIATE_MARKER: Oid<'static> = oid!(1.2.840 .113635 .100 .6 .2 .1);

/// Why a payload was refused. Deliberately coarse (and never carries the payload): callers log it as-is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AppleJwsError {
    Malformed,
    UnsupportedAlgorithm,
    BadCertificateChain,
    BadSignature,
}

impl AppleJwsError {
    pub fn code(self) -> &'static str {
        match self {
            AppleJwsError::Malformed => "apple_payload_malformed",
            AppleJwsError::UnsupportedAlgorithm => "apple_payload_unsupported_algorithm",
            AppleJwsError::BadCertificateChain => "apple_payload_untrusted_certificate",
            AppleJwsError::BadSignature => "apple_payload_bad_signature",
        }
    }
}

/// Checks Apple-signed payloads against a trust anchor: Apple's real root in production, a test root in specs.
pub struct AppleVerifier {
    root_der: Vec<u8>,
}

impl AppleVerifier {
    /// The verifier the server uses: trusts only Apple's `Apple Root CA - G3`.
    pub fn production() -> Self {
        Self { root_der: APPLE_ROOT_CA_G3.to_vec() }
    }

    /// Trusts `root_der` instead (tests build their own chain).
    pub fn with_root(root_der: Vec<u8>) -> Self {
        Self { root_der }
    }

    /// Verifies `jws` as of `now` and returns its payload.
    pub fn verify(&self, jws: &str, now: SystemTime) -> Result<Value, AppleJwsError> {
        let mut parts = jws.split('.');
        let (Some(header_b64), Some(payload_b64), Some(signature_b64), None) =
            (parts.next(), parts.next(), parts.next(), parts.next())
        else {
            return Err(AppleJwsError::Malformed);
        };
        let header: Value = decode_json(header_b64)?;
        if header.get("alg").and_then(Value::as_str) != Some("ES256") {
            return Err(AppleJwsError::UnsupportedAlgorithm);
        }
        let chain: Vec<Vec<u8>> = header
            .get("x5c")
            .and_then(Value::as_array)
            .ok_or(AppleJwsError::Malformed)?
            .iter()
            .map(|c| c.as_str().and_then(|c| BASE64_STANDARD.decode(c).ok()).ok_or(AppleJwsError::Malformed))
            .collect::<Result<_, _>>()?;
        // Apple sends [leaf, intermediate, root]; the root is optional here (it is only ever compared with the trusted one).
        let (leaf_der, intermediate_der) = match chain.as_slice() {
            [leaf, intermediate] => (leaf, intermediate),
            [leaf, intermediate, root] if *root == self.root_der => (leaf, intermediate),
            [_, _, _] => return Err(AppleJwsError::BadCertificateChain),
            _ => return Err(AppleJwsError::Malformed),
        };

        let leaf_public_key = self.verify_chain(leaf_der, intermediate_der, now)?;

        let signature = BASE64_URL_SAFE_NO_PAD.decode(signature_b64).map_err(|_| AppleJwsError::Malformed)?;
        let signed = &jws[..header_b64.len() + 1 + payload_b64.len()];
        UnparsedPublicKey::new(&ECDSA_P256_SHA256_FIXED, &leaf_public_key)
            .verify(signed.as_bytes(), &signature)
            .map_err(|_| AppleJwsError::BadSignature)?;

        decode_json(payload_b64)
    }

    /// Checks the chain and returns the leaf's public key (an uncompressed P-256 point).
    fn verify_chain(&self, leaf_der: &[u8], intermediate_der: &[u8], now: SystemTime) -> Result<Vec<u8>, AppleJwsError> {
                let (_, root) = X509Certificate::from_der(&self.root_der).map_err(bad_chain)?;
        let (_, intermediate) = X509Certificate::from_der(intermediate_der).map_err(bad_chain)?;
        let (_, leaf) = X509Certificate::from_der(leaf_der).map_err(bad_chain)?;

        let seconds = now.duration_since(UNIX_EPOCH).map_err(|_| AppleJwsError::BadCertificateChain)?.as_secs();
        let at = ASN1Time::from_timestamp(i64::try_from(seconds).map_err(|_| AppleJwsError::BadCertificateChain)?)
            .map_err(|_| AppleJwsError::BadCertificateChain)?;
        for certificate in [&root, &intermediate, &leaf] {
            if !certificate.validity().is_valid_at(at) {
                return Err(AppleJwsError::BadCertificateChain);
            }
        }

        // `issuer == subject` is checked as well as the signature: a signature check alone doesn't say *which* certificate
        // was meant to sign, and the names are what a chain is.
        if intermediate.issuer() != root.subject() || leaf.issuer() != intermediate.subject() {
            return Err(AppleJwsError::BadCertificateChain);
        }
        intermediate.verify_signature(Some(root.public_key())).map_err(bad_chain)?;
        leaf.verify_signature(Some(intermediate.public_key())).map_err(bad_chain)?;

        if leaf.get_extension_unique(&LEAF_MARKER).map_err(bad_chain)?.is_none()
            || intermediate.get_extension_unique(&INTERMEDIATE_MARKER).map_err(bad_chain)?.is_none()
        {
            return Err(AppleJwsError::BadCertificateChain);
        }

        Ok(leaf.public_key().subject_public_key.data.to_vec())
    }
}

fn bad_chain<E>(_: E) -> AppleJwsError {
    AppleJwsError::BadCertificateChain
}

fn decode_json(b64: &str) -> Result<Value, AppleJwsError> {
    let bytes = BASE64_URL_SAFE_NO_PAD.decode(b64).map_err(|_| AppleJwsError::Malformed)?;
    serde_json::from_slice(&bytes).map_err(|_| AppleJwsError::Malformed)
}
