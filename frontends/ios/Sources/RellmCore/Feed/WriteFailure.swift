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
        if let error = error as? NetworkWriteError { return error.message }
        if let error = error as? MastodonError, error == .http(403) { return "Not allowed. Disconnect and reconnect this Mastodon account to grant it permission." }
        if error is URLError { return "You appear to be offline. Try again when you're connected." }
        return "That didn't go through. Try again."
    }

    private static let known: [String: String] = [
        "cannot_publish_globally": "You can't make things globally public on this server.",
        "account_has_purchases": "This account has purchases or subscriptions, so it can't be deleted here. Ask the server's admin to delete it.",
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
        "apns_team_id_invalid": "A team ID is 10 letters or digits.",
        "apns_key_id_invalid": "A key ID is 10 letters or digits.",
        "apns_team_id_required": "Enter a team ID (here, or in the shared key) to go with that key.",
        "apns_key_id_required": "Enter the key's ID to go with its private key.",
        "apns_private_key_required": "Paste the private key (.p8) too: a key's IDs can only change together with its private key.",
        "apns_key_required": "Add a key ID and private key (.p8): a team ID alone can't sign pushes.",
        "apns_private_key_invalid": "That isn't a usable Apple private key. Paste the contents of the .p8 file.",
        "failed_to_save_apns": "The server couldn't save the Apple Push keys. Try again.",
        "fcm_service_account_not_json": "That isn't a JSON file. Paste the contents of the service account's .json key file.",
        "fcm_service_account_invalid": "That isn't a Firebase service account key: it needs a type of service_account, a project_id, a client_email and a private_key. (An app's google-services.json won't do.)",
        "fcm_private_key_invalid": "The private key in that file can't be used to sign. Generate a new key in the Firebase console.",
        "fcm_service_account_too_large": "That's too large to be a service account key file.",
        "app_store_connect_ids_required": "Enter the App Store Connect key's issuer ID and key ID.",
        "app_store_connect_key_required": "Paste the App Store Connect private key (.p8) too.",
        "app_store_connect_key_invalid": "That isn't a usable App Store Connect private key. Paste the contents of the .p8 file.",
        "apple_bundle_id_required": "Enter the iOS app's bundle ID to turn the App Store on.",
        "failed_to_save_fcm": "The server couldn't save the Firebase Push key. Try again.",
        "client_domain_too_long": "A frontend or backend host can be at most 253 characters.",
    ]
}
