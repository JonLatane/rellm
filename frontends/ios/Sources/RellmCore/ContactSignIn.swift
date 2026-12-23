import Foundation
import SwiftProtobuf

// Signing in with a one-time code texted or emailed to a verified contact method -- the web app's
// `Shared.AccountsPanel.ContactAuth`, ported rule for rule. A login is two `Login` requests (see
// `LoginRequest` in `authentication.proto`): the first, with no code, makes the server send one and
// answers with only a `VerificationChallenge`; the second repeats it with the code and signs in.

/// How the reader signs in to a Rellm server.
enum ContactLoginMethod: String, CaseIterable, Identifiable, Sendable {
    case password, sms, email

    var id: String { rawValue }

    var label: String {
        switch self {
        case .password: return "Password"
        case .sms: return "Text message"
        case .email: return "Email"
        }
    }
}

/// A phone number or email address to be sent a sign-in code.
enum ContactLogin: Equatable, Sendable {
    case sms(String)
    case email(String)
}

/// A code has been sent (or, to keep it from telling which numbers have accounts, would have been).
struct VerificationChallenge: Equatable, Sendable {
    /// The `tel:`/`mailto:` values the code went to.
    var sentTo: [String]
    var expiresAt: Date?
    var resendAvailableAt: Date?

    init(sentTo: [String], expiresAt: Date? = nil, resendAvailableAt: Date? = nil) {
        self.sentTo = sentTo
        self.expiresAt = expiresAt
        self.resendAvailableAt = resendAvailableAt
    }

    init(_ proto: Rellm_VerificationChallenge) {
        sentTo = proto.sentTo
        expiresAt = proto.hasExpiresAt ? proto.expiresAt.date : nil
        resendAvailableAt = proto.hasResendAvailableAt ? proto.resendAvailableAt.date : nil
    }
}

/// What a code sign-in request came back with.
enum ContactSignInResult: Equatable, Sendable {
    /// The first phase: ask for the code.
    case challenge(VerificationChallenge)
    case signedIn(RellmAccount)
}

/// Where the add-account form offers to sign in or create an account by typing into the app: a password, or a texted or emailed code.
/// Only the app's own server, as on the web (`AccountsPanel.isMainServer`); any other is signed in to through its own page
/// ("Sign in from <server>"), so its password is never typed here. `otherHostsAllowed` is the Debug tab's override.
enum PasswordSignIn {
    static func isOffered(server: String, ownHost: String, otherHostsAllowed: Bool) -> Bool {
        otherHostsAllowed || server.caseInsensitiveCompare(ownHost) == .orderedSame
    }
}

enum ContactAuth {
    /// The login methods a server offers, in display order. Password is always offered (the proto treats
    /// `LOGIN_WITH_PASSWORD` as implied); text and email only when the feature is on *and* the server can send that kind
    /// of message (`supported_contact_protocols`) -- an admin can list the feature before wiring up a provider.
    static func loginMethods(features: [Rellm_AuthenticationFeature], protocols: [Rellm_ContactProtocol]) -> [ContactLoginMethod] {
        var methods: [ContactLoginMethod] = [.password]
        if features.contains(.loginWithSms) && protocols.contains(.tel) { methods.append(.sms) }
        if features.contains(.loginWithEmail) && protocols.contains(.mailto) { methods.append(.email) }
        return methods
    }

    /// Codes are 6 digits: keep only digits (pasting "123 456" works) and cap the length.
    static func sanitizeCode(_ raw: String) -> String {
        String(raw.filter(\.isASCIIDigitCharacter).prefix(6))
    }

    static func codeIsComplete(_ code: String) -> Bool {
        code.count == 6 && code.allSatisfy(\.isASCIIDigitCharacter)
    }

    /// The phone number as the API wants it (E.164): spaces, dashes, dots, parentheses and a leading `tel:` dropped.
    static func normalizePhone(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("tel:") { text = String(text.dropFirst(4)) }
        let dropped: Set<Character> = [" ", "-", ".", "(", ")", "\u{00A0}"]
        return String(text.filter { !dropped.contains($0) })
    }

    /// E.164: `+`, then 8 to 15 digits, not starting with 0.
    static func phoneLooksValid(_ raw: String) -> Bool {
        let phone = normalizePhone(raw)
        guard phone.first == "+" else { return false }
        let digits = phone.dropFirst()
        return (8...15).contains(digits.count) && digits.allSatisfy(\.isASCIIDigitCharacter) && digits.first != "0"
    }

    static func emailValue(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.lowercased().hasPrefix("mailto:") ? String(text.dropFirst(7)) : text
    }

