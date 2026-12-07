import Foundation

/// A Rellm account on one server: what is needed to stay signed in (a refresh token, plus the short-lived access
/// token minted from it) and just enough of the user to show it in the Accounts panel.
struct RellmAccount: Codable, Equatable, Identifiable, Sendable {
    var host: String
    var userId: String
    var username: String
    var displayName: String?
    var avatarMediaId: String?
    var refreshToken: String
    var accessToken: String?
    var accessTokenExpiresAt: Date?
    /// A disabled account stays signed in (its sessions are still live) but the app stops using it.
    var enabled = true
    /// The session ended (the refresh token expired or was revoked, e.g. by a password reset): only a new login
    /// helps. Never set by a network error.
    var needsPassword = false

    var id: String { Self.id(host: host, userId: userId) }
    static func id(host: String, userId: String) -> String { "rellm:\(host):\(userId)" }

    var shownName: String { displayName.flatMap { $0.isEmpty ? nil : $0 } ?? username }
}

/// A Mastodon account, connected through OAuth (`MastodonAuth`). Tokens are normally non-expiring; some instances
/// also hand out a refresh token, which is used when there is one.
struct MastodonAccount: Codable, Equatable, Identifiable, Sendable {
    var instanceHost: String
    var accountId: String?
    var username: String
    var displayName: String?
    var avatarURL: String?
    var accessToken: String
    var refreshToken: String?
    var clientId: String
    var clientSecret: String?
    var enabled = true
    var needsReauth = false

    var id: String { "mastodon:\(instanceHost):\(username.lowercased())" }
    var handle: String { "@\(username)@\(instanceHost)" }
}

/// A Bluesky account, connected with a handle and an App Password (never the account password).
struct BlueskyAccount: Codable, Equatable, Identifiable, Sendable {
    var did: String
    var handle: String
    var displayName: String?
    var avatarURL: String?
    /// The account's own PDS, where its session lives and every authenticated call goes.
    var pdsHost: String
    var accessJwt: String
    var refreshJwt: String
    var enabled = true
    var needsReauth = false

    var id: String { "bluesky:\(did)" }
}

/// Everything the Accounts panel manages, in one value that is persisted (in the Keychain) as a whole.
struct AccountBook: Codable, Equatable, Sendable {
    var version = 1
    /// Rellm servers the reader has added besides the app's own (which is always there), in the order shown.
    var extraServers: [String] = []
    var rellm: [RellmAccount] = []
    var mastodon: [MastodonAccount] = []
    var bluesky: [BlueskyAccount] = []

    /// What decides which feeds are loaded and as whom: who is signed in, and whether each is in use. Tokens aren't part
    /// of it (a refresh isn't a reason to reload), but disabling an account or ending its session is.
    var feedContext: [String] {
        extraServers.map { "server:\($0)" }
            + rellm.map { "\($0.id):\($0.enabled):\($0.needsPassword)" }
            + mastodon.map { "\($0.id):\($0.enabled):\($0.needsReauth)" }
            + bluesky.map { "\($0.id):\($0.enabled):\($0.needsReauth)" }
    }

    var isEmpty: Bool { rellm.isEmpty && mastodon.isEmpty && bluesky.isEmpty }

    func rellmAccounts(on host: String) -> [RellmAccount] { rellm.filter { $0.host == host } }

    /// The account used to act on `host`: the first enabled, signed-in one.
    func activeRellmAccount(on host: String) -> RellmAccount? {
        rellm.first { $0.host == host && $0.enabled && !$0.needsPassword }
    }

    var enabledMastodon: [MastodonAccount] { mastodon.filter { $0.enabled && !$0.needsReauth } }
    var enabledBluesky: [BlueskyAccount] { bluesky.filter { $0.enabled && !$0.needsReauth } }

    /// The Rellm servers the app shows posts from: its own, then the ones the reader added (no duplicates).
    func rellmServers(main: String) -> [String] {
        var seen = Set<String>()
        return ([main] + extraServers).filter { seen.insert($0).inserted }
    }
}

/// Where the account book lives. The app stores it in the Keychain (tokens are secrets); tests use memory.
protocol SecretStore: Sendable {
    func read() throws -> Data?
    func write(_ data: Data?) throws
}

final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?

    init(_ data: Data? = nil) { self.data = data }

    func read() throws -> Data? { lock.withLock { data } }
    func write(_ data: Data?) throws { lock.withLock { self.data = data } }
}
