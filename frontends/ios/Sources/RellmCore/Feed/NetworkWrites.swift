import Foundation

// Posting, replying and editing on Mastodon and Bluesky through a connected account -- the web app's
// `Shared.Federation.Actions`. The Android app's `NetworkWrites.kt` follows the same rules: keep them in step.

enum NetworkWriteError: Error, Equatable {
    /// Bluesky lets a post be edited once, within five minutes.
    case editWindowClosed
    case alreadyEdited
    /// Mastodon drops a status's poll when it is edited without one, so such a status isn't edited here.
    case hasPoll
    /// The author limited who can reply (a Bluesky thread gate).
    case repliesLimited
    case tooLong(limit: Int)

    var message: String {
        switch self {
        case .editWindowClosed: return "Bluesky only allows editing within five minutes of posting."
        case .alreadyEdited: return "Bluesky only allows a post to be edited once."
        case .hasPoll: return "This post has a poll: edit it on your Mastodon instance."
        case .repliesLimited: return "The author has limited who can reply to this post."
        case .tooLong(let limit): return "Bluesky posts can be at most \(limit) characters."
        }
    }
}

/// An `at://` record and the version of it, as a reply names its root and parent.
struct StrongRef: Equatable, Sendable {
    var uri: String
    var cid: String
    var json: [String: String] { ["uri": uri, "cid": cid] }
}

enum BlueskyRules {
    static let maxLength = 300
    static let editWindow: TimeInterval = 5 * 60
}

extension AccountBook {
    /// The connected account that can edit `post`, or nil. Mastodon: the post's author, read from the account's own
    /// instance. Bluesky: the enabled account that wrote it, while it is unedited and less than five minutes old.
    func networkEditAccountId(for post: FeedPost, now: Date = Date()) -> String? {
        switch post.source.kind {
        case .mastodon:
            return enabledMastodon.first {
                $0.instanceHost.lowercased() == post.source.host.lowercased()
                    && post.author.handle.lowercased() == "@\($0.username)@\($0.instanceHost)".lowercased()
            }?.id
        case .bluesky:
            guard post.editedAt == nil, now.timeIntervalSince(post.createdAt) < BlueskyRules.editWindow else { return nil }
            return enabledBluesky.first { $0.did == post.author.id }?.id
        case .rellm:
            return nil
        }
    }

    /// What a reply to `post` starts with: Mastodon only threads a reply to the people it mentions, so its author's handle.
    func replyPrefill(for post: FeedPost) -> String {
        guard post.source.kind == .mastodon, let id = serverStarAccountId(for: post.source),
            let account = mastodon.first(where: { $0.id == id }),
            post.author.handle.lowercased() != "@\(account.username)@\(account.instanceHost)".lowercased()
        else { return "" }
        return post.author.handle + " "
    }
}

