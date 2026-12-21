import Foundation

/// The build-time half of white-labeling: which server this build of the app is for. Everything else
/// (name, logo, colors, navigation) is read from that server at launch -- see `AppModel`.
///
/// The values come from `Info.plist`, which XcodeGen fills from the brand's `brand.xcconfig`.
struct AppConfiguration {
    /// Used when the Info.plist value is missing or isn't a host (it never should be -- `scripts/generate.sh` checks).
    static let fallbackHost = "rellm.org"

    /// The app's name on the home screen, used until (and unless) the server tells us its own.
    let appName: String
    /// The server this app is for.
    let endpoint: ServerEndpoint

    init(bundle: Bundle = .main, environment: [String: String] = ProcessInfo.processInfo.environment) {
        let info = bundle.infoDictionary ?? [:]
        appName = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? "Rellm"

        var host = info["RellmServerHost"] as? String
        #if DEBUG
            // Point a debug build at any server (a local one, say) from the Xcode scheme's environment variables.
            if let override = environment["RELLM_SERVER_HOST"], !override.isEmpty { host = override }
        #endif
        endpoint = host.flatMap { ServerEndpoint($0) } ?? ServerEndpoint(Self.fallbackHost)!
    }

    /// The servers whose saved logins the sign-in form may be filled with (`webcredentials:` in the entitlements, `RellmLoginHosts` in the
    /// Info.plist): the system's AutoFill sees only these, never the Server field, so the form is tagged for it only while the typed server is one.
    static func loginHosts(ownHost: String, bundle: Bundle = .main) -> Set<String> {
        let listed = (bundle.infoDictionary?["RellmLoginHosts"] as? String) ?? ""
        let hosts = listed.split(whereSeparator: { $0.isWhitespace }).map { $0.lowercased() }
        return Set(hosts + [ownHost.lowercased().split(separator: ":").first.map(String.init) ?? ownHost.lowercased()])
    }

    /// Sent in the web view's `User-Agent` (`... RellmApp/1.2.3`), so a server can tell its own app from a browser.
    static var userAgentSuffix: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return "RellmApp/\(version)"
    }
}
