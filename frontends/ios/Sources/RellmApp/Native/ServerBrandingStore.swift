import SwiftUI

/// What each Rellm server looks like -- name, logo, primary and navigation colors -- for the Accounts panel's server chips
/// and account rows. The app's own server's branding is `AppModel`'s; the others are read from their `GetServerConfiguration`
/// (public, no account needed) and kept on disk like it, so the chips are colored before the network answers.
@MainActor
final class ServerBrandingStore: ObservableObject {
    @Published private(set) var brandings: [String: ServerBranding] = [:]
    /// Servers that didn't answer the last time they were asked.
    @Published private(set) var unreachable: Set<String> = []
    private let cache: BrandingCache
    private let client = RellmServerClient()
    /// Whether a host may be contacted (`NativeSession.mayContact`): a server a post or profile only *names* is not asked for its
    /// branding if it isn't a public address or one the reader has on.
    var mayContact: (String) -> Bool = { _ in true }
    private var fetchedAt: [String: Date] = [:]
    private var inFlight: Set<String> = []
    private static let staleAfter: TimeInterval = 15 * 60

    init() {
        cache = BrandingCache(
            directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Rellm", isDirectory: true))
    }

    /// What is known of `host` now (disk first), `nil` before anything is.
    func branding(for host: String) -> ServerBranding? {
        if let known = brandings[host] { return known }
        guard let endpoint = ServerEndpoint(host) else { return nil }
        return cache.load(for: endpoint)
    }

    /// Asks the servers that haven't been asked lately (`force`: all of them, now -- a "Reconnect"). Each request belongs to the
    /// store, not to whoever asked: a view that goes away (its task is cancelled) neither stops the request nor makes the
    /// server look unreachable, and the next asker finds it in flight.
    func refresh(_ hosts: [String], force: Bool = false) async {
        var started: [Task<Void, Never>] = []
        for host in hosts {
            if let at = fetchedAt[host], !force, Date().timeIntervalSince(at) < Self.staleAfter { continue }
            guard let endpoint = ServerEndpoint(host), mayContact(endpoint.host), inFlight.insert(host).inserted else { continue }
            started.append(
                Task { [client, cache] in
                    let branding = try? await client.fetchBranding(for: endpoint)
                    if let branding { cache.save(branding, for: endpoint) }
                    self.finish(host, branding)
                })
        }
        for task in started { await task.value }
    }

    private func finish(_ host: String, _ branding: ServerBranding?) {
        inFlight.remove(host)
        fetchedAt[host] = Date()
        if let branding {
            brandings[host] = branding
            unreachable.remove(host)
        } else {
            unreachable.insert(host)
            // What the disk had still shows.
            if brandings[host] == nil, let endpoint = ServerEndpoint(host), let cached = cache.load(for: endpoint) { brandings[host] = cached }
        }
    }
}
