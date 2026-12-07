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

    /// Sent in the web view's `User-Agent` (`... RellmApp/1.2.3`), so a server can tell its own app from a browser.
    static var userAgentSuffix: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return "RellmApp/\(version)"
    }
}
