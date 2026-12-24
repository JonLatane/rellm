import Foundation

/// The conversation a tapped push notification is about, read from the link the server puts in it (`web_push/mod.rs`):
/// `/messages?messaging_group=<id>#message-<id>` (a message), `/messages?fulfillment_order=<id>` (a note on an order an
/// admin handles) or `/<username>?subscription=<id>#subscriptions` (a note on the reader's own subscription).
struct NotificationTarget: Equatable, Sendable {
    enum Conversation: Equatable, Sendable {
        case messages(groupId: String)
        case subscription(id: String, admin: Bool)
    }

    /// The server's frontend host (with any port), lowercased.
    var host: String
    var conversation: Conversation
    /// The user the push was sent to (`to=`), when the server says: what tells two accounts on one server apart.
    var recipientUserId: String?

    /// The account to open the conversation as, or nil while that can't be told (the inbox may still say who has it).
    /// User and conversation IDs mean something only on the server that sent the push, so: only the recipient's accounts,
    /// when the link names one, and of those only the ones on that server -- signed in at the link's host; else at a server
    /// that says the link's host is its public address (`frontendHost`); else on a subdomain or parent domain of it (a
    /// user's own site). Never an unrelated server's. Then whoever has the conversation, or the only one.
    func account<Account>(
        among accounts: [Account], host accountHost: (Account) -> String, userId: (Account) -> String,
        frontendHost: (Account) -> String?, holds: (Account) -> Bool
    ) -> Account? {
        let meant = recipientUserId.map { id in accounts.filter { userId($0) == id } } ?? accounts
        // A nested function, not a closure held in a `let`: that would be an escaping use of `accountHost`.
        func name(_ account: Account) -> String { accountHost(account).lowercased() }
        var onServer = meant.filter { name($0) == host }
        if onServer.isEmpty { onServer = meant.filter { frontendHost($0)?.lowercased() == host } }
        if onServer.isEmpty { onServer = meant.filter { name($0).hasSuffix(".\(host)") || host.hasSuffix(".\(name($0))") } }
        return onServer.first(where: holds) ?? (onServer.count == 1 ? onServer.first : nil)
    }

    init?(link: String) {
        guard let parts = URLComponents(string: link), parts.scheme == "https", let name = parts.host?.lowercased(), !name.isEmpty
        else { return nil }
        host = parts.port.map { "\(name):\($0)" } ?? name
        func value(_ key: String) -> String? {
            guard let raw = parts.queryItems?.first(where: { $0.name == key })?.value else { return nil }
            // (The web app writes another server's ID as `<id>@<host>`.)
            let id = String(raw.prefix { $0 != "@" })
            return !id.isEmpty && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } ? id : nil
        }
        recipientUserId = value("to")
        if parts.path == "/messages" {
            if let group = value("messaging_group") {
                conversation = .messages(groupId: group)
            } else if let order = value("fulfillment_order") {
                conversation = .subscription(id: order, admin: true)
            } else {
                return nil
            }
        } else if let subscription = value("subscription") {
            conversation = .subscription(id: subscription, admin: false)
        } else {
            return nil
        }
    }
}
