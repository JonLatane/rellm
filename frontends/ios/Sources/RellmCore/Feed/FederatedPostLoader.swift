import Foundation

/// Loads one post of Mastodon or Bluesky with its conversation, as the account that reads that network sees it (else
/// anonymously). Each network has its own way of asking, as in the web app: a Mastodon status is a status and its
/// `/context`; a Bluesky post is a `getPostThread`.
struct FederatedPostLoader: Sendable {
    let accounts: AccountService

    /// `id` is the status ID on `source.host` (Mastodon) or the post's `at://` URI (Bluesky).
    func load(source: FeedSource, id: String) async throws -> FeedThread? {
        switch source.kind {
        case .mastodon: return try await mastodon(instance: source.host, id: id, conversation: true)
        case .bluesky: return try await bluesky(uri: id, conversation: true)
        case .rellm: return nil
        }
    }

    /// Just the post -- no ancestors or replies (what a list of saved posts shows): a Mastodon status without its `/context`, a
    /// Bluesky thread of depth 0. The account that reads it and the viewer's own like are chosen as in `load`.
    func post(source: FeedSource, id: String) async throws -> FeedPost? {
        let thread: FeedThread?
        switch source.kind {
        case .mastodon: thread = try await mastodon(instance: source.host, id: id, conversation: false)
        case .bluesky: thread = try await bluesky(uri: id, conversation: false)
        case .rellm: thread = nil
        }
        return thread?.post
    }

    private func mastodon(instance: String, id: String, conversation: Bool) async throws -> FeedThread? {
        let api = accounts.mastodonAPI
        let book = await accounts.book
        let viewer = book.enabledMastodon.first(where: { $0.instanceHost == instance })
        let clock = ReadClock()
        @Sendable func fetch(_ token: String?) async throws -> (JSON, ([JSON], [JSON])) {
            clock.mark()
            async let status = api.status(id: id, instance: instance, token: token)
            // (A list of saved posts has no use for the conversation, and a failing `/context` must not hide the post.)
            if !conversation { return (try await status, ([], [])) }
            async let context = api.context(id: id, instance: instance, token: token)
            let (one, around) = try await (status, context)
            return (one, (around.ancestors, around.descendants))
        }
        let result: (JSON, ([JSON], [JSON]))
        if let account = book.enabledMastodon.first(where: { $0.instanceHost == instance }) {
            result = try await accounts.performMastodon(accountId: account.id) { try await fetch($0.accessToken) }
        } else {
            result = try await fetch(nil)
        }
        let adapter = MastodonAdapter(instance: instance, viewerAccountId: viewer?.id, viewerReadAt: clock.value)
        return adapter.thread(status: result.0, ancestors: result.1.0, descendants: result.1.1)
    }

    private func bluesky(uri: String, conversation: Bool) async throws -> FeedThread? {
        let api = accounts.blueskyAPI
        let book = await accounts.book
        let clock = ReadClock()
        let json: JSON
        if let account = book.enabledBluesky.first {
            json = try await accounts.performBluesky(accountId: account.id) {
                clock.mark()
                return try await api.postThread(uri: uri, host: $0.pdsHost, accessJwt: $0.accessJwt, conversation: conversation)
            }
        } else {
            json = try await api.postThread(uri: uri, host: nil, accessJwt: nil, appView: book.browsedBluesky, conversation: conversation)
        }
        return BlueskyAdapter(viewerAccountId: book.enabledBluesky.first?.id, viewerReadAt: clock.value).thread(json)
    }
}
