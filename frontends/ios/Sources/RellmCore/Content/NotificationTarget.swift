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
