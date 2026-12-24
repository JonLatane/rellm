import AuthenticationServices
import SwiftUI
import UIKit

/// What the Accounts panel does: signing in, creating accounts, connecting Mastodon and Bluesky, and managing what is
/// connected. Every operation reports a short, PII-free message on failure.
@MainActor
final class AccountsModel: ObservableObject {
    @Published private(set) var isBusy = false
    @Published var message: String?

    private let session: NativeSession
    /// Read at each sign-in: the server's short name may arrive (or change) after this model is made.
    private let clientName: @MainActor () -> String
    private let presenter = WebAuthPresenter()

    init(session: NativeSession, clientName: @escaping @MainActor () -> String) {
        self.session = session
        self.clientName = clientName
    }

    private func run(_ work: () async throws -> Void) async -> Bool {
        isBusy = true
        message = nil
        defer { isBusy = false }
        do {
            try await work()
            await session.reload()
            return true
        } catch is CancellationError {
            return false
        } catch {
            message = Self.describe(error)
            await session.reload()
            return false
        }
    }

    // MARK: Rellm

    func signIn(host: String, username: String, password: String) async -> Bool {
        await run {
            guard ServerEndpoint(host) != nil else { throw AccountsFormError.badServer }
            let server = ServerEndpoint(host)?.host ?? host
            try await session.accounts.signIn(host: server, username: username.trimmed, password: password)
            // Only a server that took the login is worth remembering (a typo shouldn't leave a dead one in the list).
            await session.accounts.rememberServer(ServerEndpoint(host)?.host ?? host)
        }
    }

    /// "Sign in from <server>…": sends the reader to their own browser, at the server's real address, to sign in on the server's page
    /// (where their password manager matches it by host and the app never sees the password). The page returns to the app through a
    /// `/auth/app/…` link (`NativeSession.completeBrowserSignIn`).
    func signInFromBrowser(host: String) async {
        message = nil
        session.accountsNotice = nil
        do {
            let request = try await session.accounts.beginBrowserSignIn(server: host, returnHost: session.mainHost)
            if !(await UIApplication.shared.open(request.url)) {
                await session.accounts.cancelBrowserSignIn()
                message = "Couldn't open your browser."
            }
        } catch {
            message = Self.describe(error)
        }
    }

    /// The same inside the app (Debug "Sign in Via Webview"): the Accounts panel's web tab shows the page.
    func signInInWebView(host: String) async {
        message = nil
        session.accountsNotice = nil
        do {
            let request = try await session.accounts.beginBrowserSignIn(server: host, returnHost: session.mainHost)
            withAnimation(Motion.smooth) { session.webSignIn = request }
        } catch {
            message = Self.describe(error)
        }
    }

    /// What the reader must accept before `createAccount`; nil (with `message` saying why) if the server couldn't say.
    func signUpTerms(host: String) async -> SignUpTerms? {
        isBusy = true
        message = nil
        defer { isBusy = false }
        do {
            guard let server = ServerEndpoint(host)?.host else { throw AccountsFormError.badServer }
            return try await session.accounts.signUpTerms(host: server)
        } catch is CancellationError {
            return nil
        } catch {
            message = Self.describe(error)
            return nil
        }
    }

    func createAccount(host: String, username: String, password: String, accepting terms: SignUpTerms) async -> Bool {
        await run {
            guard ServerEndpoint(host) != nil else { throw AccountsFormError.badServer }
            let server = ServerEndpoint(host)?.host ?? host
            try await session.accounts.createAccount(host: server, username: username.trimmed, password: password, accepting: terms)
            await session.accounts.rememberServer(ServerEndpoint(host)?.host ?? host)
        }
    }

    /// What a text/email code sign-in step came to.
    enum CodeStep: Equatable {
        /// A code was sent: ask for it.
        case challenge(VerificationChallenge)
        case signedIn
        /// `message` says why.
        case failed
    }

    /// The ways `host` lets people sign in (password, and text/email codes where it offers them).
    func loginMethods(host: String) async -> [ContactLoginMethod]? {
        guard let server = ServerEndpoint(host)?.host else { return nil }
        return await session.accounts.discoveredLoginMethods(host: server)
    }