enum BlueskyFacets {
    /// The rich-text facets for `text`: those of `previous` (an edited record's text and facets) whose covered text is still
    /// there -- mentions and shortened links can't be told from the text alone -- and links and #tags found in the rest.
    static func facets(for text: String, previous: (text: String, facets: [JSON])? = nil) -> [JSON] {
        var taken: [Range<Int>] = []
        var result: [(Int, JSON)] = []
        let bytes = Array(text.utf8)

        func add(_ range: Range<Int>, _ features: JSON) {
            taken.append(range)
            result.append((range.lowerBound, .object([
                "index": .object(["byteStart": .number(Double(range.lowerBound)), "byteEnd": .number(Double(range.upperBound))]),
                "features": features,
            ])))
        }
        func free(_ range: Range<Int>) -> Bool { !taken.contains { $0.overlaps(range) } }

        if let previous {
            let old = Array(previous.text.utf8)
            for facet in previous.facets {
                guard let start = facet["index"]?["byteStart"]?.int, let end = facet["index"]?["byteEnd"]?.int,
                    start >= 0, start < end, end <= old.count, let features = facet["features"]
                else { continue }
                let covered = old[start..<end]
                guard covered.count <= bytes.count else { continue }
                if let at = (0...(bytes.count - covered.count)).first(where: { bytes[$0..<($0 + covered.count)] == covered && free($0..<($0 + covered.count)) }) {
                    add(at..<(at + covered.count), features)
                }
            }
        }

        var offset = 0
        for word in text.split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace) {
            // The separator is one character, of however many bytes.
            defer {
                offset += word.utf8.count
                if word.endIndex < text.endIndex { offset += String(text[word.endIndex]).utf8.count }
            }
            var token = Substring(word)
            while let first = token.first, "([{\"'".contains(first) { token = token.dropFirst() }
            let lead = word.utf8.count - token.utf8.count
            while let last = token.last, ".,;:!?)]}\"'".contains(last) { token = token.dropLast() }
            let range = (offset + lead)..<(offset + lead + token.utf8.count)
            if (token.hasPrefix("https://") || token.hasPrefix("http://")), token.count > 8, free(range) {
                add(range, .array([.object(["$type": .string("app.bsky.richtext.facet#link"), "uri": .string(String(token))])]))
            } else if token.hasPrefix("#"), token.count > 1, token.count <= 65, !token.dropFirst().allSatisfy(\.isNumber), !token.dropFirst().contains("#"), free(range) {
                add(range, .array([.object(["$type": .string("app.bsky.richtext.facet#tag"), "tag": .string(String(token.dropFirst()))])]))
            }
        }
        return result.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

extension AccountService {
    /// A new top-level post as `accountId` (a Mastodon account's is public).
    func createNetworkPost(_ text: String, accountId: String) async throws {
        if book.mastodon.contains(where: { $0.id == accountId }) {
            let api = mastodonAPI
            try await performMastodon(accountId: accountId) { account in
                _ = try await api.postStatus(text: text, inReplyTo: nil, visibility: "public", instance: account.instanceHost, token: account.accessToken)
            }
        } else {
            guard text.count <= BlueskyRules.maxLength else { throw NetworkWriteError.tooLong(limit: BlueskyRules.maxLength) }
            let api = blueskyAPI
            let facets = BlueskyFacets.facets(for: text)
            try await performBluesky(accountId: accountId) { account in
                try await api.createPost(text: text, facets: facets, reply: nil, repo: account.did, pds: account.pdsHost, accessJwt: account.accessJwt)
            }
        }
    }

    /// Replies to a Mastodon or Bluesky post as `accountId` (`AccountBook.serverStarAccountId`).
    func reply(to post: FeedPost, text: String, accountId: String) async throws {
        switch post.source.kind {
        case .mastodon:
            guard let account = book.mastodon.first(where: { $0.id == accountId }) else { throw AccountError.unknownAccount }
            let api = mastodonAPI
            // A status ID means something only to the instance that served it (as for a star).
            var reference: String?
            if account.instanceHost.lowercased() != post.source.host.lowercased() {
                let origin = try? await api.status(id: post.sourceId, instance: post.source.host, token: nil)
                reference = origin?["uri"]?.text ?? post.permalink?.absoluteString
                guard reference != nil else { throw MastodonError.http(404) }
            }
            let target = reference
            try await performMastodon(accountId: accountId) { account in
                var id = post.sourceId
                if let target {
                    guard let local = try await api.resolveStatusId(target, instance: account.instanceHost, token: account.accessToken) else {
                        throw MastodonError.http(404)
                    }
                    id = local
                }
                // A reply is never more public than what it answers.
                let parent = try await api.status(id: id, instance: account.instanceHost, token: account.accessToken)
                _ = try await api.postStatus(
                    text: text, inReplyTo: id, visibility: parent["visibility"]?.text ?? "unlisted", instance: account.instanceHost, token: account.accessToken)
            }
        case .bluesky:
            guard text.count <= BlueskyRules.maxLength else { throw NetworkWriteError.tooLong(limit: BlueskyRules.maxLength) }
            let api = blueskyAPI
            let facets = BlueskyFacets.facets(for: text)
            try await performBluesky(accountId: accountId) { account in
                let view = try await api.postView(uri: post.sourceId, pds: account.pdsHost, accessJwt: account.accessJwt)
                if view["viewer"]?["replyDisabled"]?.bool == true { throw NetworkWriteError.repliesLimited }
                guard let cid = view["cid"]?.text else { throw BlueskyError.malformed }
                let parent = StrongRef(uri: post.sourceId, cid: cid)
                var root = parent
                if let uri = view["record"]?["reply"]?["root"]?["uri"]?.text, let rootCid = view["record"]?["reply"]?["root"]?["cid"]?.text {
                    root = StrongRef(uri: uri, cid: rootCid)
                }
                _ = try await api.createPost(text: text, facets: facets, reply: (root, parent), repo: account.did, pds: account.pdsHost, accessJwt: account.accessJwt)
            }
        case .rellm:
            throw AccountError.unknownAccount
        }
    }

