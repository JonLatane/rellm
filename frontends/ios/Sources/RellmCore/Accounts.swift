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

    /// The account's profile picture, as the small rendition every account row and the Accounts button draw.
    var avatarURL: URL? { avatarMediaId.flatMap { ServerEndpoint(host)?.mediaURL(id: $0, size: "small") } }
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
    /// When the tokens were last issued (`keepSessionsAlive`); nil in a book saved before this was recorded.
    var refreshedAt: Date?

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
    /// When the session was last issued (`keepSessionsAlive`); nil in a book saved before this was recorded.
    var refreshedAt: Date?

    var id: String { "bluesky:\(did)" }
}

/// Everything the Accounts panel manages, in one value that is persisted (in the Keychain) as a whole.
struct AccountBook: Codable, Equatable, Sendable {
    var version = 1
    /// Rellm servers the reader has added besides the app's own (which is always there), in the order shown.
    var extraServers: [String] = []
    /// Of `extraServers`, the ones the server's recommendations added (`apply`) rather than the reader: they are not approval to
    /// contact a private address (`approvedRellmServers`) until the reader signs in to them.
    var autoAddedServers: [String] = []
    var rellm: [RellmAccount] = []
    var mastodon: [MastodonAccount] = []
    var bluesky: [BlueskyAccount] = []
    /// Mastodon instances read anonymously (their public timelines), with no account: the admin's recommendations and
    /// whatever the reader added.
    var browsedMastodon: [String] = []
    /// Of `browsedMastodon`, the ones the server's recommendations added rather than the reader: no approval to contact a private
    /// address (`approvedNetworkHosts`) until the reader adds one themself or signs in there.
    var autoAddedMastodon: [String] = []
    /// The Bluesky AppView read anonymously when no Bluesky account is signed in (only one Bluesky source shows at a time).
    var browsedBluesky: String?
    /// Sources the reader has switched off without removing (`FeedSource.id`: "rellm:host", "mastodon:host", "bluesky:bsky.app").
    var pausedSources: [String] = []
    /// What of the server's recommendations has been taken up already ("server:host", "mastodon:host", "bluesky:host"), so a
    /// server removed on purpose isn't added back at the next launch -- while a newly recommended one still arrives.
    var importedDefaults: [String] = []
    /// The order the reader put the servers in (`serverKey`s); anything not listed follows in the default order.
    var serverOrder: [String] = []
    /// The same for accounts (`accountKey`s).
    var accountOrder: [String] = []

    init() {}

