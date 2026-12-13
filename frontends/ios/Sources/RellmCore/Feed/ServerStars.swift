import Foundation

// Starring a Mastodon or Bluesky post favourites / likes it on the network, through a connected account -- the web app's
// `StarredPanel.pushServerStar`. Which account: for Mastodon one on the post's own instance, else any usable one (it then
// looks the post up on its own instance first); for Bluesky the enabled account (only one is on at a time).

/// What a network star did.
enum ServerStarResult: Equatable, Sendable {
    /// Mastodon favourited / unfavourited it; `count` is the status's `favourites_count` afterwards, as the account's instance
    /// counts it (nil when it didn't say).
    case mastodon(count: Int?)
    /// Bluesky liked it: the new like record's URI (keep it -- the AppView lags behind a write, so an unlike right after needs it).
    case blueskyLiked(likeURI: String)
    case blueskyUnliked
    /// It already was as asked (liked, or no like to remove).
    case unchanged
}

extension AccountBook {
    /// The account a Mastodon/Bluesky post's star goes through; nil when none is connected (the star is then only kept on the
    /// device) or for a Rellm post.
    func serverStarAccountId(for source: FeedSource) -> String? {
        switch source.kind {
        case .mastodon:
            let usable = enabledMastodon
            return (usable.first { $0.instanceHost.lowercased() == source.host.lowercased() } ?? usable.first)?.id
        case .bluesky:
            return enabledBluesky.first?.id
        case .rellm:
            return nil
        }
    }
}

extension AccountService {
    /// Favourites/likes (`starring`) or un-favourites/un-likes a Mastodon or Bluesky post through `accountId`
    /// (`AccountBook.serverStarAccountId`). `knownLike`: a Bluesky like URI an earlier `.blueskyLiked` handed back.
    func setServerStar(_ starring: Bool, post: FeedPost, accountId: String, knownLike: String? = nil) async throws -> ServerStarResult {
        switch post.source.kind {
        case .mastodon:
            guard let account = book.mastodon.first(where: { $0.id == accountId }) else { throw AccountError.unknownAccount }
            let api = mastodonAPI
            let sameInstance = account.instanceHost.lowercased() == post.source.host.lowercased()
            // A status ID means something only to the instance that served it: one seen through another instance is found on
            // the account's own by its ActivityPub `uri` (from its origin instance; its web address if that can't be read).
            var reference: String?
            if !sameInstance {
                let origin = try? await api.status(id: post.sourceId, instance: post.source.host, token: nil)
                reference = origin?["uri"]?.text ?? post.permalink?.absoluteString
                guard reference != nil else { throw MastodonError.http(404) }
            }
            let target = reference
            let status = try await performMastodon(accountId: accountId) { account in
                var id = post.sourceId
                if let target {
                    guard let local = try await api.resolveStatusId(target, instance: account.instanceHost, token: account.accessToken) else {
                        throw MastodonError.http(404)
                    }
                    id = local
                }
                return try await api.setFavourite(starring, id: id, instance: account.instanceHost, token: account.accessToken)
            }
            return .mastodon(count: status["favourites_count"]?.int)
        case .bluesky:
            let api = blueskyAPI
            return try await performBluesky(accountId: accountId) { account in
                let target = try await api.likeTarget(uri: post.sourceId, pds: account.pdsHost, accessJwt: account.accessJwt)
                // Two records may be claimed to be this account's like: the one remembered from a like made here and the one the
                // AppView reports (which lags behind writes, and another client may have removed and re-added the like). Neither is
                // believed alone -- each is asked of the account's own PDS, which knows a deletion at once -- and only those still
                // there count.
                var candidates: [String] = []
                for uri in [knownLike, target.viewerLike].compactMap({ $0 }) where !candidates.contains(uri) { candidates.append(uri) }
                var live: [(uri: String, cid: String?)] = []
                for uri in candidates {
                    // Still there *and* a like of this post: a record key alone doesn't say what it likes.
                    let record = try await api.likeRecord(likeURI: uri, repo: account.did, pds: account.pdsHost, accessJwt: account.accessJwt)
                    if let record, record.subject == post.sourceId { live.append((uri, record.cid)) }
                }
                switch (starring, live.first) {
                case (true, nil):
                    let created = try await api.like(
                        uri: post.sourceId, cid: target.cid, repo: account.did, pds: account.pdsHost, accessJwt: account.accessJwt)
                    return .blueskyLiked(likeURI: created)
                case (false, _) where !candidates.isEmpty:
                    // Every live record for the post goes (one that is already gone needs nothing). Each delete names the version
                    // that was checked, so a record another client has replaced since is never removed: it is read again, and
                    // goes only if it still is a like of this post.
                    // A record whose version can't be named is never deleted (it would be an unconditional delete): everything is
                    // checked before the first delete, so one such record fails the unlike with nothing removed.
                    let versions = try live.map { like -> (uri: String, cid: String) in
                        guard let cid = like.cid, !cid.isEmpty else { throw BlueskyError.malformed }
                        return (like.uri, cid)
                    }
                    for like in versions {
                        var cid = like.cid
                        for attempt in 0..<2 {
                            do {
                                try await api.unlike(
                                    likeURI: like.uri, repo: account.did, pds: account.pdsHost, accessJwt: account.accessJwt, swapRecord: cid)
                                break
                            } catch BlueskyError.invalidSwap where attempt == 0 {
                                // Gone or now a like of another post: nothing of ours left to remove. Still ours, read again.
                                guard let again = try await api.likeRecord(
                                    likeURI: like.uri, repo: account.did, pds: account.pdsHost, accessJwt: account.accessJwt),
                                    again.subject == post.sourceId
                                else { break }
                                guard let fresh = again.cid, !fresh.isEmpty else { throw BlueskyError.malformed }
                                cid = fresh
                            }
                        }
                    }
                    return .blueskyUnliked
                default:
                    return .unchanged
                }
            }
        case .rellm:
            throw AccountError.unknownAccount
        }
    }
}
