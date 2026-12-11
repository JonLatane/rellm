import Foundation

/// What a feed leaves out of the posts it is handed, as the web app's `PostsPage.filterFeedPosts`:
/// - posts a server features through its own navigation (a custom tab's post, the Home override's post, the pinned posts), which
///   already have a page of their own, so showing them in that server's generic feed too would be clutter; and
/// - Mastodon/Bluesky posts that are flagged sensitive and have media (the web app strips that media and shows a notice; the app
///   shows the post behind its own reveal), unless the reader asked to see them (Settings > Debug).
struct FeedPostFilter: Equatable, Sendable {
    /// Rellm post IDs, per Rellm server host (a post ID is only meaningful on its own server).
    var hiddenPostIds: [String: Set<String>] = [:]
    var hidesSensitiveMedia = true

    static let showAll = FeedPostFilter(hiddenPostIds: [:], hidesSensitiveMedia: false)

    func keeps(_ post: FeedPost) -> Bool {
        switch post.source.kind {
        case .rellm: return !(hiddenPostIds[post.source.host]?.contains(post.sourceId) ?? false)
        case .mastodon, .bluesky: return !(hidesSensitiveMedia && post.sensitive && !post.media.isEmpty)
        }
    }

    func apply(_ posts: [FeedPost]) -> [FeedPost] { posts.filter(keeps) }
}

extension ServerBranding {
    /// The posts the server's navigation features: every post-target tab (the default set has none), the Home tab's single post
    /// and its pinned posts (`customNavPostIds`).
    var customNavPostIds: Set<String> {
        var ids = Set<String>()
        for tab in tabs.tabs {
            if case .post(let id) = tab.target, !id.isEmpty { ids.insert(id) }
        }
        if let home = tabs.home {
            if case .post(let id) = home.target { ids.insert(id) }
            ids.formUnion(home.pinnedPostIds)
        }
        return ids
    }
}
