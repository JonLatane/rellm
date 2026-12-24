import Foundation

/// A Mastodon sign-in in progress: the app was registered on the instance, the person has been sent to approve it, and
/// this is what is needed when they come back with a `code`.
struct MastodonAuthRequest: Equatable, Sendable {
    var instance: String
    var clientId: String
    var clientSecret: String?
    var verifier: String
    var state: String
    var redirectURI: String
    var authorizeURL: URL
}

extension AccountService {
    // MARK: Mastodon

    /// Step one: registers the app on `instance` and builds the URL the person approves it at.
    func beginMastodon(instance rawInstance: String, redirectURI: String, clientName: String, website: String?) async throws -> MastodonAuthRequest {
        guard let endpoint = ServerEndpoint(rawInstance) else { throw MastodonError.invalidInstance }
        let instance = endpoint.host
        // The reader typed this instance in to sign in to it: that approves it for their network for these calls (it may be self-hosted
        // there), before there is an account to approve it.
        let app = try await mastodonAPI.registerApp(instance: instance, redirectURI: redirectURI, clientName: clientName, website: website, approving: true)
        let pkce = PKCE.generate()
        let state = PKCE.generate().verifier
        guard let url = MastodonAPI.authorizeURL(instance: instance, clientId: app.clientId, redirectURI: redirectURI, challenge: pkce.challenge, state: state) else {
            throw MastodonError.invalidInstance
        }
        return MastodonAuthRequest(
            instance: instance, clientId: app.clientId, clientSecret: app.clientSecret, verifier: pkce.verifier, state: state,
            redirectURI: redirectURI, authorizeURL: url)
    }

    /// Step two: the callback URL the instance sent the person back to. Checks `state`, exchanges the code, reads who
    /// signed in, and stores the account.
    @discardableResult
    func finishMastodon(_ request: MastodonAuthRequest, callbackURL: URL) async throws -> MastodonAccount {
        let items = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if items.first(where: { $0.name == "error" }) != nil { throw MastodonError.unauthorized }
        guard items.first(where: { $0.name == "state" })?.value == request.state,
            let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty
        else { throw MastodonError.malformed }
        let tokens = try await mastodonAPI.exchangeCode(
            instance: request.instance, clientId: request.clientId, clientSecret: request.clientSecret, code: code,
            verifier: request.verifier, redirectURI: request.redirectURI, approving: true)
        let profile = try await mastodonAPI.verifyCredentials(instance: request.instance, token: tokens.accessToken, approving: true)
        guard let username = profile["username"]?.text else { throw MastodonError.malformed }
        var account = MastodonAccount(
            instanceHost: request.instance, accountId: profile["id"]?.text, username: username,
            displayName: profile["display_name"]?.text, avatarURL: MastodonAdapter.imageURL(profile["avatar"]?.text)?.absoluteString,
            accessToken: tokens.accessToken, refreshToken: tokens.refreshToken, clientId: request.clientId, clientSecret: request.clientSecret)
        account.refreshedAt = now()
        update { book in
            if let index = book.mastodon.firstIndex(where: { $0.id == account.id }) {
                book.mastodon[index] = account
            } else {
                book.mastodon.append(account)
            }
            // Signing in switches the account on: its instance with it, and the instance's other accounts off.
            book.setEnabled(true, accountId: account.id)
        }
        return account
    }

