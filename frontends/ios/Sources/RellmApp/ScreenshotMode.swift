import SwiftUI

/// Launch arguments for the App Store screenshot job (`frontends/ios/Store`, `.github/workflows/ios.yml`). They are
/// ordinary `-Key value` arguments, so `simctl launch ... -RellmScreenshotTab events` (or the same on a Mac app's command
/// line) lands them in `UserDefaults`' argument domain. They only choose *where the app opens* -- nothing about what it
/// shows or what it can do -- so they are harmless in a shipped build and aren't gated on `DEBUG` (CI captures the
/// Release build that would be uploaded).
///
/// - `-RellmScreenshotTab <tab>`: open on that tab: `home`, or a tab's path without the slash (`events`, `posts`,
///   `people`, `market`...; the path the server gives the tab, `AppTabItem.path`). A tab the server doesn't have leaves the
///   app on Home.
/// - `-RellmScreenshotDemo` (any value): start with the made-up accounts of `DemoAccounts` instead of the Keychain's -- a Rellm
///   account on the app's server and another, a Mastodon one and a Bluesky one -- so the Accounts panel has something in it. They are
///   kept in memory only (the Keychain is never read or written), nothing is ever sent for them, and the app labels the panel "Demo
///   accounts" while they are there (`NativeSession.isDemo`).
/// - `-RellmScreenshotPanel accounts`: open the Accounts panel once the app is up (the other panels are not asked for).
/// - `-RellmScreenshotWindow <width>x<height>` (Mac only): size the window to exactly this many points, so every Mac
///   screenshot has the same size.
enum ScreenshotMode {
    /// The tab to open on, if the screenshot job asked for one.
    static var tab: String? {
        let value = UserDefaults.standard.string(forKey: "RellmScreenshotTab")?.trimmingCharacters(in: .whitespaces)
        return value?.isEmpty == false ? value : nil
    }

    /// Whether the job asked for the made-up demo accounts (`-RellmScreenshotDemo`).
    static var demoAccounts: Bool {
        guard let value = UserDefaults.standard.string(forKey: "RellmScreenshotDemo")?.lowercased() else { return false }
        return !["", "0", "false", "no"].contains(value)
    }

    /// Whether the job asked for the Accounts panel to be open (`-RellmScreenshotPanel accounts`).
    static var opensAccountsPanel: Bool {
        UserDefaults.standard.string(forKey: "RellmScreenshotPanel")?.lowercased() == "accounts"
    }

    /// The requested tab among `items`, matched by its identifier (`home`) or its path with or without the leading slash.
    static func item(in items: [AppTabItem]) -> AppTabItem? {
        guard let tab else { return nil }
        let path = tab.hasPrefix("/") ? tab : "/" + tab
        return items.first { $0.id == tab || $0.path == path }
    }

    /// Mac: fixes the window at the requested size (a no-op elsewhere, or without the argument).
    @MainActor
    static func sizeWindow() {
        #if targetEnvironment(macCatalyst)
            guard let value = UserDefaults.standard.string(forKey: "RellmScreenshotWindow") else { return }
            let parts = value.split(separator: "x").compactMap { Double($0) }
            guard parts.count == 2, parts.allSatisfy({ $0 >= 420 && $0 <= 5000 }) else { return }
            let size = CGSize(width: parts[0], height: parts[1])
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                guard let restrictions = scene.sizeRestrictions else { continue }
                // Widen the range first so the minimum never exceeds the maximum on the way to the new size.
                restrictions.minimumSize = CGSize(width: 420, height: 560)
                restrictions.maximumSize = size
                restrictions.minimumSize = size
            }
        #endif
    }
}
