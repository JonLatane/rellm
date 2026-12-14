import Foundation

/// The Apple Push (APNs) keys form of a server's settings: what an admin types (`ApnsKeysForm`), seeded from the server's
/// `ApnsConfig` and written back onto a freshly read `ServerConfiguration` -- the Elm `SignInAndContact.ApnsEdits`, which this
/// follows.
///
/// Three slots as the server stores them: `shared` (one key for both Apple environments -- or just the team ID the other two
/// share), `production` and `sandbox` (a key of their own for that environment). A private key is write-only: the server only says
/// whether one is saved (`privateKeySet`), so the form starts with every key blank, and a blank key sent back means "keep what is
/// stored". `apply` always sends all three slots: a slot with every field blank asks for the slot to be removed (for one that was
/// never saved that does nothing); a slot left unsent would be left alone.
public struct ApnsKeysForm: Equatable, Sendable {
    public enum Slot: CaseIterable, Sendable {
        case shared, production, sandbox

        public var label: String {
            switch self {
            case .shared: "Key for both environments"
            case .production: "Production-only key"
            case .sandbox: "Sandbox-only key"
            }
        }
    }

    public struct SlotForm: Equatable, Sendable {
        public var teamID = ""
        public var keyID = ""
        public var privateKey = ""
        /// A private key is already stored for this slot (`privateKey` is blank regardless).
        public var privateKeySet = false

        public init(teamID: String = "", keyID: String = "", privateKey: String = "", privateKeySet: Bool = false) {
            self.teamID = teamID
            self.keyID = keyID
            self.privateKey = privateKey
            self.privateKeySet = privateKeySet
        }

        /// What the slot shows when it isn't being edited ("KEY (team TEAM) -- private key saved").
        public var summary: String {
            if keyID.isEmpty && !privateKeySet { return teamID.isEmpty ? "" : "Team \(teamID)" }
            var text = keyID
            if !teamID.isEmpty { text += " (team \(teamID))" }
            if privateKeySet { text += " — private key saved" }
            return text
        }
    }

    public var shared: SlotForm
    public var production: SlotForm
    public var sandbox: SlotForm
    /// Nothing is saved on the server and its own `APNS_*` environment variables are in use (saving here replaces them).
    public var usingEnvironment: Bool

    public init(shared: SlotForm = SlotForm(), production: SlotForm = SlotForm(), sandbox: SlotForm = SlotForm(), usingEnvironment: Bool = false) {
        self.shared = shared
        self.production = production
        self.sandbox = sandbox
        self.usingEnvironment = usingEnvironment
    }

    init(_ config: Rellm_ServerConfiguration) {
        let apns = config.hasApnsConfig ? config.apnsConfig : Rellm_ApnsConfig()
        func slot(_ has: Bool, _ key: Rellm_ApnsKey) -> SlotForm {
            has ? SlotForm(teamID: key.teamID, keyID: key.keyID, privateKey: "", privateKeySet: key.privateKeySet) : SlotForm()
        }
        self.init(
            shared: slot(apns.hasShared, apns.shared), production: slot(apns.hasProduction, apns.production),
            sandbox: slot(apns.hasSandbox, apns.sandbox), usingEnvironment: apns.usingEnvironment)
    }

    public subscript(slot: Slot) -> SlotForm {
        get {
            switch slot {
            case .shared: shared
            case .production: production
            case .sandbox: sandbox
            }
        }
        set {
            switch slot {
            case .shared: shared = newValue
            case .production: production = newValue
            case .sandbox: sandbox = newValue
            }
        }
    }

    /// Whether the form differs from what the server holds: a typed key, or changed IDs.
    public func differs(from original: ApnsKeysForm) -> Bool {
        Slot.allCases.contains { self[$0] != original[$0] }
    }

    /// The form's keys onto `configuration`'s `apns_config` (trimmed; the output-only flags are never sent).
    func apply(to configuration: inout Rellm_ServerConfiguration) {
        func key(_ slot: SlotForm) -> Rellm_ApnsKey {
            var key = Rellm_ApnsKey()
            key.teamID = slot.teamID.trimmingCharacters(in: .whitespacesAndNewlines)
            key.keyID = slot.keyID.trimmingCharacters(in: .whitespacesAndNewlines)
            key.privateKey = slot.privateKey.trimmingCharacters(in: .whitespacesAndNewlines)
            return key
        }
        var apns = Rellm_ApnsConfig()
        apns.shared = key(shared)
        apns.production = key(production)
        apns.sandbox = key(sandbox)
        configuration.apnsConfig = apns
    }
}
