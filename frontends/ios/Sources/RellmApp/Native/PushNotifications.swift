import SwiftUI
import UIKit
import UserNotifications

/// Push notifications (Apple Push Notification service): asks permission once there is an account to notify, hands the device token to
/// every signed-in account's server (`AccountService.syncPush`, which decides what to register and unregister), and opens Messages when a
/// notification is tapped. The server side is `backend/src/web_push/apns.rs`.
///
/// None of this has been run on a device yet: it needs the app's App ID to have the Push Notifications capability and the server to
/// have its APNs key (`APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_PRIVATE_KEY`).
@MainActor
final class PushCenter: ObservableObject {
    static let shared = PushCenter()

    /// The system's answer to the permission prompt (`.denied` is what the Settings tab explains).
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined

    private weak var app: AppModel?
    private var device: PushDevice?
    /// A notification tapped before the app was ready to show where it points (a cold launch from it).
    private var tappedWhileLaunching = false
    private var syncing = false
    private var syncAgain = false

    private init() {}

    /// Called once the app model exists. Accounts changing (signing in or out, switching one on or off) runs `accountsChanged`.
    func attach(_ app: AppModel) {
        guard self.app == nil else { return }
        self.app = app
        app.session.onAccountsChanged = { [weak self] in self?.accountsChanged() }
        accountsChanged()
    }

    private var preferences: UserPreferences? { app?.session.preferences }

    private var wantsPush: Bool {
        guard let session = app?.session, session.isLoaded, preferences?.pushEnabled == true else { return false }
        return session.book.rellm.contains { $0.enabled && !$0.needsPassword }
    }

    func accountsChanged() {
        Task { await start() }
    }

    /// The reader switched notifications on or off in Settings.
    func preferenceChanged() { accountsChanged() }

    /// Asks for permission the first time there is an account to notify, then (re)registers with Apple -- every launch, since the
    /// token can change -- and with the servers.
    private func start() async {
        let center = UNUserNotificationCenter.current()
        var settings = await center.notificationSettings()
        if wantsPush, settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            settings = await center.notificationSettings()
        }
        authorization = settings.authorizationStatus
        let allowed = [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
        if wantsPush, allowed { UIApplication.shared.registerForRemoteNotifications() }
        await syncServers()
    }

    /// Apple handed over this install's token.
    func didRegister(deviceToken: Data) {
        #if DEBUG
        let sandbox = true  // a build run from Xcode gets development tokens
        #else
        let sandbox = false
        #endif
        device = PushDevice(deviceToken: deviceToken, bundleId: Bundle.main.bundleIdentifier ?? "", sandbox: sandbox)
        Task { await syncServers() }
    }

    /// Registers the token with the servers of the signed-in accounts (and unregisters the rest); runs one at a time, and once more
    /// if something changed while it ran.
    private func syncServers() async {
        guard let session = app?.session else { return }
        if syncing {
            syncAgain = true
            return
        }
        syncing = true
        repeat {
            syncAgain = false
            await session.accounts.syncPush(device: device, enabled: wantsPush)
        } while syncAgain
        syncing = false
    }

    // MARK: Taps

    /// A notification was tapped: show Messages (the new message or note is there, and in its Subscriptions / Fulfillment tabs).
    func openTapped() {
        guard let app, app.phase == .ready else {
            tappedWhileLaunching = true
            return
        }
        app.session.pendingRoute = .messages
    }

    /// The app became ready (its splash is over): shows what a notification that launched it pointed at.
    func appBecameReady() {
        guard tappedWhileLaunching else { return }
        tappedWhileLaunching = false
        openTapped()
    }
}

/// UIKit's side of push: Apple calls the app delegate with the token or the failure, and the notification center's delegate with taps.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in PushCenter.shared.didRegister(deviceToken: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // (No token: the app just doesn't get pushes -- the simulator, or an App ID without the capability. Nothing for the reader to do.)
    }

    /// A push arriving while the app is open shows nothing: the inbox stream already put the message on screen.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        []
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { PushCenter.shared.openTapped() }
    }
}