    /// Runs `body` with the account's access token. A 401 means the token is dead: with a refresh token, the refresh
    /// grant gets a new one and the call is retried once; otherwise (or if that fails) the account is marked
    /// `needsReauth` and `AccountError.sessionEnded` is thrown. Other failures -- the network, a 5xx -- change nothing.
    func performMastodon<T: Sendable>(accountId: String, _ body: @Sendable (MastodonAccount) async throws -> T) async throws -> T {
        guard let account = book.mastodon.first(where: { $0.id == accountId }) else { throw AccountError.unknownAccount }
        if account.needsReauth || isDemo { throw AccountError.sessionEnded }
        do {
            return try await body(account)
        } catch MastodonError.unauthorized {
            // Another call may have refreshed this account while this one was in flight (an instance that invalidates a
            // refresh token once it is used would then reject a second refresh): use what is stored now, if it is newer.
            if let current = book.mastodon.first(where: { $0.id == accountId }), current.accessToken != account.accessToken {
                do { return try await body(current) } catch MastodonError.unauthorized {
                    markMastodonNeedsReauth(accountId, ifTokenIs: current.accessToken)
                    throw AccountError.sessionEnded
                }
            }
            guard account.refreshToken != nil else {
                markMastodonNeedsReauth(accountId, ifTokenIs: account.accessToken)
                throw AccountError.sessionEnded
            }
            do {
                try await refreshMastodon(account)
            } catch AccountError.sessionEnded {
                // Only if nobody has replaced the credential meanwhile.
                markMastodonNeedsReauth(accountId, ifTokenIs: account.accessToken)
                throw AccountError.sessionEnded
            }
            guard let refreshed = book.mastodon.first(where: { $0.id == accountId }) else { throw AccountError.unknownAccount }
            do {
                return try await body(refreshed)
            } catch MastodonError.unauthorized {
                markMastodonNeedsReauth(accountId, ifTokenIs: refreshed.accessToken)
                throw AccountError.sessionEnded
            }
        }
    }

    /// Spends `account`'s refresh token for new tokens, one refresh at a time: a caller holding the same token joins it.
    /// A refused refresh doesn't mark the account: the access token may still work (`keepSessionsAlive` refreshes ahead of
    /// need), so only a caller whose access token was refused does that.
    func refreshMastodon(_ account: MastodonAccount) async throws {
        guard let refreshToken = account.refreshToken else { return }
        let key = account.id + "\u{0}" + refreshToken
        if let running = mastodonRefreshes[key] { return try await running.value }
        // Already replaced by someone else's refresh or a new sign-in: that token is the one to use.
        guard book.mastodon.contains(where: { $0.id == account.id && $0.refreshToken == refreshToken }) else { return }
        let task = Task<Void, Error> { try await self.refreshMastodonNow(account, refreshToken: refreshToken) }
        mastodonRefreshes[key] = task
        defer { mastodonRefreshes[key] = nil }
        try await task.value
    }

    private func refreshMastodonNow(_ account: MastodonAccount, refreshToken: String) async throws {
        do {
            let tokens = try await mastodonAPI.refresh(
                instance: account.instanceHost, clientId: account.clientId, clientSecret: account.clientSecret, refreshToken: refreshToken)
            update { book in
                if let i = book.mastodon.firstIndex(where: { $0.id == account.id && $0.refreshToken == refreshToken }) {
                    book.mastodon[i].accessToken = tokens.accessToken
                    book.mastodon[i].refreshToken = tokens.refreshToken ?? refreshToken
                    book.mastodon[i].refreshedAt = now()
                }
            }
        } catch MastodonError.unauthorized, MastodonError.http(400) {
            throw AccountError.sessionEnded
        }
    }

    /// Marks the account for reconnecting -- unless its credential is no longer the one that failed.
    private func markMastodonNeedsReauth(_ accountId: String, ifTokenIs token: String) {
        update { book in
            if let i = book.mastodon.firstIndex(where: { $0.id == accountId }), book.mastodon[i].accessToken == token {
                book.mastodon[i].needsReauth = true
            }
        }
    }

    /// Disconnects a Mastodon account: the token is revoked on the instance (best effort), then forgotten here.
    func disconnectMastodon(accountId: String) async {
        guard let account = book.mastodon.first(where: { $0.id == accountId }) else { return }
        if !account.needsReauth {
            await mastodonAPI.revoke(instance: account.instanceHost, clientId: account.clientId, clientSecret: account.clientSecret, token: account.accessToken)
        }
        remove(accountId: accountId)
    }