    /// One phase of a text/email code sign-in (`AccountService.signIn(host:contact:code:consent:)`): no `code` asks the
    /// server to send one, a code signs in. The server's code errors get the web app's wording (`ContactAuth.friendlyMessage`).
    func codeSignIn(host: String, contact: ContactLogin, code: String?, consent: Bool) async -> CodeStep {
        guard let server = ServerEndpoint(host)?.host else { message = Self.describe(AccountsFormError.badServer); return .failed }
        isBusy = true
        message = nil
        defer { isBusy = false }
        do {
            switch try await session.accounts.signIn(host: server, contact: contact, code: code, consent: consent) {
            case .challenge(let challenge):
                return .challenge(challenge)
            case .signedIn:
                await session.accounts.rememberServer(server)
                await session.reload()
                return .signedIn
            }
        } catch is CancellationError {
            return .failed
        } catch let error as RPCError {
            message = ContactAuth.friendlyMessage(error.message ?? "") ?? Self.describe(error)
            return .failed
        } catch {
            message = Self.describe(error)
            return .failed
        }
    }

    func signOut(_ account: RellmAccount) async {
        _ = await run { await session.accounts.signOut(accountId: account.id) }
    }

    func remove(server host: String) async {
        _ = await run {
            await session.accounts.update { book in
                book.extraServers.removeAll { $0 == host }
                book.autoAddedServers.removeAll { $0 == host }
                book.setPaused(false, FeedSource(kind: .rellm, host: host))
            }
        }
    }

    /// Adds a Rellm server to read without signing in (its public posts, events and media).
    func addServer(_ host: String) async -> Bool {
        await run {
            guard let endpoint = ServerEndpoint(host) else { throw AccountsFormError.badServer }
            await session.accounts.addServer(endpoint.host)
            // Something the reader adds themself is on, even if they paused it before removing it.
            await session.accounts.update { $0.setPaused(false, FeedSource(kind: .rellm, host: endpoint.host)) }
        }
    }

    /// Switches a server (Rellm, a browsed Mastodon instance, the Bluesky feed) off or on without removing it.
    /// Switches a server on or off; off also switches off its accounts.
    func setPaused(_ paused: Bool, _ source: FeedSource) async {
        // (bsky.app is the one server an account takes the place of: see `AccountBook.setBlueskyAppView`.)
        await session.accounts.update { source.kind == .bluesky ? $0.setBlueskyAppView(!paused) : $0.setServerShown(!paused, source) }
        await session.reload()
    }

    /// Adds a Mastodon instance to read anonymously (its public timeline).
    func browseMastodon(_ instance: String) async -> Bool {
        await run {
            guard let endpoint = ServerEndpoint(instance) else { throw AccountsFormError.badServer }
            await session.accounts.update { book in
                // An instance the reader is signed in to (and can use) is already listed, and read, as that account.
                if !book.browsedMastodon.contains(endpoint.host), !book.enabledMastodon.contains(where: { $0.instanceHost == endpoint.host }) {
                    book.browsedMastodon.append(endpoint.host)
                }
                // The reader adding it themself approves it, even if a recommendation added it first.
                book.autoAddedMastodon.removeAll { $0 == endpoint.host }
                // Something the reader adds themself is on, even if they paused it before.
                book.setPaused(false, FeedSource(kind: .mastodon, host: endpoint.host))
            }
        }
    }

    func stopBrowsingMastodon(_ host: String) async {
        await session.accounts.update { book in
            book.browsedMastodon.removeAll { $0 == host }
            book.autoAddedMastodon.removeAll { $0 == host }
            book.setPaused(false, FeedSource(kind: .mastodon, host: host))
        }
        await session.reload()
    }

    func stopBrowsingBluesky() async {
        await session.accounts.update { book in
            book.browsedBluesky = nil
            book.setPaused(false, .bluesky)
        }
        await session.reload()
    }

    // MARK: Order

    /// One place left or right in the server strip (the app's own server stays first).
    func moveServer(_ key: String, by delta: Int) async {
        let main = session.mainHost
        await session.accounts.update { $0.moveServer(key, by: delta, main: main) }
        await session.reload()
    }

    /// A server dropped onto another one's place.
    func moveServer(_ key: String, onto target: String) async {
        let main = session.mainHost
        await session.accounts.update { $0.moveServer(key, onto: target, main: main) }
        await session.reload()
    }

    func moveAccount(_ key: String, by delta: Int) async {
        await session.accounts.update { $0.moveAccount(key, by: delta) }
        await session.reload()
    }

