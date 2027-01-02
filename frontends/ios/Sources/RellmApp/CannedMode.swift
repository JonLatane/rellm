// The UI tests' made-up world (`-RellmCannedServer 1`, `UITests/CannedUITests.swift`). Debug builds only.

#if DEBUG
import Foundation

/// What a launch with `-RellmCannedServer 1` runs on: `CannedServer` in front of the network, its signed-in accounts in memory
/// (never the Keychain), and settings of its own, emptied at every launch, so one test never sees what another left behind.
///
/// - `-RellmCannedSignedOut 1`: no accounts.
/// - `-RellmCannedAdmin 0`: the signed-in account is not an admin.
/// - `-RellmCannedPolicy 1`: it has a changed privacy policy to accept.
/// - `-RellmCannedBrowser 1`: "In-App Browser" (and its history) is on.
/// - `-RellmCannedRoute <url>`: open this link once the app is up, as a universal link would (`AppModel.open`).
enum CannedMode {
    struct World {
        var server: CannedServer
        var store: InMemorySecretStore
        var defaults: UserDefaults
        var endpoint: ServerEndpoint
        var cacheDirectory: URL
        var route: URL?
    }

    private static func flag(_ name: String) -> Bool? {
        UserDefaults.standard.string(forKey: name).map { !["", "0", "false", "no"].contains($0.lowercased()) }
    }

    /// Installs the canned server if the launch asked for it.
    static func start() -> World? {
        guard flag("RellmCannedServer") == true, let endpoint = ServerEndpoint(CannedServer.host),
            let defaults = UserDefaults(suiteName: "rellm.canned")
        else { return nil }
        defaults.removePersistentDomain(forName: "rellm.canned")
        // (No notification prompt over the pages.)
        defaults.set(false, forKey: "rellm.prefs.pushNotifications.v1")
        if flag("RellmCannedBrowser") == true {
            defaults.set(true, forKey: "rellm.prefs.inAppBrowser.v1")
            defaults.set(true, forKey: "rellm.prefs.closedTabHistory.v1")
        }
        let server = CannedServer(pendingPolicy: flag("RellmCannedPolicy") == true, isAdmin: flag("RellmCannedAdmin") != false)
        server.install()
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("rellm-canned-\(UUID().uuidString)", isDirectory: true)
        return World(
            server: server, store: flag("RellmCannedSignedOut") == true ? InMemorySecretStore() : server.accountStore(),
            defaults: defaults, endpoint: endpoint, cacheDirectory: cache,
            route: UserDefaults.standard.string(forKey: "RellmCannedRoute").flatMap(URL.init(string:)))
    }
}
#endif