    // Books saved before these fields existed must keep loading (a failure would read as damaged storage).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        extraServers = try c.decodeIfPresent([String].self, forKey: .extraServers) ?? []
        importedDefaults = try c.decodeIfPresent([String].self, forKey: .importedDefaults) ?? []
        // A book saved before this was recorded can't tell the servers the reader added from those the recommendations did: the
        // ones that were ever recommended count as recommended (kept, but no approval to contact a private address until the
        // reader signs in to them).
        autoAddedServers = try c.decodeIfPresent([String].self, forKey: .autoAddedServers)
            ?? extraServers.filter { importedDefaults.contains("server:\($0)") }
        rellm = try c.decodeIfPresent([RellmAccount].self, forKey: .rellm) ?? []
        mastodon = try c.decodeIfPresent([MastodonAccount].self, forKey: .mastodon) ?? []
        bluesky = try c.decodeIfPresent([BlueskyAccount].self, forKey: .bluesky) ?? []
        browsedMastodon = try c.decodeIfPresent([String].self, forKey: .browsedMastodon) ?? []
        // (As for servers: a book saved before this was recorded counts every instance a recommendation ever added as recommended.)
        autoAddedMastodon = try c.decodeIfPresent([String].self, forKey: .autoAddedMastodon)
            ?? browsedMastodon.filter { importedDefaults.contains("mastodon:\($0)") }
        browsedBluesky = try c.decodeIfPresent(String.self, forKey: .browsedBluesky)
        pausedSources = try c.decodeIfPresent([String].self, forKey: .pausedSources) ?? []
        serverOrder = try c.decodeIfPresent([String].self, forKey: .serverOrder) ?? []
        accountOrder = try c.decodeIfPresent([String].self, forKey: .accountOrder) ?? []
    }

    /// What decides which feeds are loaded and as whom: who is signed in, and whether each is in use. Tokens aren't part
    /// of it (a refresh isn't a reason to reload), but disabling an account or ending its session is.
    var feedContext: [String] {
        var parts: [String] = []
        parts += extraServers.map { "server:\($0)" }
        // What is approved changes what may be read (a recommended private server the reader then adds), so it reloads too.
        parts += autoAddedServers.map { "recommended:\($0)" }
        parts += autoAddedMastodon.map { "recommended:mastodon:\($0)" }
        parts += browsedMastodon.map { "browse:mastodon:\($0)" }
        if let appView = browsedBluesky { parts.append("browse:bluesky:\(appView)") }
        parts += pausedSources.map { "paused:\($0)" }
        parts += rellm.map { "\($0.id):\($0.enabled):\($0.needsPassword)" }
        parts += mastodon.map { "\($0.id):\($0.enabled):\($0.needsReauth)" }
        parts += bluesky.map { "\($0.id):\($0.enabled):\($0.needsReauth)" }
        return parts
    }

    /// The part of `feedContext` that decides how one source is read, and as whom. A feed that merges several sources compares
    /// these source by source, so that switching accounts on one server reloads that server's items only. (Sorted, so reordering
    /// the accounts isn't a change.)
    func context(for source: FeedSource) -> [String] {
        var parts: [String] = isPaused(source) ? ["paused"] : []
        switch source.kind {
        case .rellm:
            if extraServers.contains(source.host) { parts.append("server") }
            if autoAddedServers.contains(source.host) { parts.append("recommended") }
            parts += rellm.filter { $0.host == source.host }.map { "\($0.id):\($0.enabled):\($0.needsPassword)" }.sorted()
        case .mastodon:
            if autoAddedMastodon.contains(source.host) { parts.append("recommended") }
            if browsedMastodon.contains(source.host) { parts.append("browse") }
            parts += mastodon.filter { $0.instanceHost == source.host }.map { "\($0.id):\($0.enabled):\($0.needsReauth)" }.sorted()
        case .bluesky:
            if let appView = browsedBluesky { parts.append("browse:\(appView)") }
            parts += bluesky.map { "\($0.id):\($0.enabled):\($0.needsReauth)" }.sorted()
        }
        return parts
    }

    /// `context(for:)` of each of `sources`.
    func contexts(_ sources: [FeedSource]) -> [FeedSource: [String]] {
        Dictionary(sources.map { ($0, context(for: $0)) }, uniquingKeysWith: { first, _ in first })
    }

    var isEmpty: Bool { rellm.isEmpty && mastodon.isEmpty && bluesky.isEmpty }

    func rellmAccounts(on host: String) -> [RellmAccount] { rellm.filter { $0.host == host } }

    /// The account used to act on `host`: the first enabled, signed-in one.
    func activeRellmAccount(on host: String) -> RellmAccount? {
        rellm.first { $0.host == host && $0.enabled && !$0.needsPassword }
    }

    /// The reader's own signed-in, enabled account when `userId` on `host` is them -- known from the book alone, so "this is my
    /// profile" never waits on (or depends on) a read from the server. (Hosts compare case-insensitively.)
    func ownRellmAccount(host: String, userId: String) -> RellmAccount? {
        rellm.first { $0.userId == userId && $0.host.caseInsensitiveCompare(host) == .orderedSame && $0.enabled && !$0.needsPassword }
    }

    var enabledMastodon: [MastodonAccount] { mastodon.filter { $0.enabled && !$0.needsReauth } }
    var enabledBluesky: [BlueskyAccount] { bluesky.filter { $0.enabled && !$0.needsReauth } }

    /// The Rellm servers the app lists: its own, then the ones the reader added (no duplicates).
    func rellmServers(main: String) -> [String] {
        var seen = Set<String>()
        return ([main] + extraServers).filter { seen.insert($0).inserted }
    }

    /// The Rellm servers the reader has approved contacting even at a private address (`DestinationPolicy`): the app's own, and
    /// those they added or signed in to that are switched on -- not one the server's recommendations added, however it is pinned.
    func approvedRellmServers(main: String) -> [String] {
        rellmServers(main: main).filter { host in
            if host == main { return true }
            if isPaused(FeedSource(kind: .rellm, host: host)) { return false }
            return !autoAddedServers.contains(host) || rellm.contains { $0.host == host && !$0.needsPassword }
        }
    }

    /// The other hosts the reader configured themselves, which may be on their network (`DestinationTrust.setNetworkHosts`): their
    /// Mastodon accounts' instances and the instances they added to read, and their Bluesky accounts' PDS -- not an instance only the
    /// server's recommendations added.
    var approvedNetworkHosts: [String] {
        mastodon.map(\.instanceHost) + browsedMastodon.filter { !autoAddedMastodon.contains($0) } + bluesky.map(\.pdsHost)
    }

    func isPaused(_ source: FeedSource) -> Bool { pausedSources.contains(source.id) }

    mutating func setPaused(_ paused: Bool, _ source: FeedSource) {
        pausedSources.removeAll { $0 == source.id }
        if paused { pausedSources.append(source.id) }
    }

    /// The server (feed source) an account belongs to: its Rellm host, its Mastodon instance, or Bluesky.
    func source(ofAccount id: String) -> FeedSource? {
        if let a = rellm.first(where: { $0.id == id }) { return FeedSource(kind: .rellm, host: a.host) }
        if let a = mastodon.first(where: { $0.id == id }) { return FeedSource(kind: .mastodon, host: a.instanceHost) }
        if bluesky.contains(where: { $0.id == id }) { return .bluesky }
        return nil
    }

    /// Brings a Rellm account's stored name and picture up to date with what the server says now (the profile editor saved a
    /// new one): the Accounts button and panel draw the account from this record, which is otherwise written only at sign-in.
    /// Returns whether anything changed.
    @discardableResult
    mutating func updateRellmIdentity(accountId: String, username: String, displayName: String?, avatarMediaId: String?) -> Bool {
        guard let i = rellm.firstIndex(where: { $0.id == accountId }) else { return false }
        let name = displayName.flatMap { $0.isEmpty ? nil : $0 }
        let avatar = avatarMediaId.flatMap { $0.isEmpty ? nil : $0 }
        guard rellm[i].username != username || rellm[i].displayName != name || rellm[i].avatarMediaId != avatar else { return false }
        rellm[i].username = username
        rellm[i].displayName = name
        rellm[i].avatarMediaId = avatar
        return true
    }

    /// Switches an account on or off. Switching one on also switches its server on (an account on a hidden server
    /// would be enabled but invisible) and switches off the other accounts on that server: one account per Rellm server
    /// or Mastodon instance is on at a time, as in the web app.
    mutating func setEnabled(_ enabled: Bool, accountId: String) {
        if let i = rellm.firstIndex(where: { $0.id == accountId }) {
            if enabled { for j in rellm.indices where j != i && rellm[j].host == rellm[i].host { rellm[j].enabled = false } }
            rellm[i].enabled = enabled
        }
        if let i = mastodon.firstIndex(where: { $0.id == accountId }) {
            if enabled { for j in mastodon.indices where j != i && mastodon[j].instanceHost == mastodon[i].instanceHost { mastodon[j].enabled = false } }
            mastodon[i].enabled = enabled
        }
        if let i = bluesky.firstIndex(where: { $0.id == accountId }) {
            // A Bluesky account is also a server: every Bluesky source reads the same network, so one is on at a time (as in the
            // web app). Switching an account on switches the other accounts -- and the bsky.app server -- off; switching the last
            // one off leaves the network off until something is picked again.
            if enabled { for j in bluesky.indices where j != i { bluesky[j].enabled = false } }
            bluesky[i].enabled = enabled
            if !enabled && enabledBluesky.isEmpty { setPaused(true, .bluesky) }
        }
        if enabled, let source = source(ofAccount: accountId) { setPaused(false, source) }
    }

    /// Brings a book saved when several accounts on one server could be on down to one each (`setEnabled`), keeping the one
    /// that was being acted as: the first that is on and signed in, else the first that is on.
    mutating func enforceOneAccountPerServer() {
        var kept: [String: String] = [:]
        for a in rellm where a.enabled && !a.needsPassword && kept[a.host] == nil { kept[a.host] = a.id }
        for a in rellm where a.enabled && kept[a.host] == nil { kept[a.host] = a.id }
        for i in rellm.indices where rellm[i].enabled && kept[rellm[i].host] != rellm[i].id { rellm[i].enabled = false }
        var instances: [String: String] = [:]
        for a in mastodon where a.enabled && !a.needsReauth && instances[a.instanceHost] == nil { instances[a.instanceHost] = a.id }
        for a in mastodon where a.enabled && instances[a.instanceHost] == nil { instances[a.instanceHost] = a.id }
        for i in mastodon.indices where mastodon[i].enabled && instances[mastodon[i].instanceHost] != mastodon[i].id { mastodon[i].enabled = false }
    }

    /// Whether the bsky.app server (the anonymous AppView) is the Bluesky source in use: switched on, with no Bluesky account on
    /// -- an enabled account reads the network itself and takes the server's place.
    var blueskyAppViewOn: Bool { !isPaused(.bluesky) && enabledBluesky.isEmpty }

    /// Switches the bsky.app server on (which switches every Bluesky account off) or off.
    mutating func setBlueskyAppView(_ on: Bool) {
        if on { for i in bluesky.indices { bluesky[i].enabled = false } }
        setPaused(!on, .bluesky)
    }

    /// Switches a server on or off. Switching one off also switches off every account on it; switching it on leaves
    /// the accounts as the reader had them.
    mutating func setServerShown(_ shown: Bool, _ source: FeedSource) {
        setPaused(!shown, source)
        guard !shown else { return }
        for i in rellm.indices where source.kind == .rellm && rellm[i].host == source.host { rellm[i].enabled = false }
        for i in mastodon.indices where source.kind == .mastodon && mastodon[i].instanceHost == source.host { mastodon[i].enabled = false }
        if source.kind == .bluesky { for i in bluesky.indices { bluesky[i].enabled = false } }
    }

    /// Takes up the server's recommendations that haven't been yet. A recommended server is added; one that is only
    /// `configured` (not `pinned`) starts switched off. Returns whether anything changed.
    @discardableResult
    mutating func apply(_ defaults: FederationDefaults, main: String) -> Bool {
        var changed = false
        func take(_ key: String) -> Bool {
            guard !importedDefaults.contains(key) else { return false }
            importedDefaults.append(key)
            changed = true
            return true
        }
        for entry in defaults.servers where entry.added && entry.host != main {
            guard take("server:\(entry.host)") else { continue }
            // A server the reader already added keeps whatever state they gave it: only a new one starts switched off.
            if !extraServers.contains(entry.host) {
                extraServers.append(entry.host)
                autoAddedServers.append(entry.host)
                if !entry.pinned { setPaused(true, FeedSource(kind: .rellm, host: entry.host)) }
            }
        }
        for entry in defaults.mastodon where entry.added {
            guard take("mastodon:\(entry.host)") else { continue }
            // An instance the reader is already signed in to needs no separate entry; one they already browse keeps its state.
            if !browsedMastodon.contains(entry.host) && !mastodon.contains(where: { $0.instanceHost == entry.host }) {
                browsedMastodon.append(entry.host)
                autoAddedMastodon.append(entry.host)
                // As the web app does (`enabled = pinned_by_default`): a `configured` instance that isn't `pinned` is added but
                // starts switched off, for the reader to opt into.
                if !entry.pinned { setPaused(true, FeedSource(kind: .mastodon, host: entry.host)) }
            }
        }
        // One Bluesky source shows at a time: the first pinned AppView, else the first configured one.
        let blueskyChoice = defaults.bluesky.first { $0.pinned } ?? defaults.bluesky.first { $0.added }
        if let entry = blueskyChoice, take("bluesky:\(entry.host)"), browsedBluesky == nil {
            browsedBluesky = entry.host
            if !entry.pinned { setPaused(true, .bluesky) }
        }
        return changed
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