    func moveAccount(_ key: String, onto target: String) async {
        await session.accounts.update { $0.moveAccount(key, onto: target) }
        await session.reload()
    }

    // MARK: Mastodon

    func connectMastodon(instance: String) async -> Bool {
        await run {
            let redirect = Self.redirectURI
            let request = try await session.accounts.beginMastodon(
                instance: instance, redirectURI: redirect, clientName: clientName(), website: nil)
            let callback = try await presenter.authenticate(url: request.authorizeURL, callbackScheme: Self.callbackScheme)
            try await session.accounts.finishMastodon(request, callbackURL: callback)
        }
    }

    func disconnect(_ account: MastodonAccount) async {
        _ = await run { await session.accounts.disconnectMastodon(accountId: account.id) }
    }

    // MARK: Bluesky

    func connectBluesky(handle: String, appPassword: String) async -> Bool {
        await run { try await session.accounts.connectBluesky(handle: handle, appPassword: appPassword) }
    }

    // MARK: Any account

    func setEnabled(_ enabled: Bool, id: String) async {
        await session.accounts.setEnabled(enabled, accountId: id)
        await session.reload()
    }

    func removeLocal(id: String) async {
        await session.accounts.remove(accountId: id)
        await session.reload()
    }

    // MARK: Messages

    static var callbackScheme: String { Bundle.main.bundleIdentifier ?? "org.rellm.app" }
    static var redirectURI: String { callbackScheme + ":/oauth/mastodon" }

    /// A short message fit to show, never one that echoes what the person typed.
    static func describe(_ error: Error) -> String {
        if let error = error as? RPCError {
            switch error.message ?? "" {
            case "not_authorized", "invalid_credentials": return "That username or password isn't right."
            case "too_many_attempts": return "Too many attempts. Try again in a few minutes."
            case "username_taken", "username_already_exists": return "That username is taken."
            case "invalid_username": return "That isn't a valid username."
            case "weak_password", "password_too_short": return "Choose a longer password."
            case "account_creation_disabled", "creating_accounts_disabled": return "This server isn't accepting new accounts."
            default:
                if error.code == RPCError.unauthenticated { return "That username or password isn't right." }
                return "The server couldn't do that."
            }
        }
        if let error = error as? AccountError {
            switch error {
            case .verificationRequired: return "This account needs a verification step the app doesn't support yet. Use the website to sign in once."
            case .sessionEnded, .notSignedIn: return "Sign in again."
            case .unknownAccount: return "That server isn't valid."
            case .noPendingSignIn: return "That sign-in has expired. Start it again from this app."
            case .signInRefused: return "That sign-in couldn't be used here. Start signing in again from this app."
            case .storageFailed: return "The app couldn't save this sign-in on your device, so it wasn't started. Try again."
            }
        }
        if let error = error as? MastodonError {
            switch error {
            case .invalidInstance: return "That isn't a valid Mastodon server."
            case .unauthorized: return "Mastodon didn't approve the sign-in."
            case .http(let status): return "That Mastodon server refused the request (error \(status))."
            default: return "Couldn't reach that Mastodon server."
            }
        }
        if let error = error as? BlueskyError {
            switch error {
            case .invalidHandle: return "That isn't a valid Bluesky handle."
            case .invalidCredentials, .expiredToken: return "Bluesky didn't accept that handle and App Password."
            case .unsafePDS: return "That account's server can't be used."
            case .rateLimited: return "Bluesky says to slow down. Try again soon."
            case .sessionEnded: return "Connect that account again."
            default: return "Couldn't reach Bluesky."
            }
        }
        if let error = error as? AccountsFormError {
            switch error { case .badServer: return "That isn't a valid server address." }
        }
        if error is URLError { return "Can't reach the server. Check your connection." }
        if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin { return "" }
        return "Something went wrong."
    }
}

enum AccountsFormError: Error { case badServer }

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Runs the system's sign-in sheet (Safari's cookies, so a Mastodon login there is reused) and returns where it ended up.
@MainActor
final class WebAuthPresenter: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var current: ASWebAuthenticationSession?

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callback, error in
                if let callback { continuation.resume(returning: callback) } else { continuation.resume(throwing: error ?? CancellationError()) }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            current = session
            if !session.start() { continuation.resume(throwing: CancellationError()) }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}
