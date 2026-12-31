import Foundation

/// What signing sessions out is called, and what is asked before it is done: the same words in every client (Elm's
/// `Components.SignOut`, Android's `SignOutQuestion`; keep the three in step).
struct SignOutQuestion: Equatable, Sendable {
    static let action = "Sign Out"
    static let everywhereElse = "Sign Out Everywhere Else"
    static let inactive = "Sign Out Sessions Inactive For A Month"

    var heading: String
    var message: String
    /// What the button that goes ahead says.
    var action = SignOutQuestion.action

    /// `account` is the account's `username@server`.
    init(_ sessions: SessionListRow, account: String) {
        switch sessions {
        case .session(let item):
            heading = "Sign Out “\(item.shownName)”?"
            message = "It will need to sign in again to use \(account)."
        case .signOutEverywhereElse:
            heading = Self.everywhereElse + "?"
            message = "Every device but this one will need to sign in again to use \(account)."
        case .signOutInactive:
            heading = Self.inactive + "?"
            message = "Devices that haven’t used \(account) for a month will need to sign in again."
        }
    }

    /// Signing this device out of an account altogether (the Accounts panel).
    init(account: String) {
        heading = "Sign Out?"
        message = "Sign out of \(account) on this device? You’ll need to sign in again to use it."
    }

    /// Taking a Mastodon or Bluesky account off this device.
    init(disconnecting account: String) {
        heading = "Disconnect?"
        message = "Disconnect \(account) from this device? You’ll need to connect it again to use it."
        action = "Disconnect"
    }
}

/// One row of an account's sessions: a session, or a button that signs out the ones below it (there only while it has any to sign out).
enum SessionListRow: Identifiable, Equatable, Sendable {
    case session(SessionItem)
    case signOutEverywhereElse
    case signOutInactive

    var id: String {
        switch self {
        case .session(let item): return "session-\(item.id)"
        case .signOutEverywhereElse: return "sign-out-everywhere-else"
        case .signOutInactive: return "sign-out-inactive"
        }
    }

    /// This device, the button for all the others, those, and -- under a button of their own -- the ones not active for a month.
    static func rows(_ items: [SessionItem], now: Date) -> [SessionListRow] {
        let ordered = SessionItem.ordered(items)
        let elsewhere = ordered.filter { !$0.isThisDevice }
        let inactive = elsewhere.filter { $0.isInactive(now: now) }
        return ordered.filter(\.isThisDevice).map(SessionListRow.session)
            + (elsewhere.isEmpty ? [] : [.signOutEverywhereElse])
            + elsewhere.filter { !$0.isInactive(now: now) }.map(SessionListRow.session)
            + (inactive.isEmpty ? [] : [.signOutInactive])
            + inactive.map(SessionListRow.session)
    }
}
