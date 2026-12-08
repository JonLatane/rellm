import Foundation
import SwiftProtobuf

/// How the viewer and a person are connected.
enum FollowState: Equatable, Sendable {
    case none
    /// The viewer asked to follow; the person hasn't approved yet.
    case requested
    case following
    /// Both follow each other.
    case friends
    /// The person follows the viewer, not the other way round.
    case followedBy
    /// The viewer is looking at their own profile.
    case itself

    var isFollowing: Bool { self == .following || self == .friends }
}

/// A phone number or email address on a profile.
struct ContactDetail: Equatable, Sendable {
    /// Without the `tel:`/`mailto:` scheme.
    var value: String
    var visibility: VisibilityChoice?
    var verified: Bool
    var useForSignIn: Bool
    var consent: Rellm_ContactConsentState

    init?(_ method: Rellm_ContactMethod, scheme: String) {
        guard method.hasValue, !method.value.isEmpty else { return nil }
        value = method.value.hasPrefix(scheme) ? String(method.value.dropFirst(scheme.count)) : method.value
        visibility = VisibilityChoice(method.visibility)
        verified = method.hasVerifiedAt
        useForSignIn = method.hasUseForSignIn && method.useForSignIn
        consent = method.consentState
    }
}

/// A profile as the profile page and its editor see it: the parsed bits for display, and the whole `User` it came from
/// (`UpdateUser` replaces every field it is sent, so an edit starts from a fresh copy and changes only what it means to).
struct ProfileDetail: Identifiable, Equatable, Sendable {
    var raw: Rellm_User
    var author: FeedAuthor
    var bio: [RichBlock]
    var follow: FollowState
    var email: ContactDetail?
    var phone: ContactDetail?

    var id: String { raw.id }
    var username: String { raw.username }
    var realName: String { raw.realName }
    var visibility: VisibilityChoice? { VisibilityChoice(raw.visibility) }
    var moderation: Rellm_Moderation { raw.moderation }
    var permissions: Set<Rellm_Permission> { Set(raw.permissions) }
    var followerCount: Int? { raw.hasFollowerCount ? Int(raw.followerCount) : nil }
    var followingCount: Int? { raw.hasFollowingCount ? Int(raw.followingCount) : nil }
    var friendCount: Int? { raw.hasFriendCount ? Int(raw.friendCount) : nil }
    var postCount: Int? { raw.hasPostCount ? Int(raw.postCount) : nil }
    var eventCount: Int? { raw.hasEventCount ? Int(raw.eventCount) : nil }
    var groupCount: Int? { raw.hasGroupCount ? Int(raw.groupCount) : nil }
    /// People who ask to follow need the owner's approval.
    var approvesFollowers: Bool { raw.defaultFollowModeration == .pending }
    var friendTagModeration: Rellm_Moderation { raw.friendTagModeration }
    var hasPassword: Bool { raw.hasPassword_p }
    var storageUsed: UInt64 { raw.mediaStorageBytesUsed }
    var storageLimit: UInt64? { raw.hasMediaStorageLimitBytes ? raw.mediaStorageLimitBytes : nil }
    var avatarMediaId: String? { raw.hasAvatar ? raw.avatar.id : nil }

    init(_ user: Rellm_User, adapter: RellmAdapter, viewerId: String? = nil) {
        raw = user
        author = adapter.author(user)
        bio = MarkdownParser(base: adapter.endpoint.origin).parse(user.bio).map { $0.resolvingLocalHost(adapter.endpoint.host) }
        let following =
            user.hasCurrentUserFollow && [.approved, .unmoderated].contains(user.currentUserFollow.targetUserModeration)
        let requested = user.hasCurrentUserFollow && user.currentUserFollow.targetUserModeration == .pending
        let followedBy =
            user.hasTargetCurrentUserFollow && [.approved, .unmoderated].contains(user.targetCurrentUserFollow.targetUserModeration)
        if let viewerId, viewerId == user.id {
            follow = .itself
        } else if following {
            follow = followedBy ? .friends : .following
        } else if requested {
            follow = .requested
        } else {
            follow = followedBy ? .followedBy : .none
        }
        email = user.hasEmail ? ContactDetail(user.email, scheme: "mailto:") : nil
        phone = user.hasPhone ? ContactDetail(user.phone, scheme: "tel:") : nil
    }
}

/// A change to the signed-in user's own profile. Only what is set is changed.
struct ProfileChange: Equatable, Sendable {
    var username: String?
    var realName: String?
    var bio: String?
    var visibility: VisibilityChoice?
    var approvesFollowers: Bool?
    var friendTagModeration: Rellm_Moderation?
    /// `.some(nil)` removes the picture.
    var avatarMediaId: String??
    var email: ContactChange?
    var phone: ContactChange?

    enum ContactChange: Equatable, Sendable {
        /// New value and who sees it. A changed value starts out unverified.
        /// `consent` records whether the person agrees to be sent verification codes and notices there (the server won't send a
        /// code to an address that hasn't agreed); nil leaves it as it was.
        case set(value: String, visibility: VisibilityChoice, useForSignIn: Bool?, consent: Bool? = nil)
        case remove
    }

    /// Puts the change onto a fresh copy of the user (the one `UpdateUser` is sent).
    func apply(to user: inout Rellm_User) {
        if let username { user.username = username.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let realName { user.realName = realName.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let bio { user.bio = bio }
        if let visibility { user.visibility = visibility.proto }
        if let approvesFollowers { user.defaultFollowModeration = approvesFollowers ? .pending : .unmoderated }
        if let friendTagModeration { user.friendTagModeration = friendTagModeration }
        if let avatarMediaId {
            if let id = avatarMediaId {
                var reference = Rellm_MediaReference()
                reference.id = id
                user.avatar = reference
            } else {
                user.clearAvatar()
            }
        }
        if let email {
            if let method = Self.method(email, scheme: "mailto:", current: user.hasEmail ? user.email : nil) { user.email = method } else { user.clearEmail() }
        }
        if let phone {
            if let method = Self.method(phone, scheme: "tel:", current: user.hasPhone ? user.phone : nil) { user.phone = method } else { user.clearPhone() }
        }
    }

    /// The contact method after the change, or `nil` when it is removed.
    private static func method(_ change: ContactChange, scheme: String, current: Rellm_ContactMethod?) -> Rellm_ContactMethod? {
        switch change {
        case .remove:
            return nil
        case .set(let value, let visibility, let useForSignIn, let consent):
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            var method = current ?? Rellm_ContactMethod()
            method.value = trimmed.hasPrefix(scheme) ? trimmed : scheme + trimmed
            method.visibility = visibility.proto
            if let useForSignIn { method.useForSignIn = useForSignIn }
            if let consent { method.consentState = consent ? .contactConsentGranted : .contactConsentRevoked }
            return method
        }
    }
}