    // MARK: Bluesky

    /// Connects a Bluesky account with a handle and an App Password: finds the account's PDS, signs in there, reads the
    /// profile for the Accounts panel, and stores the session.
    @discardableResult
    func connectBluesky(handle rawHandle: String, appPassword: String) async throws -> BlueskyAccount {
        guard let handle = BlueskyAPI.normalizeHandle(rawHandle) else { throw BlueskyError.invalidHandle }
        let pds = try await blueskyAPI.resolvePDS(handle: handle)
        let session = try await blueskyAPI.createSession(pds: pds, identifier: handle, appPassword: appPassword)
        var account = BlueskyAccount(
            did: session.did, handle: session.handle, pdsHost: pds, accessJwt: session.accessJwt, refreshJwt: session.refreshJwt)
        account.refreshedAt = now()
        if let profile = try? await blueskyAPI.profile(actor: session.did, host: pds, accessJwt: session.accessJwt) {
            account.displayName = profile["displayName"]?.text
            account.avatarURL = MastodonAdapter.imageURL(profile["avatar"]?.text)?.absoluteString
        }
        update { book in
            if let index = book.bluesky.firstIndex(where: { $0.id == account.id }) {
                book.bluesky[index] = account
            } else {
                book.bluesky.append(account)
            }
            // Signing in switches the account on, and so the other Bluesky sources (accounts, the bsky.app server) off.
            book.setEnabled(true, accountId: account.id)
        }
        return account
    }

    /// Runs `body` with the account. An expired access token is refreshed (`refreshSession`, which also rotates the
    /// refresh token -- stored at once) and the call retried once; a dead refresh token marks the account `needsReauth`.
    func performBluesky<T: Sendable>(accountId: String, _ body: @Sendable (BlueskyAccount) async throws -> T) async throws -> T {
        guard let account = book.bluesky.first(where: { $0.id == accountId }) else { throw AccountError.unknownAccount }
        if account.needsReauth || isDemo { throw AccountError.sessionEnded }
        do {
            return try await body(account)
        } catch BlueskyError.expiredToken {
            try await refreshBluesky(account)
            guard let refreshed = book.bluesky.first(where: { $0.id == accountId }) else { throw AccountError.unknownAccount }
            return try await body(refreshed)
        }
    }

    /// Refreshes `account`'s session (which rotates its refresh token), one refresh at a time: a caller holding the same
    /// token joins it.
    func refreshBluesky(_ account: BlueskyAccount) async throws {
        let key = account.id + "\u{0}" + account.refreshJwt
        if let running = blueskyRefreshes[key] { return try await running.value }
        // Already replaced by someone else's refresh or a new sign-in: that session is the one to use.
        guard book.bluesky.contains(where: { $0.id == account.id && $0.refreshJwt == account.refreshJwt }) else { return }
        let task = Task<Void, Error> { try await self.refreshBlueskyNow(account) }
        blueskyRefreshes[key] = task
        defer { blueskyRefreshes[key] = nil }
        try await task.value
    }

    private func refreshBlueskyNow(_ account: BlueskyAccount) async throws {
        let session: BlueskyAPI.Session
        do {
            session = try await blueskyAPI.refreshSession(pds: account.pdsHost, refreshJwt: account.refreshJwt)
        } catch BlueskyError.sessionEnded {
            update { book in
                if let i = book.bluesky.firstIndex(where: { $0.id == account.id && $0.refreshJwt == account.refreshJwt }) {
                    book.bluesky[i].needsReauth = true
                }
            }
            throw AccountError.sessionEnded
        }
        update { book in
            if let i = book.bluesky.firstIndex(where: { $0.id == account.id && $0.refreshJwt == account.refreshJwt }) {
                book.bluesky[i].accessJwt = session.accessJwt
                book.bluesky[i].refreshJwt = session.refreshJwt
                book.bluesky[i].handle = session.handle
                book.bluesky[i].refreshedAt = now()
            }
        }
    }
}
