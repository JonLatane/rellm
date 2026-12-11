package org.rellm.core.feed

/**
 * What a feed hides at display time (so a switch needs no refetch): a Rellm server's own featured posts (nav tab / Home posts), and
 * federated posts flagged `sensitive` that carry media.
 */
data class FeedPostFilter(val hiddenPostIds: Map<String, Set<String>> = emptyMap(), val hidesSensitiveMedia: Boolean = true) {
    fun keeps(post: FeedPost): Boolean = when (post.source.kind) {
        SourceKind.RELLM -> hiddenPostIds[post.source.host]?.contains(post.sourceId) != true
        SourceKind.MASTODON, SourceKind.BLUESKY -> !(hidesSensitiveMedia && post.sensitive && post.media.isNotEmpty())
    }

    fun apply(posts: List<FeedPost>) = posts.filter(::keeps)

    companion object { val SHOW_ALL = FeedPostFilter(emptyMap(), false) }
}
