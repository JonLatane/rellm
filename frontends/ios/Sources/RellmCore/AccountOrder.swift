import Foundation

// The Accounts panel's reorderable strips, as in the web app: one row of server "chips" (Rellm servers, browsed Mastodon
// instances and the Bluesky AppView together, the app's own server always first and fixed) and a list of account rows
// (Rellm, Mastodon and Bluesky accounts together). The reader's order is saved in the book; whatever it doesn't name
// (a server or account added since) follows in the default order.

/// One server in the strip.
enum ServerChipKind: Equatable, Hashable, Sendable {
    case rellm(host: String)
    case mastodon(host: String)
    case bluesky

    var key: String {
        switch self {
        case .rellm(let host): return "rellm:\(host)"
        case .mastodon(let host): return "mastodon:\(host)"
        case .bluesky: return "bluesky"
        }
    }
}

/// One account in the list. The key is the account's own ID (already unique across networks).
enum AccountRowKind: Equatable, Hashable, Sendable {
    case rellm(id: String)
    case mastodon(id: String)
    case bluesky(id: String)

    var key: String {
        switch self {
        case .rellm(let id), .mastodon(let id), .bluesky(let id): return id
        }
    }
}

extension AccountBook {
    /// The servers in the strip, in the reader's order -- the app's own (`main`) always first.
    func serverChips(main: String) -> [ServerChipKind] {
        var present: [ServerChipKind] = rellmServers(main: main).map { .rellm(host: $0) }
        present += browsedMastodon.map { .mastodon(host: $0) }
        if browsedBluesky != nil { present.append(.bluesky) }
        let byKey = Dictionary(present.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var ordered: [ServerChipKind] = []
        for key in serverOrder {
            if let chip = byKey[key], seen.insert(key).inserted { ordered.append(chip) }
        }
        for chip in present where seen.insert(chip.key).inserted { ordered.append(chip) }
        // The app's own server is pinned to the front.
        if let index = ordered.firstIndex(of: .rellm(host: main)), index != 0 {
            ordered.insert(ordered.remove(at: index), at: 0)
        }
        return ordered
    }

    /// Whether the chip at `index` of `chips` can be moved by `delta` (±1): never the first, never into its place.
    static func canMove(index: Int, by delta: Int, count: Int, firstFixed: Bool) -> Bool {
        let lowest = firstFixed ? 1 : 0
        guard index >= lowest else { return false }
        let target = index + delta
        return target >= lowest && target < count
    }

    /// Moves a server one place left (`-1`) or right (`+1`) in the strip. Returns whether it moved.
    @discardableResult
    mutating func moveServer(_ key: String, by delta: Int, main: String) -> Bool {
        var keys = serverChips(main: main).map(\.key)
        guard let index = keys.firstIndex(of: key), Self.canMove(index: index, by: delta, count: keys.count, firstFixed: true) else { return false }
        keys.swapAt(index, index + delta)
        serverOrder = keys
        return true
    }

    /// Moves a server to where `target` is (a drag and drop). Nothing moves onto, or the app's own server off, the first place.
    @discardableResult
    mutating func moveServer(_ key: String, onto target: String, main: String) -> Bool {
        var keys = serverChips(main: main).map(\.key)
        guard key != target, let from = keys.firstIndex(of: key), from != 0, let to = keys.firstIndex(of: target) else { return false }
        keys.remove(at: from)
        keys.insert(key, at: max(1, to))
        serverOrder = keys
        return true
    }

    /// The accounts in the list, in the reader's order.
    var accountRows: [AccountRowKind] {
        var present: [AccountRowKind] = rellm.map { .rellm(id: $0.id) }
        present += mastodon.map { .mastodon(id: $0.id) }
        present += bluesky.map { .bluesky(id: $0.id) }
        let byKey = Dictionary(present.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var ordered: [AccountRowKind] = []
        for key in accountOrder {
            if let row = byKey[key], seen.insert(key).inserted { ordered.append(row) }
        }
        for row in present where seen.insert(row.key).inserted { ordered.append(row) }
        return ordered
    }

    /// The accounts the Accounts button shows an avatar for, in the panel's order: every one that is signed in and switched
    /// on (a disabled account, or one whose session ended and needs a new login, contributes nothing, so it has none).
    var menuAccounts: [AccountRowKind] {
        accountRows.filter { row in
            switch row {
            case .rellm(let id): return rellm.first { $0.id == id }.map { $0.enabled && !$0.needsPassword } ?? false
            case .mastodon(let id): return mastodon.first { $0.id == id }.map { $0.enabled && !$0.needsReauth } ?? false
            case .bluesky(let id): return bluesky.first { $0.id == id }.map { $0.enabled && !$0.needsReauth } ?? false
            }
        }
    }

    @discardableResult
    mutating func moveAccount(_ key: String, by delta: Int) -> Bool {
        var keys = accountRows.map(\.key)
        guard let index = keys.firstIndex(of: key), Self.canMove(index: index, by: delta, count: keys.count, firstFixed: false) else { return false }
        keys.swapAt(index, index + delta)
        accountOrder = keys
        return true
    }

    @discardableResult
    mutating func moveAccount(_ key: String, onto target: String) -> Bool {
        var keys = accountRows.map(\.key)
        guard key != target, let from = keys.firstIndex(of: key), let to = keys.firstIndex(of: target) else { return false }
        keys.remove(at: from)
        keys.insert(key, at: to)
        accountOrder = keys
        return true
    }
}
