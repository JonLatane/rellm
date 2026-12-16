import Foundation

/// The Firebase Push (FCM) service account form of a server's settings -- the Elm `SignInAndContact.FcmEdits`, which this follows,
/// and the counterpart of `ApnsKeysForm`. FCM is what the *Android* app's pushes go through, but the key lives in the server's
/// settings like the Apple one, so any admin can set it from any client.
///
/// One key file serves every brand's app in its Firebase project. The file is write-only: the server says only that one is saved
/// (`serviceAccountSet`) and its project and account email, so the form starts blank. `apply` sends a typed file (trimmed) and
/// otherwise *nothing at all* -- never an echo of what the server returned, so a stale form can't replace or erase another admin's
/// key -- and a saved key is removed only by `applyRemoval` (`clear_service_account`).
public struct FcmKeyForm: Equatable, Sendable {
    /// The typed contents of the service account's `.json` file.
    public var serviceAccountJson = ""
    /// A service account is already saved (`serviceAccountJson` is blank regardless).
    public var serviceAccountSet = false
    public var projectID = ""
    public var clientEmail = ""
    /// Nothing is saved on the server and its own `FCM_SERVICE_ACCOUNT_JSON` environment variable is in use (saving here replaces it).
    public var usingEnvironment = false

    public init(serviceAccountJson: String = "", serviceAccountSet: Bool = false, projectID: String = "", clientEmail: String = "", usingEnvironment: Bool = false) {
        self.serviceAccountJson = serviceAccountJson
        self.serviceAccountSet = serviceAccountSet
        self.projectID = projectID
        self.clientEmail = clientEmail
        self.usingEnvironment = usingEnvironment
    }

    init(_ config: Rellm_ServerConfiguration) {
        guard config.hasFcmConfig else { self.init(); return }
        let fcm = config.fcmConfig
        self.init(serviceAccountSet: fcm.serviceAccountSet, projectID: fcm.projectID, clientEmail: fcm.clientEmail, usingEnvironment: fcm.usingEnvironment)
    }

    /// Something typed to send: saving an empty form changes nothing.
    public var canSave: Bool { !serviceAccountJson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// What the account shows when it isn't being edited ("push@project.iam... (project name) -- private key saved").
    public var summary: String {
        guard serviceAccountSet || usingEnvironment else { return "" }
        var text = clientEmail
        if !projectID.isEmpty { text += " (project \(projectID))" }
        if serviceAccountSet { text += " — private key saved" }
        return text
    }

    /// The typed file onto `configuration`'s `fcm_config` (trimmed); nothing typed: no `fcm_config`, which the server reads as "leave the key alone".
    func apply(to configuration: inout Rellm_ServerConfiguration) {
        guard canSave else {
            configuration.clearFcmConfig()
            return
        }
        var fcm = Rellm_FcmConfig()
        fcm.serviceAccountJson = serviceAccountJson.trimmingCharacters(in: .whitespacesAndNewlines)
        configuration.fcmConfig = fcm
    }

    /// Asks for the saved service account to be removed (the server falls back to its `FCM_SERVICE_ACCOUNT_JSON`, if it has one).
    static func applyRemoval(to configuration: inout Rellm_ServerConfiguration) {
        var fcm = Rellm_FcmConfig()
        fcm.clearServiceAccount_p = true
        configuration.fcmConfig = fcm
    }

    /// Whether `configuration` -- the server's answer to a save of the typed file -- shows a service account saved (a server that
    /// predates the setting accepts the call and ignores it).
    func isConfirmed(by configuration: Rellm_ServerConfiguration) -> Bool {
        configuration.hasFcmConfig && configuration.fcmConfig.serviceAccountSet
    }

    /// Whether `configuration` -- the server's answer to a removal -- shows no saved service account.
    static func isRemovalConfirmed(by configuration: Rellm_ServerConfiguration) -> Bool {
        !configuration.hasFcmConfig || !configuration.fcmConfig.serviceAccountSet
    }
}
