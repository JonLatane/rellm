import Foundation

/// Where a link to one of a server's top-level pages leads in the app's tabs (`https://bullcity.social/audio`, `/videos`, `/events`, ...).
///
/// A link to a page the server's navigation has no tab for -- `/audio` on a site with no Audio tab -- gets a *dynamic* tab of its own,
/// named after the address (`/audio` is "Audio", `/videos` is "Videos"), that stays for the session. The Android app does the same
/// (`TabLinks` in `:core`), and the web app shows such a page in its nav while it is open (`UI.CustomNav.dynamicTabFor`).
enum TabLink {
    enum Resolution: Equatable, Sendable {
        /// The Home tab (`/`).
        case home
        /// A tab the server already has: by the page it shows or by its own address (a custom path, a pinned post, a profile).
        case existing(NavigationTab)
        /// No tab of the server's leads there: the tab to add for it.
        case dynamic(NavigationTab)
    }

    /// How many dynamic tabs the bar holds: opening another drops the oldest, so a reader who follows many links isn't left with a crowded bar.
    static let maxDynamicTabs = 3

    /// The addresses of the pages the app has a screen for (the web app's reserved paths); `/videos` is `/video`'s alias, as on the web.
    private static let pages: [String: PredefinedPage] = [
        "home": .home, "events": .events, "posts": .posts, "people": .people, "about": .about, "market": .market,
        "media": .media, "video": .video, "videos": .video, "audio": .audio, "images": .images,
    ]

    /// What `url` leads to, when it is a single-segment address (or the root) on one of `knownHosts` -- a link to any other host, a deeper
    /// path (`/post/<id>`) or an address that is neither one of the server's tabs nor one of the app's pages is not ours (`nil`). So is one
    /// with a query or fragment (`/events?display=calendar`, `/posts?search_text=...`): that selects something in the page which a tab
    /// can't restore, so the link keeps going to the browser, which can show it (the association file excludes the same links).
    ///
    /// The caller passes the hosts whose navigation `tabs` *is* -- the app's own server: the tabs are that server's, so a link to another
    /// server's `/events` must not select them (it would show this server's events under another server's address).
    static func resolve(url: URL, knownHosts: Set<String>, tabs: NavigationTabs) -> Resolution? {
        guard url.scheme == "https" || url.scheme == "http", let host = url.host?.lowercased() else { return nil }
        guard (url.query ?? "").isEmpty, (url.fragment ?? "").isEmpty else { return nil }
        let authority = url.port.map { "\(host):\($0)" } ?? host
        guard knownHosts.contains(authority) else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count <= 1 else { return nil }
        guard let segment = parts.first?.lowercased() else { return .home }

        // The server's own tab at that address comes first: a custom path (`/gigs` for Events), a pinned post's, a profile's.
        if let tab = tabs.effectiveTabs.first(where: { $0.webPath.lowercased() == "/" + segment }) { return .existing(tab) }
        guard let page = pages[segment] else { return nil }
        if page == .home { return .home }
        if let tab = tabs.effectiveTabs.first(where: { $0.target == .page(page) }) { return .existing(tab) }
        return .dynamic(NavigationTab(target: .page(page), path: segment, title: title(for: segment)))
    }

    /// A tab's name from its address: the last segment, `-` and `_` as spaces, each word capitalized (`audio` is "Audio",
    /// `live-music` is "Live Music").
    static func title(for path: String) -> String {
        let last = path.split(separator: "/").last.map(String.init) ?? ""
        let words = last.split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard !words.isEmpty else { return "Page" }
        return words.map { String($0.prefix(1)).uppercased() + String($0.dropFirst()) }.joined(separator: " ")
    }

    /// `existing` with `tab` added last (moved there if it already was, or if another address of the same page was -- `/video` and
    /// `/videos` are one page, so one tab, named after the address asked for last), at most `limit` of them: the oldest go first.
    static func adding(_ tab: NavigationTab, to existing: [NavigationTab], limit: Int = maxDynamicTabs) -> [NavigationTab] {
        let sameTab: (NavigationTab) -> Bool = { $0.id == tab.id || (tab.target.isPage && $0.target == tab.target) }
        return Array((existing.filter { !sameTab($0) } + [tab]).suffix(limit))
    }

    /// The dynamic tabs the server's own `tabs` don't now cover: once the server adds a tab for a page, the server's own takes over.
    static func stillNeeded(_ dynamic: [NavigationTab], tabs: NavigationTabs) -> [NavigationTab] {
        let own = tabs.effectiveTabs
        return dynamic.filter { tab in
            !own.contains { $0.id == tab.id || (tab.target.isPage && $0.target == tab.target) }
        }
    }
}

extension NavigationTab.Target {
    fileprivate var isPage: Bool {
        if case .page = self { return true }
        return false
    }
}
