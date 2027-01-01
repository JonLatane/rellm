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
    /// One item of a Rellm server's media library (`MediaLink`).
    case media(host: String, id: String)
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

    /// Where a link points inside the app, if it does: a profile mention (`rellm-profile:`), or a link to a post, an event or a
    /// media item (`MediaLink`) on one of `knownHosts` (the servers the reader has -- a link to any other host is never fetched by the app).
    init?(url: URL, knownHosts: Set<String>) {
        if let profile = ProfileRef(url: url) {
            self = .profile(profile)
            return
        }
        if let media = MediaLink(url: url, knownHosts: knownHosts) {
            self = .media(host: media.host, id: media.id)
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

/// The full-page forms of the top bar's popovers: each a page of its own beside the server's tabs, there only while it is shown.
/// In the order they sit after the tabs.
enum AppScreen: String, CaseIterable, Hashable, Sendable {
    case messages, starred
}

extension AppRoute {
    /// The screen this route belongs on, whatever is shown when it is opened. Nil for a page any tab can show.
    var screen: AppScreen? {
        switch self {
        case .messages, .messageThread, .fulfillmentThread: return .messages
        case .starred: return .starred
        default: return nil
        }
    }

    /// The stack that shows this route on its `screen`: the list is the screen's first page, so it has nothing under it, and a
    /// conversation is one page over it -- back always leads to the list.
    var screenStack: [AppRoute] {
        switch self {
        case .messages, .starred: return []
        default: return [self]
        }
    }
}

/// A tab's navigation stack (the pages pushed over its first one), as the routes that make it up.
extension [AppRoute] {
    /// Takes `route` off, if it is the page on top (`false` when it isn't, and nothing is changed).
    mutating func leave(_ route: AppRoute) -> Bool {
        guard last == route else { return false }
        removeLast()
        return true
    }

    /// `account`'s user was deleted: closes the first page that is theirs and every page opened from it, so the stack shows what the
    /// reader would have gone back to from the profile. A stack with no page of theirs is left as it is.
    mutating func leavePages(ofDeleted account: RellmAccount, mainHost: String) {
        guard let first = firstIndex(where: { $0.isPage(of: account, mainHost: mainHost) }) else { return }
        removeSubrange(first...)
    }
}

extension AppRoute {
    /// Whether this page is about `account`'s own user (their profile, its editor, their lists of people).
    func isPage(of account: RellmAccount, mainHost: String) -> Bool {
        switch self {
        case .profile(let ref): return ref.isProfile(of: account, mainHost: mainHost)
        case .editProfile(let accountId): return accountId == account.id
        case .userList(let host, let userId, _): return userId == account.userId && host.caseInsensitiveCompare(account.host) == .orderedSame
        default: return false
        }
    }
}

extension ProfileRef {
    /// Whether this names `account`'s own user. (`mainHost`: the server a name with no host is on.)
    func isProfile(of account: RellmAccount, mainHost: String) -> Bool {
        switch self {
        case .rellm(let username, let host):
            return username.caseInsensitiveCompare(account.username) == .orderedSame
                && (host ?? mainHost).caseInsensitiveCompare(account.host) == .orderedSame
        case .rellmUser(let id, let host, _): return id == account.userId && host.caseInsensitiveCompare(account.host) == .orderedSame
        case .mastodon, .bluesky: return false
        }
    }
}
