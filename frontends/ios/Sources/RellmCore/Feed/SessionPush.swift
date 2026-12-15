import Foundation

/// One push-notification registration a session made (`RefreshTokenMetadata.push_registrations`): where it delivers -- a browser's push
/// service, an app's bundle ID or package name -- never the secret endpoint or token, which the server doesn't send. The web app's
/// `Components.SessionPushRegistrations` and the Android `SessionPush` say the same words.
struct SessionPush: Equatable, Sendable {
    enum Kind: Sendable { case web, apns, fcm, other }

    var kind: Kind
    var target: String
    /// APNs only: a sandbox (development) token.
    var sandbox: Bool
    var createdAt: Date?

    init(kind: Kind, target: String, sandbox: Bool = false, createdAt: Date? = nil) {
        self.kind = kind
        self.target = target
        self.sandbox = sandbox
        self.createdAt = createdAt
    }

    init(_ registration: Rellm_SessionPushRegistration) {
        switch registration.channel {
        case .web: kind = .web
        case .apns: kind = .apns
        case .fcm: kind = .fcm
        case .unknown, .UNRECOGNIZED: kind = .other
        }
        target = registration.target
        sandbox = registration.sandbox
        createdAt = registration.hasCreatedAt ? registration.createdAt.date : nil
    }

    /// `Browser (fcm.googleapis.com)`, `iOS app (org.rellm.app, sandbox)`, `Android app (org.rellm.android)`.
    var label: String {
        let name: String
        switch kind {
        case .web: name = "Browser"
        case .apns: name = "iOS app"
        case .fcm: name = "Android app"
        case .other: name = "Device"
        }
        var details: [String] = []
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { details.append(trimmed) }
        if sandbox { details.append("sandbox") }
        return details.isEmpty ? name : "\(name) (\(details.joined(separator: ", ")))"
    }

    /// All of a session's registrations on one line, or nil when it made none (nothing is shown then).
    static func summary(_ registrations: [SessionPush]) -> String? {
        registrations.isEmpty ? nil : "Push notifications: " + registrations.map(\.label).joined(separator: "; ")
    }
}
