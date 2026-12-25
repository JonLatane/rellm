import SwiftUI
import UIKit
import UserNotifications

/// Push notifications (Apple Push Notification service): asks permission once there is an account to notify, hands the device token to
/// every signed-in account's server (`AccountService.syncPush`, which decides what to register and unregister), and opens the
/// notification's conversation when it is tapped. The server side is `backend/src/web_push/apns.rs`.
///
/// None of this has been run on a device yet: it needs the app's App ID to have the Push Notifications capability and the server to
/// have its APNs key (`APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_PRIVATE_KEY`).
@MainActor
final class PushCenter: ObservableObject {
    static let shared = PushCenter()

    /// The system's answer to the permission prompt (`.denied` is what the Settings tab explains).
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined

    private weak var app: AppModel?
    /// The token the last launch that got one registered (kept on the device): it is what a sign-out can still take off a server before
    /// Apple has handed this launch its token, and what a changed token retires.
    private static let savedDeviceKey = "rellm.push.device.v1"
    /// Which device saved it (`identifierForVendor`, which differs between phones): `UserDefaults` is restored with a backup onto
    /// another phone, and the token in it is then that *other* phone's -- never this one's to take off a server, so it reads as none.
    private static let savedOwnerKey = "rellm.push.device.owner.v1"
    private static var deviceMarker: String? { UIDevice.current.identifierForVendor?.uuidString }
    private var savedDevice: PushDevice? {
        get {
            guard let marker = Self.deviceMarker, UserDefaults.standard.string(forKey: Self.savedOwnerKey) == marker else { return nil }
            return UserDefaults.standard.data(forKey: Self.savedDeviceKey).flatMap { try? JSONDecoder().decode(PushDevice.self, from: $0) }
        }
        set {
            UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.savedDeviceKey)
            UserDefaults.standard.set(newValue == nil ? nil : Self.deviceMarker, forKey: Self.savedOwnerKey)
        }
    }
    private var foregroundObserver: NSObjectProtocol?
    /// A notification tapped before the app was ready to show where it points (a cold launch from it), and its link.
    /// Counts taps, so one still waiting for the inbox doesn't open over a later one.
    private var taps = 0
    private var tappedWhileLaunching: (link: String?, waiting: Bool) = (nil, false)
    /// Tokens still to come off a server (`AccountService.pushRetirements`): saved, so a removal that failed -- or a launch that ended
    /// before it ran -- is retried at a later sync, however the new token fared.
    private static let retirementsKey = "rellm.push.retirements.v1"
    /// Which device saved them, as for `savedOwnerKey`: the queue is restored from a backup onto another phone like the token, and its
    /// tokens are the *other* phone's -- another phone would otherwise unregister them from the account it signs in to.
    private static let retirementsOwnerKey = "rellm.push.retirements.owner.v1"
    private static func savedRetirements() -> PushRetirements {
        guard let marker = deviceMarker, UserDefaults.standard.string(forKey: retirementsOwnerKey) == marker else { return PushRetirements() }
        return UserDefaults.standard.data(forKey: retirementsKey).flatMap { try? JSONDecoder().decode(PushRetirements.self, from: $0) } ?? PushRetirements()
    }
    /// The saved retirements are loaded into the account service (which then saves every change); nothing that retires a token or
    /// reads the queue runs before.
    private var restored: Task<Void, Never>?
    /// The last APNs-token callback's turn (see `didRegister`).
    private var handoff: Task<Void, Never>?
    private var syncing = false
    private var syncAgain = false

    private init() {}

    /// Called once the app model exists. Accounts changing (signing in or out, switching one on or off) runs `accountsChanged`.
    func attach(_ app: AppModel) {
        guard self.app == nil else { return }
        self.app = app
        app.session.onAccountsChanged = { [weak self] in self?.accountsChanged() }
        // (The token the last launch had, until this one's arrives: a sign-out in the meantime still takes it off the server.)
        let key = Self.retirementsKey
        // (Read here, on the main actor: the observer below is a `Sendable` closure.)
        let ownerKey = Self.retirementsOwnerKey
        let marker = Self.deviceMarker
        let saved = savedDevice
        restored = Task {
            if let saved { await app.session.accounts.setPushDevice(saved) }
            await app.session.accounts.setPushRetirementsObserver(restoring: Self.savedRetirements()) { retirements in
                UserDefaults.standard.set(try? JSONEncoder().encode(retirements), forKey: key)
                UserDefaults.standard.set(marker, forKey: ownerKey)
            }
            accountsChanged()
        }
        // Permission can be changed in the Settings app while this one is away; coming back reads it again.
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.accountsChanged() } }
        accountsChanged()
    }

    private var preferences: UserPreferences? { app?.session.preferences }

    private var wantsPush: Bool {
        guard let session = app?.session, session.isLoaded, preferences?.pushEnabled == true else { return false }
        return session.book.rellm.contains { $0.enabled && !$0.needsPassword }
    }

    func accountsChanged() {
        // The screenshot job's made-up accounts: no permission prompt, no token handed to any server.
        guard app?.session.isDemo != true else { return }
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
        // The token is asked for even while pushes are off (or not allowed): without it an earlier registration -- one whose unregister
        // failed, say -- could never be taken off a server again. Asking is silent; nothing is shown unless permission was given.
        if wantsPush ? allowed : true { UIApplication.shared.registerForRemoteNotifications() }
        await syncServers()
    }

    /// Apple handed over this install's token.
    func didRegister(deviceToken: Data) {
        let new = PushDevice(deviceToken: deviceToken, bundleId: Bundle.main.bundleIdentifier ?? "", sandbox: Self.usesSandbox)
        // Callbacks are handled one after another in the order they arrived (the previous one's saved token is read inside its own turn),
        // so a slower earlier one can never write an older token over a newer. In each turn the retirement of the token before it is
        // saved *with* the new token becoming current (`rotatePushDevice`, one step: a sign-out sees the old token or the new one with
        // the old queued) and before the new token replaces it as the one remembered -- quitting in between loses neither (the next
        // launch retires it again, which is harmless) -- and only then is the servers' sync run -- which reads the current token from the account service (the one source of truth) rather than a copy kept here, so no sync can write an older token over a newer one or ahead of its retirement.
        let before = handoff
        handoff = Task {
            await before?.value
            await restored?.value
            let previous = savedDevice
            if let accounts = app?.session.accounts {
                await accounts.rotatePushDevice(to: new, retiring: previous?.token)
            }
            savedDevice = new
            await syncServers()
        }
    }

    /// Registers the token with the servers of the signed-in accounts (and unregisters the rest); runs one at a time, and once more
    /// if something changed while it ran.
    private func syncServers() async {
        // (Not before the saved accounts are read: an account that isn't loaded yet is not a missing one.)
        guard let session = app?.session, session.isLoaded else { return }
        if syncing {
            syncAgain = true
            return
        }
        syncing = true
        repeat {
            syncAgain = false
            await session.accounts.syncPush(enabled: wantsPush)
        } while syncAgain
        syncing = false
    }

    /// Whether this build's token is for Apple's sandbox push service: what the provisioning profile it was signed with says
    /// (`aps-environment`), not whether it is a debug build -- a Release build run from Xcode still gets a development token. A build
    /// with no embedded profile (TestFlight, the App Store) is production.
    private static var usesSandbox: Bool {
        if let path = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision"), let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let sandbox = PushEnvironment.isSandbox(provisioningProfile: data) {
            return sandbox
        }
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    // MARK: Taps

    /// A notification was tapped: show the conversation its link names (else Messages).
    func openTapped(link: String?) {
        guard let app, app.phase == .ready else {
            tappedWhileLaunching = (link, true)
            return
        }
        app.closeOverlays()
        taps += 1
        let tap = taps
        let session = app.session
        let moves = session.navigationMoves
        if let route = session.route(forNotification: link) {
            session.pendingRoute = route
            return
        }
        // A cold launch: whose conversation it is takes the inboxes, which are still on their way.
        Task {
            // (Not awaited: a slow server must not hold the others up; the loop below waits for what it needs.)
            Task { await session.serverBrandings.refresh(session.rellmAccounts.map(\.host)) }
            await session.inbox.refresh()
            for _ in 0..<32 where session.route(forNotification: link) == nil {
                try? await Task.sleep(for: .milliseconds(250))
            }
            // (A later tap wins, and so does wherever the reader has gone while this waited.)
            guard tap == taps, moves == session.navigationMoves else { return }
            session.pendingRoute = session.route(forNotification: link, settled: true)
        }
    }

    /// The app became ready (its splash is over): shows what a notification that launched it pointed at.
    func appBecameReady() {
        guard tappedWhileLaunching.waiting else { return }
        let link = tappedWhileLaunching.link
        tappedWhileLaunching = (nil, false)
        openTapped(link: link)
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

    // (These two take the system's completion handlers rather than being the `async` forms: Swift calls an `async` delegate method's
    // handler from whatever thread its task ended on, and UIKit's answer to a tapped notification's -- a new app-switcher snapshot and
    // saved state -- must run on the main thread, or it can abort the app. This is a precaution, not the known fix for the crash reported on
    // leaving the app after opening a message from a notification: the phone's analytics for build 684 record a watchdog kill,
    // 0x8badf00d -- the main thread stuck, not an abort -- and what it was stuck on isn't known.)

    /// A push arriving while the app is open shows nothing: the inbox stream already put the message on screen.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        DispatchQueue.main.async { completionHandler([]) }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let link = response.notification.request.content.userInfo["url"] as? String
        DispatchQueue.main.async {
            MainActor.assumeIsolated { PushCenter.shared.openTapped(link: link) }
            completionHandler()
        }
    }
}
