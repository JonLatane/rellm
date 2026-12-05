import Foundation

/// Decides which links stay inside the app's web views and which leave for Safari (or Mail, Phone, ...).
struct WebNavigationPolicy: Equatable, Sendable {
    enum Decision: Equatable {
        /// Load in the web view.
        case inApp
        /// Hand to the system (`UIApplication.open`).
        case external
        /// Don't navigate at all (e.g. `javascript:` links).
        case block
    }

    /// Hosts that count as "this app's own site": the frontend, and the backend host if it differs.
    let firstPartyHosts: Set<String>

    init(endpoint: ServerEndpoint, backendHost: String? = nil) {
        var hosts: Set<String> = [Self.hostname(of: endpoint.host)]
        if let backendHost { hosts.insert(Self.hostname(of: backendHost)) }
        self.firstPartyHosts = hosts
    }

    private static func hostname(of hostAndPort: String) -> String {
        String(hostAndPort.split(separator: ":", maxSplits: 1).first ?? "").lowercased()
    }

    func decision(for url: URL) -> Decision {
        switch url.scheme?.lowercased() {
        case "http", "https":
            guard let host = url.host?.lowercased() else { return .external }
            return firstPartyHosts.contains(host) ? .inApp : .external
        case "about":
            // `about:blank`, used by pages while opening windows.
            return .inApp
        case "mailto", "tel", "sms":
            // Contact links: the system confirms a call, and mail/messages only open a compose sheet.
            return .external
        default:
            // Everything else -- `javascript:`, `data:`/`blob:`, `itms-apps:`, `facetime:`, any other app's deep link --
            // is dead. Pages show posts written by ordinary users, so a link in a post must not be able to launch
            // another app from a tap (Safari asks first; `UIApplication.open` doesn't).
            return .block
        }
    }
}
