import Foundation

#if canImport(CryptoKit)
    import CryptoKit
    private typealias KeyHash = CryptoKit.SHA256
#else
    // CryptoKit isn't on Linux; swift-crypto is its portable twin (`Package.swift`, Linux only). The app itself always has CryptoKit.
    import Crypto
    private typealias KeyHash = Crypto.SHA256
#endif

/// How a Rellm server from before one-time sign-in codes (`BrowserSignInLink.Payload`) answers a sign-in: the hybrid encryption of the Elm
/// web app's federated sign-in (`Shared.FederatedAuth`, `public/index.html`'s `federatedAuthEncrypt`/
/// `federatedAuthDecrypt`), so a Rellm server's `/auth/to` page can hand this app a fresh token pair that nothing in between can read:
/// ephemeral ECDH on P-256, HKDF-SHA256 (empty salt, empty info) into an AES-256-GCM key, a 12-byte IV, the 16-byte tag after the
/// ciphertext. Keys travel as base64url: the public key as the raw uncompressed point (65 bytes), the private key as PKCS#8 (DER); a
/// payload is `ephemeralPublicKey.iv.ciphertext`, each part base64url. `FederatedCryptoTests` decrypts a payload made by the web app's
/// own algorithm (WebCrypto), and the Android twin (`FederatedCrypto.kt`) reads the same vector.
enum FederatedCrypto {
    struct Keys: Equatable, Sendable {
        let publicKey: String
        let privateKey: String
    }

    struct Failure: Error, Equatable {}

    /// A fresh keypair: its public half goes in the `/auth/to` link, its private half stays on the device until the answer comes back.
    static func generateKeys() -> Keys {
        let key = P256.KeyAgreement.PrivateKey()
        return Keys(
            publicKey: base64URL(key.publicKey.x963Representation),
            privateKey: base64URL(key.derRepresentation))
    }

    /// `plaintext` encrypted to `publicKey` (what `/auth/to` does for the app; here for tests and round trips).
    static func encrypt(publicKey: String, plaintext: String) throws -> String {
        guard let raw = decodeBase64URL(publicKey), let recipient = try? P256.KeyAgreement.PublicKey(x963Representation: raw) else {
            throw Failure()
        }
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(Data(plaintext.utf8), using: try aesKey(ephemeral, recipient), nonce: nonce)
        return [ephemeral.publicKey.x963Representation, Data(nonce), sealed.ciphertext + sealed.tag].map(base64URL).joined(separator: ".")
    }

    /// The plaintext of `encoded` (`ephemeralPublicKey.iv.ciphertext`), or `Failure` if it is malformed, for another key or altered
    /// (said alike for every cause).
    static func decrypt(privateKey: String, encoded: String) throws -> String {
        let parts = encoded.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3,
            let ephemeralRaw = decodeBase64URL(parts[0]), let iv = decodeBase64URL(parts[1]), let body = decodeBase64URL(parts[2]),
            iv.count == 12, body.count > 16,
            let privateRaw = decodeBase64URL(privateKey),
            let key = try? P256.KeyAgreement.PrivateKey(derRepresentation: privateRaw),
            let ephemeral = try? P256.KeyAgreement.PublicKey(x963Representation: ephemeralRaw),
            let nonce = try? AES.GCM.Nonce(data: iv),
            let symmetric = try? aesKey(key, ephemeral),
            let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: body.dropLast(16), tag: body.suffix(16)),
            let opened = try? AES.GCM.open(box, using: symmetric),
            let text = String(data: opened, encoding: .utf8)
        else { throw Failure() }
        return text
    }

    private static func aesKey(_ private: P256.KeyAgreement.PrivateKey, _ public: P256.KeyAgreement.PublicKey) throws -> SymmetricKey {
        try `private`.sharedSecretFromKeyAgreement(with: `public`)
            .hkdfDerivedSymmetricKey(using: KeyHash.self, salt: Data(), sharedInfo: Data(), outputByteCount: 32)
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decodeBase64URL(_ text: String) -> Data? {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        return Data(base64Encoded: base64)
    }
}

/// The link a server's `/auth/to?app=1` page ends a browser sign-in with: `https://<this app's host>/auth/app/<payload>`
/// (see `AccountService.finishBrowserSignIn`).
enum BrowserSignInLink {
    /// What such a link holds, told apart by its number of parts.
    enum Payload: Equatable, Sendable {
        /// `<code>.<base64url(server)>`: a one-time code (`RedeemSignInCode`) and the server it is from.
        case code(String, server: String)
        /// `ephemeralPublicKey.iv.ciphertext`, from a server that predates the codes: the session's tokens (`FederatedCrypto`).
        case encrypted(String)

        init?(_ text: String) {
            let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2, !parts[0].isEmpty, let server = FederatedCrypto.decodeBase64URL(parts[1]).flatMap({ String(data: $0, encoding: .utf8) }),
                !server.isEmpty
            {
                self = .code(parts[0], server: server)
            } else if parts.count == 3 {
                self = .encrypted(text)
            } else {
                return nil
            }
        }
    }

    private static let prefix = "/auth/app/"

    /// The payload of such a link on `host` (or `www.` of it), or `nil` for any other address -- another host, another path, a
    /// different scheme, an empty payload.
    static func payload(of url: URL, host: String) -> String? {
        guard url.scheme?.lowercased() == "https", let linkHost = url.host?.lowercased() else { return nil }
        func bare(_ value: String) -> String { value.hasPrefix("www.") ? String(value.dropFirst(4)) : value }
        let authority = url.port.map { "\(bare(linkHost)):\($0)" } ?? bare(linkHost)
        guard authority == bare(host.lowercased()) else { return nil }
        // The percent-encoded path as sent: base64url and dots need no escaping, anything else isn't ours.
        guard let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath, path.hasPrefix(prefix) else { return nil }
        let payload = String(path.dropFirst(prefix.count))
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.")
        return !payload.isEmpty && payload.allSatisfy(allowed.contains) ? payload : nil
    }
}
