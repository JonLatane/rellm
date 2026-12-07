import SwiftUI
import UIKit

/// The signed-in side of the app: the account book (Rellm, Mastodon and Bluesky accounts, in the Keychain), and the
/// services the pages read through. One per app, shared by every page.
@MainActor
final class NativeSession: ObservableObject {
    let endpoint: ServerEndpoint
    let accounts: AccountService
    let rpc: RellmRPC
    let loader: FeedLoader

    /// A snapshot of the accounts: refreshed after anything that can change them (`reload()`).
    @Published private(set) var book = AccountBook()
    @Published private(set) var isLoaded = false
    /// Secure storage couldn't be read or written, so what is signed in may not survive a relaunch.
    @Published private(set) var storageProblem = false
    /// Tokens for private media, kept fresh while the app is in use (`refreshMediaAuthorization`).
    @Published private(set) var mediaAuthorizer = MediaAuthorizer()
    private var mediaTask: Task<Void, Never>?
    /// Bumped whenever the account list changes, so a refresh that started before the change can't publish its (now
    /// possibly signed-out account's) tokens afterwards.
    private var mediaEpoch = 0
    /// The Accounts panel (the floating sheet over the page) is open.
    @Published var accountsOpen = false

    init(endpoint: ServerEndpoint, store: any SecretStore = KeychainSecretStore()) {
        self.endpoint = endpoint
        let rpc = RellmRPC()
        self.rpc = rpc
        #if targetEnvironment(macCatalyst)
            let device = "Mac"
        #else
            let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
        // The device *kind*, never its name (people name their phones after themselves).
        accounts = AccountService(store: store, rpc: rpc, deviceName: "Rellm app on \(device)")
        loader = FeedLoader(accounts: accounts, rpc: rpc, mainHost: endpoint.host)
    }

    func start() async {
        await accounts.load()
        book = await accounts.book
        storageProblem = await accounts.storageProblem
        isLoaded = true
        // Not awaited: an unreachable saved server must not hold the app on the splash screen.
        Task { [weak self] in await self?.refreshMediaAuthorization() }
        // Access tokens last 15 minutes and `accessToken(for:)` returns the saved one until its last minute, then mints a new one:
        // checking twice a minute can't step over that window (and a check that mints nothing makes no request).
        mediaTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await self?.refreshMediaAuthorization()
            }
        }
    }

    /// Reads (minting if needed) the access token of each server's active account, for `MediaAuthorizer`.
    func refreshMediaAuthorization() async {
        let epoch = mediaEpoch
        var tokens: [String: String] = [:]
        let latest = await accounts.book
        for account in latest.rellm where account.enabled && !account.needsPassword && tokens[MediaAuthorizer.key(host: account.host)] == nil {
            if let token = try? await accounts.accessToken(for: account.id) { tokens[MediaAuthorizer.key(host: account.host)] = token }
        }
        guard epoch == mediaEpoch else { return }  // accounts changed meanwhile; the refresh that change started is the one that counts
        let next = MediaAuthorizer(tokens: tokens)
        if next != mediaAuthorizer { mediaAuthorizer = next }
    }

    func reload() async {
        let latest = await accounts.book
        let accountsChanged = latest.feedContext != book.feedContext
        if latest != book { book = latest }
        let problem = await accounts.storageProblem
        if problem != storageProblem { storageProblem = problem }
        // Signing in/out or disabling an account changes whose private media can be shown.
        if accountsChanged {
            // Whoever's token was in use stops being sent *now* (an account signed out, disabled, or swapped for another on
            // the same server); the refresh that follows adds back the current accounts' tokens, which are already minted
            // and so arrive without a network request.
            mediaEpoch += 1
            if !mediaAuthorizer.tokens.isEmpty { mediaAuthorizer = MediaAuthorizer() }
            Task { [weak self] in await self?.refreshMediaAuthorization() }
        }
    }

    var mainHost: String { endpoint.host }

    /// Someone is signed in to a Rellm server.
    var isSignedIn: Bool { book.rellm.contains { $0.enabled && !$0.needsPassword } }

    /// Every Rellm server the app reads from, the app's own first.
    var rellmServers: [String] { book.rellmServers(main: endpoint.host) }

    func dataSource(host: String?) -> RellmDataSource? {
        guard let endpoint = host.flatMap({ ServerEndpoint($0) }) ?? Optional(self.endpoint) else { return nil }
        return RellmDataSource(endpoint: endpoint, rpc: rpc, accounts: accounts)
    }
}