    /// The text an edit of `post` starts from: what was typed, not what is drawn.
    func networkEditSource(of post: FeedPost, accountId: String) async throws -> String {
        switch post.source.kind {
        case .mastodon:
            let api = mastodonAPI
            return try await performMastodon(accountId: accountId) { account in
                try await api.statusSource(id: post.sourceId, instance: account.instanceHost, token: account.accessToken)
            }
        case .bluesky:
            let api = blueskyAPI
            return try await performBluesky(accountId: accountId) { account in
                try await api.postRecord(uri: post.sourceId, repo: account.did, pds: account.pdsHost, accessJwt: account.accessJwt).value["text"]?.string ?? ""
            }
        case .rellm:
            throw AccountError.unknownAccount
        }
    }

    /// Replaces the text of the account's own post, keeping everything else about it.
    func editNetworkPost(_ post: FeedPost, text: String, accountId: String, now: @escaping @Sendable () -> Date = { Date() }) async throws {
        switch post.source.kind {
        case .mastodon:
            let api = mastodonAPI
            try await performMastodon(accountId: accountId) { account in
                let status = try await api.status(id: post.sourceId, instance: account.instanceHost, token: account.accessToken)
                if status["poll"] != nil { throw NetworkWriteError.hasPoll }
                try await api.editStatus(
                    id: post.sourceId, text: text, spoiler: status["spoiler_text"]?.text ?? "", sensitive: status["sensitive"]?.bool ?? false,
                    mediaIds: (status["media_attachments"]?.array ?? []).compactMap { $0["id"]?.text }, instance: account.instanceHost, token: account.accessToken)
            }
        case .bluesky:
            guard text.count <= BlueskyRules.maxLength else { throw NetworkWriteError.tooLong(limit: BlueskyRules.maxLength) }
            let api = blueskyAPI
            try await performBluesky(accountId: accountId) { account in
                // Checked before writing: the PDS takes any edit, and one Bluesky then refuses would leave the record and
                // the post everyone sees saying different things.
                let view = try await api.postView(uri: post.sourceId, pds: account.pdsHost, accessJwt: account.accessJwt)
                if view["editedAt"] != nil { throw NetworkWriteError.alreadyEdited }
                guard let indexed = view["indexedAt"]?.date, now().timeIntervalSince(indexed) < BlueskyRules.editWindow else {
                    throw NetworkWriteError.editWindowClosed
                }
                var (cid, value) = try await api.postRecord(uri: post.sourceId, repo: account.did, pds: account.pdsHost, accessJwt: account.accessJwt)
                // Bluesky may not show an edit yet: a record that differs from the post it shows has already had one.
                guard view["cid"]?.text == cid else { throw NetworkWriteError.alreadyEdited }
                let facets = BlueskyFacets.facets(for: text, previous: (value["text"]?.string ?? "", value["facets"]?.array ?? []))
                value["text"] = .string(text)
                value["facets"] = facets.isEmpty ? nil : .array(facets)
                // Again, after the reads (and any token refresh before a retry), which take time.
                if now().timeIntervalSince(indexed) >= BlueskyRules.editWindow { throw NetworkWriteError.editWindowClosed }
                try await api.putPostRecord(uri: post.sourceId, value: value, repo: account.did, pds: account.pdsHost, accessJwt: account.accessJwt, swapRecord: cid)
            }
        case .rellm:
            throw AccountError.unknownAccount
        }
    }
}
