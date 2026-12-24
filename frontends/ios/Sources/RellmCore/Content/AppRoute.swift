import Foundation

/// Which people a profile lists.
enum UserListKind: String, CaseIterable, Hashable, Sendable {
    case followers, following, friends, followRequests

    var title: String {
        switch self {
        case .followers: return "Followers"
        case .following: return "Following"
        case .friends: return "Friends"
        case .followRequests: return "Follow Requests"
        }
    }

    var listing: Rellm_UserListingType {
        switch self {
        case .followers: return .followers
        case .following: return .following
        case .friends: return .friends
        case .followRequests: return .followRequests
        }
    }

    /// The same list narrowed by a search.
    var searchListing: Rellm_UserListingType {
        switch self {
        case .followers: return .followersTextSearch
        case .following: return .followingTextSearch
        case .friends: return .friendsTextSearch
        case .followRequests: return .followRequestsTextSearch
        }
    }
}

/// Somewhere inside the app a tap can lead: pushed onto the tab's navigation stack.
enum AppRoute: Hashable, Sendable {
    case profile(ProfileRef)
    /// A post of a Rellm server (a thread, with its replies).
    case post(host: String, id: String)
    case event(host: String, id: String)
    /// A post of Mastodon (`id` is the status ID on the instance `source.host`) or Bluesky (`id` is the post's `at://` URI):
    /// each network has its own page and way of loading, as in the web app.
    case federatedPost(source: FeedSource, id: String)
    /// A person's followers, who they follow, their friends, or (the reader's own) requests to follow.
    case userList(host: String, userId: String, kind: UserListKind)
    case messages
    case starred
    /// One conversation in the Messages page, of one of the reader's Rellm accounts.
    case messageThread(accountId: String, threadId: String)
    /// One subscription's chat (the buyer's, or -- `admin` -- the fulfillment queue's).
    case fulfillmentThread(accountId: String, threadId: String, admin: Bool)
    /// The signed-in account's own profile, to edit.
    case editProfile(accountId: String)
    /// A server's settings (what an admin changes).
    case serverSettings(host: String)
    /// Every signed-in account's sessions together (the web app's `/sessions` page), with the Admin tab for an admin.
    case sessions

    /// Where a link points inside the app, if it does: a profile mention (`rellm-profile:`), or a link to a post or an
    /// event on one of `knownHosts` (the servers the reader has -- a link to any other host is never fetched by the app).
    init?(url: URL, knownHosts: Set<String>) {
        if let profile = ProfileRef(url: url) {
            self = .profile(profile)
            return
        }
        guard url.scheme == "https" || url.scheme == "http", let host = url.host?.lowercased() else { return nil }
        let authority = url.port.map { "\(host):\($0)" } ?? host
        guard let known = knownHosts.first(where: { $0 == authority }) else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        // The Messages page (`/messages`, which the server's app-site association claims too; a bare path, no ID). A link that selects
        // something in it (`?thread=...`, `#message-...`) is the browser's: the native page can't show that selection.
        if parts == ["messages"] {
            guard url.query == nil, url.fragment == nil else { return nil }
            self = .messages
            return
        }
        guard parts.count == 2, !parts[1].isEmpty, parts[1].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
        switch parts[0] {
        case "post": self = .post(host: known, id: parts[1])
        case "event": self = .event(host: known, id: parts[1])
        default: return nil
        }
    }
}

/// A tab's navigation stack (the pages pushed over its first one), as the routes that make it up.
extension [AppRoute] {
    /// Shows `route` on top. A conversation maximized out of the Messages popover (`insideMessages`) opens inside the Messages
    /// page, so back leads to the list it came from; one a tapped notification opened goes straight over the page the reader was
    /// on, so back returns there. What is already on top isn't pushed again.
    mutating func show(_ route: AppRoute, insideMessages: Bool) {
        guard last != route else { return }
        switch route {
        case .messageThread, .fulfillmentThread:
            if insideMessages && last != .messages { append(.messages) }
        default: break
        }
        append(route)
    }

    /// Takes `route` off, if it is the page on top (`false` when it isn't, and nothing is changed).
    mutating func leave(_ route: AppRoute) -> Bool {
        guard last == route else { return false }
        removeLast()
        return true
    }
}
