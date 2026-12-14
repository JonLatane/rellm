import Foundation

/// How often the Sessions page asks the servers again (the web app's `/sessions` page offers the same four).
enum SessionsRefreshInterval: Int, CaseIterable, Identifiable, Sendable {
    case fiveSeconds = 5
    case tenSeconds = 10
    case thirtySeconds = 30
    case oneMinute = 60

    static let standard = SessionsRefreshInterval.tenSeconds

    var id: Int { rawValue }
    var seconds: Int { rawValue }

    var label: String {
        switch self {
        case .fiveSeconds: return "5 seconds"
        case .tenSeconds: return "10 seconds"
        case .thirtySeconds: return "30 seconds"
        case .oneMinute: return "1 minute"
        }
    }
}

/// Which accounts the Sessions page lists, as the web app's `/sessions` page decides it.
enum SessionsOverview {
    /// Every Rellm account the reader is signed in to, in the Accounts panel's order -- switched-off ones too (switching an account
    /// off only stops the app using it; its sessions are still signed in). Only an account whose session has ended
    /// (`needsPassword`) is left out: it has nothing to list.
    static func accounts(in book: AccountBook) -> [RellmAccount] {
        book.accountRows.compactMap { row in
            guard case .rellm(let id) = row, let account = book.rellm.first(where: { $0.id == id }), !account.needsPassword else { return nil }
            return account
        }
    }

    /// The accounts the Admin tab can ask as: enabled, signed in and an admin (`isAdmin` says which), the first of each server -- the
    /// one that makes the request there -- in the panel's order.
    static func adminAccounts(in book: AccountBook, isAdmin: (RellmAccount) -> Bool) -> [RellmAccount] {
        var seen = Set<String>()
        return accounts(in: book).filter { $0.enabled && isAdmin($0) && seen.insert($0.host).inserted }
    }
}
