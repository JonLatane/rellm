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
        isLoaded = true
    }

    func reload() async {
        let latest = await accounts.book
        if latest != book { book = latest }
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