    /// Deliberately loose (the server is the judge): one `@`, something on each side, a dot inside the domain, no spaces.
    static func emailLooksValid(_ raw: String) -> Bool {
        let value = emailValue(raw)
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !value.contains(" ") else { return false }
        let domain = parts[1]
        return domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".")
    }

    /// Whether the phone/email typed for `method` can be sent a code: it looks right and the consent box is checked.
    static func canSendCode(method: ContactLoginMethod, contact: String, consent: Bool) -> Bool {
        guard consent else { return false }
        switch method {
        case .sms: return phoneLooksValid(contact)
        case .email: return emailLooksValid(contact)
        case .password: return false
        }
    }

    /// The request's contact value for a method, normalized as the server wants it; nil for password.
    static func contact(method: ContactLoginMethod, typed: String) -> ContactLogin? {
        switch method {
        case .sms: return .sms(normalizePhone(typed))
        case .email: return .email(emailValue(typed))
        case .password: return nil
        }
    }

    /// The consent text under the phone/email field (the web app's `loginConsentCheckbox`).
    static func consentText(_ method: ContactLoginMethod) -> String {
        switch method {
        case .email: return "I agree to receive sign-in codes by email, including this one."
        default: return "I agree to receive sign-in codes by text message, including this one. Message and data rates may apply. Reply STOP to opt out."
        }
    }

    /// "We sent a code to ..." -- the `tel:`/`mailto:` values, scheme dropped.
    static func sentToLabel(_ sentTo: [String]) -> String {
        sentTo.map { value in
            if value.hasPrefix("tel:") { return String(value.dropFirst(4)) }
            if value.hasPrefix("mailto:") { return String(value.dropFirst(7)) }
            return value
        }
        .joined(separator: " and ")
    }

    /// Whole seconds as `m:ss`; negative counts as zero.
    static func formatCountdown(_ totalSeconds: Int) -> String {
        let seconds = max(0, totalSeconds)
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }

    /// Whole seconds (rounded up) until a new code may be asked for; 0 once it may, or when the server didn't say.
    static func resendSecondsLeft(_ challenge: VerificationChallenge, now: Date) -> Int {
        guard let available = challenge.resendAvailableAt else { return 0 }
        return max(0, Int((available.timeIntervalSince(now)).rounded(.up)))
    }

    /// "Code expires in 9:41.", or a prompt for a new code once it has; nil when the server gave no expiry.
    static func expiryNote(_ challenge: VerificationChallenge, now: Date) -> String? {
        guard let expires = challenge.expiresAt else { return nil }
        let left = Int(expires.timeIntervalSince(now).rounded(.up))
        return left <= 0 ? "This code has expired. Send a new one." : "Code expires in \(formatCountdown(left))."
    }

    /// Friendly wording for the server's SMS/email error codes; nil for anything else, so callers fall back to their own.
    static func friendlyMessage(_ code: String) -> String? {
        switch code {
        case "incorrect_code": return "That code isn't right. Check it and try again."
        case "verification_expired": return "That code has expired. Send a new one."
        case "too_many_attempts": return "Too many wrong codes. Send a new code and try again."
        case "verification_recently_sent": return "A code was just sent. Wait a minute before asking for another."
        case "no_verification_in_progress": return "No code is waiting for that. Send a new one."
        case "login_with_sms_not_enabled": return "This server doesn't allow signing in by text message."
        case "login_with_email_not_enabled": return "This server doesn't allow signing in by email."
        case "contact_consent_not_granted": return "Check the box to agree to receive a verification code."
        case "email_must_be_a_valid_address", "invalid_email_address": return "That email address doesn't look right."
        case "too_many_verification_requests": return "Too many codes requested. Wait a while and try again."
        case "multiple_accounts_for_contact":
            return "More than one account uses that phone number or email. Sign in with your username and password instead."
        case "value_must_be_a_tel_or_mailto_url": return "That phone number or email address doesn't look right."
        case "verification_not_configured": return "This server can't send text messages right now."
        case "email_verification_not_configured": return "This server can't send email right now."
        case "sms_email_login_not_implemented_yet": return "This server doesn't support signing in this way yet."
        case "login_request_required": return "Something went wrong with that request. Please try again."
        default: return nil
        }
    }

    /// The `Login` request for a code sign-in: the first phase without `code`, the second with it. `consent` goes on both.
    static func loginRequest(_ contact: ContactLogin, code: String?, consent: Bool, deviceName: String?) -> Rellm_LoginRequest {
        var login = Rellm_LoginRequest()
        switch contact {
        case .sms(let phone):
            var sms = Rellm_SMSLoginRequest()
            sms.phoneNumber = phone
            if let code, !code.isEmpty { sms.code = code }
            sms.consentToContact = consent
            if let deviceName { sms.deviceName = deviceName }
            login.sms = sms
        case .email(let address):
            var email = Rellm_EmailLoginRequest()
            email.email = address
            if let code, !code.isEmpty { email.code = code }
            email.consentToContact = consent
            if let deviceName { email.deviceName = deviceName }
            login.email = email
        }
        return login
    }
}

private extension Character {
    var isASCIIDigitCharacter: Bool { isASCII && isNumber }
}
