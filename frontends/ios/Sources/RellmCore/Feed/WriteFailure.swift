import Foundation

/// What to tell a person when a change they made didn't go through. The server's answers are short machine codes
/// (`cannot_publish_globally`, `duplicate_username`); only codes this knows are turned into sentences, and nothing else the
/// server sent is shown.
enum WriteFailure {
    static func message(for error: Error) -> String {
        if let error = error as? RPCError {
            if error.isInvalidAuthToken || error.isSessionEnded { return "Sign in again to do that." }
            if let code = error.message, let text = known[code] { return text }
            switch error.code {
            case RPCError.permissionDenied: return "You don't have permission to do that."
            case RPCError.notFound: return "That doesn't exist any more."
            case RPCError.resourceExhausted: return "Too many tries. Wait a little and try again."
            case RPCError.unimplemented: return "This server doesn't support that yet."
            case RPCError.unauthenticated: return "Sign in to do that."
            default: return "The server couldn't do that."
            }
        }
        if let error = error as? AccountError, error == .sessionEnded { return "Sign in again to do that." }
        if error is URLError { return "You appear to be offline. Try again when you're connected." }
        return "That didn't go through. Try again."
    }

    private static let known: [String: String] = [
        "cannot_publish_globally": "You can't make things globally public on this server.",
        "cannot_tag_self": "You can't tag yourself.",
        "duplicate_username": "That username is taken.",
        "not_authorized": "You don't have permission to do that.",
        "permission_denied": "You don't have permission to do that.",
        "too_many_attempts": "Too many tries. Wait a little and try again.",
        "password_required_for_sign_in": "Set a password before turning this off.",
        "contact_must_be_verified_for_sign_in": "Verify it before using it to sign in.",
        "sign_in_contact_needs_fresh_session": "To use this to sign in, sign out and back in first.",
        "invalid_username": "That isn't a valid username.",
        "media_storage_exceeded": "That doesn't fit in your media storage.",
    ]
}
