import Foundation

/// The Apple Push (APNs) keys form of a server's settings: what an admin types (`ApnsKeysForm`), seeded from the server's
/// `ApnsConfig` and written back onto a freshly read `ServerConfiguration` -- the Elm `SignInAndContact.ApnsEdits`, which this
/// follows.
///
/// Three slots as the server stores them: `shared` (one key for both Apple environments -- or just the team ID the other two
/// share), `production` and `sandbox` (a key of their own for that environment). A private key is write-only: the server only says
/// whether one is saved (`privateKeySet`), so the form starts with every key blank, and a blank key sent back means "keep what is
/// stored". `apply` sends only the slots *changed* from what the form opened with (`original`), so an untouched slot is never written
/// back from a stale snapshot -- another admin's key added or rotated meanwhile survives -- and nothing at all when nothing changed.
/// A changed slot with every field blank asks for its removal. (The server keeps a saved key's IDs when no private key comes with
/// them, so a key's IDs change only together with a pasted key.)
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
    /// The slots as the form opened: what `apply` compares against.
    public private(set) var original: [Slot: SlotForm]

    public init(shared: SlotForm = SlotForm(), production: SlotForm = SlotForm(), sandbox: SlotForm = SlotForm(), usingEnvironment: Bool = false) {
        self.shared = shared
        self.production = production
        self.sandbox = sandbox
        self.usingEnvironment = usingEnvironment
        self.original = [.shared: shared, .production: production, .sandbox: sandbox]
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

    /// Whether the form differs from what it opened with (a typed key, or changed IDs).
    var isChanged: Bool { Slot.allCases.contains { self[$0] != original[$0] } }

    /// Whether the form differs from `other`'s slots.
    public func differs(from other: ApnsKeysForm) -> Bool {
        Slot.allCases.contains { self[$0] != other[$0] }
    }

    /// The changed slots onto `configuration`'s `apns_config` (trimmed; the output-only flags are never sent). Nothing changed: no
    /// `apns_config` at all, which the server reads as "leave the keys alone".
    func apply(to configuration: inout Rellm_ServerConfiguration) {
        func key(_ slot: SlotForm) -> Rellm_ApnsKey {
            var key = Rellm_ApnsKey()
            key.teamID = slot.teamID.trimmingCharacters(in: .whitespacesAndNewlines)
            key.keyID = slot.keyID.trimmingCharacters(in: .whitespacesAndNewlines)
            key.privateKey = slot.privateKey.trimmingCharacters(in: .whitespacesAndNewlines)
            return key
        }
        guard isChanged else {
            configuration.clearApnsConfig()
            return
        }
        var apns = Rellm_ApnsConfig()
        if self[.shared] != original[.shared] { apns.shared = key(shared) }
        if self[.production] != original[.production] { apns.production = key(production) }
        if self[.sandbox] != original[.sandbox] { apns.sandbox = key(sandbox) }
        configuration.apnsConfig = apns
    }

    /// Whether `configuration` -- what the server answered a save with -- shows what this form asked for: each changed slot present
    /// with the IDs typed (and a private key stored, if one was sent), or absent if it was cleared. A server that predates the
    /// setting accepts the call and ignores it, and one that keeps a saved key's IDs when none is pasted answers with the old IDs;
    /// neither must read as saved.
    func isConfirmed(by configuration: Rellm_ServerConfiguration) -> Bool {
        let apns = configuration.hasApnsConfig ? configuration.apnsConfig : Rellm_ApnsConfig()
        for slot in Slot.allCases where self[slot] != original[slot] {
            let asked = self[slot]
            let team = asked.teamID.trimmingCharacters(in: .whitespacesAndNewlines)
            let keyID = asked.keyID.trimmingCharacters(in: .whitespacesAndNewlines)
            let typedKey = !asked.privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let (has, answered): (Bool, Rellm_ApnsKey) = {
                switch slot {
                case .shared: return (apns.hasShared, apns.shared)
                case .production: return (apns.hasProduction, apns.production)
                case .sandbox: return (apns.hasSandbox, apns.sandbox)
                }
            }()
            if team.isEmpty && keyID.isEmpty && !typedKey {
                if has { return false }
            } else {
                guard has, answered.teamID == team, answered.keyID == keyID else { return false }
                if typedKey && !answered.privateKeySet { return false }
            }
        }
        return true
    }
}
