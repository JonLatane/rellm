import Foundation
import SwiftProtobuf

/// A Rellm person's linked profiles (`User.federated_profiles`) and what a profile page does with them: the web app's
/// `UserProfilePage` federated mode. Anyone can list someone else's account among their own, so a link is only trustworthy when
/// it is mutual -- the linked profile lists the viewed person back (`reciprocated`). The page can read the posts and events of the
/// linked profiles along with the person's own (`isEnabled`), marking the ones that don't link back.
struct FederatedAccountRef: Equatable, Hashable, Sendable {
    /// The server's frontend host.
    var host: String
    var userId: String

    /// The key a profile's loaded state is kept under (`userId@host`, as the web app's `federatedKey`).
    var key: String { "\(userId)@\(host)" }
}

/// What the page knows about one linked profile.
enum FederatedProfileStatus: Equatable, Sendable {
    case loading
    case loaded(FederatedProfileInfo)
    case failed
}

/// A linked profile once its own server has answered: who it is, and who *it* links to.
struct FederatedProfileInfo: Equatable, Sendable {
    var author: FeedAuthor
    var username: String
    var realName: String
    var federatedProfiles: [FederatedAccountRef]
}

/// The state of a profile's linked profiles: pure, so the rules are tested.
struct FederatedProfiles: Equatable, Sendable {
    /// The person whose profile it is: their server's host and their id on it.
    var ownHost: String
    var ownUserId: String
    /// Their `federated_profiles`, in their order.
    var accounts: [FederatedAccountRef] = []
    var statuses: [String: FederatedProfileStatus] = [:]
    /// The reader's own choice for "Include events and posts from federated profiles"; none until they touch it.
    var choice: Bool?

    static func sameHost(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }

    func status(of account: FederatedAccountRef) -> FederatedProfileStatus? { statuses[account.key] }

    /// Whether `info` (read from its own server) lists the viewed person back.
    func reciprocated(_ info: FederatedProfileInfo) -> Bool {
        info.federatedProfiles.contains { Self.sameHost($0.host, ownHost) && $0.userId == ownUserId }
    }

    /// Whether the linked profile has loaded and links back. (Not yet loaded, or failed: no answer either way.)
    func isVerified(_ account: FederatedAccountRef) -> Bool? {
        if case .loaded(let info)? = status(of: account) { return reciprocated(info) }
        return nil
    }

    /// Whether the linked profiles' posts and events are included: the reader's choice if they made one, else on only once every
    /// linked profile has settled (none still loading) and none of the loaded ones fails to link back -- so it turns itself on after
    /// the checks finish, and stays off (opt-in) as soon as one profile doesn't link back. A profile that couldn't be read can't be
    /// shown at all, so it counts neither way. With nothing linked there is nothing to include.
    var isEnabled: Bool {
        if let choice { return choice }
        guard !accounts.isEmpty else { return false }
        let known = accounts.compactMap(status(of:))
        guard known.count == accounts.count else { return false }
        return known.allSatisfy { status in
            switch status {
            case .loading: return false
            case .loaded(let info): return reciprocated(info)
            case .failed: return true
            }
        }
    }

    /// The linked profiles the feeds also read while `isEnabled`: the ones that have loaded (an unloaded one can't be checked, so it
    /// waits), each marked `verified` when it links back.
    var authors: [FederatedRellmAuthor] {
        guard isEnabled else { return [] }
        return accounts.compactMap { account in
            guard case .loaded(let info)? = status(of: account) else { return nil }
            return FederatedRellmAuthor(host: account.host, userId: account.userId, verified: reciprocated(info))
        }
    }

    /// Whether any linked profile that has loaded does not link back (what the page warns about).
    var hasUnverified: Bool { accounts.contains { isVerified($0) == false } }
}

extension RellmDataSource {
    /// One user by id with the profiles they link to (a linked profile on another server, to cross-check it). Nil when no such user.
    func federatedProfileInfo(userId: String) async throws -> FederatedProfileInfo? {
        var request = Rellm_GetUsersRequest()
        request.userID = userId
        let response: Rellm_GetUsersResponse = try await call("GetUsers", request)
        guard let user = response.users.first else { return nil }
        let adapter = await adapter()
        return FederatedProfileInfo(
            author: adapter.author(user), username: user.username, realName: user.realName,
            federatedProfiles: user.federatedProfiles.map { FederatedAccountRef(host: $0.host, userId: $0.userID) })
    }

    /// The profiles the user `userId` links to (empty when no such user, or none).
    func federatedAccounts(userId: String) async throws -> [FederatedAccountRef] {
        try await federatedProfileInfo(userId: userId)?.federatedProfiles ?? []
    }

    /// Links the signed-in account's profile to another account's (`FederateProfile`; it always acts on the caller's own).
    func federate(with account: FederatedAccountRef) async throws {
        var request = Rellm_FederatedAccount()
        request.host = account.host
        request.userID = account.userId
        let _: Rellm_FederatedAccount = try await call("FederateProfile", request)
    }

    /// The inverse: removes the link from the signed-in account's profile.
    func defederate(from account: FederatedAccountRef) async throws {
        var request = Rellm_FederatedAccount()
        request.host = account.host
        request.userID = account.userId
        let _: Google_Protobuf_Empty = try await call("DefederateProfile", request)
    }

    /// Every event of the listing for each of `authors` on this server, as one list (a profile and the linked profiles that share a
    /// server). One author or none is just `eventsListing`; with several, one that can't be read leaves the rest (all failing is the
    /// failure), and the answer is complete only if every part was.
    func eventsListing(_ options: EventsRequest, authors: [String]) async throws -> EventsResult {
        guard authors.count > 1 else {
            var one = options
            if let id = authors.first { one.authorUserId = id }
            return try await eventsListing(one)
        }
        var events: [FeedEvent] = []
        var complete = true
        var until: Date? = .distantFuture
        var answered = false
        var failure: Error?
        var seen = Set<String>()
        for id in authors {
            var one = options
            one.authorUserId = id
            do {
                let result = try await eventsListing(one)
                answered = true
                complete = complete && result.isComplete
                until = until.flatMap { so in result.coveredUntil.map { min(so, $0) } }
                events += result.events.filter { seen.insert($0.id).inserted }
            } catch {
                failure = failure ?? error
                complete = false
                until = nil
            }
        }
        if !answered, let failure { throw failure }
        return EventsResult(events: events, isComplete: complete, coveredUntil: until)
    }
}
